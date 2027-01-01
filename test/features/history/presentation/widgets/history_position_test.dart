// A history snapshot can arrive between press and release or while its
// drawer is closed. Check the first painted frame and the actual action.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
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

class _History extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc;
class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;
class _TabEvent extends Fake implements TabsEvent;
class _HistoryEvent extends Fake implements HistoryEvent;

HttpRequestConfigEntity _row(int number) => HttpRequestConfigEntity(
  id: 'item-$number',
  method: number.isEven ? 'OPTIONS' : 'POST',
  url: 'https://example.invalid/${number.isEven ? "even" : "odd"}/$number',
  sentAt: DateTime(2026, 6, 14 - (number / 12).floor(), 11, 59 - number % 12),
  statusCode: number % 5 == 0 ? 0 : 200,
  responseBody: number % 5 == 0 ? 'CONNECT_TIMEOUT' : '{}',
);

Finder _entry(int index) => find.byKey(ValueKey('item-$index'));
Finder _delete(int index) => find.byKey(ValueKey('history_delete_item-$index'));
final Finder _search = find.byKey(const ValueKey('history_search_field'));

class _Reading {
  new(this.tester, {int count = 140}) : rows = List.generate(count, _row) {
    whenListen(
      history,
      _events.stream,
      initialState: HistoryState(history: rows),
    );
    when(() => history.isClosed).thenReturn(false);
    when(() => tabs.state).thenReturn(const TabsState());
    addTearDown(_events.close);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 540);
    final base = brutalistTheme(Brightness.light);
    final components = base.extension<AppComponents>()!;
    theme = base.copyWith(
      extensions: [
        ...base.extensions.values.where((item) => item is! AppComponents),
        components.copyWith(
          methodBadge: (context, {required method, small = false}) {
            builds++;
            return components.methodBadge(
              context,
              method: method,
              small: small,
            );
          },
        ),
      ],
    );
  }

  final WidgetTester tester;
  final history = _History();
  final tabs = _Tabs();
  final session = HistoryListSession();
  final _events = StreamController<HistoryState>.broadcast(sync: true);
  final List<HttpRequestConfigEntity> rows;
  late final ThemeData theme;
  int builds = 0;
  double _width = 460;

  Future<void> mount({
    double? width,
    bool clock24 = false,
    bool hidden = false,
    double scale = 1,
  }) {
    if (width != null) _width = width;
    return tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => TickerMode(
          enabled: !hidden,
          child: Offstage(
            offstage: hidden,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                alwaysUse24HourFormat: clock24,
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
          ),
        ),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<HistoryBloc>.value(value: history),
              BlocProvider<TabsBloc>.value(value: tabs),
            ],
            child: SizedBox(
              width: _width,
              child: HistoryList(session: session),
            ),
          ),
        ),
      ),
    );
  }

  ScrollPosition get scroll => Scrollable.of(
    tester.element(find.byType(ListTile).first),
    axis: Axis.vertical,
  ).position;
  double get top => tester.getTopLeft(find.byType(Viewport).first).dy;

  Future<void> moveTo(int index) async {
    // Use the actual row extent. Date headers and error messages wrap.
    final tile = _entry(index);
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pump();
    scroll.jumpTo(scroll.pixels + tester.getTopLeft(tile).dy - top + 7.5);
    await tester.pump();
    expect(tester.getTopLeft(tile).dy - top, closeTo(-7.5, 0.01));
    expect(tile.hitTestable(), findsOneWidget);
  }

  Future<void> show(List<HttpRequestConfigEntity> snapshot) async {
    final current = HistoryState(history: snapshot);
    // The workspace bloc keeps taking snapshots with the drawer unmounted.
    when(() => history.state).thenReturn(current);
    _events.add(current);
    await tester.pump();
  }

  Future<void> filter(String query) async {
    await tester.enterText(_search, query);
    await tester.pump(const Duration(milliseconds: 320));
  }

  void stillReading(int index) {
    final row = _entry(index);
    expect(row.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(row).dy - top, closeTo(-7.5, 0.01));
  }

  void opened(int index) {
    final action =
        verify(() => tabs.add(captureAny())).captured.single as AddTab;
    expect(action.historyEntryId, 'item-$index');
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(_TabEvent());
    registerFallbackValue(_HistoryEvent());
  });

  testWidgets('scrolling back to the top lets the next arrival lead', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(20);
    view.scroll.jumpTo(0);
    await tester.pump();
    await view.show([_row(-1), ...view.rows]);
    expect(_entry(-1).hitTestable(), findsOneWidget);
    expect(view.scroll.pixels, 0);
  });

  testWidgets(
    'a new day and its rows keep the visible request under the pointer',
    (tester) async {
      final view = _Reading(tester);
      await view.mount();
      await view.moveTo(20);
      final position = tester.getCenter(_entry(22));
      await view.show([_row(-2), _row(-1), ...view.rows]);
      await tester.tapAt(position);
      await tester.pump();
      view
        ..opened(22)
        ..stillReading(20);
    },
  );

  testWidgets(
    'a delete already pressed stays on the same row during a prepend',
    (tester) async {
      final view = _Reading(tester);
      await view.mount();
      await view.moveTo(20);
      final held = await tester.startGesture(tester.getCenter(_delete(22)));
      await view.show([_row(-1), ...view.rows]);
      await held.up();
      await tester.pump();
      final deleted =
          verify(() => view.history.add(captureAny())).captured.single
              as DeleteHistoryEntry;
      expect(deleted.id, 'item-22');
      deleted.completion!.complete(HistoryResult.skipped);
      await tester.pump();
      verifyNever(() => view.tabs.add(any()));
    },
  );

  testWidgets('keyboard focus belongs to the same entry after a new snapshot', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(30);
    final context = tester.element(find.text(view.rows[33].url));
    final focus = Focus.of(context)..requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    await view.show([_row(-1), ...view.rows]);
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    view.opened(33);
  });

  testWidgets('narrowing the sidebar retains the partially visible entry', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(27);
    final height = tester.getSize(_entry(28)).height;
    await view.mount(width: 200);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_entry(28)).height, greaterThan(height));
    view.stillReading(27);
    await view.mount(width: 460);
    view.stillReading(27);
  });

  testWidgets('search starts at the first match and Escape resumes reading', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(31);
    await view.filter('even');
    expect(_entry(0).hitTestable(), findsOneWidget);
    await view.moveTo(36);
    await view.show([_row(-2), ...view.rows]);
    view.stillReading(36);
    // A drag may blur the input on desktop and web.
    await tester.showKeyboard(_search);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(tester.widget<TextField>(_search).controller!.text, isEmpty);
    view.stillReading(31);
  });

  testWidgets('reopening after new sends resumes on the same row', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(29);
    await tester.pumpWidget(const SizedBox());
    await view.show([_row(-2), _row(-1), ...view.rows]);
    await view.mount();
    view.stillReading(29);
  });

  testWidgets('snapshot layout stays lazy at depth and during sidebar drags', (
    tester,
  ) async {
    final view = _Reading(tester, count: 2000);
    await view.mount();
    view.scroll.jumpTo(12500);
    await tester.pump();
    view.builds = 0;
    await view.show([_row(-1), ...view.rows]);
    expect(view.builds, lessThan(60));
    view.builds = 0;
    for (final width in [450.0, 400.0, 350.0, 300.0, 270.0]) {
      await view.mount(width: width);
    }
    expect(view.builds, lessThan(50));
    final reading = tester
        .widgetList<ListTile>(find.byType(ListTile).hitTestable())
        .map((tile) => (tile.title! as Text).data)
        .toList();
    await tester.pumpWidget(const SizedBox());
    view.builds = 0;
    await view.mount();
    expect(view.builds, lessThan(60));
    expect(
      tester
          .widgetList<ListTile>(find.byType(ListTile).hitTestable())
          .map((tile) => (tile.title! as Text).data),
      reading,
    );
    await tester.pump();
  });

  for (final start in [0, 3, 31]) {
    testWidgets(
      'deep prepend while reading $start still permits reaching top',
      (tester) async {
        final view = _Reading(tester);
        await view.mount();
        await view.moveTo(start);
        final before = view.scroll.pixels;
        view.builds = 0;
        await view.show([for (var i = -120; i < 0; i++) _row(i), ...view.rows]);
        expect(tester.takeException(), isNull);
        view.stillReading(start);
        expect(view.builds, lessThan(70));
        expect(view.scroll.pixels, greaterThan(before));
        view.scroll.jumpTo(0);
        await tester.pump();
        expect(_entry(-120).hitTestable(), findsOneWidget);
        expect(view.scroll.pixels, 0);
      },
    );
  }

  testWidgets('trim to another list avoids a blank frame at a stale offset', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(34);
    await view.show([_row(-12)]);
    expect(_entry(-12).hitTestable(), findsOneWidget);
    expect(view.scroll.pixels, 0);
    await view.show(view.rows);
    await view.moveTo(21);
    await tester.pumpWidget(const SizedBox());
    await view.show([_row(-24)]);
    await view.mount();
    expect(_entry(-24).hitTestable(), findsOneWidget);
    expect(view.scroll.pixels, 0);
  });

  testWidgets('deleting the visible anchor retains its next neighbour', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(20);
    final y = tester.getTopLeft(_entry(21)).dy;
    await view.show(view.rows.where((item) => item.id != 'item-20').toList());
    expect(tester.getTopLeft(_entry(21)).dy, closeTo(y, 0.01));
    expect(_entry(20), findsNothing);
    await view.show(view.rows);
    expect(tester.getTopLeft(_entry(21)).dy, closeTo(y, 0.01));
  });

  testWidgets('replacing a pressed row never deletes the new record', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(22);
    final held = await tester.startGesture(tester.getCenter(_delete(24)));
    await view.show([
      _row(-1),
      ...view.rows.where((item) => item.id != 'item-24'),
    ]);
    await held.up();
    await tester.pump();
    verifyNever(() => view.tabs.add(any()));
    verifyNever(() => view.history.add(any()));
    expect(_entry(24), findsNothing);
  });

  testWidgets('a manual drag proceeds without being reset by a new snapshot', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(24);
    final held = await tester.startGesture(tester.getCenter(_entry(27)));
    await held.moveBy(const Offset(0, -36));
    await tester.pump();
    final old = tester.getTopLeft(_entry(27)).dy;
    await held.moveBy(const Offset(0, -42));
    await view.show([_row(-1), ...view.rows]);
    expect(tester.getTopLeft(_entry(27)).dy, closeTo(old - 42, 0.01));
    await held.moveBy(const Offset(0, -15));
    await tester.pump();
    expect(tester.getTopLeft(_entry(27)).dy, closeTo(old - 57, 0.01));
    await held.up();
    await tester.pump();
  });

  testWidgets(
    'clear a miss while closed and restore after an intervening send',
    (tester) async {
      final view = _Reading(tester);
      await view.mount();
      await view.moveTo(41);
      await view.filter('nobody');
      expect(find.text('NO RESULTS FOUND'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await view.show([_row(-1), ...view.rows]);
      await view.mount(width: 210);
      await tester.tap(find.byTooltip('Clear text'));
      await tester.pump();
      view.stillReading(41);
    },
  );

  testWidgets(
    'day labels can repeat across years and change at the leading edge',
    (tester) async {
      final view = _Reading(tester);
      await view.mount();
      final old = _row(0).copyWith(sentAt: DateTime(2019, 7));
      final recent = _row(1).copyWith(sentAt: DateTime(2024, 7));
      await view.show([
        recent,
        old,
        const HttpRequestConfigEntity(id: 'legacy'),
      ]);
      expect(tester.takeException(), isNull);
      expect(_entry(1).hitTestable(), findsOneWidget);
      expect(_entry(0).hitTestable(), findsOneWidget);
      expect(find.text('EARLIER').hitTestable(), findsOneWidget);
      await view.show([
        _row(-1),
        recent,
        old,
        const HttpRequestConfigEntity(id: 'legacy'),
      ]);
      expect(tester.takeException(), isNull);
      expect(_entry(0).hitTestable(), findsOneWidget);
    },
  );

  testWidgets('a clock-format change reflows the time without losing place', (
    tester,
  ) async {
    final view = _Reading(tester);
    // Locate the wrap boundary using this engine's font metrics.
    for (var width = 200.0; width <= 350; width += 10) {
      await view.mount(width: width, clock24: true);
      final height = tester.getSize(_entry(2)).height;
      await view.mount();
      if (height < tester.getSize(_entry(2)).height) break;
    }
    await view.mount(clock24: true);
    await view.moveTo(34);
    final before = tester.getSize(_entry(34)).height;
    await view.mount();
    expect(tester.takeException(), isNull);
    final after = tester.getSize(_entry(34)).height;
    expect(after, greaterThan(before));
    view.stillReading(34);
  });

  testWidgets('large text and offstage updates retain the visible row', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount(width: 310);
    await view.moveTo(17);
    await view.mount(scale: 1.8);
    view.stillReading(17);
    await view.mount(hidden: true, scale: 1.8);
    await view.show([_row(-1), ...view.rows]);
    await view.mount(width: 240, scale: 1.8);
    expect(tester.takeException(), isNull);
    view.stillReading(17);
  });

  testWidgets('deleting earlier rows leaves no gap at the top', (tester) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(40);
    await view.show(view.rows.skip(40).toList());
    expect(tester.takeException(), isNull);
    view.stillReading(40);
    view.scroll.jumpTo(0);
    await tester.pump();
    expect(_entry(40).hitTestable(), findsOneWidget);
    expect(view.scroll.pixels, 0);
  });

  testWidgets('top row held open never activates an arriving request', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    final held = await tester.startGesture(tester.getCenter(_entry(0)));
    await view.show([_row(-1), ...view.rows]);
    expect(view.scroll.pixels, 0);
    expect(_entry(-1).hitTestable(), findsOneWidget);
    await held.up();
    await tester.pump();
    view.opened(0);
  });

  testWidgets(
    'same-day changes while reading at the end preserve the last entry',
    (tester) async {
      final view = _Reading(tester, count: 90);
      await view.mount(width: 200);
      await tester.scrollUntilVisible(
        _entry(89),
        450,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.pump();
      final y = tester.getTopLeft(_entry(89)).dy;
      final last = view.rows.first.sentAt!;
      await view.show([_row(-1).copyWith(sentAt: last), ...view.rows]);
      expect(_entry(89).hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(_entry(89)).dy, closeTo(y, 0.01));
    },
  );

  testWidgets('two resends in a burst retain the next visible request', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount();
    await view.moveTo(31);
    final y = tester.getTopLeft(_entry(33)).dy;
    // Re-sends replace matching signatures with new history IDs.
    await view.show([
      view.rows[31].copyWith(sentAt: DateTime(2026, 6, 16)).withId('resent-31'),
      view.rows[32].copyWith(sentAt: DateTime(2026, 6, 15)).withId('resent-32'),
      ...view.rows.where((r) => r.id != 'item-31' && r.id != 'item-32'),
    ]);
    expect(_entry(33).hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(_entry(33)).dy, closeTo(y, 0.01));
  });

  testWidgets(
    'scrolling towards the top after resizing does not skip entries',
    (tester) async {
      final view = _Reading(tester);
      await view.mount();
      await view.moveTo(22);
      await view.mount(width: 200);
      final seen = <String>{};
      for (var step = 0; step < 70; step++) {
        for (final tile in tester.widgetList<ListTile>(
          find.byType(ListTile).hitTestable(),
        )) {
          seen.add((tile.title! as Text).data!);
        }
        if (view.scroll.pixels <= 0) break;
        view.scroll.jumpTo((view.scroll.pixels - 46).clamp(0, double.infinity));
        await tester.pump();
      }
      expect(_entry(0).hitTestable(), findsOneWidget);
      expect(seen, containsAll(view.rows.take(23).map((item) => item.url)));
    },
  );

  testWidgets('widening keeps the first readable row below a clipped failure', (
    tester,
  ) async {
    final view = _Reading(tester);
    await view.mount(width: 230, scale: 1.6);
    await view.moveTo(20);
    final next = _entry(21);
    view.scroll.jumpTo(
      view.scroll.pixels + tester.getTopLeft(next).dy - view.top - 4,
    );
    await tester.pump();
    expect(tester.getTopLeft(next).dy - view.top, closeTo(4, 0.01));
    expect(next.hitTestable(), findsOneWidget);
    await view.mount(width: 460, scale: 1.6);
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(next).dy - view.top, closeTo(4, 0.01));
  });
}
