// A held CONNECT belongs to one visible opening and protocol. Exercise the
// real tab transitions, teardown listener and event queues without a network.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/tab_close_teardown_listener.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_connect_button.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/realtime_button.dart';

class _NoHttp extends Fake implements SendRequestUseCase;

class _Store extends Fake implements TabsRepository {
  new(this.tab);
  final HttpRequestTabEntity tab;

  @override
  Future<List<PanelEntity>> getPanels() async => [
    PanelEntity(
      id: 'one',
      name: 'One',
      activeTabId: 'a',
      tabs: [
        tab,
        const HttpRequestTabEntity(
          tabId: 'b',
          config: HttpRequestConfigEntity(id: 'b'),
        ),
      ],
    ),
    const PanelEntity(id: 'two', name: 'Two', tabs: [], activeTabId: ''),
  ];

  @override
  Future<String?> getActivePanelId() async => 'one';
  @override
  Future<void> putPanel(PanelEntity panel) async {}
  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}
  @override
  Future<void> deleteTabs(List<String> tabIds) async {}
  @override
  Future<void> savePanelMeta(
    List<String> panelOrder,
    String activePanelId,
  ) async {}
}

class _Transport extends Fake implements RealtimeService, McpService {
  final attempts = <(RequestKind, String, Map<String, String>)>[];
  final vars = {'host': 'original.invalid', 'label': 'original'};
  int resolutions = 0;

  Map<String, String> activeVars() {
    resolutions++;
    return vars;
  }

  // Count even transient opens torn down immediately by a queued tab close.
  Never _reject(RequestKind kind, String url, Map<String, String> headers) {
    attempts.add((kind, url, headers));
    throw StateError('synthetic');
  }

  @override
  RealtimeConnection connectWebSocket(
    String url, {
    Map<String, String> headers = const {},
  }) => _reject(RequestKind.webSocket, url, headers);

  @override
  RealtimeConnection connectSse(
    String url, {
    Map<String, String> headers = const {},
  }) => _reject(RequestKind.sse, url, headers);

  @override
  Future<McpConnection> connect(
    String url, {
    Map<String, String> headers = const {},
    NetworkCancelHandle? cancelHandle,
  }) async => _reject(RequestKind.mcp, url, headers);
}

Future<TabsBloc> _mount(
  WidgetTester tester,
  RequestKind kind,
  _Transport service,
) async {
  final tab = HttpRequestTabEntity(
    tabId: 'a',
    config: HttpRequestConfigEntity(
      id: 'request',
      kind: kind,
      url: 'https://{{host}}/initial',
    ),
  );
  final tabs = TabsBloc(repository: _Store(tab), sendRequestUseCase: _NoHttp())
    ..add(const LoadTabs());
  final live = RealtimeBloc(service: service);
  final mcp = McpBloc(service: service);
  addTearDown(tabs.close);
  addTearDown(live.close);
  addTearDown(mcp.close);
  await tabs.stream.firstWhere((s) => s.tabs.isNotEmpty);
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: tabs),
            BlocProvider.value(value: live),
            BlocProvider.value(value: mcp),
          ],
          child: TabCloseTeardownListener(
            // As in the URL bar, edits to the URL or headers alone do not
            // rebuild the enclosing action row.
            child: BlocSelector<TabsBloc, TabsState, RequestKind?>(
              selector: (s) => s.tabs.byId('a')?.config.kind,
              builder: (_, protocol) => switch (protocol) {
                null || RequestKind.http => const SizedBox(),
                RequestKind.mcp => McpConnectButton(
                  tabId: 'a',
                  isNarrow: false,
                  activeVars: service.activeVars,
                ),
                _ => RealtimeButton(
                  tabId: 'a',
                  isNarrow: false,
                  activeVars: service.activeVars,
                ),
              },
            ),
          ),
        ),
      ),
    ),
  );
  return tabs;
}

void _switch(TabsBloc tabs) {
  final tab = tabs.state.activeTab!;
  final kind = tab.config.kind == RequestKind.sse
      ? RequestKind.webSocket
      : RequestKind.sse;
  tabs.add(UpdateTab(tab.copyWith(config: tab.config.copyWith(kind: kind))));
}

