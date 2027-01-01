// Manual preflight and the single guard shared by Send, Enter and shortcuts.
// Validate raw templates against the same variable snapshot as the send.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/folder_chain.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/request_variable_resolver.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/logic/request_validation.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart'
    show RequestDraft;
import 'package:getman/features/tabs/presentation/widgets/request_input.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';

FolderChain currentFolders(BuildContext context, HttpRequestTabEntity tab) =>
    CollectionsTreeHelper.folderChain(
      context.read<CollectionsBloc>().state.collections,
      tab.variableNodeId,
    );

Map<String, String> currentVariables(
  BuildContext ctx,
  HttpRequestTabEntity tab,
) => currentVariablesForNode(ctx, tab.variableNodeId);

Map<String, String> currentVariablesForNode(BuildContext ctx, String? nodeId) =>
    RequestVariableResolver.variablesFor(
      environments: ctx.read<EnvironmentsBloc>().state.environments,
      activeEnvironmentId: ctx
          .read<SettingsBloc>()
          .state
          .settings
          .activeEnvironmentId,
      collections: ctx.read<CollectionsBloc>().state.collections,
      collectionNodeId: nodeId,
    );

/// Shared by all interactive send paths. Keep the check and explicit approval
/// bound to this configuration, even if a later edit is queued in TabsBloc.
void dispatchPreflight(BuildContext context, String tabId) {
  final tab = context.read<TabsBloc>().state.activeTab;
  if (tab == null || tab.tabId != tabId || tab.isSending) return;
  unawaited(showPreflight(context, tab, send: true));
}

// Keep the gesture-specific prompt out of this comparison. Two presses on
// the same draft must still share one check, even when a worker is involved.
typedef _Snapshot = ({
  HttpRequestConfigEntity config,
  RequestDraft? draft,
  ScriptVariableSnapshot variables,
  int responseHistoryLimit,
  bool saveLargeResponsesInHistory,
  String panelId,
  String? sourceId,
  String? executionId,
  String? environmentId,
});

_Snapshot? _snapshot(BuildContext context, String tabId, {required bool send}) {
  final state = context.read<TabsBloc>().state;
  final tab = state.activeTab;
  if (tab == null ||
      tab.tabId != tabId ||
      tab.config.kind != RequestKind.http ||
      send && tab.isSending) {
    return null;
  }
  final settings = context.read<SettingsBloc>().state.settings;
  return (
    panelId: state.activePanelId,
    sourceId: tab.variableNodeId,
    executionId: tab.executionId,
    environmentId: settings.activeEnvironmentId,
    config: tab.config,
    draft: state.activeDraft,
    variables: RequestVariableResolver.snapshotFor(
      environments: context.read<EnvironmentsBloc>().state.environments,
      activeEnvironmentId: settings.activeEnvironmentId,
      collections: context.read<CollectionsBloc>().state.collections,
      collectionNodeId: tab.variableNodeId,
    ),
    responseHistoryLimit: settings.responseHistoryLimit,
    saveLargeResponsesInHistory: settings.saveLargeResponsesInHistory,
  );
}

// One short-lived check per tab. Repeating a shortcut cannot stack
// confirmations or start a second worker. A newer edit can supersede a check.
final _pending = Expando<Map<String, _Attempt>>();

class _Attempt {
  new(this.snapshot, this.ownsEditor, {required this.send});
  final _Snapshot snapshot;
  final bool Function() ownsEditor;
  final bool send;
  bool reviewing = false;
  bool leftTab = false;

  bool covers(_Snapshot next, {required bool sending}) =>
      reviewing ||
      (!leftTab && ownsEditor() && snapshot == next && (send || !sending));
}

// A short template can expand into a very large document. Include headers,
// form fields and GraphQL variables, even when the raw body is empty.
Future<RequestWarnings> _validate(_Snapshot request) async {
  final snapshot = request.variables;
  final config = request.config;
  final effective = snapshot.folders.apply(config);
  final input = (
    request: effective,
    variables: snapshot.resolved,
    inheritedHeaders: effective.headers.length - config.headers.length,
  );
  var size = 0;
  for (final text in requestStrings(effective, active: true)) {
    size += text.length;
    if (size >= 64 * 1024 || text.contains('{{')) {
      return await compute(
        checkRequestFields,
        input,
        debugLabel: 'send.preflight',
      );
    }
  }
  return checkRequestFields(input);
}

