// Compare local checkpoints against the live editor and restore by tab ID.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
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
  const RequestTimeMachine({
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
  List<RequestRevision>? _items;
  bool _failed = false;
  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh({String? name, bool clear = false}) async {
    final current = _tab;
    if (current == null || current.playground != null) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    final repo = widget.journal;
    try {
      if (clear) await repo.clearRevisions(current.config.id);
      if (name != null) await repo.checkpoint(current.config, name: name);
      final items = await repo.revisions(current.config.id);
      if (mounted) {
        setState(() {
          _items = items;
          _failed = false;
        });
      }
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  String _date(RequestRevision version) => DateTime.fromMillisecondsSinceEpoch(
    version.capturedAt,
  ).toLocal().toString().split('.').first;
  Future<void> _compare(RequestRevision version) async {
    final tab = _tab;
    if (tab == null) return;
    final model = await ResponseDiffBuilder.build(
      _document(version.config),
      _document(tab.config),
    );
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

  Future<void> _restore(RequestRevision version) {
    final s = context.l10n;
    return ConfirmDialog.show(
      context,
      title: s.restoreVersion,
      message: s.restoreEditWarning,
      confirmLabel: s.restoreVersion,
      onConfirm: () {
        final live = _tab;
        if (live == null ||
            live.isSending ||
            live.config.id != version.config.id) {
          showAppSnackBar(context, s.journalError);
          return;
        }
        widget.bloc.add(RestoreRevision(widget.tabId, version.config));
        Navigator.of(context).pop();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final s = context.l10n;
    final items = _items;
    final events =
        <({int at, RequestRevision? revision, ResponseHistoryEntry? sent})>[
          for (final version in items ?? const <RequestRevision>[])
            (at: version.capturedAt, revision: version, sent: null),
          for (final send
              in _tab?.responseHistory ?? const <ResponseHistoryEntry>[])
            (at: send.capturedAt, revision: null, sent: send),
        ]..sort((a, b) => b.at.compareTo(a.at));
    return ResponsiveDialogScaffold(
      title: Text(s.timeMachine),
      content: SizedBox(
        width: layout.settingsDialogWidth,
        height: layout.settingsDialogHeight,
        child: ListView(
          children: [
            Text(s.versionsHint),
            SizedBox(height: layout.tabSpacing),
            FilledButton.icon(
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(s.newCheckpoint),
              onPressed: () => unawaited(
                NamePromptDialog.show(
                  context,
                  title: s.newCheckpoint,
                  onConfirm: (name) => unawaited(_refresh(name: name)),
                ),
              ),
            ),
            SizedBox(height: layout.sectionSpacing),
            if (_failed)
              Text(s.journalError)
            else if (items == null)
              const LinearProgressIndicator()
            else if (events.isEmpty)
              Text(s.emptyVersions)
            else ...[
              for (final event in events)
                if (event.sent case final sent?)
                  ListTile(
                    leading: const Icon(Icons.send_outlined),
                    title: Text(
                      '${s.workSent} · ${sent.response.statusCode} '
                      '· ${sent.response.durationMs} ms',
                    ),
                    subtitle: Text(
                      DateTime.fromMillisecondsSinceEpoch(
                        event.at,
                      ).toString().split('.').first,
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
                    contentPadding: EdgeInsets.zero,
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
                          onPressed: () async {
                            final live = _tab;
                            if (live == null) return;
                            final selected = await _chooseParts(
                              context,
                              live.config,
                              item.config,
                              playground: false,
                            );
                            if (selected == null ||
                                !context.mounted ||
                                _tab?.config != live.config) {
                              return;
                            }
                            widget.bloc.add(
                              RestoreRevision(
                                live.tabId,
                                mergeRequest(
                                  live.config,
                                  item.config,
                                  selected,
                                ),
                              ),
                            );
                            Navigator.pop(context);
                          },
                        ),
                        IconButton(
                          tooltip: s.restoreVersion,
                          icon: const Icon(Icons.restore),
                          onPressed: () => unawaited(_restore(item)),
                        ),
                      ],
                    ),
                  ),
              if (items.isNotEmpty)
                TextButton(
                  onPressed: () => unawaited(
                    ConfirmDialog.show(
                      context,
                      title: s.timeMachine,
                      message: s.clearVersions,
                      confirmLabel: s.delete,
                      onConfirm: () => unawaited(_refresh(clear: true)),
                    ),
                  ),
                  child: Text(s.clear),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.close),
        ),
      ],
    );
  }
}

Future<void> mergePlayground(BuildContext context, String tabId) async {
  final scratch = liveTab(context, tabId);
  final id = scratch?.playground?.tabId;
  if (scratch == null || id == null) return;
  final source = liveTab(context, id);
  if (source == null) return;
  final parts = await _chooseParts(
    context,
    source.config,
    scratch.config,
    playground: true,
  );
  if (parts == null || !context.mounted) return;
  if (liveTab(context, id)?.config != source.config ||
      liveTab(context, tabId)?.config != scratch.config) {
    showAppSnackBar(context, context.l10n.workInvalid);
    return;
  }
  context.read<TabsBloc>().add(ApplyPlayground(tabId, parts: parts));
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
