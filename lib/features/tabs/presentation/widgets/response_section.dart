// Shell for the HTTP response pane: status/time/size metadata row plus the
// BODY/HEADERS/COOKIES/TESTS tab strip. Each tab body lives under response/;
// this widget owns the sending/empty/loaded state switch.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/ui/widgets/shortcut_reference_table.dart';
import 'package:getman/core/ui/widgets/workspace_surface.dart';
import 'package:getman/features/scripting/presentation/widgets/script_console_view.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_cookies_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_headers_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_summary.dart';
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
        return p.editedSinceResponse != n.editedSinceResponse ||
            p.responseOrigin != n.responseOrigin ||
            p.scriptExecutionResult != n.scriptExecutionResult ||
            p.scriptExecutionPhase != n.scriptExecutionPhase ||
            p.isSending != n.isSending ||
            p.executionId != n.executionId ||
            !identical(p.response, n.response) ||
            (n.response == null &&
                n.scriptExecutionResult == null &&
                !identical(p.config.url, n.config.url) &&
                p.config.url.trim().isEmpty != n.config.url.trim().isEmpty) ||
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
        if (response == null && tab.scriptExecutionResult == null) {
          return _FirstResponse(tab: tab, showMetadata: showMetadata);
        }

        return DefaultTabController(
          // Preserve the selected tab on ordinary sends; a new script
          // failure still opens its diagnostic on the first frame.
          key: tab.scriptExecutionResult?.error == null
              ? null
              : ValueKey((tab.executionId, tab.scriptExecutionResult?.error)),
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
                child: _ResponseContent(
                  tab: tab,
                  showMetadata: showMetadata,
                  responseController: responseController,
                ),
              ),
            ],
          ),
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
    return WorkspaceSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showMetadata && (response != null || tab.isSending))
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.appLayout.controlSpacing,
                vertical: context.appLayout.tabSpacing / 2,
              ),
              child: ResponseSummary(tab: tab),
            ),
          Expanded(
            child: TabBarView(
              children: [
                if (response == null)
                  Center(
                    child: Text(switch (tab.scriptExecutionResult) {
                      ExecuteRequestResult(inputInterrupted: true) =>
                        context.l10n.inputInterrupted,
                      ExecuteRequestResult(cancelled: true) =>
                        context.l10n.cancelled,
                      _ => context.l10n.noHttp,
                    }, textAlign: TextAlign.center),
                  )
                else
                  MediaPreviewTab(
                    controller: DefaultTabController.of(context),
                    index: 0,
                    child: ResponseBodyView(
                      tabId: tab.tabId,
                      responseController: responseController,
                    ),
                  ),
                ResponseHeadersView(tabId: tab.tabId),
                ResponseCookiesView(tabId: tab.tabId),
                if (tab.viewingOlderResponse) ...[
                  // Only the latest script output exists. Never put results
                  // or console logs from a different run beside this body.
                  for (var i = 0; i < 2; i++)
                    Center(
                      child: Padding(
                        padding: EdgeInsets.all(context.appLayout.pagePadding),
                        child: Text(
                          context.l10n.historicalScriptHint,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ] else ...[
                  ScriptTestsView(
                    result:
                        tab.scriptExecutionResult ??
                        const ExecuteRequestResult(),
                    secretValues: tab.scriptSecretValues,
                  ),
                  ScriptConsoleView(
                    tabId: tab.tabId,
                    result:
                        tab.scriptExecutionResult ??
                        const ExecuteRequestResult(),
                    secretValues: tab.scriptSecretValues,
                  ),
                ],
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

// SEND becomes CANCEL immediately. Keep the existing empty pane mounted
// until a request outlasts a short grace period so quick calls never flash
// a full-pane loader. A response or script result disposes the timer.
class _FirstResponse extends StatefulWidget {
  const new({required this.tab, required this.showMetadata});

  final HttpRequestTabEntity tab;
  final bool showMetadata;

  @override
  State<_FirstResponse> createState() => _FirstResponseState();
}

class _FirstResponseState extends State<_FirstResponse> {
  Timer? _timer;
  bool _showProgress = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_FirstResponse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab.isSending != widget.tab.isSending ||
        oldWidget.tab.executionId != widget.tab.executionId ||
        oldWidget.tab.tabId != widget.tab.tabId) {
      _sync();
    }
  }

  void _sync() {
    _timer?.cancel();
    _showProgress = false;
    if (widget.tab.isSending) {
      _timer = Timer(
        const Duration(milliseconds: 250),
        () => setState(() => _showProgress = true),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_showProgress && widget.tab.viewingHistorySnapshot) {
      return PaneEmptyState(
        icon: Icons.history,
        title: context.l10n.historyNoCapture,
      );
    }
    if (!_showProgress) {
      final needsUrl = widget.tab.config.url.trim().isEmpty;
      return PaneEmptyState(
        icon: Icons.bolt_outlined,
        art: context.appDecoration.responseArt,
        // Some themed titles ask the user to send. Offer that step only
        // once the request has an address.
        title: needsUrl
            ? context.l10n.noResponse
            : context.appCopy.emptyResponse(context.l10n),
        hint: needsUrl ? context.l10n.firstRequestUrl : null,
        footer: needsUrl || context.isPhone ? null : const _SendHint(),
      );
    }
    return context.appComponents.surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showMetadata)
            Padding(
              padding: EdgeInsets.all(context.appLayout.controlSpacing),
              child: ResponseFeedback.pending(widget.tab.scriptExecutionPhase),
            ),
          // ResponseFeedback owns the status here or in the phone ribbon.
          // A theme can also label its animation as a live region.
          Expanded(
            child: ExcludeSemantics(
              child: context.appComponents.pendingIndicator(context),
            ),
          ),
        ],
      ),
    );
  }
}
