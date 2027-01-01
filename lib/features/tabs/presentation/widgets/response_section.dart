// Shell for the HTTP response pane: status/time/size metadata row plus the
// BODY/HEADERS/COOKIES/TESTS tab strip. Each tab body lives under response/;
// this widget owns the sending/empty/loaded state switch.
import 'dart:async';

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
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_cookies_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_headers_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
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
    this.responseController,
    super.key,
    this.showMetadata = true,
  });
  final String tabId;

  /// A caller can provide a controller for direct access to the document.
  /// Otherwise the BODY page owns it for exactly its mounted lifetime.
  final CodeLineEditingController? responseController;

  /// When false, the status/duration metadata row is omitted. Used by
  /// [UnifiedRequestPanel] which renders the metadata above the shared tab
  /// strip so it stays visible on every tab.
  final bool showMetadata;

  @override
  Widget build(BuildContext context) {
    return LiveTabsBuilder(
      buildWhen: (prev, next) {
        final p = prev.tabs.byId(tabId);
        final n = next.tabs.byId(tabId);
        if (p == null ||
            n == null ||
            prev.openings[tabId] != next.openings[tabId]) {
          return true;
        }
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
        final target = responseActionTarget(state, tabId);
        final reading = ResponseReadingPosition.of(target);
        if (response == null && tab.scriptExecutionResult == null) {
          return _FirstResponse(tab: tab, showMetadata: showMetadata);
        }

        return DefaultTabController(
          // Preserve the selected tab on ordinary sends; a new script
          // failure still opens its diagnostic on the first frame.
          key: tab.scriptExecutionResult?.error == null
              ? ValueKey(target.opening)
              : ValueKey((
                  target.opening,
                  tab.executionId,
                  tab.scriptExecutionResult?.error,
                )),
          initialIndex: tab.scriptExecutionResult?.error != null
              ? 4
              : reading?.page ?? 0,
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
                  reading: reading,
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

class _ResponseContent extends StatefulWidget {
  const new({
    required this.tab,
    required this.reading,
    required this.showMetadata,
    required this.responseController,
  });
  final HttpRequestTabEntity tab;
  final ResponseReadingPosition? reading;
  final bool showMetadata;
  final CodeLineEditingController? responseController;

  @override
  State<_ResponseContent> createState() => _ResponseContentState();
}

class _ResponseContentState extends State<_ResponseContent> {
  late TabController _pages;

  @override
  void deactivate() {
    // Sample once on removal, including a tab chosen by swiping. Tests and
    // console belong to the latest script run, not a saved response page.
    widget.reading?.page = _pages.index <= 2 ? _pages.index : 0;
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    _pages = DefaultTabController.of(context);
    final tab = widget.tab;
    final response = tab.response;
    return WorkspaceSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showMetadata && (response != null || tab.isSending))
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
                    controller: _pages,
                    index: 0,
                    child: switch (widget.responseController) {
                      final controller? => ResponseBodyView(
                        tabId: tab.tabId,
                        responseController: controller,
                      ),
                      null => _OwnedBody(tabId: tab.tabId),
                    },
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

// The response entity remains on the tab. An evicted page must not pin
// another complete copy of its text and line index in the request editor.
class _OwnedBody extends StatefulWidget {
  new({required this.tabId}) : super(key: ValueKey(tabId));

  final String tabId;

  @override
  State<_OwnedBody> createState() => _OwnedBodyState();
}

class _OwnedBodyState extends State<_OwnedBody> {
  late final CodeLineEditingController _controller = createJsonCodeController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ResponseBodyView(tabId: widget.tabId, responseController: _controller);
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