void main() {
  final button = find.byType(ElevatedButton);
  for (final kind in [
    RequestKind.webSocket,
    RequestKind.sse,
    RequestKind.mcp,
  ]) {
    group(kind.label, () {
      for (final transition in <String, void Function(TabsBloc)>{
        'close': (tabs) => tabs.add(const RemoveTab('a')),
        'reopen same id': (tabs) => tabs
          ..add(const RemoveTab('a'))
          ..add(const ReopenClosedTab()),
        'switch tabs': (tabs) => tabs.add(const ActivateTab('b')),
        'switch panels': (tabs) => tabs.add(const SetActivePanel('two')),
        'switch protocol': _switch,
        'switch to HTTP': (tabs) {
          final tab = tabs.state.activeTab!;
          tabs.add(
            UpdateTab(
              tab.copyWith(config: tab.config.copyWith(kind: RequestKind.http)),
            ),
          );
        },
      }.entries) {
        for (final paint in [false, true]) {
          testWidgets('held CONNECT retires on ${transition.key} '
              '${paint ? 'after' : 'before'} rebuild', (tester) async {
            final service = _Transport();
            final tabs = await _mount(tester, kind, service);
            final press = await tester.startGesture(tester.getCenter(button));
            transition.value(tabs);
            await tester.idle();
            if (paint) await tester.pump();
            await press.up();
            await tester.pump();
            expect(service.attempts, isEmpty);
            expect(service.resolutions, 0);
            if (transition.key == 'reopen same id') {
              // A new press must work immediately on the restored opening.
              await tester.tap(button);
              await tester.pump();
              expect(service.attempts.single.$1, kind);
            }
            await tester.pump(const Duration(seconds: 11));
          });
        }
      }

      for (final close in [true, false]) {
        testWidgets(
          'queued CONNECT after ${close ? 'close' : 'protocol switch'}',
          (tester) async {
            final service = _Transport();
            final tabs = await _mount(tester, kind, service);
            final activate = tester.widget<ElevatedButton>(button).onPressed!;
            if (close) {
              tabs.add(const RemoveTab('a'));
            } else {
              _switch(tabs);
            }
            // Both events are enqueued in the same turn, before the listener
            // can retire the old protocol. Never reach the service.
            activate();
            await tester.pump();
            expect(service.attempts, isEmpty);
            await tester.pump(const Duration(seconds: 11));
          },
        );
      }

      testWidgets('closing while the connection is being prepared retires it', (
        tester,
      ) async {
        final service = _Transport();
        final tabs = await _mount(tester, kind, service);
        tester.widget<ElevatedButton>(button).onPressed!();
        tabs.add(const RemoveTab('a'));
        await tester.pump();
        expect(service.attempts, isEmpty);
        final context = tester.element(find.byType(TabCloseTeardownListener));
        expect(context.read<RealtimeBloc>().state.sessions, isEmpty);
        expect(context.read<McpBloc>().state.sessions, isEmpty);
      });

      testWidgets('a valid activation survives a subsequent change of panel', (
        tester,
      ) async {
        final service = _Transport();
        final tabs = await _mount(tester, kind, service);
        tester.widget<ElevatedButton>(button).onPressed!();
        tabs.add(const SetActivePanel('two'));
        await tester.pump();
        expect(service.attempts.single.$1, kind);
      });

      testWidgets(
        'split sibling reads live edits and variables including retry',
        (tester) async {
          final service = _Transport();
          final tabs = await _mount(tester, kind, service);
          tabs
            ..add(const SetSplitView('b'))
            ..add(const ActivateTab('b'));
          await tester.pump();
          expect(tabs.state.activeTab!.tabId, 'b');
          expect(tabs.state.splitLeftId, 'a');
          for (final attempt in ['first', 'retry']) {
            if (attempt == 'retry') {
              tabs.add(const SetSplitView('a'));
              await tester.pump();
              expect(tabs.state.splitRightId, 'a');
              expect(tabs.state.activeTab!.tabId, 'b');
            }
            final press = await tester.startGesture(tester.getCenter(button));
            final tab = tabs.state.tabs.byId('a')!;
            tabs.add(
              UpdateTab(
                tab.copyWith(
                  config: tab.config.copyWith(
                    url: 'https://{{host}}/$attempt',
                    headers: const {'X-Label': '{{label}}', 'X-Off': 'off'},
                    disabledHeaderKeys: const {'X-Off'},
                  ),
                ),
              ),
            );
            service.vars.addAll({'host': '$attempt.invalid', 'label': attempt});
            await tester.idle();
            if (attempt == 'first') await tester.pump();
            await press.up();
            await tester.pump();
            final (actualKind, url, headers) = service.attempts.last;
            final scheme = kind == RequestKind.webSocket ? 'wss' : 'https';
            expect(actualKind, kind);
            expect(url, '$scheme://$attempt.invalid/$attempt');
            expect(headers, {'X-Label': attempt});
          }
          expect(service.attempts, hasLength(2));
          expect(service.resolutions, 2);
          await tester.pump(const Duration(seconds: 11));
        },
      );
    });
  }
}
