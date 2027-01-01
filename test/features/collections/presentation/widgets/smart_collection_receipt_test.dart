// Saved queries belong to the exact name and expression the user reviewed.
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _History extends Mock implements HistoryBloc;
class _Tabs extends Mock implements TabsBloc;
class _Repository extends Mock implements CollectionsRepository;

final Finder _query = find.byKey(const ValueKey('workspace_search'));
final Finder _name = find.byKey(const ValueKey('name_prompt_field'));
final Finder _save = find.widgetWithText(TextButton, english.save);
const _get = 'method:GET';
const _post = 'method:POST';
const _patch = 'method:PATCH';
const _next = SaveSmartCollection(' F ', _patch);

Finder _delete(String name) => find.descendant(
  of: find.widgetWithText(ListTile, name),
  matching: find.byType(IconButton),
);

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

Future<CollectionsBloc> _open(WidgetTester tester, {bool dialog = true}) async {
  final repo = _Repository();
  when(() => repo.saveCollections(any())).thenAnswer((_) async {});
  final bloc =
      CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(repo),
          saveCollectionsUseCase: SaveCollectionsUseCase(repo),
          saveDebounce: Duration.zero,
        )
        ..add(const SaveSmartCollection('F', _get))
        ..add(const SaveSmartCollection('G', 'tag:api'));
  addTearDown(bloc.close);
  final tabs = _Tabs();
  when(() => tabs.state).thenReturn(const TabsState());
  when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
  final history = _History();
  when(() => history.state).thenReturn(const HistoryState());
  when(() => history.stream).thenAnswer((_) => const Stream.empty());
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<HistoryBloc>.value(value: history),
        BlocProvider<CollectionsBloc>.value(value: bloc),
      ],
      child: MaterialApp(
        theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
        home: Scaffold(
          body: Builder(
            key: agentShellKey,
            builder: (context) => TextButton(
              onPressed: () => showLibrary(context, LibraryView.smart),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  if (dialog) await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return bloc;
}

Future<void> _edit(WidgetTester tester) async {
  await tester.tap(find.text('F'));
  await tester.pump();
  await tester.enterText(_query, _post);
  await tester.pump();
}

Future<void> _prompt(WidgetTester tester) async {
  await tester.tap(find.byTooltip(english.workSmartSave));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 180));
  expect(_name.hitTestable(), findsOneWidget);
}

Future<void> _submit(WidgetTester tester) async {
  await tester.tap(_save);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 180));
}

Future<Map<String, Object?>> _saveCommand(
  String name, {
  bool Function()? active,
}) => executeDesktopCommand(AgentCommand.organize, {
  'action': 'save_smart',
  'name': name,
  'query': ' $_post ',
}, active ?? () => true);

