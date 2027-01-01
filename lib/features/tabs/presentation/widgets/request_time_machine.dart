// Compare local checkpoints against the live editor and restore by tab ID.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/response_diff_view.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/response_diff_builder.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';

(HttpResponseEntity, HttpResponseEntity) _documents(
  (HttpRequestConfigEntity, HttpRequestConfigEntity) configs,
) => (_document(configs.$1), _document(configs.$2));

HttpResponseEntity _document(HttpRequestConfigEntity c) => HttpResponseEntity(
  statusCode: 0,
  durationMs: 0,
  headers: const {},
  body: jsonEncode({
    'kind': c.kind.label,
    'method': c.method,
    'url': c.url,
    'disabledParams': [
      for (final p in c.disabledParams) [p.rowIndex, p.key, p.value],
    ],
    'headers': c.headers,
    'disabledHeaders': c.disabledHeaderKeys.toList(),
    'auth': c.auth,
    'bodyType': c.bodyType.wire,
    'body': c.body.split('\n'),
    'file': c.bodyFilePath,
    'form': [
      for (final f in c.formFields)
        [f.name, f.value, f.isFile, f.filePath, f.contentType],
    ],
    'graphqlVariables': c.graphqlVariables,
    'preRequest': c.scripts.preRequest.split('\n'),
    'postResponse': c.scripts.postResponse.split('\n'),
    'preEnabled': c.scripts.preRequestEnabled,
    'postEnabled': c.scripts.postResponseEnabled,
    'apiVersion': c.scripts.apiVersion,
  }),
);

class RequestTimeMachine extends StatefulWidget {
  const new({
    required this.journal,
    required this.bloc,
    required this.tabId,
    super.key,
  });
  final RequestJournal journal;
  final TabsBloc bloc;
  final String tabId;
  static Future<void> show(BuildContext context, String id) {
    final journal = context.read<RequestJournal>();
    final tabs = context.read<TabsBloc>();
    return showResponsiveDialog<void>(
      context,
      builder: (_) =>
          RequestTimeMachine(journal: journal, bloc: tabs, tabId: id),
    );
  }

  @override
  State<RequestTimeMachine> createState() => _RequestTimeMachineState();
}

class _RequestTimeMachineState extends State<RequestTimeMachine> {
  HttpRequestTabEntity? get _tab =>
      widget.bloc.state.panels.expand((p) => p.tabs).byId(widget.tabId);
  RevisionSnapshot? _snapshot;
  bool _changed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  HttpRequestTabEntity? get _owner {
    final tab = _tab;
    return tab?.playground == null ? tab : null;
  }

  bool _matches(RevisionReceipt shown) =>
      _snapshot?.receipt == shown && _owner?.config.id == shown.configId;

  Future<void> _confirmClear(RevisionReceipt shown) async {
    if (!mounted || _busy || ModalRoute.of(context)?.isCurrent != true) return;
    if (!_matches(shown)) {
      await _refresh(changed: true);
      return;
    }
    final s = context.l10n;
    var confirmed = false;
    await ConfirmDialog.show(
      context,
      title: s.timeMachine,
      message: s.clearVersions,
      confirmLabel: s.delete,
      onConfirm: () => confirmed = true,
    );
    if (!confirmed || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await _refresh(clear: shown);
  }

  Future<void> _refresh({
    String? name,
    RevisionReceipt? clear,
    bool changed = false,
  }) async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    final repo = widget.journal;
    RevisionSnapshot? next;
    var stale = changed;
    try {
      if (clear != null) {
        stale = !_matches(clear) || !await repo.clearRevisions(clear);
      } else if (name != null) {
        final tab = _owner;
        if (tab != null) await repo.checkpoint(tab.config, name: name);
      }
      // A read can finish after a replacement too. Never pair its versions
      // with another request, even when the editor reuses the same tab ID.
      while (mounted) {
        final id = _owner?.config.id;
        if (id == null) break;
        final snapshot = await repo.revisionSnapshot(id);
        if (!mounted) return;
        if (_owner?.config.id != id) continue;
        next = snapshot;
        break;
      }
    } on Object {
      next = null;
    }
    if (!mounted) return;
    setState(() {
      _snapshot = next;
      _changed = stale;
      _restoreConflict = false;
      _busy = false;
    });
  }

