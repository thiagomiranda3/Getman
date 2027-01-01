// History opens a fresh editor. Previews are session-only and survive
// cancellation until a new result replaces them.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:mocktail/mocktail.dart';

class _Send extends Mock implements SendRequestUseCase;

class _Repository extends Fake implements TabsRepository {
  @override
  Future<String?> getActivePanelId() async => 'panel';

  @override
  Future<List<PanelEntity>> getPanels() async => [
    const PanelEntity(
      id: 'panel',
      name: 'Main',
      tabs: [
        HttpRequestTabEntity(
          tabId: 'unrelated',
          config: HttpRequestConfigEntity(
            id: 'other',
            url: '{{server}}/order',
            method: 'POST',
          ),
        ),
      ],
      activeTabId: 'unrelated',
    ),
  ];

  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}

  @override
  Future<void> putPanel(PanelEntity panel) async {}

  @override
  Future<void> savePanelMeta(
    List<String> panelOrder,
    String activePanelId,
  ) async {}
}

void main() {
  late _Send sendRequestUseCase;
  late TabsBloc bloc;
  setUpAll(
    () => registerFallbackValue(const HttpRequestConfigEntity(id: 'dummy')),
  );
  setUp(() async {
    sendRequestUseCase = _Send();
    bloc = TabsBloc(
      repository: _Repository(),
      sendRequestUseCase: sendRequestUseCase,
    )..add(const LoadTabs());
    await bloc.stream.firstWhere((state) => !state.isLoading);
  });
  tearDown(() => bloc.close());

  void stubSend(Future<HttpResponseEntity> Function() answer) {
    when(
      () => sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => answer());
  }

  group('opening History', () {
    const entry = HttpRequestConfigEntity(
      id: 'stored',
      url: '{{server}}/order',
      method: 'POST',
      body: 'unchanged',
      responseBody: 'captured',
      statusCode: 201,
    );

    test(
      'opens each result independently without another network call',
      () async {
        bloc
          ..add(AddTab.fromHistory(entry))
          ..add(AddTab.fromHistory(entry));
        await pumpEventQueue();
        final opened = bloc.state.tabs.skip(1).toList();
        expect(opened, hasLength(2));
        expect(opened.first.config.id, isNot(opened.last.config.id));
        for (final item in opened) {
          expect(item.response?.body, 'captured');
          expect(item.responseForStorage, isNull);
          expect(item.viewingHistorySnapshot, isTrue);
          expect(item.responseHistory, isEmpty);
          expect(item.collectionNodeId, isNull);
          expect(item.config.url, '{{server}}/order');
          expect(item.config.body, 'unchanged');
          expect(item.config.responseBody, isNull);
        }
        verifyZeroInteractions(sendRequestUseCase);
        bloc.add(DuplicateTab(opened.last.tabId));
        await pumpEventQueue();
        expect(bloc.state.activeTab?.response, isNull);
        expect(bloc.state.activeTab?.config.responseBody, isNull);
        expect(bloc.state.activeTab?.viewingHistorySnapshot, isFalse);
      },
    );

    test(
      'cancel keeps the preview and the next real send retires it',
      () async {
        bloc.add(AddTab.fromHistory(entry));
        await pumpEventQueue();
        final id = bloc.state.activeTab!.tabId;
        final pending = Completer<HttpResponseEntity>();
        stubSend(() => pending.future);
        bloc.add(SendRequest(tabId: id));
        await pumpEventQueue();
        expect(bloc.state.activeTab!.isSending, isTrue);
        bloc.add(CancelRequest(id));
        await pumpEventQueue();
        expect(bloc.state.activeTab?.viewedHistoryEntryId, 'stored');
        expect(bloc.state.activeTab?.response?.body, 'captured');
        expect(bloc.state.activeTab?.responseForStorage, isNull);
        const response = HttpResponseEntity(
          statusCode: 200,
          body: 'real send',
          headers: {},
          durationMs: 4,
        );
        pending.complete(response);
        await pumpEventQueue();
        expect(bloc.state.activeTab?.response?.body, 'captured');
        stubSend(() async => response);
        bloc.add(SendRequest(tabId: id, responseHistoryLimit: 0));
        await pumpEventQueue();
        expect(bloc.state.activeTab?.viewedHistoryEntryId, isNull);
        expect(bloc.state.activeTab?.responseForStorage, response);
        expect(bloc.state.activeTab?.responseHistory, isEmpty);
      },
    );
  });
}
