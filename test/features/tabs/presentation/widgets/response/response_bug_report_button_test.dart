import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';

class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeCollectionsBloc extends Bloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new(super._state);
}

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeEnvironmentsBloc extends Bloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}
}

const _tabId = 'tab-bug-report';

HttpRequestTabEntity _tabWith({HttpResponseEntity? response}) {
  return HttpRequestTabEntity(
    tabId: _tabId,
    config: const HttpRequestConfigEntity(
      id: 'cfg-bug',
      url: 'https://{{host}}/login',
      headers: {'X-Token': 'Bearer {{token}}'},
    ),
    response: response,
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required HttpRequestTabEntity tab,
  List<CollectionNodeEntity> collections = const [],
}) async {
  final env = EnvironmentEntity(
    id: 'env-1',
    name: 'Prod',
    variables: const {'host': 'api.example.com', 'token': 'super-secret-token'},
    secretKeys: const {'token'},
  );
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>(
          create: (_) => _FakeTabsBloc(TabsState(tabs: [tab])),
        ),
        BlocProvider<CollectionsBloc>(
          create: (_) =>
              _FakeCollectionsBloc(CollectionsState(collections: collections)),
        ),
        BlocProvider<HistoryBloc>(
          create: (_) => _FakeHistoryBloc(const HistoryState()),
        ),
        BlocProvider<SettingsBloc>(
          create: (_) => _FakeSettingsBloc(
            const SettingsState(
              settings: SettingsEntity(activeEnvironmentId: 'env-1'),
            ),
          ),
        ),
        BlocProvider<EnvironmentsBloc>(
          create: (_) =>
              _FakeEnvironmentsBloc(EnvironmentsState(environments: [env])),
        ),
      ],
      child: MaterialApp(
        theme: resolveTheme(kClassicThemeId)(
          Brightness.light,
          isCompact: false,
        ),
        home: Scaffold(
          body: ResponseBodyControls(
            tabId: _tabId,
            getCopyableText: () => tab.response?.body ?? '',
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _mockClipboard(WidgetTester tester) {
  final clips = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        clips.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return clips;
}

void main() {
  final buttonFinder = find.byKey(const ValueKey('copy_bug_report_button'));

  testWidgets('hidden while the tab has no response', (tester) async {
    await _pump(tester, tab: _tabWith());
    expect(find.byKey(const ValueKey('response_more_actions')), findsNothing);
  });

  testWidgets('distinguishes the current request from an earlier response', (
    tester,
  ) async {
    final clips = _mockClipboard(tester);
    final tab =
        _tabWith(
          response: const HttpResponseEntity(
            statusCode: 200,
            body: 'ok',
            headers: {},
            durationMs: 34,
          ),
        ).copyWith(
          responseOrigin: (
            revision: 0,
            environmentId: 'old-id',
            environmentName: 'Old',
          ),
          requestRevision: 1,
        );
    await _pump(tester, tab: tab);
    await tester.tap(find.byKey(const ValueKey('response_more_actions')));
    await tester.pumpAndSettle();
    await tester.tap(buttonFinder);
    await tester.pump();
    final report = clips.single;
    expect(report, contains('current editor'));
    expect(report, contains('earlier send'));
    expect(report, isNot(contains('old-id')));
    expect(report, isNot(contains('super-secret-token')));
    expect(report, contains('**Response:** 200'));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('composes the bundle with secrets masked and confirms', (
    tester,
  ) async {
    final clips = _mockClipboard(tester);
    await _pump(
      tester,
      tab: _tabWith(
        response: const HttpResponseEntity(
          statusCode: 200,
          body: '{"ok":true}',
          headers: {'content-type': 'application/json'},
          durationMs: 34,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('response_more_actions')));
    await tester.pumpAndSettle();
    expect(buttonFinder, findsOneWidget);
    expect(find.text('Copy as bug report').hitTestable(), findsOneWidget);

    await tester.tap(buttonFinder);
    await tester.pump();

    expect(clips, hasLength(1));
    final report = clips.single;
    expect(report, contains('### GET https://api.example.com/login'));
    expect(report, contains('X-Token: Bearer •••'));
    expect(report, isNot(contains('super-secret-token')));
    expect(report, contains('**Response:** 200 · 34 ms · 11 B'));
    expect(report, contains('content-type: application/json'));
    expect(report, contains('{"ok":true}'));

    expect(find.text('Bug report copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'collection-only secret (absent from the env) stays masked in the bundle',
    (tester) async {
      final clips = _mockClipboard(tester);
      const tab = HttpRequestTabEntity(
        tabId: _tabId,
        collectionNodeId: 'req-1',
        config: HttpRequestConfigEntity(
          id: 'cfg-bug-collection',
          url: 'https://{{host}}/login',
          headers: {'X-Token': 'Bearer {{token}}', 'X-Api-Key': '{{apiKey}}'},
        ),
        response: HttpResponseEntity(
          statusCode: 200,
          body: '{"ok":true}',
          headers: {'content-type': 'application/json'},
          durationMs: 34,
        ),
      );
      await _pump(
        tester,
        tab: tab,
        collections: const [
          CollectionNodeEntity(
            id: 'folder-1',
            name: 'Collection',
            // apiKey is collection-scoped and secret-flagged; it is NOT
            // present in the active environment at all — so this exercises
            // collectVariables' secretKeys union in isolation.
            variables: {'apiKey': 'collection-secret-value'},
            secretKeys: {'apiKey'},
            children: [
              CollectionNodeEntity(
                id: 'req-1',
                name: 'Login',
                isFolder: false,
                config: HttpRequestConfigEntity(id: 'req-1'),
              ),
            ],
          ),
        ],
      );

      await tester.tap(find.byKey(const ValueKey('response_more_actions')));
      await tester.pumpAndSettle();
      expect(buttonFinder, findsOneWidget);
      await tester.tap(buttonFinder);
      await tester.pump();

      expect(clips, hasLength(1));
      final report = clips.single;
      expect(report, contains('X-Api-Key: •••'));
      expect(report, isNot(contains('collection-secret-value')));
      // The env-sourced secret is still masked too (env layers over
      // collection, but both layers must mask their own secrets).
      expect(report, contains('X-Token: Bearer •••'));
      expect(report, isNot(contains('super-secret-token')));

      await tester.pump(const Duration(seconds: 3));
    },
  );
}
