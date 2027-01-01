// Exercise the real composer, transport controls and bloc together using a
// WebSocket with an independently controlled handshake. No network calls.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/realtime/presentation/widgets/realtime_panel.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/realtime_button.dart';
import 'package:mocktail/mocktail.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Tabs extends Mock implements TabsBloc;

class _Service extends Mock implements RealtimeService;

class _Connection extends Mock implements RealtimeConnection;

class _Sink extends Fake implements WebSocketSink {
  final sent = <Object?>[];
  int closes = 0;

  @override
  void add(Object? message) => sent.add(message);

  @override
  Future<void> close([int? code, String? reason]) async {
    closes++;
  }
}

class _Socket extends Fake implements WebSocketChannel {
  final handshake = Completer<void>();
  final incoming = StreamController<String>(onCancel: () async {});

  @override
  int? get closeCode => null;

  @override
  final _Sink sink = _Sink();

  @override
  Stream<String> get stream => incoming.stream;

  @override
  Future<void> get ready => handshake.future;

  void dispose() {
    unawaited(incoming.close());
    if (sink.closes == 0) unawaited(sink.close());
  }
}

Future<void> _mount(
  WidgetTester tester,
  RealtimeBloc live, {
  RequestKind kind = RequestKind.webSocket,
}) async {
  final config = HttpRequestConfigEntity(
    id: 't1',
    kind: kind,
    url: kind == RequestKind.sse
        ? 'https://example.test'
        : 'wss://example.test',
  );
  final tabs = _Tabs();
  when(() => tabs.isClosed).thenReturn(false);
  when(() => tabs.state).thenReturn(
    const TabsState().withPanels([
      PanelEntity(
        id: 'panel',
        name: 'Panel',
        activeTabId: 't1',
        tabs: [HttpRequestTabEntity(tabId: 't1', config: config)],
      ),
    ], 'panel'),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: RepositoryProvider<TabsBloc>.value(
          value: tabs,
          child: BlocProvider<RealtimeBloc>.value(
            value: live,
            child: Column(
              children: [
                RealtimeButton(
                  tabId: 't1',
                  isNarrow: false,
                  activeVars: () => const {},
                ),
                const Expanded(child: RealtimePanel(tabId: 't1')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('WebSocket handshake', () {
    final input = find.byKey(const ValueKey('realtime_message_input'));
    final send = find.byKey(const ValueKey('realtime_send_button'));
    final toggle = find.byKey(const ValueKey('realtime_connect_button'));
    const selection = TextSelection(baseOffset: 4, extentOffset: 1);
    late RealtimeBloc live;
    late List<_Socket> sockets;
    RealtimeSession session() => live.state.sessionFor('t1');
    TextEditingController editor(WidgetTester tester) =>
        tester.widget<TextField>(input).controller!;

    Future<void> frame(WidgetTester tester) async {
      // Let the bloc consume its event, then flush the 16 ms frame batch.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> press(WidgetTester tester) async {
      await tester.tap(toggle);
      await frame(tester);
    }

    Future<void> connectedDraft(WidgetTester tester) async {
      sockets = [];
      live = RealtimeBloc(
        service: RealtimeService(
          webSocketFactory: (_, _, _) {
            final socket = _Socket();
            sockets.add(socket);
            return socket;
          },
        ),
      );
      await _mount(tester, live);
      await press(tester);
      final a = sockets.single;
      a.handshake.complete();
      a.incoming.add('first reply');
      await frame(tester);
      await tester.enterText(input, 'draft A');
      editor(tester).selection = selection;
      await press(tester);
      expect(session().connected, isFalse);
      expect(editor(tester).text, 'draft A');
    }

    void reconnectTest(String name, WidgetTesterCallback body) {
      testWidgets(name, (tester) async {
        try {
          await connectedDraft(tester);
          await body(tester);
        } finally {
          await tester.pumpWidget(const SizedBox());
          unawaited(live.close());
          for (final socket in sockets) {
            socket.dispose();
          }
          await tester.idle();
        }
      });
    }

    reconnectTest(
      'only a completed upgrade can replace a draft or accept SEND',
      (tester) async {
        final a = session();
        await press(tester);
        final b = sockets.last;
        expect(session().connected, isFalse);
        expect(session().connectionKey, same(a.connectionKey));
        expect(session().frames, same(a.frames));
        expect(find.text('CONNECTING…'), findsOneWidget);
        expect(find.text('CANCEL'), findsOneWidget);
        expect(tester.widget<ElevatedButton>(send).onPressed, isNull);
        expect(tester.widget<TextField>(input).enabled, isFalse);
        expect(editor(tester).text, 'draft A');
        final blocked = Completer<bool>();
        live.add(SendRealtimeMessage('t1', 'early', accepted: blocked));
        await tester.pump();
        expect(await blocked.future, isFalse);
        b.incoming.add('first frame B');
        b.handshake.complete();
        await frame(tester);
        expect(session().connected, isTrue);
        expect(session().connectionKey, isNot(same(a.connectionKey)));
        expect(session().frames.last.text, 'first frame B');
        expect(editor(tester).text, isEmpty);
        expect(b.sink.sent, isEmpty);
        await tester.enterText(input, 'own message');
        await tester.tap(send);
        await tester.pump();
        expect(b.sink.sent, ['own message']);
        expect(editor(tester).text, isEmpty);
      },
    );

    reconnectTest(
      'a rejected upgrade keeps the previous log, text and selection',
      (tester) async {
        final a = session();
        await press(tester);
        final b = sockets.last;
        final error = StateError('private URL');
        b.handshake.completeError(error);
        b.incoming.addError(error);
        await frame(tester);
        expect(session().connected, isFalse);
        expect(session().connectionKey, same(a.connectionKey));
        expect(find.text('CONNECT'), findsOneWidget);
        expect(find.text('CONNECTION ERROR'), findsOneWidget);
        expect(find.text('first reply'), findsOneWidget);
        expect(find.textContaining('private URL'), findsNothing);
        expect(
          session().frames.where((f) => f.direction == RealtimeDirection.error),
          hasLength(1),
        );
        expect(b.sink.closes, 1);
        await tester.pumpWidget(const SizedBox());
        await _mount(tester, live);
        expect(editor(tester).text, 'draft A');
        expect(editor(tester).selection, selection);
        expect(tester.widget<ElevatedButton>(send).onPressed, isNull);
      },
    );

    reconnectTest(
      'closing a tab retires its pending upgrade and its old draft',
      (tester) async {
        await press(tester);
        final b = sockets.last;
        live.add(const RealtimeTabsClosed({'t1'}));
        await frame(tester);
        expect(live.state.sessions, isEmpty);
        expect(editor(tester).text, isEmpty);
        expect(b.sink.closes, 1);
        // A late success cannot revive a reopened tab with the same id.
        await press(tester);
        final c = sockets.last;
        b.handshake.complete();
        await tester.pump();
        expect(session().connected, isFalse);
        expect(session().connectionKey, isNull);
        expect(find.text('CONNECT TO START MESSAGING'), findsNothing);
        expect(find.text('CANCEL'), findsOneWidget);
        c.handshake.complete();
        await frame(tester);
        expect(session().connected, isTrue);
        expect(editor(tester).text, isEmpty);
      },
    );

    reconnectTest(
      'pressing CANCEL cannot retry an upgrade rejected before release',
      (tester) async {
        await press(tester);
        final cancel = await tester.startGesture(tester.getCenter(toggle));
        sockets.last.handshake.completeError(StateError('failed'));
        await frame(tester);
        expect(find.text('CONNECT'), findsOneWidget);
        await cancel.up();
        await tester.pump();
        expect(sockets, hasLength(2));
        expect(editor(tester).text, 'draft A');
      },
    );

    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
    ]) {
      reconnectTest(
        'holding ${key.debugName} cannot toggle a WebSocket action',
        (tester) async {
          final node = Focus.of(tester.element(find.text('CONNECT')))
            ..requestFocus();
          await tester.pump();
          await tester.sendKeyDownEvent(key);
          try {
            await frame(tester);
            expect(find.text('CANCEL'), findsOneWidget);
            expect(node.hasPrimaryFocus, isTrue);
            await tester.sendKeyRepeatEvent(key);
            await frame(tester);
            expect(find.text('CANCEL'), findsOneWidget);
            sockets.last.handshake.complete();
            await frame(tester);
            await tester.sendKeyRepeatEvent(key);
            await tester.pump();
            expect(session().connected, isTrue);
            expect(node.hasPrimaryFocus, isTrue);
          } finally {
            await tester.sendKeyUpEvent(key);
          }
          await tester.sendKeyDownEvent(key);
          try {
            await frame(tester);
            expect(find.text('CONNECT'), findsOneWidget);
            expect(node.hasPrimaryFocus, isTrue);
            await tester.sendKeyRepeatEvent(key);
            await tester.pump();
            expect(sockets, hasLength(2));
          } finally {
            await tester.sendKeyUpEvent(key);
          }
        },
      );
    }

    reconnectTest('accessible CONNECT and CANCEL keep one pending socket', (
      tester,
    ) async {
      tester.semantics.tap(find.semantics.byLabel('CONNECT'));
      await frame(tester);
      tester.semantics.tap(find.semantics.byLabel('CANCEL'));
      await frame(tester);
      expect(sockets, hasLength(2));
      expect(find.text('CONNECT'), findsOneWidget);
      expect(editor(tester).text, 'draft A');
      expect(sockets.last.sink.closes, 1);
      sockets.last.handshake.complete();
      await tester.pump();
      expect(session().connected, isFalse);
    });

    reconnectTest(
      'CANCEL still stops its own socket if it opens before release',
      (tester) async {
        await press(tester);
        final cancel = await tester.startGesture(tester.getCenter(toggle));
        final b = sockets.last;
        b.handshake.complete();
        await frame(tester);
        expect(session().connected, isTrue);
        await cancel.up();
        await frame(tester);
        expect(session().connected, isFalse);
        expect(b.sink.closes, 1);
        expect(sockets, hasLength(2));
      },
    );

    reconnectTest('a queued cancel targets only its original upgrade', (
      tester,
    ) async {
      await press(tester);
      final b = sockets.last;
      final cancel = tester.widget<ElevatedButton>(toggle).onPressed!;
      live
        ..add(const Disconnect('t1'))
        ..add(
          const Connect(
            tabId: 't1',
            kind: RequestKind.webSocket,
            url: 'wss://replacement',
          ),
        );
      cancel();
      await frame(tester);
      expect(sockets, hasLength(3));
      sockets.last.handshake.complete();
      b.handshake.complete();
      await frame(tester);
      expect(session().connected, isTrue);
      expect(b.sink.closes, 1);
      expect(sockets.last.sink.closes, 0);
    });

    for (final succeeds in [true, false]) {
      reconnectTest(
        'cancel keeps A and ignores late upgrade (success: $succeeds) after C',
        (tester) async {
          final a = session();
          await press(tester);
          final b = sockets.last;
          await press(tester);
          expect(find.text('CONNECT'), findsOneWidget);
          expect(session(), a);
          expect(editor(tester).text, 'draft A');
          expect(b.sink.closes, 1);
          await press(tester);
          final c = sockets.last;
          c.handshake.complete();
          await frame(tester);
          expect(editor(tester).text, isEmpty);
          await tester.enterText(input, 'draft C');
          final active = session();
          if (succeeds) {
            b.handshake.complete();
          } else {
            b.handshake.completeError(StateError('late'));
          }
          await frame(tester);
          expect(session(), same(active));
          expect(editor(tester).text, 'draft C');
          expect(b.sink.sent, isEmpty);
          await tester.tap(send);
          await tester.pump();
          expect(c.sink.sent, ['draft C']);
        },
      );
    }
  });

  testWidgets('SSE does not reconnect on a late release or repeated key', (
    tester,
  ) async {
    final service = _Service();
    final connection = _Connection();
    when(() => service.connectSse(any(), headers: any(named: 'headers')))
        .thenReturn(connection);
    final streams = <StreamController<RealtimeFrame>>[];
    when(() => connection.frames).thenAnswer((_) {
      final stream = StreamController<RealtimeFrame>(onCancel: () async {});
      streams.add(stream);
      return stream.stream;
    });
    when(connection.close).thenAnswer((_) async {});
    final live = RealtimeBloc(service: service);
    try {
      await _mount(tester, live, kind: RequestKind.sse);
      Future<void> frame() async {
        await tester.pump();
        await tester.pump();
      }

      tester.semantics.tap(find.semantics.byLabel('CONNECT'));
      await frame();
      final stop = find.text('DISCONNECT');
      final release = await tester.startGesture(tester.getCenter(stop));
      live.add(FrameReceived('t1', RealtimeFrame.close()));
      await frame();
      await release.up();
      await frame();
      expect(find.text('CONNECT'), findsOneWidget);
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
        LogicalKeyboardKey.space,
      ]) {
        final node = Focus.of(tester.element(find.text('CONNECT')))
          ..requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(key);
        try {
          await frame();
          await tester.sendKeyRepeatEvent(key);
          await frame();
          expect(stop, findsOneWidget);
          expect(node.hasPrimaryFocus, isTrue);
        } finally {
          await tester.sendKeyUpEvent(key);
        }
        tester.semantics.tap(find.semantics.byLabel('DISCONNECT'));
        await frame();
        expect(find.text('CONNECT'), findsOneWidget);
      }
      verify(() => service.connectSse(any(), headers: any(named: 'headers')))
          .called(4);
    } finally {
      await tester.pumpWidget(const SizedBox());
      unawaited(live.close());
      for (final stream in streams) {
        unawaited(stream.close());
      }
      await tester.idle();
    }
  });
}