  bool _restoreConflict = false;

  Future<void> _applyVersion(
    OpenTabRevision target,
    HttpRequestConfigEntity config,
  ) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final restored = await widget.bloc.restoreRevision(target, config);
    if (!mounted) return;
    if (restored) {
      dismissCurrentDialog(context);
    } else {
      setState(() => _restoreConflict = true);
    }
  }

  String _date(RequestRevision version) =>
      DateTime.fromMillisecondsSinceEpoch(version.capturedAt)
          .toLocal()
          .toString()
          .split('.')
          .first;
  Future<void> _compare(RequestRevision version) async {
    final tab = _tab;
    if (tab == null) return;
    final (left, right) = await compute(_documents, (
      version.config,
      tab.config,
    ), debugLabel: 'journal.documents');
    if (!mounted) return;
    final model = await ResponseDiffBuilder.build(left, right);
    if (!mounted) return;
    await showResponsiveDialog<void>(
      context,
      builder: (context) => ResponseDiffView(
        model: model,
        requestVersions: true,
        leftLabel: version.name ?? _date(version),
        rightLabel: context.l10n.currentEdit,
      ),
    );
  }

  Future<void> _restore(RequestRevision version) async {
    final tab = _tab;
    if (tab == null) {
      setState(() => _restoreConflict = true);
      return;
    }
    final target = widget.bloc.openRevision(tab);
    final s = context.l10n;
    await ConfirmDialog.show(
      context,
      title: s.restoreVersion,
      message: s.restoreEditWarning,
      confirmLabel: s.restoreVersion,
      onConfirm: () => unawaited(_applyVersion(target, version.config)),
    );
  }

  Future<void> _selectParts(RequestRevision version) async {
    final tab = _tab;
    if (tab == null) {
      setState(() => _restoreConflict = true);
      return;
    }
    final target = widget.bloc.openRevision(tab);
    final selected = await _chooseParts(
      context,
      tab.config,
      version.config,
      playground: false,
    );
    if (selected != null) {
      await _applyVersion(
        target,
        mergeRequest(tab.config, version.config, selected),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final snapshot = _snapshot;
    final events =
        <({int at, RequestRevision? revision, ResponseHistoryEntry? sent})>[
          for (final version in snapshot?.items ?? const <RequestRevision>[])
            (at: version.capturedAt, revision: version, sent: null),
          for (final send
              in _tab?.responseHistory ?? const <ResponseHistoryEntry>[])
            (at: send.capturedAt, revision: null, sent: send),
        ]..sort((a, b) => b.at.compareTo(a.at));
    final dialog = ToolDialog(
      s.timeMachine,
      [
        if (_changed) Text(s.versionsChanged),
        Text(s.versionsHint),
        if (_restoreConflict)
          Semantics(liveRegion: true, child: Text(s.draftChanged)),
        if (snapshot == null) ...[
          if (_busy)
            const LinearProgressIndicator()
          else if (!_changed || _owner != null)
            Text(s.journalError),
        ] else if (events.isEmpty)
          Text(s.emptyVersions)
        else ...[
          for (final event in events)
            if (event.sent case final sent?)
              ListTile(
                leading: const Icon(Icons.send_outlined),
                title: Text(
                  '${s.workSent} · ${s.statusWithTime(sent.response)}',
                ),
                subtitle: Text(
                  DateTime.fromMillisecondsSinceEpoch(event.at)
                      .toString()
                      .split('.')
                      .first,
                ),
                onTap: () {
                  widget.bloc.add(
                    ViewResponseHistoryEntry(
                      tabId: widget.tabId,
                      entryId: sent.id,
                    ),
                  );
                  Navigator.pop(context);
                },
              )
            else if (event.revision case final item?)
              ListTile(
                leading: Icon(
                  item.name == null
                      ? Icons.edit_outlined
                      : Icons.bookmark_outline,
                ),
                title: Text(
                  item.name ?? s.autoSnapshot,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${_date(item)}\n${item.config.method} '
                  '${item.config.url.split('?').first}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => unawaited(_compare(item)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: s.workParts,
                      icon: const Icon(Icons.tune),
                      onPressed: () => unawaited(_selectParts(item)),
                    ),
                    IconButton(
                      tooltip: s.restoreVersion,
                      icon: const Icon(Icons.restore),
                      onPressed: () => unawaited(_restore(item)),
                    ),
                  ],
                ),
              ),
          if (snapshot.items.isNotEmpty)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => unawaited(_confirmClear(snapshot.receipt)),
              child: Text(s.clear),
            ),
        ],
      ],
      icon: Icons.history,
      actions: [
        FilledButton.icon(
          icon: const Icon(Icons.bookmark_add_outlined),
          label: Text(s.newCheckpoint),
          onPressed: _busy || _owner == null
              ? null
              : () => unawaited(
                  NamePromptDialog.show(
                    context,
                    title: s.newCheckpoint,
                    onConfirm: (name) => unawaited(_refresh(name: name)),
                  ),
                ),
        ),
      ],
    );
    // Clear is at the bottom of a potentially long list. Start review at the
    // explanation and newest entries after a stale confirmation.
    return _changed
        ? KeyedSubtree(key: ValueKey(snapshot?.receipt), child: dialog)
        : dialog;
  }
}

