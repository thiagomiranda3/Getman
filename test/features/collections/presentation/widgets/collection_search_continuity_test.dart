// Real library dialog, including the long-result boundary and local tag save.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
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
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends Mock implements TabsBloc;
class _History extends Mock implements HistoryBloc;

class _MalformedHeaders implements Map<String, String> {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('synthetic-private-header');
}

class _Requests extends Fake implements CollectionsRepository {
  @override
  Future<List<CollectionNodeEntity>> getCollections() async => [
    for (var i = 1; i <= 180; i++)
      CollectionNodeEntity(
        id: 'id$i',
        name: 'Order ${i.toString().padLeft(3, '0')}',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'request$i'),
      ),
  ];

  @override
  Future<void> saveCollections(List<CollectionNodeEntity> collections) async {}
}

final Finder _field = find.byKey(const ValueKey('workspace_search'));
final Finder _scrollable = find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;
final Finder _row = find.text('Order 110');
final Finder _prompt = find.byKey(const ValueKey('name_prompt_field'));

Future<void> _results(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 250));
  // Native compute uses a real isolate outside the fake widget clock.
  for (
    var i = 0;
    i < 100 && find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
    i++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(find.byType(LinearProgressIndicator), findsNothing);
}

Future<void> _readLaterPage(WidgetTester tester) async {
  final more = find.text(english.workSearchMore);
  await tester.scrollUntilVisible(more, 900, scrollable: _scrollable);
  await tester.pumpAndSettle();
  await tester.tap(more);
  await tester.pump();
  await tester.scrollUntilVisible(_row, 400, scrollable: _scrollable);
  await Scrollable.ensureVisible(tester.element(_row), alignment: 0.4);
  await tester.pumpAndSettle();
  expect(_row.hitTestable(), findsOneWidget);
}

