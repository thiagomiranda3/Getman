// RealtimePanel must keep reading and selection on the same frame as the
// bounded log evicts older messages, including equal-valued events.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/realtime/presentation/widgets/realtime_panel.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends Mock implements TabsBloc;

class _Realtime extends Mock implements RealtimeBloc;

RealtimeFrame _frame(int index, {bool repeated = false}) => RealtimeFrame(
  direction: RealtimeDirection.incoming,
  timestampMs: 1,
  text: repeated
      ? 'identical payload'
      : 'frame $index${'\nline' * (index == 0 ? 10 : index % 3)}',
);

class _Log {
  new({this.repeated = false, int count = 500}) {
    frames = List.generate(count, (i) => _frame(i, repeated: repeated));
  }

  final bool repeated;
  final updates = StreamController<RealtimeState>.broadcast(sync: true);
  late List<RealtimeFrame> frames;
  Object connection = Object();
  bool connected = true;
  late int nextIndex = frames.length;

  RealtimeState get state => RealtimeState(
    sessions: {
      'log': RealtimeSession(
        frames: frames,
        connected: connected,
        connectionKey: connection,
      ),
    },
  );

  void append(int count) {
    final next = [
      ...frames,
      for (var i = 0; i < count; i++) _frame(nextIndex++, repeated: repeated),
    ];
    frames = next.length > 500 ? next.sublist(next.length - 500) : next;
    updates.add(state);
  }

  Future<void> mount(
    WidgetTester tester, {
    String theme = kClassicThemeId,
    RequestKind kind = RequestKind.webSocket,
    bool compact = false,
  }) async {
    addTearDown(updates.close);
    if (compact) {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    final tabs = _Tabs();
    when(() => tabs.state).thenReturn(
      TabsState(
        tabs: [
          HttpRequestTabEntity(
            tabId: 'log',
            config: HttpRequestConfigEntity(id: 'log', kind: kind),
          ),
        ],
      ),
    );
    final realtime = _Realtime();
    when(() => realtime.state).thenAnswer((_) => state);
    when(() => realtime.stream).thenAnswer((_) => updates.stream);
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          theme,
          Brightness.light,
          isCompact: compact,
          reduceEffects: true,
        ),
        home: Scaffold(
          body: RepositoryProvider<TabsBloc>.value(
            value: tabs,
            child: BlocProvider<RealtimeBloc>.value(
              value: realtime,
              child: const RealtimePanel(tabId: 'log'),
            ),
          ),
        ),
      ),
    );
  }
}

final Finder _visible = find.byType(SelectableText).hitTestable();

ScrollPosition _position(WidgetTester tester) =>
    Scrollable.of(tester.element(_visible.first)).position;

const _range = TextSelection(baseOffset: 5, extentOffset: 1);

Future<EditableText> _select(WidgetTester tester, Finder row) async {
  final field = tester.widget<EditableText>(
    find.descendant(of: row, matching: find.byType(EditableText)),
  );
  field.focusNode.requestFocus();
  await tester.pump();
  field.controller.selection = _range;
  await tester.pump();
  return field;
}

