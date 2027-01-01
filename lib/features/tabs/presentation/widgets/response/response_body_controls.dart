// The response-body action-button row (Find / Copy / Copy-as-bug-report /
// Save-to-file / Compare / Save-as-example), shared by the small and large
// body views. Find (C1) only renders when the caller passes `onFind` — the
// parent owns per-mode dispatch (editor CodeFindPanel / TREE filter focus /
// windowed large-body find). Compare builds its candidate list from saved
// examples, matching history, and this tab's own response time-travel;
// Save-as-example only appears once the tab is linked to a collection node
// and a response exists to capture.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/compare_target_picker.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/response_diff_view.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/bug_report_composer.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/response_diff_builder.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/environments/domain/logic/active_environment_helper.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_projection_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

typedef _ResponseAction = Future<void> Function(BuildContext context);

/// The action-button cluster shown in both the small and large response-body
/// views: find (optional), copy, copy-as-bug-report, save-to-file, compare,
/// and save-as-example.
///
/// More actions reads comparison targets when the menu opens. No history
/// scan or tree lookup is needed on a normal workspace rebuild.
///
/// [getCopyableText] is a callback into the parent state that returns the
/// verbatim body text (the large-body cache when in plain-text mode, otherwise
/// the editor text).
class ResponseBodyControls extends StatelessWidget {
  const new({
    required this.tabId,
    required this.getCopyableText,
    this.onFind,
    this.wordWrap,
    this.onToggleWordWrap,
    this.copyEnabled = true,
    this.copyDisabledTooltip,
    this.saveEnabled = true,
    this.onSaveToFile,
    super.key,
  });

  final String tabId;

  /// Returns the text that Copy and Save-to-file should use.
  final String Function() getCopyableText;

  /// C1 find-everywhere hook: when non-null, a magnifier button leads the
  /// cluster and invokes it. The parent dispatches per body mode (editor
  /// CodeFindPanel / TREE filter focus / windowed large-body find).
  final VoidCallback? onFind;

  /// Current word-wrap state shown by the toggle. Only meaningful when
  /// [onToggleWordWrap] is non-null.
  final bool? wordWrap;

  /// Toggles word wrap in the host's editor. Null hides the toggle entirely
  /// (non-text modes: TREE, large plain-text, media without an editor).
  final VoidCallback? onToggleWordWrap;

  /// When false the Copy button renders disabled showing
  /// [copyDisabledTooltip] (C4: media copy is text-ish only).
  final bool copyEnabled;

  /// Tooltip for the disabled Copy button.
  final String? copyDisabledTooltip;

  /// When false the Save button renders disabled (media bytes gone —
  /// captured bytes are never persisted, so a restored tab has none).
  final bool saveEnabled;

  /// Overrides the default text save — the media panel saves raw bytes
  /// with the media extension instead of the copyable text.
  final Future<void> Function()? onSaveToFile;

  // ---------------------------------------------------------------------------
  // Find (C1)
  // ---------------------------------------------------------------------------