Future<void> showPreflight(
  BuildContext ctx,
  HttpRequestTabEntity tab, {
  bool send = false,
}) async {
  // An action picked in the command palette can arrive before focus has
  // returned to the editor. Settle that transition before binding input.
  FocusManager.instance.applyFocusChangesIfNeeded();
  if (!ctx.mounted) return;
  final tabs = ctx.read<TabsBloc>();
  String? clipboardNotice(AppLocalizations strings) {
    if (!send) return null;
    final edit = pendingRequestEdit(tabs, tab.tabId);
    if (edit == null) return null;
    return edit.cut ? strings.cutPending : strings.pastePending;
  }

  if (clipboardNotice(ctx.l10n) case final message?) {
    showAppSnackBar(ctx, message, routine: true);
    return;
  }
  final snapshot = _snapshot(ctx, tab.tabId, send: send);
  if (snapshot == null) return;
  final pending = _pending[tabs] ??= {};
  if (pending[tab.tabId]?.covers(snapshot, sending: send) ?? false) return;
  final attempt = _Attempt(
    snapshot,
    QuickSwitcher.watchEditor(tabs),
    send: send,
  );
  pending[tab.tabId] = attempt;
  final messenger = ScaffoldMessenger.maybeOf(ctx);
  // Manual preflight can originate in the mobile drawer. Keep that context
  // alive during worker validation, then uncover the editor or status notice.
  final scaffold = Scaffold.maybeOf(ctx);
  final closeDrawer = scaffold?.isDrawerOpen == true
      ? scaffold?.closeDrawer
      : null;
  final s = ctx.l10n;
  final owner = ModalRoute.of(ctx);
  final originalFocus = FocusManager.instance.primaryFocus;
  final prompt = send
      ? promptForRequest(
          tabId: tab.tabId,
          tabs: tabs,
          settings: ctx.read<SettingsBloc>(),
          navigator: Navigator.maybeOf(ctx, rootNavigator: true),
        )
      : null;
  void notice(String message, {bool routine = false}) {
    if (ctx.mounted) {
      closeDrawer?.call();
      showAppSnackBar(ctx, message, routine: routine);
    } else if (messenger != null && messenger.mounted) {
      showAppSnackBarVia(messenger, message, routine: routine);
    }
  }

  bool current() {
    if (pending[tab.tabId] != attempt) return false;
    // A clipboard edit can start while the worker checks the old draft.
    if (clipboardNotice(s) case final message?) {
      notice(message, routine: true);
      return false;
    }
    if (attempt.leftTab ||
        !ctx.mounted ||
        !identical(ctx.read<TabsBloc>(), tabs) ||
        tabs.isClosed ||
        _snapshot(ctx, tab.tabId, send: send) != snapshot) {
      notice(send ? s.workNotSent : s.workCheckChanged);
      return false;
    }
    return true;
  }

  // The final snapshot alone cannot detect switching away and back while a
  // worker is running. A new send on either tab remains independent.
  final focus = tabs.stream.listen((state) {
    if (state.activeTab?.tabId != tab.tabId ||
        state.activePanelId != snapshot.panelId) {
      attempt.leftTab = true;
    }
  });
  try {
    final RequestWarnings warnings;
    try {
      warnings = await _validate(snapshot);
    } on Exception {
      if (current()) notice(s.workCheckFailed);
      return;
    }
    if (!current() || !ctx.mounted) return;
    if (warnings.isNotEmpty) {
      if (!attempt.ownsEditor()) return;
      // A worker can finish after the user has opened a different dialog
      // or moved into another field. Never put Send anyway under their keys.
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final focus = FocusManager.instance.primaryFocus;
      if (owner?.isCurrent == false ||
          (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
          (focus != originalFocus && isEditorFocus(focus))) {
        notice(send ? s.workReviewInterrupted : s.workManualReviewInterrupted);
        return;
      }
      attempt.reviewing = true;
      final result = await _review(ctx, warnings, send: send);
      if (result == null || !current() || !ctx.mounted) return;
      final target = result.target;
      if (target != null) {
        closeDrawer?.call();
        _reveal(ctx, tab.tabId, target);
        return;
      }
    }
    if (send) {
      tabs.add(
        SendRequest(
          tabId: tab.tabId,
          approvedConfig: snapshot.config,
          approvedDraft: snapshot.draft,
          variables: snapshot.variables,
          responseHistoryLimit: snapshot.responseHistoryLimit,
          saveLargeResponsesInHistory: snapshot.saveLargeResponsesInHistory,
          // Explicit approval starts its own interaction. Let the pipeline
          // bind that one after the warning dialog closes.
          prompt: attempt.reviewing ? null : prompt,
        ),
      );
    } else {
      notice(s.workReady, routine: true);
    }
  } finally {
    if (pending[tab.tabId] == attempt) pending.remove(tab.tabId);
    await focus.cancel();
  }
}

void _reveal(BuildContext context, String tabId, CheckField field) {
  final section = switch (field) {
    CheckField.url => null,
    CheckField.params => 0,
    CheckField.auth => 1,
    CheckField.headers || CheckField.inheritedHeaders => 2,
    CheckField.body ||
    CheckField.query ||
    CheckField.variables ||
    CheckField.form => 3,
  };
  if (section == null) {
    context.read<UrlFocusRegistry>().focus(tabId);
  } else {
    context.read<RequestSectionIndex>().openSection(tabId, section);
  }
}

// A null result means cancellation. Only the explicit approval button returns
// a result without an editor target.
typedef _ReviewChoice = ({CheckField? target});

Future<_ReviewChoice?> _review(
  BuildContext ctx,
  RequestWarnings warnings, {
  required bool send,
}) => showResponsiveDialog<_ReviewChoice>(
  ctx,
  handleEscape: true,
  builder: (dialog) {
    final s = dialog.l10n;
    void choose([CheckField? target]) {
      if (ModalRoute.of(dialog)?.isCurrent == true) {
        Navigator.pop<_ReviewChoice>(dialog, (target: target));
      }
    }

    return ResponsiveDialogScaffold(
      title: DialogHeading(Icons.fact_check_outlined, s.workCheck),
      content: DialogList([
        for (final entry in warnings.entries)
          ListTile(
            leading: const Icon(Icons.warning_amber),
            trailing: const Icon(Icons.chevron_right),
            title: Text(_fieldLabel(s, entry.key)),
            subtitle: _details(s, entry.value),
            onTap: () => choose(entry.key),
          ),
      ]),
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(dialog),
          child: Text(send ? s.cancel : s.close),
        ),
        if (send) FilledButton(onPressed: choose, child: Text(s.workAnyway)),
      ],
    );
  },
);