void main() {
  for (final theme in [
    kClassicThemeId,
    kBrutalistThemeId,
    kDraculaThemeId,
    kEditorialThemeId,
    kGlassThemeId,
    kRpgThemeId,
    kAurisThemeId,
  ]) {
    testWidgets(
      '$theme holds visible text and selection across mixed heights',
      (tester) async {
        final log = _Log();
        await log.mount(tester, theme: theme, compact: theme == kAurisThemeId);
        expect(_visible, findsWidgets);
        final position = _position(tester)..jumpTo(2100);
        await tester.pump();
        final field = await _select(tester, _visible.at(2));
        final selected = find.byWidgetPredicate(
          (w) => w is EditableText && w.controller == field.controller,
        );
        final text = field.controller.text;
        final control = tester.widget<SelectableText>(
          find.ancestor(of: selected, matching: find.byType(SelectableText)),
        );
        final y = tester.getTopLeft(selected).dy;
        for (final count in [1, 7, 12]) {
          log.append(count);
          await tester.pump();
          expect(find.text(text), findsOneWidget);
          expect(tester.getTopLeft(find.text(text)).dy, closeTo(y, .01));
          expect(selected.hitTestable(), findsOneWidget);
          expect(find.byWidget(control), findsOneWidget);
          expect(field.controller.text, text);
          expect(field.controller.selection, _range);
          expect(field.focusNode.hasPrimaryFocus, isTrue);
        }
        expect(position.pixels, greaterThan(0));
      },
    );
  }

  testWidgets(
    'SSE repeated payloads retain the same event, not the same slot',
    (tester) async {
      final log = _Log(repeated: true);
      await log.mount(tester, kind: RequestKind.sse, compact: true);
      final position = _position(tester)..jumpTo(750);
      await tester.pump();
      final field = await _select(tester, _visible.at(3));
      final before = position.pixels;
      log.append(3);
      await tester.pump();
      expect(position.pixels, lessThan(before));
      final current = tester.widget<EditableText>(
        find.descendant(
          of: _visible.at(3),
          matching: find.byType(EditableText),
        ),
      );
      expect(current.controller, same(field.controller));
      expect(current.controller.selection, _range);
    },
  );

  testWidgets(
    'an evicted message cannot pass its selection to an identical event',
    (tester) async {
      final log = _Log(repeated: true);
      await log.mount(tester);
      final field = await _select(tester, _visible.first);
      log.append(1);
      await tester.pump();
      final first = tester.widget<EditableText>(
        find.descendant(
          of: _visible.first,
          matching: find.byType(EditableText),
        ),
      );
      expect(first.controller, isNot(same(field.controller)));
      expect(first.controller.selection.isCollapsed, isTrue);
      expect(_position(tester).pixels, 0);
    },
  );

  testWidgets(
    'appends leave manual position alone and rolling does not cancel a drag',
    (tester) async {
      final log = _Log(count: 480);
      await log.mount(tester, kind: RequestKind.sse);
      final position = _position(tester)..jumpTo(1700);
      await tester.pump();
      final y = position.pixels;
      log.append(20);
      await tester.pump();
      expect(position.pixels, y);

      final target = find.text(
        tester.widget<SelectableText>(_visible.at(3)).data!,
      );
      final drag = await tester.startGesture(tester.getCenter(_visible.at(4)));
      await drag.moveBy(const Offset(0, -45));
      await tester.pump();
      expect(position.isScrollingNotifier.value, isTrue);
      final before = tester.getTopLeft(target).dy;
      log.append(5);
      await tester.pump();
      expect(tester.getTopLeft(target).dy, closeTo(before, .01));
      expect(position.isScrollingNotifier.value, isTrue);
      await drag.moveBy(const Offset(0, -31));
      await tester.pump();
      expect(tester.getTopLeft(target).dy, closeTo(before - 31, .01));
      await drag.up();
    },
  );

  testWidgets('expiry of the viewport starts at the oldest survivor', (
    tester,
  ) async {
    final log = _Log();
    await log.mount(tester);
    _position(tester).jumpTo(3600);
    await tester.pump();
    final field = await _select(tester, _visible.at(2));
    log.append(250);
    await tester.pump();
    expect(
      tester.widget<SelectableText>(_visible.first).data,
      log.frames.first.text,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is EditableText && w.controller == field.controller,
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    log.append(500);
    await tester.pump();
    expect(
      tester.widget<SelectableText>(_visible.first).data,
      log.frames.first.text,
    );
  });

  testWidgets(
    'reconnect resets scroll and selection even for indistinguishable frames',
    (tester) async {
      final log = _Log(repeated: true);
      await log.mount(tester);
      _position(tester).jumpTo(1200);
      await tester.pump();
      final field = await _select(tester, _visible.at(2));
      log.connection = Object();
      log.frames = [...log.frames];
      log.updates.add(log.state);
      await tester.pump();
      expect(_position(tester).pixels, 0);
      expect(
        find.byWidgetPredicate(
          (w) => w is EditableText && w.controller == field.controller,
          skipOffstage: false,
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'a surviving selection can scroll off screen and back while the log rolls',
    (tester) async {
      final log = _Log();
      await log.mount(tester);
      final position = _position(tester)..jumpTo(1200);
      await tester.pump();
      final field = await _select(tester, _visible.at(2));
      final selected = find.text(field.controller.text);
      final selectedY = tester.getTopLeft(selected).dy;
      final near = position.pixels;
      position.jumpTo(2600);
      await tester.pump();
      final far = position.pixels;
      expect(selected.hitTestable(), findsNothing);
      log.append(5);
      await tester.pump();
      position.jumpTo(near - (far - position.pixels));
      await tester.pump();
      expect(tester.getTopLeft(selected).dy, closeTo(selectedY, .01));
      final current = tester.widget<EditableText>(selected);
      expect(current.controller, same(field.controller));
      expect(current.controller.selection, _range);
    },
  );

  testWidgets('off-screen expiry clears selection without disturbing reading', (
    tester,
  ) async {
    final log = _Log();
    await log.mount(tester, kind: RequestKind.sse);
    final field = await _select(tester, _visible.at(2));
    final position = _position(tester)..jumpTo(2850);
    await tester.pump();
    final target = find.text(
      tester.widget<SelectableText>(_visible.at(2)).data!,
    );
    final y = tester.getTopLeft(target).dy;
    log.append(8);
    await tester.pump();
    expect(tester.getTopLeft(target).dy, closeTo(y, .01));
    expect(
      find.byWidgetPredicate(
        (w) => w is EditableText && w.controller == field.controller,
        skipOffstage: false,
      ),
      findsNothing,
    );
    position.jumpTo(0);
    await tester.pump();
    expect(
      tester.widget<SelectableText>(_visible.first).data,
      log.frames.first.text,
    );
  });

  testWidgets('a large batch and resize still allow returning to the start', (
    tester,
  ) async {
    final log = _Log();
    await log.mount(tester, kind: RequestKind.sse);
    final position = _position(tester)..jumpTo(4300);
    await tester.pump();
    final field = await _select(tester, _visible.at(1));
    final target = find.text(field.controller.text);
    final y = tester.getTopLeft(target).dy;
    log
      ..append(30)
      ..append(25);
    await tester.pump();
    expect(tester.getTopLeft(target).dy, closeTo(y, .01));
    await tester.binding.setSurfaceSize(const Size(370, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pump();
    final nextY = tester.getTopLeft(target).dy;
    log.append(2);
    await tester.pump();
    expect(tester.getTopLeft(target).dy, closeTo(nextY, .01));
    expect(field.controller.selection, _range);
    position.jumpTo(0);
    await tester.pump();
    expect(
      tester.widget<SelectableText>(_visible.first).data,
      log.frames.first.text,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a close shifts the selected row to the start without detaching it',
    (tester) async {
      final log = _Log(repeated: true);
      await log.mount(tester);
      final field = await _select(tester, _visible.at(1));
      log
        ..connected = false
        ..frames = [...log.frames.skip(1), RealtimeFrame.close('done')];
      log.updates.add(log.state);
      await tester.pump();
      final current = tester.widget<EditableText>(
        find.descendant(
          of: _visible.first,
          matching: find.byType(EditableText),
        ),
      );
      expect(current.controller, same(field.controller));
      expect(current.controller.selection, _range);
      expect(_position(tester).pixels, 0);
      expect(find.text('done', skipOffstage: false), findsNothing);
    },
  );
}