  Widget _findButton(BuildContext context) {
    return IconButton(
      key: const ValueKey('response_find_button'),
      tooltip: context.l10n.findResponse,
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.search, size: context.appLayout.iconSize),
      onPressed: onFind,
    );
  }

  // ---------------------------------------------------------------------------
  // Word wrap (C4) — session-only view option owned by the host view.
  // ---------------------------------------------------------------------------

  Widget _wrapToggleButton(BuildContext context) {
    final wrapOn = wordWrap ?? true;
    return IconButton(
      key: const ValueKey('word_wrap_toggle_button'),
      tooltip: wrapOn ? context.l10n.wrapOn : context.l10n.wrapOff,
      visualDensity: VisualDensity.compact,
      isSelected: wrapOn,
      icon: Icon(Icons.wrap_text, size: context.appLayout.iconSize),
      onPressed: onToggleWordWrap,
    );
  }

  // ---------------------------------------------------------------------------
  // Copy
  // ---------------------------------------------------------------------------

  static String _actionLabel(String action, String? notice) =>
      notice == null ? action : '$action\n$notice';

  Widget _copyButton(
    BuildContext context,
    ResponseActionTarget target,
    String? notice,
  ) {
    return CopyFeedback(
      // Retire InkWell's held tap on a different result. The bloc can also
      // move ahead of the frame, so verify again before reading any text.
      key: ValueKey(('copy', target)),
      source: target.value,
      builder: (copy, status) => IconButton(
        tooltip: copyEnabled || notice != null
            ? _actionLabel(context.l10n.copyResponse, notice)
            : copyDisabledTooltip ?? context.l10n.unavailableCopy,
        visualDensity: VisualDensity.compact,
        icon: Icon(
          status ?? Icons.copy_all_outlined,
          size: context.appLayout.iconSize,
        ),
        onPressed: copyEnabled && notice == null
            ? () {
                if (!target.isCurrent(context.read<TabsBloc>().state)) return;
                final text = getCopyableText();
                if (text.isNotEmpty) copy(text, context.l10n.responseCopied);
              }
            : null,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Copy as bug report (C5)
  // ---------------------------------------------------------------------------

  Future<void> _copyBugReport(BuildContext context) async {
    // Re-read at press time so the bundle matches what is on screen.
    final tab = context.read<TabsBloc>().state.tabs.byId(tabId);
    final response = tab?.response;
    if (tab == null || response == null) return;

    final envState = context.read<EnvironmentsBloc>().state;
    final settings = context.read<SettingsBloc>().state.settings;
    final env = ActiveEnvironmentHelper.activeEnvironment(
      envState.environments,
      settings.activeEnvironmentId,
    );
    final nodeId = tab.collectionNodeId;
    final collected = nodeId == null
        ? (variables: const <String, String>{}, secretKeys: const <String>{})
        : CollectionsTreeHelper.collectVariables(
            context.read<CollectionsBloc>().state.collections,
            nodeId,
          );

    final report = BugReportComposer.compose(
      config: tab.config,
      response: response,
      // Environment overlays collection (env wins) — same layering as send.
      variables: {...collected.variables, ...env?.variables ?? const {}},
      secretKeys: {...collected.secretKeys, ...env?.secretKeys ?? const {}},
    );
    final origin = tab.responseOrigin;
    final differentContext =
        tab.viewedHistoryEntryId != null ||
        tab.editedSinceResponse ||
        (origin != null && origin.environmentId != env?.id);
    await copyAppText(
      context,
      differentContext
          ? '> ${context.l10n.reportEditorNote}\n\n$report'
          : report,
      confirmation: context.l10n.copiedBug,
    );
  }

  // ---------------------------------------------------------------------------
  // Save to file
  // ---------------------------------------------------------------------------

  /// Writes the verbatim response body (the same text Copy uses, incl. the
  /// large-body cache) to a user-chosen file. JSON default, txt allowed.
  /// [onSaveToFile] overrides this entirely (media panel saves raw bytes).
  Future<void> _saveBody(BuildContext context) async {
    final override = onSaveToFile;
    if (override != null) {
      await override();
      return;
    }
    final text = getCopyableText();
    if (text.isEmpty) return;
    await saveJsonFileWithFeedback(
      context,
      jsonString: text,
      fileName: 'response.json',
      dialogTitle: context.l10n.saveResponseTitle,
      allowedExtensions: const ['json', 'txt'],
    );
  }

  Widget _saveButton(
    BuildContext context,
    ResponseActionTarget target,
    String? notice,
  ) {
    return IconButton(
      key: ValueKey(('save', target)),
      tooltip: _actionLabel(context.l10n.saveResponseFile, notice),
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.save_outlined, size: context.appLayout.iconSize),
      onPressed: saveEnabled && notice == null
          ? () {
              if (!target.isCurrent(context.read<TabsBloc>().state)) return;
              unawaited(_saveBody(context));
            }
          : null,
    );
  }

  // ---------------------------------------------------------------------------
  // Save as example
  // ---------------------------------------------------------------------------

  // The popup can survive a rebuild. Bind its choice to the workspace and
  // linked tab that offered it, before the user selects a menu item.
  _ResponseAction _exampleAction(BuildContext context, String nodeId) {
    final tabs = context.read<TabsBloc>();
    final id = tabId;
    final opening = tabs.state.openings[id];
    final origin = CollectionActionOrigin.capture(
      context,
      context.read<CollectionsBloc>(),
    );
    HttpRequestTabEntity? linkedTab() {
      if (tabs.isClosed || !identical(tabs.state.openings[id], opening)) {
        return null;
      }
      final tab = tabs.state.tabs.byId(id);
      return tab?.collectionNodeId == nodeId ? tab : null;
    }

    return (context) => _saveAsExample(context, origin, linkedTab);
  }

  Future<void> _saveAsExample(
    BuildContext context,
    CollectionActionOrigin origin,
    HttpRequestTabEntity? Function() linkedTab,
  ) async {
    final tab = linkedTab();
    final nodeId = tab?.collectionNodeId;
    if (!origin.current() || tab == null || nodeId == null) {
      showAppSnackBar(context, context.l10n.collectionActionChanged);
      return;
    }
    // Capture once when the prompt opens. A later response is independent
    // of the snapshot being named and does not change its destination.
    final response = tab.response;
    if (response == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final now = DateTime.now();
    final defaultName = '${response.statusCode} · ${_hhmm(now)}';

    await NamePromptDialog.show(
      context,
      title: context.l10n.saveExampleTitle,
      initialText: defaultName,
      beforeConfirm: (name) => origin.confirm(
        strings.collectionDraftConflict,
        (current, accepted) => SaveExampleToNode(
          nodeId,
          SavedExampleEntity(
            id: const Uuid().v4(),
            name: name.trim(),
            capturedAt: now,
            config: tab.config.copyWith(
              statusCode: response.statusCode,
              responseBody: response.body,
              responseHeaders: response.headers,
              durationMs: response.durationMs,
            ),
          ),
          canApply: () => current() && linkedTab() != null,
          accepted: accepted,
        ),
      ),
      onConfirm: (name) {
        showAppSnackBarVia(
          messenger,
          strings.exampleSaved(name.trim()),
          routine: true,
        );
      },
    );
  }

  static String _hhmm(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  // ---------------------------------------------------------------------------
  // Compare
  // ---------------------------------------------------------------------------

  static bool _comparable(HttpResponseEntity response) =>
      response.statusCode != 0 && response.hasCompleteBody;

  /// Saved-example targets for the tab's linked node (response captured only).
  List<CompareTarget> _exampleTargets(BuildContext context, String? nodeId) {
    if (nodeId == null) return const [];
    final collections = context.read<CollectionsBloc>().state.collections;
    final node = CollectionsTreeHelper.findNode(collections, nodeId);
    if (node == null) return const [];
    final out = <CompareTarget>[];
    for (final ex in node.examples) {
      final response = responseFromConfig(ex.config);
      if (response == null || !_comparable(response)) continue;
      out.add(
        CompareTarget(
          id: ex.id,
          source: CompareTargetSource.example,
          label: ex.name,
          subtitle: context.l10n.captured(_hhmm(ex.capturedAt)),
          response: response,
        ),
      );
    }
    return out;
  }

  /// History targets matching the tab's method + url (newest first, capped).
  List<CompareTarget> _historyTargets(
    BuildContext context,
    HttpRequestTabEntity tab,
  ) {
    final config = tab.config;
    final history = context.read<HistoryBloc>().state.history;
    final out = <CompareTarget>[];
    for (final entry in history) {
      if (tab.viewingHistorySnapshot && entry.id == tab.viewedHistoryEntryId) {
        continue;
      }
      if (entry.method != config.method || entry.url != config.url) continue;
      final response = responseFromConfig(entry);
      if (response == null || !_comparable(response)) continue;
      out.add(
        CompareTarget(
          id: entry.id,
          source: CompareTargetSource.history,
          label: '${entry.method} ${entry.url}',
          subtitle: [
            '${entry.durationMs ?? 0} ms',
            if (entry.sentAt case final sentAt?) _hhmm(sentAt.toLocal()),
          ].join(' · '),
          response: response,
        ),
      );
      if (out.length >= 20) break; // cap
    }
    return out;
  }

  /// Earlier responses from this tab's time-travel history (newest-first),
  /// excluding the currently-displayed one and metadata-only placeholders.
  List<CompareTarget> _timelineTargets(
    BuildContext context,
    HttpRequestTabEntity tab,
  ) {
    if (tab.responseHistory.isEmpty) return const [];
    // Match the timeline selection by ID. Two sends can have identical
    // bodies, headers and timings and still be distinct comparisons.
    final currentId = tab.viewedHistoryEntryId ?? tab.responseHistory.first.id;
    final out = <CompareTarget>[];
    for (final (index, entry) in tab.responseHistory.indexed) {
      if (entry.id == currentId) continue;
      final r = entry.response;
      if (!_comparable(r)) continue;
      out.add(
        CompareTarget(
          id: entry.id,
          source: CompareTargetSource.timeline,
          label: index == 0
              ? context.l10n.latest
              : context.l10n.historyIndex(index + 1),
          subtitle:
              '${r.durationMs} ms · '
              '${_hhmm(DateTime.fromMillisecondsSinceEpoch(entry.capturedAt))}',
          response: r,
        ),
      );
    }
    return out;
  }

  Future<void> _compareResponse(
    BuildContext context,
    ResponseActionTarget source,
  ) async {
    final tabs = context.read<TabsBloc>();
    final tab = tabs.state.tabs.byId(tabId);
    final visit = tabs.state.selectionRevision;
    final route = ModalRoute.of(context);
    // A tab can remain mounted offstage while the diff runs.
    bool canPresent() =>
        !tabs.isClosed &&
        (route == null || route.isCurrent) &&
        visit == tabs.state.selectionRevision &&
        source.isCurrent(tabs.state);
    final current = tab?.response;
    if (tab == null || current == null || !_comparable(current)) return;

    final examples = _exampleTargets(context, tab.collectionNodeId);
    final history = _historyTargets(context, tab);
    final timeline = _timelineTargets(context, tab);
    if (examples.isEmpty && history.isEmpty && timeline.isEmpty) return;

    final target = await showResponsiveDialog<CompareTarget>(
      context,
      handleEscape: true,
      builder: (_) => CompareTargetPicker(
        examples: examples,
        history: history,
        timeline: timeline,
      ),
    );
    if (target == null || !context.mounted || !canPresent()) return;

    final model = await ResponseDiffBuilder.build(current, target.response);
    if (!context.mounted || !canPresent()) return;

    await showResponsiveDialog<void>(
      context,
      handleEscape: true,
      builder: (_) => ResponseDiffView(
        model: model,
        leftLabel: context.l10n.thisResponse,
        rightLabel: target.label,
      ),
    );
  }

  List<PopupMenuEntry<_ResponseAction>> _items(
    BuildContext context,
    ResponseActionTarget target,
  ) {
    final state = context.read<TabsBloc>().state;
    if (!target.isCurrent(state)) return const [];
    final tab = state.tabs.byId(tabId);
    final response = tab?.response;
    if (tab == null || response == null || !_comparable(response)) {
      return const [];
    }
    // PopupMenuButton invokes the latest onSelected after a rebuild. Bind
    // the guard to each original menu entry, before that callback can change.
    _ResponseAction guard(_ResponseAction action) => (context) async {
      if (target.isCurrent(context.read<TabsBloc>().state)) {
        await action(context);
      }
    };

    final strings = context.l10n;
    final canCompare =
        _exampleTargets(context, tab.collectionNodeId).isNotEmpty ||
        _historyTargets(context, tab).isNotEmpty ||
        _timelineTargets(context, tab).isNotEmpty;
    return [
      actionMenuItem(
        context,
        guard((context) => _compareResponse(context, target)),
        strings.compareResponse,
        Icons.difference_outlined,
        key: const ValueKey('compare_response_button'),
        enabled: canCompare,
        tooltip: canCompare ? null : strings.noComparison,
      ),
      if (copyEnabled && response.bodyIssue == null)
        actionMenuItem(
          context,
          guard((context) => showJsonProjection(context, tabId)),
          strings.editorProject,
          Icons.filter_alt_outlined,
          key: const ValueKey('jsonpath_projection_button'),
        ),
      if (tab.collectionNodeId case final nodeId?)
        actionMenuItem(
          context,
          guard(_exampleAction(context, nodeId)),
          strings.saveExample,
          Icons.bookmark_add_outlined,
          key: const ValueKey('save_as_example_button'),
        ),
      actionMenuItem(
        context,
        guard(_copyBugReport),
        strings.copyBug,
        Icons.bug_report_outlined,
        key: const ValueKey('copy_bug_report_button'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final target = context.select<TabsBloc, ResponseActionTarget>(
      (bloc) => responseActionTarget(bloc.state, tabId),
    );
    final response = target.value;
    // Keep the controls in place when selecting an omitted timeline body.
    // Local diagnostics still allow copying and saving their explanation.
    final notice = omittedBodyNotice(context.l10n, response);
    // A genuinely empty result still has comparable headers and status.
    final menuNotice = response?.hasCompleteBody == true ? null : notice;
    final layout = context.appLayout;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (onFind != null) _findButton(context),
        if (onToggleWordWrap != null) _wrapToggleButton(context),
        _copyButton(context, target, notice),
        _saveButton(context, target, notice),
        if (response != null && response.statusCode != 0)
          PopupMenuButton<_ResponseAction>(
            key: const ValueKey('response_more_actions'),
            enabled: menuNotice == null,
            tooltip: _actionLabel(context.l10n.moreActions, menuNotice),
            icon: Icon(Icons.more_horiz, size: layout.iconSize),
            position: PopupMenuPosition.under,
            offset: Offset(0, layout.tabSpacing),
            menuPadding: EdgeInsets.symmetric(vertical: layout.tabSpacing),
            itemBuilder: (context) => _items(context, target),
            onSelected: (action) => unawaited(action(context)),
          ),
      ],
    );
  }
}
