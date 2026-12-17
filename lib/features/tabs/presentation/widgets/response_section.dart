// Shell for the HTTP response pane: status/time/size metadata row plus the
// BODY/HEADERS/COOKIES/TESTS tab strip. Each tab body lives under response/;
// this widget owns the sending/empty/loaded state switch.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/ui/widgets/shortcut_reference_table.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/scripting/presentation/widgets/script_console_view.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_cookies_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_headers_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_history_timeline.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_tools.dart';
import 'package:getman/features/tabs/presentation/widgets/response/timing_waterfall.dart';
import 'package:getman/features/tabs/presentation/widgets/unified_request_panel.dart'
    show UnifiedRequestPanel;
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// Shell for the response pane: the metadata row + the BODY/HEADERS/COOKIES/
/// TESTS tabs. Each tab body is its own widget under `response/`; this widget
/// orchestrates them and handles the sending / empty / loaded states.
class ResponseSection extends StatelessWidget {
  const new({
    required this.tabId,
    required this.responseController,
    super.key,
    this.showMetadata = true,
  });
  final String tabId;
  final CodeLineEditingController responseController;

  /// When false, the status/duration metadata row is omitted. Used by
  /// [UnifiedRequestPanel] which renders the metadata above the shared tab
  /// strip so it stays visible on every tab.
  final bool showMetadata;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        final p = prev.tabs.byId(tabId);
        final n = next.tabs.byId(tabId);
        if (p == null || n == null) return true;
        return p.scriptExecutionResult != n.scriptExecutionResult ||
            p.scriptExecutionPhase != n.scriptExecutionPhase ||
            p.isSending != n.isSending ||
            !identical(p.response, n.response) ||
            p.inspection != n.inspection ||
            p.playground != n.playground ||
            p.config.id != n.config.id ||
            p.responseHistory.length != n.responseHistory.length ||
            // Time-travel between value-equal responses only moves the
            // viewed-entry id — without this the timeline badge never flips.
            p.viewedHistoryEntryId != n.viewedHistoryEntryId;
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        if (tab == null) return const SizedBox.shrink();

        final response = tab.response;
        if (tab.isSending &&
            response == null &&
            tab.scriptExecutionResult == null) {
          return context.appComponents.surface(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showMetadata)
                  Padding(
                    padding: EdgeInsets.all(context.appLayout.controlSpacing),
                    child: ResponseFeedback.pending(tab.scriptExecutionPhase),
                  ),
                Expanded(
                  child: context.appComponents.pendingIndicator(context),
                ),
              ],
            ),
          );
        }
        if (response == null && tab.scriptExecutionResult == null) {
          return PaneEmptyState(
            icon: Icons.bolt_outlined,
            title: context.appCopy.emptyResponse(context.l10n),
            footer: context.isPhone ? null : const _SendHint(),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tab.isSending && showMetadata)
              Padding(
                padding: EdgeInsets.only(bottom: context.appLayout.tabSpacing),
                child: ResponseFeedback.pending(tab.scriptExecutionPhase),
              ),
            Expanded(
              child: DefaultTabController(
                // Preserve the selected tab on ordinary sends; a new script
                // failure still opens its diagnostic on the first frame.
                key: tab.scriptExecutionResult?.error == null
                    ? null
                    : ValueKey((
                        tab.executionId,
                        tab.scriptExecutionResult?.error,
                      )),
                initialIndex: tab.scriptExecutionResult?.error != null ? 4 : 0,
                length: 5,
                child: Column(
                  children: [
                    BrandedTabBar(
                      labels: [
                        context.l10n.body,
                        context.l10n.headers,
                        context.l10n.cookies,
                        context.l10n.tests,
                        context.l10n.console,
                      ],
                      tabKeyPrefix: 'resptab',
                      tabIds: const [
                        'BODY',
                        'HEADERS',
                        'COOKIES',
                        'TESTS',
                        'CONSOLE',
                      ],
                      isScrollable: true,
                    ),
                    Expanded(
                      child: context.appDecoration.frost(
                        context,
                        borderRadius: BorderRadius.circular(
                          context.appShape.panelRadius,
                        ),
                        child: _ResponseContent(
                          tab: tab,
                          showMetadata: showMetadata,
                          responseController: responseController,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ResponseContent extends StatelessWidget {
  const new({
    required this.tab,
    required this.showMetadata,
    required this.responseController,
  });
  final HttpRequestTabEntity tab;
  final bool showMetadata;
  final CodeLineEditingController responseController;

  @override
  Widget build(BuildContext context) {
    final response = tab.response;
    return context.appComponents.surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showMetadata && response != null) _ResponseSummary(tab: tab),
          Expanded(
            child: TabBarView(
              children: [
                if (response == null)
                  Center(child: Text(context.l10n.noHttp))
                else
                  ResponseBodyView(
                    tabId: tab.tabId,
                    responseController: responseController,
                  ),
                ResponseHeadersView(tabId: tab.tabId),
                ResponseCookiesView(tabId: tab.tabId),
                ScriptTestsView(
                  result:
                      tab.scriptExecutionResult ?? const ExecuteRequestResult(),
                  secretValues: tab.scriptSecretValues,
                ),
                ScriptConsoleView(
                  tabId: tab.tabId,
                  result:
                      tab.scriptExecutionResult ?? const ExecuteRequestResult(),
                  secretValues: tab.scriptSecretValues,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SendHint extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final send = shortcutCatalog(
      useMeta: useMetaShortcuts,
      localizations: context.l10n,
    ).firstWhere((entry) => entry.action == AppShortcutAction.send);
    return Wrap(
      spacing: context.appLayout.tabSpacing,
      runSpacing: context.appLayout.tabSpacing,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.center,
      children: [
        Text(send.title, style: Theme.of(context).textTheme.bodySmall),
        ShortcutKeyCombo(keys: send.keyCaps),
      ],
    );
  }
}

// The summary lives inside the response surface so the two panes share
// a navigation baseline even when history and tools wrap to a second line.
class _ResponseSummary extends StatelessWidget {
  const new({required this.tab});
  final HttpRequestTabEntity tab;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final response = tab.response!;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.controlSpacing,
        vertical: layout.tabSpacing / 2,
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: layout.tabSpacing,
        runSpacing: layout.tabSpacing,
        children: [
          if (response.statusCode == 0)
            const ResponseFeedback.failure()
          else ...[
            context.appComponents.statusBadge(
              context,
              statusCode: response.statusCode,
            ),
            TimingWaterfall(
              response: response,
              child: context.appComponents.metric(
                context,
                label: context.l10n.time,
                value: '${response.durationMs} ms',
              ),
            ),
            context.appComponents.metric(
              context,
              label: context.l10n.size,
              value: formatBytes(responseSizeBytes(response)),
            ),
          ],
          ResponseTools(tab: tab),
          ResponseHistoryTimeline(
            tabId: tab.tabId,
            history: tab.responseHistory,
            viewedHistoryEntryId: tab.viewedHistoryEntryId,
          ),
        ],
      ),
    );
  }
}
