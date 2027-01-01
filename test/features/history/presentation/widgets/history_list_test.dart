// Widget tests for HistoryList: renders entries, tap opens a tab under a
// FRESH config id (chaining rules are keyed by config id — see
// TabsBloc._onDuplicateTab), search filters results, day-header
// grouping/ordering (TODAY/YESTERDAY), hover
// delete + UNDO tap-through (restores the captured record via
// RestoreHistoryEntries), CLEAR ALL confirm + UNDO tap-through (restores the
// captured list), and the two distinct empty states — first-run guidance
// ('No requests in history') vs. a search miss ('NO RESULTS FOUND').

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/history/presentation/widgets/history_list.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc;

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

class _FakeHistoryEvent extends Fake implements HistoryEvent;

HttpRequestConfigEntity _config(
  String id, {
  String method = 'GET',
  DateTime? sentAt,
}) => HttpRequestConfigEntity(
  id: id,
  url: 'https://example.com/$id',
  method: method,
  sentAt: sentAt,
);

Widget _host({required HistoryBloc historyBloc, required TabsBloc tabsBloc}) {
  return MaterialApp(
    theme: brutalistTheme(Brightness.light),
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
        ],
        child: const HistoryList(),
      ),
    ),
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeTabsEvent());
    registerFallbackValue(_FakeHistoryEvent());
  });

  late MockHistoryBloc historyBloc;
  late MockTabsBloc tabsBloc;

  setUp(() {
    historyBloc = MockHistoryBloc();
    tabsBloc = MockTabsBloc();
    when(() => historyBloc.isClosed).thenReturn(false);
    when(() => tabsBloc.state).thenReturn(const TabsState());
  });

  testWidgets('a local failure shows a reason instead of HTTP status zero', (
    tester,
  ) async {
    final failed = _config(
      'local',
    ).copyWith(statusCode: 0, responseBody: 'CONNECT_TIMEOUT', durationMs: 0);
    when(() => historyBloc.state).thenReturn(HistoryState(history: [failed]));
    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump();
    expect(find.text('Connection timed out').hitTestable(), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  testWidgets('renders history entries from state', (tester) async {
    final c1 = _config('1');
    final c2 = _config('2');
    when(() => historyBloc.state).thenReturn(HistoryState(history: [c1, c2]));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('https://example.com/1'), findsOneWidget);
    expect(find.text('https://example.com/2'), findsOneWidget);
  });

  testWidgets('renders entries in newest-first order (state index 0 at top)', (
    tester,
  ) async {
    // The repository reverses insertion order, so the state list is
    // newest-first: index 0 = newest. The widget must preserve this order.
    final newest = _config('newest');
    final older = _config('older');
    when(() => historyBloc.state).thenReturn(
      HistoryState(history: [newest, older]), // newest first, as the repo gives
    );

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final newestFinder = find.text('https://example.com/newest');
    final olderFinder = find.text('https://example.com/older');
    expect(newestFinder, findsOneWidget);
    expect(olderFinder, findsOneWidget);

    // The newest entry's top edge must be above the older entry's top edge.
    final newestTop = tester.getTopLeft(newestFinder).dy;
    final olderTop = tester.getTopLeft(olderFinder).dy;
    expect(newestTop, lessThan(olderTop));
  });

  testWidgets('tapping an entry dispatches AddTab with the config', (
    tester,
  ) async {
    final c1 = _config('t1');
    when(() => historyBloc.state).thenReturn(HistoryState(history: [c1]));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('https://example.com/t1'));
    await tester.pump(const Duration(milliseconds: 50));

    verify(() => tabsBloc.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('a saved HTTP result opens separately from its request', (
    tester,
  ) async {
    final saved = _config('orders', method: 'POST').copyWith(
      statusCode: 409,
      responseBody: 'already exists',
      responseHeaders: const {'x-result': 'saved'},
      durationMs: 13,
      sentAt: DateTime(2026),
    );
    when(() => historyBloc.state).thenReturn(HistoryState(history: [saved]));
    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.tap(find.text(saved.url));
    await tester.pump();

    final open =
        verify(() => tabsBloc.add(captureAny())).captured.single as AddTab;
    expect(open.response?.body, 'already exists');
    expect(open.response?.statusCode, 409);
    expect(open.response?.headers, {'x-result': 'saved'});
    expect(open.response?.durationMs, 13);
    expect(open.collectionNodeId, isNull);
    expect(open.config?.method, 'POST');
    expect(open.config?.id, isNot(saved.id));
    expect(open.config?.responseBody, isNull);
    expect(open.config?.responseHeaders, isNull);
    expect(open.config?.statusCode, isNull);
    expect(open.config?.durationMs, isNull);
    expect(open.config?.sentAt, isNull);
  });

  testWidgets('a local diagnostic drops legacy transport details on open', (
    tester,
  ) async {
    final failed = _config('orders').copyWith(
      statusCode: 0,
      responseBody: 'secret error for /private',
      responseHeaders: const {'x-error': 'private'},
    );
    when(() => historyBloc.state).thenReturn(HistoryState(history: [failed]));
    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.tap(find.text(failed.url));
    await tester.pump();
    final open =
        verify(() => tabsBloc.add(captureAny())).captured.single as AddTab;
    expect(open.response?.body, 'REQUEST_FAILED');
    expect(open.response?.headers, isEmpty);
    expect(open.config?.responseBody, isNull);
    expect(open.config?.responseHeaders, isNull);
  });

  testWidgets('opening an entry mints a FRESH config id; two opens yield two '
      'different ids', (tester) async {
    // Chaining rules are keyed by config id (TabsBloc._onDuplicateTab mints
    // withId(uuid) for the same reason). copyWith PINS the id, so two tabs
    // opened from the same history row would silently alias each other's
    // rules — the opened tab must carry a fresh id, never the row's.
    final c1 = _config('row-id').copyWith(
      responseBody: 'captured',
      responseHeaders: const {'x-response': 'captured'},
      statusCode: 201,
      durationMs: 10,
      sentAt: DateTime.utc(2026),
    );
    when(() => historyBloc.state).thenReturn(HistoryState(history: [c1]));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('https://example.com/row-id'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('https://example.com/row-id'));
    await tester.pump(const Duration(milliseconds: 50));

    final captured = verify(() => tabsBloc.add(captureAny(that: isA<AddTab>())))
        .captured
        .cast<AddTab>();
    expect(captured, hasLength(2));
    final firstId = captured[0].config?.id;
    final secondId = captured[1].config?.id;
    expect(firstId, isNotNull);
    expect(firstId, isNot('row-id'));
    expect(secondId, isNot('row-id'));
    expect(firstId, isNot(secondId));
    for (final event in captured) {
      expect(event.config!.responseBody, isNull);
      expect(event.config!.responseHeaders, isNull);
      expect(event.config!.statusCode, isNull);
      expect(event.config!.durationMs, isNull);
      expect(event.config!.sentAt, isNull);
    }
    expect(captured[0].config?.url, 'https://example.com/row-id');
    expect(captured[0].config?.method, 'GET');
  });

  testWidgets('search filters entries matching the query', (tester) async {
    final cGet = _config('get-req');
    final cPost = _config('post-req', method: 'POST');
    when(() => historyBloc.state)
        .thenReturn(HistoryState(history: [cGet, cPost]));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Type in the search field and wait for the Debouncer to flush.
    await tester.enterText(
      find.byKey(const ValueKey('history_search_field')),
      'get-req',
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('https://example.com/get-req'), findsOneWidget);
    expect(find.text('https://example.com/post-req'), findsNothing);
  });

  testWidgets('combines method, URL and status, then clears immediately', (
    tester,
  ) async {
    final order = _config('orders').copyWith(statusCode: 201);
    final other = _config('other').copyWith(statusCode: 201);
    final failed = _config('orders-failed').copyWith(statusCode: 500);
    final post = _config(
      'orders-post',
      method: 'POST',
    ).copyWith(statusCode: 201);
    when(() => historyBloc.state)
        .thenReturn(HistoryState(history: [order, other, failed, post]));
    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    final field = find.byKey(const ValueKey('history_search_field'));
    await tester.enterText(field, '  201   Orders gEt ');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(order.url), findsOneWidget);
    for (final item in [other, failed, post]) {
      expect(find.text(item.url), findsNothing);
    }

    await tester.enterText(field, 'pending');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear text'));
    await tester.pump();
    expect(find.text(other.url), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(order.url), findsOneWidget);
    expect(find.byTooltip('Clear text'), findsNothing);
    verifyNever(() => historyBloc.add(const ClearHistory()));
  });

  testWidgets('shows the local send time and omits it for legacy records', (
    tester,
  ) async {
    final stamp = DateTime(2026, 3, 3, 14, 27);
    final row = _config('time', sentAt: stamp.toUtc());
    when(() => historyBloc.state)
        .thenReturn(HistoryState(history: [row, _config('legacy')]));
    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    final context = tester.element(find.byType(HistoryList));
    final label = TimeOfDay.fromDateTime(stamp).format(context);
    expect(find.text(label), findsOneWidget);
    expect(find.text(_config('legacy').url), findsOneWidget);
  });

  testWidgets(
    'AURIS fits method, status and a 12-hour clock at minimum width',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 600);
      addTearDown(tester.view.reset);
      final stamp = DateTime(2026, 1, 1, 23, 58);
      final row = _config(
        'small',
        method: 'OPTIONS',
        sentAt: stamp,
      ).copyWith(statusCode: 204);
      when(() => historyBloc.state).thenReturn(HistoryState(history: [row]));
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveThemeData(
            kAurisThemeId,
            Brightness.light,
            isCompact: false,
          ),
          home: Scaffold(
            body: BlocProvider<HistoryBloc>.value(
              value: historyBloc,
              child: const SizedBox(width: 200, child: HistoryList()),
            ),
          ),
        ),
      );
      final context = tester.element(find.byType(HistoryList));
      expect(find.text('204').hitTestable(), findsOneWidget);
      expect(
        find.text(TimeOfDay.fromDateTime(stamp).format(context)).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone exposes delete without hover and keeps status readable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.reset);
    final row = _config('phone', method: 'OPTIONS').copyWith(statusCode: 204);
    when(() => historyBloc.state).thenReturn(HistoryState(history: [row]));
    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    expect(find.text('204'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('history_delete_phone')));
    await tester.pump();
    final event =
        verify(
              () =>
                  historyBloc.add(captureAny(that: isA<DeleteHistoryEntry>())),
            ).captured.single
            as DeleteHistoryEntry;
    expect(event.id, 'phone');
    event.completion!.complete(HistoryResult.saved);
    await tester.pump();
    verifyNever(() => tabsBloc.add(any()));
  });

  testWidgets('fresh empty history shows the first-run guidance', (
    tester,
  ) async {
    when(() => historyBloc.state).thenReturn(const HistoryState());

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('No requests in history'), findsOneWidget);
    expect(
      find.text('Sent requests appear here automatically.'),
      findsOneWidget,
    );
    expect(find.text('NO RESULTS FOUND'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('history_search_field')),
      'GET',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('No requests in history'), findsOneWidget);
    expect(find.text('NO RESULTS FOUND'), findsNothing);
  });

  testWidgets('shows loading indicator when state is loading with no history', (
    tester,
  ) async {
    when(() => historyBloc.state)
        .thenReturn(const HistoryState(isLoading: true));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('search with no match keeps NO RESULTS FOUND', (tester) async {
    when(() => historyBloc.state)
        .thenReturn(HistoryState(history: [_config('only')]));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.enterText(
      find.byKey(const ValueKey('history_search_field')),
      'zzz-no-match',
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('NO RESULTS FOUND'), findsOneWidget);
    expect(find.text('No requests in history'), findsNothing);
    expect(
      find.text('Try a URL, method or status code.').hitTestable(),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('https://example.com/only').hitTestable(), findsOneWidget);
    expect(find.text('NO RESULTS FOUND'), findsNothing);
  });

  testWidgets('rows group under TODAY / YESTERDAY day headers', (tester) async {
    final now = DateTime.now();
    when(() => historyBloc.state).thenReturn(
      HistoryState(
        history: [
          _config('t', sentAt: now),
          _config('y', sentAt: now.subtract(const Duration(hours: 24))),
        ],
      ),
    );

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('YESTERDAY'), findsOneWidget);
    // TODAY header sits above the today row, which sits above YESTERDAY.
    expect(
      tester.getTopLeft(find.text('TODAY')).dy,
      lessThan(tester.getTopLeft(find.text('YESTERDAY')).dy),
    );
  });

  testWidgets('hover delete dispatches DeleteHistoryEntry and UNDO restores', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 720);
    addTearDown(tester.view.reset);
    final c1 = _config('del-1', sentAt: DateTime.now());
    when(() => historyBloc.state).thenReturn(HistoryState(history: [c1]));

    await tester.pumpWidget(
      _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final initialWidth = tester.getSize(find.text(c1.url)).width;
    // The ✕ only appears on hover.
    expect(find.byKey(const ValueKey('history_delete_del-1')), findsNothing);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.byKey(const ValueKey('del-1'))));
    await tester.pump();

    expect(tester.getSize(find.text(c1.url)).width, initialWidth);
    await tester.tap(find.byKey(const ValueKey('history_delete_del-1')));
    await tester.pumpAndSettle();

    final deletion =
        verify(
              () =>
                  historyBloc.add(captureAny(that: isA<DeleteHistoryEntry>())),
            ).captured.single
            as DeleteHistoryEntry;
    expect(deletion.id, 'del-1');
    expect(find.text('UNDO'), findsNothing);
    deletion.completion!.complete(HistoryResult.saved);
    await tester.pumpAndSettle();

    // UNDO snackbar restores the captured record.
    expect(find.text('UNDO'), findsOneWidget);
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    final restored = verify(
      () => historyBloc.add(captureAny(that: isA<RestoreHistoryEntries>())),
    ).captured;
    final undo = restored.single as RestoreHistoryEntries;
    expect(undo.entries.single.id, 'del-1');
    undo.completion!.complete(HistoryResult.saved);
    await tester.pump();
  });

  testWidgets(
    'CLEAR ALL confirms, dispatches ClearHistory, and UNDO restores the '
    'captured list',
    (tester) async {
      final c1 = _config('c1', sentAt: DateTime.now());
      when(() => historyBloc.state).thenReturn(HistoryState(history: [c1]));

      await tester.pumpWidget(
        _host(historyBloc: historyBloc, tabsBloc: tabsBloc),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('history_clear_all')));
      await tester.pumpAndSettle();
      expect(find.text('CLEAR ALL HISTORY'), findsOneWidget);

      // A request can finish while the confirmation is open.
      final c2 = _config('c2', sentAt: DateTime.now());
      when(() => historyBloc.state).thenReturn(HistoryState(history: [c2, c1]));
      await tester.tap(find.text('CLEAR'));
      await tester.pumpAndSettle();
      final clear =
          verify(() => historyBloc.add(captureAny(that: isA<ClearHistory>())))
                  .captured
                  .single
              as ClearHistory;
      expect(clear.ids, {c1.id, c2.id});
      expect(find.text('UNDO'), findsNothing);
      clear.completion!.complete(HistoryResult.saved);
      await tester.pumpAndSettle();

      await tester.tap(find.text('UNDO'));
      await tester.pump();
      final restored = verify(
        () => historyBloc.add(captureAny(that: isA<RestoreHistoryEntries>())),
      ).captured;
      final undo = restored.single as RestoreHistoryEntries;
      expect(undo.entries, [c2, c1]);
      undo.completion!.complete(HistoryResult.saved);
      await tester.pump();
    },
  );
}
