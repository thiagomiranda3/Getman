// Manual preflight and the single guard shared by Send, Enter and shortcuts.
// Validate raw templates against the same variable snapshot as the send.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/folder_chain.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/request_variable_resolver.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

FolderChain currentFolders(BuildContext context, HttpRequestTabEntity tab) =>
    CollectionsTreeHelper.folderChain(
      context.read<CollectionsBloc>().state.collections,
      tab.variableNodeId,
    );

Map<String, String> currentVariables(
  BuildContext ctx,
  HttpRequestTabEntity tab,
) => RequestVariableResolver.variablesFor(
  environments: ctx.read<EnvironmentsBloc>().state.environments,
  activeEnvironmentId: ctx
      .read<SettingsBloc>()
      .state
      .settings
      .activeEnvironmentId,
  collections: ctx.read<CollectionsBloc>().state.collections,
  collectionNodeId: tab.variableNodeId,
);

/// All interactive sends validate the same snapshot that will be sent.
void dispatchPreflight(BuildContext context, String tabId) {
  final tab = liveTab(context, tabId);
  if (tab == null || tab.isSending || tab.config.kind != RequestKind.http) {
    return;
  }
  final settings = context.read<SettingsBloc>().state.settings;
  final event = SendRequest(
    tabId: tabId,
    variables: RequestVariableResolver.snapshotFor(
      environments: context.read<EnvironmentsBloc>().state.environments,
      activeEnvironmentId: settings.activeEnvironmentId,
      collections: context.read<CollectionsBloc>().state.collections,
      collectionNodeId: tab.variableNodeId,
    ),
    responseHistoryLimit: settings.responseHistoryLimit,
    saveLargeResponsesInHistory: settings.saveLargeResponsesInHistory,
  );
  unawaited(showPreflight(context, tab, event: event));
}

// A short template can expand into a very large document. Include headers,
// form fields and GraphQL variables, even when the raw body is empty.
bool _needsWorker(Preflight input) {
  var size = 0;
  for (final text in requestStrings(input.request, active: true)) {
    size += text.length;
    if (size >= 64 * 1024 || text.contains('{{')) return true;
  }
  return false;
}

Future<void> showPreflight(
  BuildContext ctx,
  HttpRequestTabEntity tab, {
  SendRequest? event,
}) async {
  final c = tab.config;
  if (c.kind != RequestKind.http) return;
  final folders = event?.variables?.folders ?? currentFolders(ctx, tab);
  final input = (
    request: folders.apply(c),
    variables:
        event?.variables?.resolved ??
        event?.envVars ??
        currentVariables(ctx, tab),
  );
  final issues = _needsWorker(input)
      ? await compute(checkRequest, input, debugLabel: 'send.preflight')
      : checkRequest(input);
  if (!ctx.mounted) return;
  final s = ctx.l10n;
  void send() {
    final live = liveTab(ctx, tab.tabId);
    if (live == null ||
        live.isSending ||
        live.config != c ||
        event == null ||
        currentFolders(ctx, live) != folders) {
      return;
    }
    ctx.read<TabsBloc>().add(event);
  }

  if (event != null && issues.isEmpty) {
    send();
    return;
  }
  String label(CheckIssue key) => switch (key) {
    CheckIssue.url => s.workBadUrl,
    CheckIssue.variable => s.workMissing,
    CheckIssue.header => s.workHeader,
    CheckIssue.json => s.workJson,
    CheckIssue.body => s.workBody,
  };
  await showResponsiveDialog<void>(
    ctx,
    builder: (dialog) => ResponsiveDialogScaffold(
      title: DialogHeading(Icons.fact_check_outlined, s.workCheck),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (issues.isEmpty) Text(s.workReady),
            for (final e in issues.entries)
              ListTile(
                leading: const Icon(Icons.warning_amber),
                title: Text(label(e.key)),
                subtitle: e.value.first.isEmpty
                    ? null
                    : Text(e.value.take(12).join(', ')),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(event == null ? s.close : s.cancel),
        ),
        if (event != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(dialog);
              send();
            },
            child: Text(s.workAnyway),
          ),
      ],
    ),
  );
}
