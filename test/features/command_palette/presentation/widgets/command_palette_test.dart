// Widget tests for CommandPalette: typing filters, and selecting a row
// dispatches the right event. The four blocs are mocked (the palette holds
// them directly and only reads .state / calls .add).

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/command_palette/presentation/widgets/command_palette.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends Mock implements TabsBloc;

class MockCollectionsBloc extends Mock implements CollectionsBloc;

class MockEnvironmentsBloc extends Mock implements EnvironmentsBloc;

class MockSettingsBloc extends Mock implements SettingsBloc;

class MockHistoryBloc extends Mock implements HistoryBloc;

void main() {
  late MockTabsBloc tabs;
  late MockCollectionsBloc collections;
  late MockEnvironmentsBloc environments;
  late MockSettingsBloc settings;
  late MockHistoryBloc history;

  setUpAll(() {
    registerFallbackValue(const AddTab());
    registerFallbackValue(const UpdateThemeId('x'));
  });

  setUp(() {
    tabs = MockTabsBloc();
    collections = MockCollectionsBloc();
    environments = MockEnvironmentsBloc();
    settings = MockSettingsBloc();
    history = MockHistoryBloc();

    when(() => collections.state).thenReturn(
      CollectionsState(
        collections: const [
          CollectionNodeEntity(
            id: 'f1',
            name: 'Auth',
            children: [
              CollectionNodeEntity(
                id: 'r1',
                name: 'Login',
                isFolder: false,
                config: HttpRequestConfigEntity(
                  id: 'c1',
                  method: 'POST',
                  url: 'https://api.dev/login',
                ),
              ),
            ],
          ),
        ],
      ),
    );
    when(() => environments.state).thenReturn(
      EnvironmentsState(
        environments: [EnvironmentEntity(id: 'e1', name: 'Production')],
      ),
    );
    when(() => history.state).thenReturn(const HistoryState());
    when(() => tabs.add(any())).thenReturn(null);
    when(() => settings.add(any())).thenReturn(null);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: CommandPalette(
            tabsBloc: tabs,
            collectionsBloc: collections,
            environmentsBloc: environments,
            settingsBloc: settings,
            historyBloc: history,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('action mode filters out navigation entries and runs new tab', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '>new tab');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Login'), findsNothing);
    await tester.tap(find.text('New tab'));
    verify(() => tabs.add(const AddTab())).called(1);
  });

  testWidgets('lists requests, environments and themes', (tester) async {
    await pump(tester);
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Production'), findsOneWidget);
    expect(find.text('No Environment'), findsOneWidget);
  });

  testWidgets('typing filters the list', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'login');
    await tester.pump();
    expect(find.text('Login').hitTestable(), findsOneWidget);
    expect(find.text('Production'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('Enter submits the top match without waiting for the debounce', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'login');
    // No debounce wait — onSubmitted recomputes synchronously.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    verify(() => tabs.add(any(that: isA<AddTab>()))).called(1);
  });

  void seedHistory(int count) {
    when(() => history.state).thenReturn(
      HistoryState(
        history: [
          for (var i = 0; i < count; i++)
            HttpRequestConfigEntity(
              id: 'h$i',
              url: 'https://test.dev/needle/$i',
            ),
        ],
      ),
    );
  }

  Future<void> waitForResult(WidgetTester tester, String label) async {
    final row = find.text(label).hitTestable();
    for (var i = 0; i < 100 && row.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(row, findsOneWidget);
  }

  testWidgets('whitespace keeps the unchanged results clickable', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), ' ');
    await tester.pump();
    await tester.tap(find.text('Login'));
    verify(() => tabs.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('filtering a manually scrolled list reveals the first match '
      'before Enter opens it', (tester) async {
    seedHistory(30);
    await pump(tester);
    final top = find.byKey(const ValueKey('palette_result_0'));
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(top.hitTestable(), findsNothing);

    await tester.enterText(find.byType(TextField), 'needle');
    await tester.pump();
    const first = 'https://test.dev/needle/0';
    expect(top.hitTestable(), findsOneWidget);
    expect(find.text(first).hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    final added =
        verify(() => tabs.add(captureAny())).captured.single as AddTab;
    expect(added.config?.url, first);
  });

  testWidgets('a stale result cannot run or cancel a pending large search', (
    tester,
  ) async {
    seedHistory(2100);
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'needle');
    await tester.pump();
    await tester.tap(find.text('Login'));
    verifyNever(() => tabs.add(any()));

    await tester.pump(const Duration(milliseconds: 41));
    const first = 'https://test.dev/needle/0';
    await waitForResult(tester, first);
    await tester.tap(find.text(first));
    final added =
        verify(() => tabs.add(captureAny())).captured.single as AddTab;
    expect(added.config?.url, first);
  });

  testWidgets('Enter during a large search submits only the new match', (
    tester,
  ) async {
    seedHistory(2100);
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'needle/2048');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    const first = 'https://test.dev/needle/2048';
    await waitForResult(tester, first);
    final added =
        verify(() => tabs.add(captureAny())).captured.single as AddTab;
    expect(added.config?.url, first);
  });

  testWidgets('releasing an old result after a new filter leaves both '
      'commands untouched', (tester) async {
    await pump(tester);
    final press = await tester.startGesture(
      tester.getCenter(find.text('Login')),
    );
    await tester.enterText(find.byType(TextField), '>new tab');
    await tester.pump();
    expect(find.text('New tab').hitTestable(), findsOneWidget);
    await press.up();
    verifyNever(() => tabs.add(any()));
  });

  testWidgets('a stale background search cannot replace a newer action query', (
    tester,
  ) async {
    seedHistory(2100);
    await pump(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, 'needle');
    await tester.pump(const Duration(milliseconds: 41));
    await tester.enterText(field, '>new tab');
    await tester.pump();
    expect(find.byIcon(Icons.add).hitTestable(), findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
    expect(find.byIcon(Icons.add).hitTestable(), findsOneWidget);
    await tester.enterText(field, 'login');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitForResult(tester, 'Login');
    final added =
        verify(() => tabs.add(captureAny())).captured.single as AddTab;
    expect(added.collectionNodeId, 'r1');
    await tester.pumpAndSettle();
  });

  testWidgets('moving the highlight preserves the result tiles', (
    tester,
  ) async {
    await pump(tester);
    final row = find.byType(ListTile).first;
    final before = tester.widget<ListTile>(row);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tester.widget<ListTile>(row), same(before));
    await tester.pumpAndSettle();
  });

  testWidgets('arrow keys move the highlight; Enter runs the highlighted row', (
    tester,
  ) async {
    await pump(tester);
    // With an empty query the order is: Login (request), No Environment,
    // Production, themes…
    // ArrowDown once highlights "No Environment", so Enter must switch the
    // environment, NOT open the top request as a tab.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    verify(() => settings.add(any(that: isA<UpdateActiveEnvironmentId>())))
        .called(1);
    verifyNever(() => tabs.add(any()));
  });

  testWidgets('tapping a request opens it as a tab', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();
    verify(() => tabs.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('tapping an environment switches it', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Production'));
    await tester.pumpAndSettle();
    verify(() => settings.add(any(that: isA<UpdateActiveEnvironmentId>())))
        .called(1);
  });

  testWidgets('request matches by URL fragment, not just name', (tester) async {
    // Seed a leaf whose NAME ('Widgets List') does not contain the URL token
    // 'orders' — only the URL does. Proves the widened match string.
    when(() => collections.state).thenReturn(
      CollectionsState(
        collections: const [
          CollectionNodeEntity(
            id: 'r2',
            name: 'Widgets List',
            isFolder: false,
            config: HttpRequestConfigEntity(
              id: 'c2',
              url: 'https://api.dev/orders',
            ),
          ),
        ],
      ),
    );
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'orders');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    // The displayed label is still the node name — the URL only widened the
    // hidden match text.
    expect(find.text('Widgets List'), findsOneWidget);
  });

  testWidgets('request matches by HTTP method', (tester) async {
    when(() => collections.state).thenReturn(
      CollectionsState(
        collections: const [
          CollectionNodeEntity(
            id: 'r3',
            name: 'Remove User',
            isFolder: false,
            config: HttpRequestConfigEntity(
              id: 'c3',
              method: 'DELETE',
              url: 'https://api.dev/users/1',
            ),
          ),
        ],
      ),
    );
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'delete');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Remove User'), findsOneWidget);
  });

  testWidgets(
    'history entry appears with a History subtitle and opens unlinked',
    (tester) async {
      when(() => history.state).thenReturn(
        const HistoryState(
          history: [
            HttpRequestConfigEntity(
              statusCode: 201,
              durationMs: 10,
              responseBody: 'captured',
              responseHeaders: {'x-response': 'captured'},
              id: 'h1',
              method: 'POST',
              url: 'https://api.example.com/orders',
            ),
          ],
        ),
      );
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'orders');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // The URL is the row label; 'History' is the source-tag subtitle.
      expect(find.text('https://api.example.com/orders'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);

      await tester.tap(find.text('https://api.example.com/orders'));
      await tester.pumpAndSettle();

      final captured =
          verify(() => tabs.add(captureAny(that: isA<AddTab>())))
                  .captured
                  .single
              as AddTab;
      expect(captured.config?.url, 'https://api.example.com/orders');
      expect(captured.config?.method, 'POST');
      expect(captured.config!.responseBody, isNull);
      expect(captured.config!.responseHeaders, isNull);
      expect(captured.config!.statusCode, isNull);
      expect(captured.config!.durationMs, isNull);
      // Unlinked tab — Locked Decision 4.
      expect(captured.collectionNodeId, isNull);
      expect(captured.collectionName, isNull);
    },
  );

  testWidgets(
    'opening a history entry mints a FRESH config id; two opens yield two '
    'different ids',
    (tester) async {
      // Chaining rules are keyed by config id (TabsBloc._onDuplicateTab mints
      // withId(uuid) for the same reason). copyWith PINS the id, so two tabs
      // opened from the same history entry would silently alias each other's
      // rules — the opened tab must carry a fresh id, never the entry's.
      when(() => history.state).thenReturn(
        const HistoryState(
          history: [
            HttpRequestConfigEntity(
              id: 'h-row',
              method: 'POST',
              url: 'https://api.example.com/orders',
            ),
          ],
        ),
      );
      await pump(tester);

      // History rows sit at the tail of the lazy results list — filter down
      // to the entry so its row is actually built.
      await tester.enterText(find.byType(TextField), 'orders');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // The palette isn't hosted in a dialog here, so _invoke's maybePop is a
      // no-op and the row stays tappable for a second open.
      await tester.tap(find.text('https://api.example.com/orders'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('https://api.example.com/orders'));
      await tester.pumpAndSettle();

      final captured = verify(() => tabs.add(captureAny(that: isA<AddTab>())))
          .captured
          .cast<AddTab>();
      expect(captured, hasLength(2));
      final firstId = captured[0].config?.id;
      final secondId = captured[1].config?.id;
      expect(firstId, isNotNull);
      expect(firstId, isNot('h-row'));
      expect(secondId, isNot('h-row'));
      expect(firstId, isNot(secondId));
      // Only the id is re-minted — the payload is carried over verbatim.
      expect(captured[0].config?.url, 'https://api.example.com/orders');
      expect(captured[0].config?.method, 'POST');
    },
  );

  for (final removed in [false, true]) {
    testWidgets('Enter rechecks the saved history result (removed: $removed)', (
      tester,
    ) async {
      const stored = HttpRequestConfigEntity(
        id: 'row',
        url: 'https://example.com/uniqueorder',
        method: 'POST',
        statusCode: 201,
        responseBody: 'created',
      );
      when(() => history.state)
          .thenReturn(const HistoryState(history: [stored]));
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'uniqueorder');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text(stored.url), findsOneWidget);
      if (removed) {
        when(() => history.state).thenReturn(const HistoryState());
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      if (removed) {
        verifyNever(() => tabs.add(any()));
      } else {
        final open =
            verify(() => tabs.add(captureAny())).captured.single as AddTab;
        expect(open.response?.body, 'created');
        expect(open.response?.statusCode, 201);
        expect(open.config?.id, isNot(stored.id));
        expect(open.config?.responseBody, isNull);
        expect(open.collectionNodeId, isNull);
      }
    });
  }

  testWidgets('history entry matches by status code', (tester) async {
    // The HISTORY tab's own search filters by status code; the palette must
    // too (matchExtra folds in config.statusCode). Neither row's URL/method
    // contains a '404' subsequence, so only the status code can match it.
    when(() => history.state).thenReturn(
      const HistoryState(
        history: [
          HttpRequestConfigEntity(
            id: 'h404',
            url: 'https://api.example.com/missing',
            statusCode: 404,
          ),
          HttpRequestConfigEntity(
            id: 'h200',
            url: 'https://api.example.com/present',
            statusCode: 200,
          ),
        ],
      ),
    );
    await pump(tester);

    await tester.enterText(find.byType(TextField), '404');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    // The status code widened only the hidden match text — the visible label
    // is still the URL.
    expect(find.text('https://api.example.com/missing'), findsOneWidget);
    expect(find.text('https://api.example.com/present'), findsNothing);
  });

  testWidgets('empty history adds no History row', (tester) async {
    // history.state already stubbed empty in setUp.
    await pump(tester);
    expect(find.text('History'), findsNothing);
    // Existing sources still render.
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Production'), findsOneWidget);
  });

  testWidgets(
    'ArrowDown past the visible fold scrolls the highlighted row into view',
    (tester) async {
      // Seed enough history rows that the (capped maxHeight: 360) results
      // list has to scroll well before the 13th row (index 12) — without
      // ScrollController wiring, this row would never even get built by the
      // lazy ListView.builder, since it sits outside both the viewport and
      // the default cache extent.
      when(() => history.state).thenReturn(
        HistoryState(
          history: [
            for (var i = 0; i < 20; i++)
              HttpRequestConfigEntity(
                id: 'h$i',
                url: 'https://api.example.com/item/$i',
              ),
          ],
        ),
      );
      await pump(tester);

      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      // Let the scroll-into-view animation finish.
      await tester.pumpAndSettle();

      final row12 = find.byKey(const ValueKey('palette_result_12'));
      // Built at all (the lazy ListView had to realize it) AND actually
      // reachable by a tap (not clipped outside the scrollable viewport).
      expect(row12, findsOneWidget);
      expect(row12.hitTestable(), findsOneWidget);
    },
  );
}