void main() {
  late CollectionsBloc tree;
  late _Tabs tabs;
  late _History log;
  late StreamController<TabsState> panels;
  late StreamController<HistoryState> history;
  late TextEditingController input;

  setUpAll(() => registerFallbackValue(const AddTab()));

  Future<void> open(WidgetTester tester, LibraryView view) async {
    final repo = _Requests();
    tree = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repo),
      saveCollectionsUseCase: SaveCollectionsUseCase(repo),
      saveDebounce: Duration.zero,
    )..add(const LoadCollections());
    addTearDown(tree.close);
    await tree.stream.firstWhere((s) => s.collections.isNotEmpty);

    panels = StreamController<TabsState>.broadcast();
    addTearDown(panels.close);
    tabs = _Tabs();
    when(() => tabs.state).thenReturn(const TabsState());
    when(() => tabs.stream).thenAnswer((_) => panels.stream);

    history = StreamController<HistoryState>.broadcast();
    addTearDown(history.close);
    log = _History();
    when(() => log.state).thenReturn(const HistoryState());
    when(() => log.stream).thenAnswer((_) => history.stream);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: tree),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<HistoryBloc>.value(value: log),
        ],
        child: MaterialApp(
          theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLibrary(context, view),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'order');
    input = tester.widget<TextField>(_field).controller!
      ..selection = const TextSelection(baseOffset: 4, extentOffset: 2);
    await _results(tester);
    expect(find.text('Order 001').hitTestable(), findsOneWidget);
  }

  testWidgets('selection changes keep visible results and held actions', (
    tester,
  ) async {
    await open(tester, LibraryView.search);
    final row = find.text('Order 001');
    final press = await tester.startGesture(tester.getCenter(row));
    input.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    expect(row.hitTestable(), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await press.up();
    await tester.pump();
    verify(() => tabs.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('Smart collections ignores activity in History and open tabs', (
    tester,
  ) async {
    await open(tester, LibraryView.smart);
    await _readLaterPage(tester);
    final position = tester.getTopLeft(_row);
    history.add(
      const HistoryState(history: [HttpRequestConfigEntity(id: 'recent')]),
    );
    await tester.idle();
    await tester.pump();
    expect(_row.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(_row), position);
    panels.add(
      const TabsState(
        panels: [
          PanelEntity(id: 'other', name: 'Other', tabs: [], activeTabId: ''),
        ],
      ),
    );
    await tester.idle();
    await tester.pump();
    expect(_row.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(_row), position);
    input.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    expect(_row.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(_row), position);
  });

  for (final view in [LibraryView.search, LibraryView.smart]) {
    testWidgets('returning from Tags keeps result 110 in $view', (
      tester,
    ) async {
      await open(tester, view);
      await _readLaterPage(tester);
      // A longer subtitle can move the title *inside* its tile on web.
      final tile = find.widgetWithText(ListTile, 'Order 110');
      final previous = find.text('Order 109');
      final position = tester.getTopLeft(tile);
      final previousPosition = tester.getTopLeft(previous);
      await tester.tap(
        find.descendant(of: tile, matching: find.byIcon(Icons.label_outline)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_prompt, 'reviewed');
      await tester.tap(find.widgetWithText(TextButton, english.save));
      await tester.pump();
      await _results(tester);
      await tester.pumpAndSettle();
      expect(tree.state.library.tags['id110'], {'reviewed'});
      expect(_row.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(tile), position);
      expect(tester.getTopLeft(previous), previousPosition);
      expect(find.textContaining('#reviewed').hitTestable(), findsOneWidget);
      expect(
        input.selection,
        const TextSelection(baseOffset: 4, extentOffset: 2),
      );
    });
  }

  void publishHistory(List<HttpRequestConfigEntity> rows) {
    final state = HistoryState(history: rows);
    when(() => log.state).thenReturn(state);
    history.add(state);
  }

  testWidgets('a failed search offers Retry without losing the query', (
    tester,
  ) async {
    await open(tester, LibraryView.search);
    const query = 'in:history invoice';
    const row = HttpRequestConfigEntity(
      id: 'h',
      url: 'https://invoice.invalid',
    );
    publishHistory([row.copyWith(headers: _MalformedHeaders())]);
    await tester.enterText(_field, query);
    await _results(tester);
    expect(input.text, query);
    expect(find.text(english.noMatches), findsNothing);
    expect(find.textContaining('synthetic-private'), findsNothing);
    expect(find.text(english.persistenceRetry).hitTestable(), findsOneWidget);

    when(() => log.state).thenReturn(const HistoryState(history: [row]));
    await tester.tap(find.text(english.persistenceRetry));
    await tester.pump();
    await _results(tester);
    expect(input.text, query);
    expect(find.text(row.url).hitTestable(), findsOneWidget);
    expect(find.text(english.persistenceRetry), findsNothing);
  });

  testWidgets('a deep page clamps to a smaller result set', (tester) async {
    await open(tester, LibraryView.search);
    await tester.enterText(_field, 'in:history');
    publishHistory([
      for (var i = 1; i <= 180; i++)
        HttpRequestConfigEntity(
          id: 'h$i',
          url: 'Order ${i.toString().padLeft(3, '0')}',
        ),
    ]);
    await tester.pump();
    await _results(tester);
    await _readLaterPage(tester);

    publishHistory([]);
    await tester.idle();
    await tester.pump();
    expect(_row, findsNothing);
    await _results(tester);
    await tester.pumpAndSettle();
    expect(find.text(english.noMatches).hitTestable(), findsOneWidget);
    expect(_field.hitTestable(), findsOneWidget);
    expect(input.text, 'in:history');
  });

  const tabLabel = 'https://other.invalid/work';
  final hit = find.text(tabLabel);

  Future<TabsState> findOtherTab(WidgetTester tester) async {
    await open(tester, LibraryView.search);
    final loaded = const TabsState().withPanels(
      const [
        PanelEntity(id: 'main', name: 'Main', tabs: [], activeTabId: ''),
        PanelEntity(
          id: 'work',
          name: 'Work',
          tabs: [
            HttpRequestTabEntity(
              tabId: 'other',
              config: HttpRequestConfigEntity(id: 'req', url: tabLabel),
            ),
          ],
          activeTabId: 'other',
        ),
      ],
      'main',
      reload: true,
    );
    when(() => tabs.state).thenReturn(loaded);
    panels.add(loaded);
    await tester.idle();
    await tester.enterText(_field, 'in:tab');
    await _results(tester);
    expect(hit.hitTestable(), findsOneWidget);
    return loaded;
  }

  for (final activity in ['rename panel', 'send started', 'non-tab source']) {
    testWidgets('a held tab result survives $activity', (tester) async {
      final state = await findOtherTab(tester);
      final press = await tester.startGesture(tester.getCenter(hit));
      if (activity == 'non-tab source') {
        publishHistory([const HttpRequestConfigEntity(id: 'history')]);
      } else {
        final panel = state.panels.last;
        final next = state.withPanel(
          activity == 'rename panel'
              ? panel.copyWith(name: 'New name')
              : panel.copyWith(
                  tabs: [panel.tabs.single.copyWith(isSending: true)],
                ),
        );
        when(() => tabs.state).thenReturn(next);
        panels.add(next);
      }
      await tester.idle();
      await tester.pump();
      expect(hit.hitTestable(), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await press.up();
      await tester.pumpAndSettle();
      final activation = ActivateTab('other', opening: state.openings['other']);
      verify(() => tabs.add(activation)).called(1);
    });
  }

  testWidgets('in:history keeps the current row through a tab reload', (
    tester,
  ) async {
    final state = await findOtherTab(tester);
    const entry = HttpRequestConfigEntity(
      id: 'history',
      url: 'https://history.invalid',
    );
    publishHistory([entry]);
    await tester.enterText(_field, 'IN:"History"');
    await _results(tester);
    final row = find.text(entry.url);
    final press = await tester.startGesture(tester.getCenter(row));
    final next = state.withPanels(state.panels, 'main', reload: true);
    when(() => tabs.state).thenReturn(next);
    panels.add(next);
    await tester.idle();
    await tester.pump();
    expect(row.hitTestable(), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await press.up();
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    verify(() => tabs.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('a new response can add or retire tab matches', (tester) async {
    final state = await findOtherTab(tester);
    await tester.enterText(_field, 'in:tab status:201 invoice');
    await _results(tester);
    expect(find.text(english.noMatches), findsOneWidget);
    Future<void> response(int status, String body) async {
      final panel = state.panels.last;
      final tab = panel.tabs.single.copyWith(
        response: HttpResponseEntity(
          body: body,
          headers: const {},
          statusCode: status,
          durationMs: 1,
        ),
      );
      final next = state.withPanel(panel.copyWith(tabs: [tab]));
      when(() => tabs.state).thenReturn(next);
      panels.add(next);
      await tester.idle();
      await tester.pump();
      await _results(tester);
    }

    await response(201, 'invoice');
    expect(hit.hitTestable(), findsOneWidget);
    await response(201, 'receipt');
    expect(hit, findsNothing);
    await response(201, 'invoice');
    expect(hit.hitTestable(), findsOneWidget);
    await response(410, 'invoice');
    expect(hit, findsNothing);
  });

  testWidgets('a tab result carries its opening across panels into the queue', (
    tester,
  ) async {
    final state = await findOtherTab(tester);
    await tester.tap(hit);
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    final event = verify(() => tabs.add(captureAny())).captured.single;
    final opening = state.openings['other'];
    expect(opening, isNotNull);
    expect(event, ActivateTab('other', opening: opening));
  });

  for (final broadcast in [false, true]) {
    testWidgets(
      'a tab result expires on identical reload, emitted=$broadcast',
      (tester) async {
        final state = await findOtherTab(tester);
        final press = await tester.startGesture(tester.getCenter(hit));
        final next = state.withPanels(state.panels, 'main', reload: true);
        expect(next.openings['other'], isNot(same(state.openings['other'])));
        when(() => tabs.state).thenReturn(next);
        if (broadcast) {
          panels.add(next);
          await tester.idle();
          await tester.pump();
        }
        await press.up();
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        expect(_field, findsOneWidget);
        await _results(tester);
        await tester.tap(hit);
        await tester.pumpAndSettle();
        final activation = ActivateTab(
          'other',
          opening: next.openings['other'],
        );
        verify(() => tabs.add(activation)).called(1);
      },
    );
  }

  testWidgets('a late tab result tap cannot dismiss the underlying page', (
    tester,
  ) async {
    await findOtherTab(tester);
    final tile = tester.widget<ListTile>(
      find.ancestor(of: hit, matching: find.byType(ListTile)),
    );
    Navigator.of(tester.element(hit)).pop();
    tile.onTap!();
    await tester.pumpAndSettle();
    verifyNever(() => tabs.add(any()));
    expect(find.text('Open').hitTestable(), findsOneWidget);
  });

  testWidgets('a history press cannot open a same-ID replacement', (
    tester,
  ) async {
    await open(tester, LibraryView.search);
    const original = HttpRequestConfigEntity(
      id: 'h',
      url: 'https://old.invalid',
    );
    const next = HttpRequestConfigEntity(id: 'h', url: 'https://new.invalid');
    publishHistory([original]);
    await tester.enterText(_field, 'in:history');
    await _results(tester);
    final press = await tester.startGesture(
      tester.getCenter(find.text(original.url)),
    );
    // The getter has advanced but the stream has yet to deliver the change.
    when(() => log.state).thenReturn(const HistoryState(history: [next]));
    await press.up();
    await tester.pump();
    verifyNever(() => tabs.add(any()));
    expect(_field, findsOneWidget);
    await _results(tester);
    await tester.tap(find.text(next.url));
    await tester.pumpAndSettle();
    verify(() => tabs.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('Universal search retires replaced history results', (
    tester,
  ) async {
    await open(tester, LibraryView.search);
    await tester.enterText(_field, 'in:history');
    await _results(tester);
    expect(find.text(english.noMatches), findsOneWidget);

    const old = 'https://old.invalid';
    const next = 'https://latest.invalid';
    publishHistory([const HttpRequestConfigEntity(id: 'history', url: old)]);
    await tester.pump();
    await _results(tester);
    final press = await tester.startGesture(tester.getCenter(find.text(old)));
    publishHistory([const HttpRequestConfigEntity(id: 'history', url: next)]);
    await tester.idle();
    await press.up();
    await tester.pump();
    verifyNever(() => tabs.add(any()));
    expect(find.text(old), findsNothing);
    await _results(tester);
    expect(find.text(next).hitTestable(), findsOneWidget);
  });

  testWidgets('Escape from Tags restores the current query selection', (
    tester,
  ) async {
    await open(tester, LibraryView.search);
    await tester.tap(find.byTooltip(english.workTags).hitTestable().first);
    await tester.pumpAndSettle();
    expect(_prompt.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_prompt, findsNothing);
    expect(tree.state.library.tags, isEmpty);
    expect(input.text, 'order');
    expect(
      input.selection,
      const TextSelection(baseOffset: 4, extentOffset: 2),
    );
    expect(find.text('Order 001').hitTestable(), findsOneWidget);
  });

  testWidgets('closing a full-screen search retires the delayed job', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 820);
    addTearDown(tester.view.reset);
    await open(tester, LibraryView.search);
    await tester.enterText(_field, 'queued');
    await tester.tap(find.widgetWithText(TextButton, english.close));
    await tester.pump();
    clearInteractions(tabs);
    await tester.pump(const Duration(milliseconds: 230));
    verifyNever(() => tabs.state);
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
  });

  testWidgets('a changed query discards hits and cancels a pending press', (
    tester,
  ) async {
    await open(tester, LibraryView.search);
    final row = find.text('Order 001');
    final press = await tester.startGesture(tester.getCenter(row));
    await tester.enterText(_field, 'nonmatching');
    await press.up();
    await tester.pump();
    verifyNever(() => tabs.add(any()));
    expect(row, findsNothing);
    await _results(tester);
    expect(find.text(english.noMatches), findsOneWidget);
    await tester.enterText(_field, 'order');
    await tester.tap(find.widgetWithText(TextButton, english.close));
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