Future<void> mergePlayground(BuildContext context, String tabId) async {
  final bloc = context.read<TabsBloc>();
  final review = bloc.reviewPlayground(tabId);
  final message = context.l10n.draftChanged;
  if (review == null) {
    showAppSnackBar(context, message);
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final parts = await _chooseParts(
    context,
    liveTab(context, review.source.tabId)!.config,
    liveTab(context, tabId)!.config,
    playground: true,
  );
  if (parts == null) return;
  if (!await bloc.applyPlayground(review, parts: parts)) {
    showAppSnackBarVia(messenger, message);
  }
}

Future<Set<RequestPart>?> _chooseParts(
  BuildContext context,
  HttpRequestConfigEntity current,
  HttpRequestConfigEntity incoming, {
  required bool playground,
}) {
  final s = context.l10n;
  final all = changedParts(current, incoming);
  final parts = {...all};
  final labels = {
    RequestPart.address: s.workAddress,
    RequestPart.params: s.params,
    RequestPart.headers: s.headers,
    RequestPart.body: s.body,
    RequestPart.auth: s.auth,
    RequestPart.pre: s.preRequest,
    RequestPart.post: s.postResponse,
  };
  return showResponsiveDialog<Set<RequestPart>>(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => ToolDialog(
        playground ? s.workMerge : s.workParts,
        [
          Text(playground ? s.applyOriginalConfirm : s.restoreEditWarning),
          if (all.isEmpty) Text(s.workNothing),
          for (final part in all)
            CheckboxListTile(
              title: Text(labels[part]!),
              value: parts.contains(part),
              onChanged: (v) => update(() {
                if (v!) {
                  parts.add(part);
                } else {
                  parts.remove(part);
                }
              }),
            ),
          TextButton.icon(
            icon: const Icon(Icons.difference_outlined),
            label: Text(s.versionDiff),
            onPressed: parts.isEmpty
                ? null
                : () async {
                    final model = await ResponseDiffBuilder.build(
                      _document(current),
                      _document(mergeRequest(current, incoming, parts)),
                    );
                    if (!ctx.mounted) return;
                    await showResponsiveDialog<void>(
                      ctx,
                      builder: (_) => ResponseDiffView(
                        model: model,
                        requestVersions: true,
                        leftLabel: s.currentEdit,
                        rightLabel: playground ? s.playground : s.timeMachine,
                      ),
                    );
                  },
          ),
        ],
        icon: playground ? Icons.merge : Icons.tune,
        actions: [
          FilledButton(
            onPressed: parts.isEmpty ? null : () => Navigator.pop(ctx, parts),
            child: Text(playground ? s.applyOriginal : s.restoreVersion),
          ),
        ],
      ),
    ),
  );
}
