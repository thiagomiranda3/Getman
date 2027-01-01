import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/realtime/presentation/widgets/realtime_panel.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends Mock implements TabsBloc;

class MockRealtimeBloc extends Mock implements RealtimeBloc;

class _FakeRealtimeEvent extends Fake implements RealtimeEvent;

class _Service extends Mock implements RealtimeService;

class _Connection extends Mock implements RealtimeConnection;

void main() {
  setUpAll(() => registerFallbackValue(_FakeRealtimeEvent()));

  late MockTabsBloc tabsBloc;
  late MockRealtimeBloc realtimeBloc;

  void stubRealtime(RealtimeState state) {
    when(() => realtimeBloc.state).thenReturn(state);
    when(() => realtimeBloc.stream)
        .thenAnswer((_) => const Stream<RealtimeState>.empty());
  }

  setUp(() {
    tabsBloc = MockTabsBloc();
    realtimeBloc = MockRealtimeBloc();
    when(() => tabsBloc.state).thenReturn(
      const TabsState(
        tabs: [
          HttpRequestTabEntity(
            tabId: 't1',
            config: HttpRequestConfigEntity(
              id: 't1',
              kind: RequestKind.webSocket,
            ),
          ),
        ],
      ),
    );
  });

  Future<void> pump(
    WidgetTester tester, {
    ThemeData? theme,
    RealtimeBloc? live,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? brutalistTheme(Brightness.light),
        home: Scaffold(
          body: RepositoryProvider<TabsBloc>.value(
            value: tabsBloc,
            child: BlocProvider<RealtimeBloc>.value(
              value: live ?? realtimeBloc,
              child: const RealtimePanel(tabId: 't1'),
            ),
          ),
        ),
      ),
    );
    if (theme == null && live == null) await tester.pumpAndSettle();
  }

  group('composer ownership', () {
    const connect = Connect(tabId: 't1', kind: RequestKind.webSocket, url: 'A');
    final input = find.byKey(const ValueKey('realtime_message_input'));
    final send = find.byKey(const ValueKey('realtime_send_button'));
    late _Service service;
    late _Connection connection;
    late RealtimeBloc live;
    late List<StreamController<RealtimeFrame>> streams;
    TextEditingController editor(WidgetTester tester) =>
        tester.widget<TextField>(input).controller!;

    Future<void> start(WidgetTester tester) async {
      service = _Service();
      connection = _Connection();
      when(() => service.connectWebSocket(any())).thenReturn(connection);
      streams = [];
      when(() => connection.frames).thenAnswer((_) {
        final frames = StreamController<RealtimeFrame>(onCancel: () async {});
        streams.add(frames);
        return frames.stream;
      });
      when(connection.close).thenAnswer((_) async {});
      live = RealtimeBloc(service: service)..add(connect);
      await tester.pump();
      await pump(tester, live: live);
      await tester.enterText(input, 'in progress');
    }

    void composerTest(String name, WidgetTesterCallback body) {
      testWidgets(name, (tester) async {
        await start(tester);
        try {
          await body(tester);
        } finally {
          await tester.pumpWidget(const SizedBox());
          for (final stream in streams) {
            unawaited(stream.close());
          }
          unawaited(live.close());
          await tester.idle();
        }
      });
    }

    composerTest('a queued disconnect keeps the unsent draft during close', (
      tester,
    ) async {
      final close = Completer<void>();
      when(connection.close).thenAnswer((_) => close.future);
      final submit = tester.widget<TextField>(input).onSubmitted!;
      final press = tester.widget<ElevatedButton>(send).onPressed!;
      live.add(const Disconnect('t1'));
      // The disconnect is queued but the displayed button is still enabled.
      press();
      await tester.pump();
      submit('in progress');
      await tester.pump();
      final text = editor(tester).text;
      final disabled = tester.widget<ElevatedButton>(send).onPressed == null;
      close.complete();
      await tester.pump();
      expect(text, 'in progress');
      expect(disabled, isTrue);
      expect(editor(tester).text, 'in progress');
      verifyNever(() => connection.send(any()));
    });

    composerTest('a rejected socket write keeps the draft', (tester) async {
      when(() => connection.send(any())).thenThrow(StateError('closed'));
      await tester.tap(send);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(editor(tester).text, 'in progress');
      expect(tester.widget<ElevatedButton>(send).onPressed, isNull);
    });

    composerTest('a failed reconnect never acquired the unsent draft', (
      tester,
    ) async {
      live.add(const Disconnect('t1'));
      await tester.pump();
      when(() => service.connectWebSocket(any()))
          .thenThrow(StateError('closed'));
      live.add(connect);
      await tester.idle();
      await tester.pump();
      expect(
        live.state.sessionFor('t1').frames.last.direction,
        RealtimeDirection.error,
      );
      expect(editor(tester).text, 'in progress');
      expect(tester.widget<ElevatedButton>(send).onPressed, isNull);
    });

    composerTest('an old press cannot send through a new socket', (
      tester,
    ) async {
      final press = await tester.startGesture(tester.getCenter(send));
      final oldSubmit = tester.widget<TextField>(input).onSubmitted!;
      live.add(connect);
      await tester.idle();
      await tester.pump();
      await tester.pump();
      expect(live.state.sessionFor('t1').connected, isTrue);
      editor(tester).text = 'fresh';
      await press.up();
      oldSubmit('in progress');
      await tester.pump();
      verifyNever(() => connection.send(any()));
      expect(editor(tester).text, 'fresh');
      await tester.tap(send);
      await tester.pump();
      verify(() => connection.send('fresh')).called(1);
      expect(editor(tester).text, isEmpty);
    });

    composerTest(
      'one dispatch keeps newer edits and ordinary streaming input',
      (tester) async {
        final press = tester.widget<ElevatedButton>(send).onPressed!;
        press();
        press();
        editor(tester).text = 'next';
        live.add(FrameReceived('t1', RealtimeFrame.incoming('event')));
        await tester.pump();
        verify(() => connection.send('in progress')).called(1);
        expect(editor(tester).text, 'next');
      },
    );

    composerTest('eviction keeps selection until the next socket', (
      tester,
    ) async {
      const selection = TextSelection(baseOffset: 6, extentOffset: 1);
      editor(tester).selection = selection;
      await tester.pumpWidget(const SizedBox());
      live.add(FrameReceived('t1', RealtimeFrame.incoming('offstage')));
      await tester.pump();
      await pump(tester, live: live);
      expect(input.hitTestable(), findsOneWidget);
      expect(editor(tester).text, 'in progress');
      expect(editor(tester).selection, selection);
      live.add(const Disconnect('t1'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await pump(tester, live: live);
      expect(editor(tester).text, 'in progress');
      live.add(connect);
      await tester.pump();
      await tester.pump();
      expect(editor(tester).text, isEmpty);
      editor(tester).text = 'second';
      live.add(const RealtimeTabsClosed({'t1'}));
      await tester.pump();
      await tester.pump();
      expect(editor(tester).text, isEmpty);
    });
  });

  for (final id in appThemes.keys) {
    testWidgets('compact $id keeps the WebSocket composer reachable', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 260);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      stubRealtime(
        RealtimeState(
          sessions: {
            't1': RealtimeSession(
              connected: true,
              frames: [RealtimeFrame.incoming('hello')],
            ),
          },
        ),
      );
      await pump(
        tester,
        theme: resolveThemeData(id, Brightness.light, isCompact: true),
      );
      expect(find.text('hello'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('realtime_send_button')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shows connected status, frames, and a composer for WebSocket', (
    tester,
  ) async {
    stubRealtime(
      RealtimeState(
        sessions: {
          't1': RealtimeSession(
            connected: true,
            frames: [RealtimeFrame.incoming('hello world')],
          ),
        },
      ),
    );

    await pump(tester);

    expect(find.text('CONNECTED'), findsOneWidget);
    expect(find.text('hello world'), findsOneWidget);
    // Brutalist logView uses ▼ glyph for incoming (not 'IN').
    expect(find.text('▼'), findsOneWidget);
    // WebSocket gets a message composer.
    expect(find.widgetWithText(ElevatedButton, 'SEND'), findsOneWidget);
  });

  testWidgets('disconnected with no frames shows the empty prompt', (
    tester,
  ) async {
    stubRealtime(const RealtimeState());

    await pump(tester);

    expect(find.text('DISCONNECTED'), findsOneWidget);
    expect(find.text('CONNECT TO START MESSAGING'), findsOneWidget);
  });

  testWidgets('SSE shows the stream prompt and no composer', (tester) async {
    when(() => tabsBloc.state).thenReturn(
      const TabsState(
        tabs: [
          HttpRequestTabEntity(
            tabId: 't1',
            config: HttpRequestConfigEntity(id: 't1', kind: RequestKind.sse),
          ),
        ],
      ),
    );
    stubRealtime(const RealtimeState());

    await pump(tester);

    expect(find.text('CONNECT TO STREAM EVENTS'), findsOneWidget);
    // SSE is receive-only: no message input, no SEND button.
    expect(find.byKey(const ValueKey('realtime_message_input')), findsNothing);
    expect(find.byKey(const ValueKey('realtime_send_button')), findsNothing);
  });

  testWidgets('disconnected WebSocket composer is disabled', (tester) async {
    stubRealtime(const RealtimeState());

    await pump(tester);

    final input = tester.widget<TextField>(
      find.byKey(const ValueKey('realtime_message_input')),
    );
    expect(input.enabled, isFalse);
    final send = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('realtime_send_button')),
    );
    expect(send.onPressed, isNull);
  });

  testWidgets('SEND dispatches SendRealtimeMessage and clears the composer', (
    tester,
  ) async {
    stubRealtime(
      const RealtimeState(sessions: {'t1': RealtimeSession(connected: true)}),
    );

    await pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('realtime_message_input')),
      'hello',
    );
    await tester.tap(find.byKey(const ValueKey('realtime_send_button')));
    await tester.pump();

    final event =
        verify(() => realtimeBloc.add(captureAny())).captured.single
            as SendRealtimeMessage;
    expect(event.tabId, 't1');
    expect(event.text, 'hello');
    expect(find.text('hello'), findsOneWidget);
    event.accepted!.complete(true);
    await tester.pump();
    // The composer is cleared after acceptance by the socket.
    expect(find.text('hello'), findsNothing);
  });

  testWidgets('submitting the composer via keyboard sends the message', (
    tester,
  ) async {
    stubRealtime(
      const RealtimeState(sessions: {'t1': RealtimeSession(connected: true)}),
    );

    await pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('realtime_message_input')),
      'ping',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    final event =
        verify(() => realtimeBloc.add(captureAny())).captured.single
            as SendRealtimeMessage;
    expect(event.tabId, 't1');
    expect(event.text, 'ping');
    event.accepted!.complete(true);
    await tester.pump();
    expect(find.text('ping'), findsNothing);
  });

  testWidgets('SEND with an empty composer dispatches nothing', (tester) async {
    stubRealtime(
      const RealtimeState(sessions: {'t1': RealtimeSession(connected: true)}),
    );

    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('realtime_send_button')));
    await tester.pump();

    verifyNever(() => realtimeBloc.add(any()));
  });

  testWidgets('renders open, outgoing, close, and error frames', (
    tester,
  ) async {
    stubRealtime(
      const RealtimeState(
        sessions: {
          't1': RealtimeSession(
            connected: true,
            frames: [
              RealtimeFrame(
                direction: RealtimeDirection.open,
                text: 'Connected',
                timestampMs: 1,
              ),
              RealtimeFrame(
                direction: RealtimeDirection.outgoing,
                text: 'ping',
                timestampMs: 2,
              ),
              RealtimeFrame(
                direction: RealtimeDirection.error,
                text: 'boom',
                timestampMs: 3,
              ),
              RealtimeFrame(
                direction: RealtimeDirection.close,
                text: 'Disconnected',
                timestampMs: 4,
              ),
            ],
          ),
        },
      ),
    );

    await pump(tester);

    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('ping'), findsOneWidget);
    expect(find.text('boom'), findsOneWidget);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets('a close in the same millisecond refreshes a rolling log', (
    tester,
  ) async {
    const before = RealtimeState(
      sessions: {
        't1': RealtimeSession(
          connected: true,
          frames: [
            RealtimeFrame(
              direction: RealtimeDirection.incoming,
              text: 'before',
              timestampMs: 3,
            ),
          ],
        ),
      },
    );
    const after = RealtimeState(
      sessions: {
        't1': RealtimeSession(
          frames: [
            RealtimeFrame(
              direction: RealtimeDirection.close,
              text: 'finished',
              timestampMs: 3,
            ),
          ],
        ),
      },
    );
    when(() => realtimeBloc.state).thenReturn(before);
    when(() => realtimeBloc.stream).thenAnswer((_) => Stream.value(after));
    await pump(tester);
    expect(find.text('finished'), findsOneWidget);
    expect(find.text('before'), findsNothing);
  });

  testWidgets('log rebuilds as frames stream in (length + tail timestamp)', (
    tester,
  ) async {
    const f1 = RealtimeFrame(
      direction: RealtimeDirection.incoming,
      text: 'first',
      timestampMs: 1,
    );
    const f2 = RealtimeFrame(
      direction: RealtimeDirection.incoming,
      text: 'second',
      timestampMs: 2,
    );
    const f3 = RealtimeFrame(
      direction: RealtimeDirection.incoming,
      text: 'third',
      timestampMs: 3,
    );
    when(() => realtimeBloc.state).thenReturn(
      const RealtimeState(
        sessions: {
          't1': RealtimeSession(connected: true, frames: [f1]),
        },
      ),
    );
    // First emission grows the log (length change); the second replaces the
    // tail at the same length (timestamp change) — both must rebuild.
    when(() => realtimeBloc.stream).thenAnswer(
      (_) => Stream.fromIterable(const [
        RealtimeState(
          sessions: {
            't1': RealtimeSession(connected: true, frames: [f1, f2]),
          },
        ),
        RealtimeState(
          sessions: {
            't1': RealtimeSession(connected: true, frames: [f1, f3]),
          },
        ),
      ]),
    );

    await pump(tester);

    expect(find.text('first'), findsOneWidget);
    expect(find.text('third'), findsOneWidget);
    expect(find.text('second'), findsNothing);
  });
}
