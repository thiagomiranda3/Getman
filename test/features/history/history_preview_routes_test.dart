// Exercise history opens through the real library and desktop dispatcher.
// No MCP server, credentials or HTTP calls are needed.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:mocktail/mocktail.dart';

class _History extends Mock implements HistoryBloc;
class _Collections extends Mock implements CollectionsBloc;
class _Send extends Mock implements SendRequestUseCase;

class _Repository extends Fake implements TabsRepository {
  @override
  Future<String?> getActivePanelId() async => 'panel';

  @override
  Future<List<PanelEntity>> getPanels() async => [
    const PanelEntity(id: 'panel', name: 'Main', tabs: [], activeTabId: ''),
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
  final entry = HttpRequestConfigEntity(
    id: 'row',
    url: 'https://preview.test/order',
    method: 'POST',
    body: 'draft',
    responseBody: 'captured',
    responseHeaders: const {'x-result': 'captured'},
    statusCode: 201,
    durationMs: 12,
    sentAt: DateTime.utc(2026),
  );

  for (final desktop in [true, false]) {
    final route = desktop ? 'MCP' : 'Universal search';
    testWidgets('$route opens History with a session-only response', (
      tester,
    ) async {
      final send = _Send();
      final tabs = TabsBloc(repository: _Repository(), sendRequestUseCase: send)
        ..add(const LoadTabs());
      addTearDown(tabs.close);
      final history = _History();
      when(() => history.state).thenReturn(HistoryState(history: [entry]));
      when(() => history.stream).thenAnswer((_) => const Stream.empty());
      final collections = _Collections();
      when(() => collections.state).thenReturn(CollectionsState());
      when(() => collections.stream).thenAnswer((_) => const Stream.empty());

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<HistoryBloc>.value(value: history),
            BlocProvider<CollectionsBloc>.value(value: collections),
          ],
          child: MaterialApp(
            theme: resolveTheme(kClassicThemeId)(
              Brightness.light,
              isCompact: false,
            ),
            home: Scaffold(body: SizedBox(key: agentShellKey)),
          ),
        ),
      );
      await tester.pump();
      if (desktop) {
        final reply = executeDesktopCommand(AgentCommand.history, {
          'action': 'open',
          'entry': entry.id,
        }, () => true);
        await tester.pump(Duration.zero);
        expect(await reply, {'tab': tabs.state.activeTab?.tabId, 'node': null});
      } else {
        unawaited(showLibrary(agentShellKey.currentContext!));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('workspace_search')),
          'in:history',
        );
        await tester.pump(const Duration(milliseconds: 250));
        // searchWorkspace runs in a real isolate.
        final row = find.text(entry.url).hitTestable();
        for (var i = 0; i < 100 && row.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(row, findsOneWidget);
        await tester.tap(row);
        await tester.pump();
      }

      final opened = tabs.state.activeTab!;
      expect(opened.response?.body, entry.responseBody);
      expect(opened.response?.headers, entry.responseHeaders);
      expect(opened.response?.statusCode, 201);
      expect(opened.config.id, isNot(entry.id));
      expect(opened.config.url, entry.url);
      expect(opened.config.body, 'draft');
      expect(opened.config.responseBody, isNull);
      expect(opened.config.responseHeaders, isNull);
      expect(opened.config.statusCode, isNull);
      expect(opened.config.durationMs, isNull);
      expect(opened.config.sentAt, isNull);
      expect(opened.collectionNodeId, isNull);
      expect(opened.viewedHistoryEntryId, entry.id);
      expect(opened.responseForStorage, isNull);
      verifyZeroInteractions(send);
      await tester.pumpAndSettle();
    });
  }
}
