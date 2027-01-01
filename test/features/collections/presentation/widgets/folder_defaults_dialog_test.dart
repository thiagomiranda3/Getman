// Exercise the real folder defaults route. Drafts stay local until SAVE.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/folder_defaults_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/l10n/l10n.dart';

class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc {
  @override
  final state = CollectionsState();

  final List<CollectionsEvent> edits = [];

  @override
  bool get isClosed => false;

  @override
  void add(CollectionsEvent event) {
    edits.add(event);
    if (event is UpdateFolderDefaults) event.accepted?.complete(true);
  }
}

const _wide = Size(1200, 900);
const _phone = Size(390, 844);
const _source = FolderDefaults(
  headers: {'X': 'first'},
  auth: {'type': 'bearer', 'token': '{{initial}}'},
  preRequest: '// before',
  postResponse: '// after',
);

Future<_Collections> _open(
  WidgetTester tester, {
  Size size = _wide,
  bool keyboard = false,
  Locale locale = const Locale('en'),
  FolderDefaults source = _source,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final bloc = _Collections();
  final node = CollectionNodeEntity(
    id: 'folder',
    name: 'Sample',
    folderDefaults: source,
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
      home: BlocProvider<CollectionsBloc>.value(
        value: bloc,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFolderDefaults(context, node),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  if (keyboard) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    await tester.tap(find.text('open'));
  }
  await tester.pumpAndSettle();
  return bloc;
}

Finder _header(String role, int index) => find
    .descendant(
      of: find.byKey(ValueKey('folder_header_${role}_$index')),
      matching: find.byType(TextField),
    )
    .hitTestable();

Finder get _token =>
    find.byKey(const ValueKey('auth_field_TOKEN')).hitTestable();

Future<void> _section(WidgetTester tester, String label) async {
  final tab = find.widgetWithText(Tab, label);
  await tester.ensureVisible(tab);
  await tester.tap(tab.hitTestable());
  await tester.pump();
  final index = DefaultTabController.of(tester.element(tab)).index;
  expect(tester.widget<Tab>(find.byType(Tab).at(index)).text, label);
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, Finder finder) =>
    tester.widget<TextField>(finder).controller!.text;

JsonCodeEditor _script(WidgetTester tester) =>
    tester.widget<JsonCodeEditor>(find.byType(JsonCodeEditor).hitTestable());

FolderDefaults _saved(_Collections bloc) {
  final update = bloc.edits.single as UpdateFolderDefaults;
  expect(update.id, 'folder');
  return update.defaults;
}

void main() {
  for (final mixed in [english.preRequest, english.postResponse]) {
    testWidgets('header edits preserve both script originals, mixed $mixed', (
      tester,
    ) async {
      const crlf = '// start\r\n// end\r\n';
      const mixedLines = '// start\r// next\n// end\r\n';
      final source = _source.copyWith(
        preRequest: mixed == english.preRequest ? mixedLines : crlf,
        postResponse: mixed == english.postResponse ? mixedLines : crlf,
      );
      final bloc = await _open(tester, source: source);
      await _section(tester, english.headers);
      await tester.enterText(_header('val', 0), 'edited');
      await tester.pump();
      await tester.tap(find.text(english.save).hitTestable());
      await tester.pumpAndSettle();
      expect(_saved(bloc), source.copyWith(headers: {'X': 'edited'}));
    });
  }

  for (final size in [const Size(960, 540), const Size(390, 590)]) {
    testWidgets(
      'a keyboard-only folder visit keeps focus on this route $size',
      (tester) async {
        final bloc = await _open(tester, size: size, keyboard: true);
        const tab = LogicalKeyboardKey.tab;
        const shift = LogicalKeyboardKey.shiftLeft;
        const f6 = LogicalKeyboardKey.f6;
        Future<void> key(LogicalKeyboardKey value, {bool back = false}) async {
          if (back) await tester.sendKeyDownEvent(shift);
          await tester.sendKeyEvent(value);
          if (back) await tester.sendKeyUpEvent(shift);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
        }

        bool focused(Finder child) =>
            Focus.of(tester.element(child)).hasPrimaryFocus;
        bool editing() =>
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<JsonCodeEditor>() !=
            null;
        final post = find.widgetWithText(Tab, english.postResponse);
        for (var i = 0; i < 12 && !focused(post); i++) {
          await key(tab);
        }
        expect(focused(post), isTrue);
        expect(post.hitTestable(), findsOneWidget);
        await key(LogicalKeyboardKey.enter);
        await key(tab);
        expect(editing(), isTrue);
        final editor = _script(tester).controller;
        expect(editor.text, _source.postResponse);
        final initial = editor.selection;
        await key(f6, back: true);
        expect(focused(post), isTrue);
        await key(tab);
        expect(editing(), isTrue);
        await key(f6);
        expect(focused(find.text(english.cancel).hitTestable()), isTrue);
        expect(editor.text, _source.postResponse);
        expect(editor.selection, initial);
        expect(bloc.edits, isEmpty);
        await key(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(JsonCodeEditor), findsNothing);
        expect(focused(find.text('open')), isTrue);
        expect(bloc.edits, isEmpty);
      },
      variant: TargetPlatformVariant.desktop(),
    );
  }

  for (final (key, size, locale) in const [
    ('X', _wide, Locale('en')),
    (' X ', Size(800, 600), Locale('en')),
    (' X ', _phone, Locale('pt')),
    ('x', _wide, Locale('pt')),
    (' x ', _wide, Locale('es')),
    (' x ', _phone, Locale('en')),
  ]) {
    testWidgets(
      'rejects duplicate "$key" in the open ${locale.languageCode} dialog',
      (tester) async {
        final bloc = await _open(tester, size: size, locale: locale);
        final strings = lookupAppLocalizations(locale);
        await _section(tester, strings.headers);
        await tester.enterText(_header('key', 1), key);
        await tester.pump();
        await tester.enterText(_header('val', 1), ' second ');
        await tester.pump();
        if (size == _wide) {
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await _section(tester, strings.postResponse);
          await _section(tester, strings.headers);
        }
        await tester.tap(find.text(strings.save).hitTestable());
        await tester.pump();
        expect(bloc.edits, isEmpty);
        expect(_text(tester, _header('val', 0)), 'first');
        expect(_text(tester, _header('key', 1)), key);
        expect(_text(tester, _header('val', 1)), ' second ');
        final warning = find.text(strings.folderHeaderError);
        expect(warning, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 300));
        expect(warning.hitTestable(), findsOneWidget);
        expect(ModalRoute.of(tester.element(warning))!.isCurrent, isTrue);
        await tester.enterText(_header('key', 1), '  Y  ');
        await tester.pump();
        await tester.tap(find.text(strings.save).hitTestable());
        await tester.pumpAndSettle();
        final saved = _saved(bloc);
        expect(saved.headers.keys, ['X', 'Y']);
        expect(
          saved,
          _source.copyWith(headers: {'X': 'first', 'Y': ' second '}),
        );
        expect(find.text('open').hitTestable(), findsOneWidget);
        expect(warning, findsNothing);
      },
    );
  }

  for (final size in [_phone, _wide]) {
    testWidgets('Undo remains local across sections at $size', (tester) async {
      final bloc = await _open(tester, size: size);
      await _section(tester, english.headers);
      await tester.tap(find.byIcon(Icons.delete_outline).hitTestable().first);
      await tester.pumpAndSettle();
      await _section(tester, english.postResponse);
      expect(find.text(english.undo).hitTestable(), findsOneWidget);
      await tester.tap(find.text(english.undo));
      await tester.pumpAndSettle();
      expect(bloc.edits, isEmpty);
      await _section(tester, english.headers);
      expect(_text(tester, _header('val', 0)), 'first');
      await tester.tap(find.text(english.save));
      await tester.pumpAndSettle();
      expect(_saved(bloc).headers, _source.headers);
    });
  }

  testWidgets('a resize keeps the pending header Undo usable', (tester) async {
    final bloc = await _open(tester);
    await _section(tester, english.headers);
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    tester.view.physicalSize = _phone;
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.undo));
    await tester.pumpAndSettle();
    expect(_text(tester, _header('val', 0)), 'first');
    await tester.tap(find.text(english.save));
    await tester.pumpAndSettle();
    expect(_saved(bloc).headers, _source.headers);
  });

  testWidgets('header values and unnamed drafts survive POST-RESPONSE', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _section(tester, english.headers);
    await tester.enterText(_header('val', 0), 'edited');
    await tester.enterText(_header('val', 1), 'draft');
    await tester.pump();
    // A focused editable requests keep-alive, which hides stale page inputs.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await _section(tester, english.postResponse);
    await _section(tester, english.headers);
    expect(_text(tester, _header('val', 0)), 'edited');
    expect(_text(tester, _header('val', 1)), 'draft');
    await tester.enterText(_header('key', 1), 'Y');
    await tester.pump();
    await tester.tap(find.text(english.save));
    await tester.pumpAndSettle();
    expect(_saved(bloc).headers, {'X': 'edited', 'Y': 'draft'});
  });

  testWidgets('the same header editor and selection survive a section change', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _section(tester, english.headers);
    final field = _header('val', 0);
    await tester.enterText(field, 'editing');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    final mountedField = tester.element(field);
    final before = tester.widget<TextField>(field);
    const selection = TextSelection(baseOffset: 5, extentOffset: 1);
    before.controller!.selection = selection;
    await tester.pump();
    await _section(tester, english.postResponse);
    expect(mountedField.mounted, isTrue);
    await _section(tester, english.auth);
    await _section(tester, english.headers);
    final after = tester.widget<TextField>(field);
    expect(after.controller, same(before.controller));
    expect(after.focusNode, same(before.focusNode));
    expect(after.controller!.selection, selection);
    // Only the existing header can be deleted.
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    await tester.tap(find.text(english.cancel));
    await tester.pumpAndSettle();
    expect(mountedField.mounted, isFalse);
    expect(bloc.edits, isEmpty);
  });

  testWidgets('resizing keeps drafts and saves only named headers', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await _section(tester, english.headers);
    await tester.enterText(_header('key', 0), '  ');
    await tester.pump();
    await tester.enterText(_header('key', 1), 'New');
    await tester.pump();
    await tester.enterText(_header('val', 2), 'unnamed');
    await tester.pump();
    final draft = tester.widget<TextField>(_header('val', 2)).controller;
    for (final size in [_phone, _wide]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(_text(tester, _header('key', 0)), '  ');
      expect(_text(tester, _header('val', 0)), 'first');
      expect(_text(tester, _header('key', 1)), 'New');
      expect(_text(tester, _header('val', 2)), 'unnamed');
      // No remount, implicit extra blank or cursor jump on a resize.
      expect(
        tester.widget<TextField>(_header('val', 2)).controller,
        same(draft),
      );
      expect(find.byKey(const ValueKey('folder_header_key_3')), findsNothing);
    }
    await tester.tap(find.text(english.save).hitTestable());
    await tester.pumpAndSettle();
    expect(_saved(bloc).headers, {'New': ''});
  });

  testWidgets('auth and both script drafts survive a first-to-last jump', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await tester.enterText(_token, '{{next}}');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await _section(tester, english.postResponse);
    _script(tester).controller.text = '// edited after';
    await _section(tester, english.preRequest);
    _script(tester).controller.text = '// edited before';
    await _section(tester, english.auth);
    expect(_text(tester, _token), '{{next}}');
    await tester.tap(find.text(english.save));
    await tester.pumpAndSettle();
    expect(
      _saved(bloc),
      _source.copyWith(
        auth: {'type': 'bearer', 'token': '{{next}}'},
        preRequest: '// edited before',
        postResponse: '// edited after',
      ),
    );
  });

  testWidgets('validation for credentials stays local through Cancel', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await tester.enterText(_token, 'plain-fixture');
    await tester.pump();
    await tester.tap(find.text(english.save));
    await tester.pump();
    expect(bloc.edits, isEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    final error = find.text(english.folderVariable);
    expect(error.hitTestable(), findsOneWidget);
    await tester.tap(find.text(english.cancel).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('open').hitTestable(), findsOneWidget);
    expect(error, findsNothing);
    expect(bloc.edits, isEmpty);
  });

  testWidgets(
    'Authorization remains reserved and a cancelled phone draft is discarded',
    (tester) async {
      final bloc = await _open(tester, size: _phone);
      await _section(tester, english.headers);
      await tester.enterText(_header('key', 0), '  AuThOrIzAtIoN ');
      await tester.pump();
      await tester.tap(find.text(english.save));
      await tester.pump();
      expect(bloc.edits, isEmpty);
      final error = find.text(english.folderHeaderError);
      await tester.pump(const Duration(milliseconds: 300));
      expect(error.hitTestable(), findsOneWidget);
      await tester.tap(find.text(english.cancel).hitTestable());
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      expect(bloc.edits, isEmpty);
    },
  );

  testWidgets('the desktop barrier dismisses an untouched draft silently', (
    tester,
  ) async {
    final bloc = await _open(tester);
    await tester.tap(find.text(english.folderDefaultsHelp));
    await tester.pump();
    expect(_text(tester, _token), '{{initial}}');
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('open').hitTestable(), findsOneWidget);
    expect(bloc.edits, isEmpty);
  });

  for (final save in [false, true]) {
    testWidgets('a late SAVE after ${save ? 'SAVE' : 'CANCEL'} is ignored', (
      tester,
    ) async {
      final bloc = await _open(tester);
      final action = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, english.save))
          .onPressed!;
      await tester.tap(find.text(save ? english.save : english.cancel));
      action();
      await tester.pump();
      expect(bloc.edits, hasLength(save ? 1 : 0));
      await tester.pumpAndSettle();
      expect(find.text('open').hitTestable(), findsOneWidget);
    });
  }
}