void main() {
  setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));

  Future<void> section(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(ChoiceChip, label).hitTestable());
    await tester.pump();
  }

  TextEditingController query(WidgetTester tester) =>
      tester.widget<TextField>(_query).controller!;

  testWidgets('the selected section leaves a smart draft untouched', (
    tester,
  ) async {
    await _open(tester);
    await _edit(tester);
    const selection = TextSelection(baseOffset: 10, extentOffset: 3);
    query(tester).selection = selection;
    await section(tester, english.workSmart);
    expect(query(tester).text, _post);
    expect(query(tester).selection, selection);
    await _prompt(tester);
    expect(_text(tester, _name), 'F');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [390.0, 1000.0]) {
    testWidgets(
      'each section keeps its draft and conflict baseline at $width',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = Size(width, 860);
        addTearDown(tester.view.reset);
        final bloc = await _open(tester);
        await _edit(tester);
        const smart = TextSelection(baseOffset: 10, extentOffset: 4);
        query(tester).selection = smart;

        await section(tester, english.workUniversal);
        expect(query(tester).text, isEmpty);
        const expression = 'method:GET  tag:api';
        const selection = TextSelection(baseOffset: 2, extentOffset: 8);
        await tester.enterText(_query, expression);
        query(tester).selection = selection;
        await section(tester, english.workTrash);
        expect(_query, findsNothing);
        bloc.add(_next);
        await tester.pump();

        await section(tester, english.workSmart);
        expect(query(tester).text, _post);
        expect(query(tester).selection, smart);
        await _prompt(tester);
        expect(_text(tester, _name), 'F');
        await _submit(tester);
        expect(bloc.state.library.smart['F'], _patch);
        expect(
          find.text(english.workSmartConflict).hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(TextButton, english.cancel));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        await section(tester, english.workUniversal);
        await tester.pump();
        expect(query(tester).text, expression);
        expect(query(tester).selection, selection);
        await _prompt(tester);
        expect(_text(tester, _name), isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final editing in [false, true]) {
    testWidgets('saving a Universal search respects Smart work ($editing)', (
      tester,
    ) async {
      final bloc = await _open(tester);
      if (editing) await _edit(tester);
      await section(tester, english.workUniversal);
      await tester.enterText(_query, 'in:collection');
      await tester.pump();
      await _prompt(tester);
      expect(_text(tester, _name), isEmpty);
      await tester.enterText(_name, 'New');
      await tester.pump();
      await _submit(tester);
      expect(bloc.state.library.smart['New'], 'in:collection');
      expect(bloc.state.library.smart['F'], _get);
      expect(find.text('New').hitTestable(), findsOneWidget);
      expect(query(tester).text, editing ? _post : 'in:collection');
      await tester.ensureVisible(_query);
      await tester.pump();
      await _prompt(tester);
      expect(_text(tester, _name), editing ? 'F' : 'New');
      await tester.tap(find.widgetWithText(TextButton, english.cancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await section(tester, english.workUniversal);
      expect(query(tester).text, 'in:collection');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final timing in ['editing', 'naming']) {
    testWidgets('retain draft if a selected filter changes while $timing', (
      tester,
    ) async {
      final bloc = await _open(tester);
      await _edit(tester);
      if (timing == 'editing') {
        bloc.add(_next);
        await tester.pump();
      }
      await _prompt(tester);
      expect(_text(tester, _name), 'F');
      await tester.enterText(_name, ' F ');
      if (timing == 'naming') {
        bloc.add(_next);
        await tester.pump();
      }
      await _submit(tester);
      expect(bloc.state.library.smart['F'], _patch);
      expect(_text(tester, _name), ' F ');
      expect(
        find.text(english.workSmartConflict).hitTestable(),
        findsOneWidget,
      );
      await tester.enterText(_name, ' New ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_name, findsNothing);
      expect(bloc.state.library.smart, {
        'G': 'tag:api',
        'F': _patch,
        'New': _post,
      });
      expect(_text(tester, _query), _post);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final name in ['F', 'G']) {
    testWidgets('can update existing $name by its trimmed name', (
      tester,
    ) async {
      final bloc = await _open(tester);
      await _edit(tester);
      await _prompt(tester);
      await tester.enterText(_name, ' $name ');
      await tester.pump();
      await _submit(tester);
      expect(bloc.state.library.smart[name], _post);
      expect(_name, findsNothing);
      await _prompt(tester);
      expect(_text(tester, _name), name);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('saving a draft does not recreate a deleted selection', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _edit(tester);
    bloc.add(const SaveSmartCollection(' F ', null));
    await tester.pump();
    await _prompt(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text(english.workSmartConflict).hitTestable(), findsOneWidget);
    expect(bloc.state.library.smart.containsKey('F'), isFalse);
    expect(_text(tester, _name), 'F');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a different saved filter changing does not block an update', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _edit(tester);
    await _prompt(tester);
    bloc.add(const SaveSmartCollection('G', _patch));
    await tester.pump();
    await _submit(tester);
    expect(_name, findsNothing);
    expect(bloc.state.library.smart, {'F': _post, 'G': _patch});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('held delete cannot migrate to another row', (tester) async {
    final bloc = await _open(tester);
    final press = await tester.startGesture(tester.getCenter(_delete('F')));
    bloc.add(_next);
    await tester.pump();
    expect(bloc.state.library.smart.keys, ['G', 'F']);
    await press.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart, {'G': 'tag:api', 'F': _patch});
    expect(find.text(english.undo), findsNothing);
  });

  testWidgets('delete validates the expression in event order', (tester) async {
    final bloc = await _open(tester);
    await _edit(tester);
    final remove = tester.widget<IconButton>(_delete('F')).onPressed!;
    bloc.add(_next);
    remove();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart['F'], _patch);
    expect(find.text(english.undo), findsNothing);
    expect(
      find.text(english.collectionDeleteChanged).hitTestable(),
      findsOneWidget,
    );
    expect(_text(tester, _query), _post);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final name in ['New', 'G']) {
    testWidgets('a queued save cannot overwrite $name after naming began', (
      tester,
    ) async {
      final bloc = await _open(tester);
      await _edit(tester);
      await _prompt(tester);
      await tester.enterText(_name, ' $name ');
      await tester.pump();
      final submit = tester.widget<TextButton>(_save).onPressed!;
      bloc.add(SaveSmartCollection(name, _patch));
      submit();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(bloc.state.library.smart[name], _patch);
      expect(_text(tester, _name), ' $name ');
      await tester.tap(find.widgetWithText(TextButton, english.cancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_text(tester, _query), _post);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('stale row before repaint cannot replace an edited query', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _edit(tester);
    final row = tester.widget<ListTile>(find.widgetWithText(ListTile, 'F'));
    bloc.add(_next);
    await tester.idle();
    expect(bloc.state.library.smart['F'], _patch);
    row.onTap!();
    await tester.pump();
    expect(_text(tester, _query), _post);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('held delete cannot inherit a neighbour when the row vanishes', (
    tester,
  ) async {
    final bloc = await _open(tester);
    final press = await tester.startGesture(tester.getCenter(_delete('F')));
    bloc.add(const SaveSmartCollection('F', null));
    await tester.pump();
    await press.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart, {'G': 'tag:api'});
    expect(find.text(english.undo), findsNothing);
  });

  testWidgets('focused delete cannot transfer to a different expression', (
    tester,
  ) async {
    final bloc = await _open(tester);
    final icon = find.descendant(
      of: _delete('F'),
      matching: find.byIcon(Icons.delete_outline),
    );
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    expect(Focus.of(tester.element(icon)).hasFocus, isTrue);
    bloc.add(_next);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(bloc.state.library.smart, {'G': 'tag:api', 'F': _patch});
    expect(find.text(english.undo), findsNothing);
  });

  testWidgets('keyboard deletion and Undo preserve edits and later saves', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _edit(tester);
    final icon = find.descendant(
      of: _delete('F'),
      matching: find.byIcon(Icons.delete_outline),
    );
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart, {'G': 'tag:api'});
    expect(_text(tester, _query), _post);
    expect(find.text(english.undo).hitTestable(), findsOneWidget);
    final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    bloc.add(_next);
    undo.onPressed();
    await tester.pump();
    expect(bloc.state.library.smart['F'], _patch);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a successful deletion offers an actionable Undo', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await tester.tap(_delete('G'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart, {'F': _get});
    await tester.tap(find.text(english.undo).hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart, {'F': _get, 'G': 'tag:api'});
  });

  testWidgets('an unchanged filter keeps its place', (tester) async {
    final bloc = await _open(tester);
    final filters = bloc.state.library.smart;
    await tester.tap(find.text('F'));
    await tester.pump();
    await _prompt(tester);
    await _submit(tester);
    expect(bloc.state.library.smart, same(filters));
    expect(_name, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final target in ['F', 'New']) {
    testWidgets('save_smart writes to the trimmed name $target', (
      tester,
    ) async {
      final bloc = await _open(tester, dialog: false);
      bloc.add(const SaveSmartCollection('G', _patch));
      final result = _saveCommand(' $target ');
      await tester.pump(Duration.zero);
      expect(await result, {'ok': true});
      expect(bloc.state.library.smart[target], _post);
      expect(bloc.state.library.smart['G'], _patch);
      expect(bloc.state.library.smart.containsKey(' $target '), isFalse);
    });

    testWidgets('save_smart protects $target from a queued overwrite', (
      tester,
    ) async {
      final bloc = await _open(tester, dialog: false);
      bloc.add(SaveSmartCollection(target, _patch));
      final result = _saveCommand(' $target ');
      await tester.pump(Duration.zero);
      expect(await result, contains('error'));
      expect(bloc.state.library.smart[target], _patch);
    });
  }

  testWidgets('save_smart checks the session again in event order', (
    tester,
  ) async {
    final bloc = await _open(tester, dialog: false);
    var active = true;
    final result = _saveCommand(' F ', active: () => active);
    active = false;
    await tester.pump(Duration.zero);
    expect(await result, contains('error'));
    expect(bloc.state.library.smart['F'], _get);
  });

  testWidgets('remove_smart returns success and offers Undo when accepted', (
    tester,
  ) async {
    final bloc = await _open(tester, dialog: false);
    final result = executeDesktopCommand(AgentCommand.organize, {
      'action': 'remove_smart',
      'name': 'F',
    }, () => true);
    await tester.pump(Duration.zero);
    expect(await result, {'ok': true});
    expect(bloc.state.library.smart, {'G': 'tag:api'});
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(english.undo).hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(bloc.state.library.smart['F'], _get);
  });

  testWidgets('remove_smart checks the session again in event order', (
    tester,
  ) async {
    final bloc = await _open(tester, dialog: false);
    var active = true;
    final result = executeDesktopCommand(AgentCommand.organize, {
      'action': 'remove_smart',
      'name': 'F',
    }, () => active);
    active = false;
    await tester.pump(Duration.zero);
    expect(await result, contains('error'));
    expect(bloc.state.library.smart['F'], _get);
    expect(find.text(english.undo), findsNothing);
  });

  testWidgets('remove_smart reports a rejected queued delete', (tester) async {
    final bloc = await _open(tester, dialog: false);
    bloc.add(_next);
    final result = executeDesktopCommand(AgentCommand.organize, {
      'action': 'remove_smart',
      'name': 'F',
    }, () => true);
    await tester.pump(Duration.zero);
    expect(await result, contains('error'));
    expect(bloc.state.library.smart['F'], _patch);
    expect(find.text(english.undo), findsNothing);
  });
}