String _fieldLabel(AppLocalizations s, CheckField field) => switch (field) {
  CheckField.url => 'URL',
  CheckField.params => s.params,
  CheckField.auth => s.auth,
  CheckField.headers => s.headers,
  CheckField.inheritedHeaders => s.folderHeaders,
  CheckField.body => s.body,
  CheckField.query => s.query,
  CheckField.variables => s.variablesJson,
  CheckField.form => s.form,
};

Widget _details(AppLocalizations s, FieldWarnings field) {
  String label(CheckReason issue) => switch (issue) {
    CheckReason.url => s.workBadUrl,
    CheckReason.variable => s.workMissing,
    CheckReason.header => s.workHeader,
    CheckReason.duplicateHeader => s.workDuplicateHeader,
    CheckReason.headerValue => s.workHeaderValue,
    CheckReason.literalHeader => s.workLiteralHeader,
    CheckReason.json => s.workJson(
      field.position!.column,
      field.position!.line,
    ),
    CheckReason.jsonValue => s.workJsonValue,
    CheckReason.object => s.workObject,
    CheckReason.emptyQuery => s.workQuery,
    CheckReason.file => s.workFile,
    CheckReason.contentType => s.workBody,
  };
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final issue in field.issues) ...[
        Text(label(issue)),
        if (issue == CheckReason.variable && field.variables.isNotEmpty)
          Text(field.variables.join(', ')),
      ],
      if (field.rows.isNotEmpty)
        Text(
          s.workRows(
            field.rows.length,
            (field.rows.toList()..sort()).join(', '),
          ),
        ),
    ],
  );
}
