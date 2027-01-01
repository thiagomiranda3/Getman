// The same Inspector and baseline controls appear on both metadata ribbons.
// Ignore comparisons that finish after a later send.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/response_diff_view.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/openapi/response_contract.dart';
import 'package:getman/core/utils/response_diff_builder.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/usecases/compare_baseline.dart';
import 'package:getman/features/tabs/presentation/widgets/response/insights_and_pages.dart';
import 'package:getman/features/tabs/presentation/widgets/response/request_inspector.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/l10n/l10n.dart';

class ResponseTools extends StatefulWidget {
  const new({required this.tab, super.key});
  final HttpRequestTabEntity tab;
  @override
  State<ResponseTools> createState() => _ResponseToolsState();
}

class _ResponseToolsState extends State<ResponseTools> {
  HttpResponseEntity? _reference;
  BaselineReport? _report;
  int _generation = 0;
  late final RequestJournal? _journal;
  bool _failed = false;
  bool _loading = false;
  late Future<void> _comparison;
  bool _reserveInspector = false;

  bool _hasInspector(HttpRequestTabEntity tab) =>
      tab.viewedHistoryEntryId == null &&
      (tab.inspection?.hops.isNotEmpty ?? false);

  @override
  void initState() {
    super.initState();
    _journal = context.read<RequestJournal?>();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(ResponseTools oldWidget) {
    super.didUpdateWidget(oldWidget);
    // TabRequestRun clears the trace as the next send starts. Keep only
    // the visibility bit here, never the trace or its headers.
    // Focus can move before the first sending frame. Keep the old space
    // through the interruption, but only for this tab and timeline entry.
    final tab = widget.tab;
    final previous = oldWidget.tab;
    _reserveInspector =
        (tab.isSending || tab.showUnsentNotice) &&
        tab.tabId == previous.tabId &&
        tab.viewedHistoryEntryId == previous.viewedHistoryEntryId &&
        (_reserveInspector || _hasInspector(previous));
    if (previous.config.id != tab.config.id ||
        previous.playground != tab.playground ||
        !identical(previous.response, tab.response) ||
        previous.isSending != tab.isSending) {
      _failed = false;
      _reference = null;
      _report = null;
      unawaited(_load());
    }
  }

  Future<void> _load() => _comparison = _readReference();

  Future<void> _readReference() async {
    final tab = widget.tab;
    final generation = ++_generation;
    final current = tab.response;
    if (_journal == null ||
        tab.isSending ||
        tab.playground != null ||
        current == null ||
        current.statusCode == 0) {
      return;
    }
    _loading = true;
    _failed = false;
    try {
      final before = await _journal.baseline(tab.config.id);
      if (!mounted || generation != _generation) return;
      final report = before == null || !canSetBaseline(current)
          ? null
          : await compute(compareBaseline, (before: before, after: current));
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _failed = false;
          _reference = before;
          _report = report;
        });
      }
    } on Object {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _update(String id, HttpResponseEntity? value) async {
    try {
      await _journal!.setBaseline(id, value);
      if (mounted) await _load();
    } on Object {
      if (mounted) showAppSnackBar(context, context.l10n.journalError);
    }
  }

  Future<void> _contract(String baseline, HttpResponseEntity response) async {
    final s = context.l10n;
    final generation = _generation;
    final media =
        response.headers.entries
            .where((h) => h.key.toLowerCase() == 'content-type')
            .firstOrNull
            ?.value ??
        '';
    try {
      final report = await compute(checkContract, (
        baseline: baseline,
        status: response.statusCode,
        media: media,
        body: response.body,
      ));
      if (!mounted || generation != _generation) return;
      await showResponsiveDialog<void>(
        context,
        handleEscape: true,
        builder: (dialog) => ResponsiveDialogScaffold(
          title: Text(s.migrationCheck),
          content: SizedBox(
            width: dialog.appLayout.dialogWidth,
            child: SingleChildScrollView(
              child: SelectableText(
                [
                  if (report.issues.isEmpty && report.unchecked.isEmpty)
                    s.migrationMatch,
                  ...report.issues,
                  if (report.unchecked.isNotEmpty) s.migrationUnchecked,
                  ...report.unchecked,
                ].join('\n'),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => dismissCurrentDialog(dialog),
              child: Text(s.close),
            ),
          ],
        ),
      );
    } on Object {
      if (mounted) showAppSnackBar(context, s.migrationUnchecked);
    }
  }

  Future<void> _details() async {
    final s = context.l10n;
    final current = widget.tab.response!;
    final id = widget.tab.config.id;
    if (_failed) unawaited(_load());
    final generation = _generation;
    final pending = _loading ? _comparison : null;
    // The status can paint before the local reference is available. Accept
    // that first click immediately, and keep Close usable during the read.
    await showResponsiveDialog<void>(
      context,
      handleEscape: true,
      builder: (dialog) => FutureBuilder<void>(
        future: pending,
        builder: (dialog, snapshot) {
          final failed = !mounted || generation != _generation || _failed;
          if (failed || snapshot.connectionState == ConnectionState.waiting) {
            return ResponsiveDialogScaffold(
              title: DialogHeading(Icons.outlined_flag, s.baselineTitle),
              content: SizedBox(
                width: dialog.appLayout.dialogWidth,
                child: failed
                    ? Text(s.journalError)
                    : const LinearProgressIndicator(),
              ),
              actions: [
                TextButton(
                  onPressed: () => dismissCurrentDialog(dialog),
                  child: Text(s.close),
                ),
              ],
            );
          }
          return _referenceDialog(dialog, current, id);
        },
      ),
    );
  }

  Widget _referenceDialog(
    BuildContext dialog,
    HttpResponseEntity current,
    String id,
  ) {
    final s = dialog.l10n;
    final before = _reference;
    final report = _report;
    final label = before == null ? s.useBaseline : s.replaceBaseline;
    String title(FieldChange kind) => switch (kind) {
      FieldChange.added => s.addedFields,
      FieldChange.removed => s.removedFields,
      FieldChange.type => s.changedTypes,
      FieldChange.value => s.changedValues,
    };
    void confirm({required bool remove}) {
      unawaited(
        ConfirmDialog.show(
          dialog,
          title: s.baselineTitle,
          message: remove ? s.deleteReference : s.baselineConfirm,
          destructive: remove || before != null,
          confirmLabel: remove ? s.removeBaseline : label,
          onConfirm: () {
            Navigator.of(dialog).pop();
            unawaited(_update(id, remove ? null : current));
          },
        ),
      );
    }

    final layout = dialog.appLayout;
    return ResponsiveDialogScaffold(
      title: DialogHeading(Icons.outlined_flag, s.baselineTitle),
      content: SizedBox(
        width: before == null ? layout.dialogWidth : layout.settingsDialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: layout.tabSpacing,
            children: [
              if (before != null) ...[
                Text(
                  '${s.baselineTitle} · ${before.statusCode} '
                  '· ${before.durationMs} ms',
                ),
                Text(
                  '${s.baselineCurrent} · ${current.statusCode} '
                  '· ${current.durationMs} ms',
                ),
              ],
              if (report != null) ...[
                Text(
                  report.changed ? s.baselineChanged : s.baselineMatch,
                  style: Theme.of(dialog).textTheme.titleMedium,
                ),
                if (report.slower) Text(s.baselineSlower),
                for (final e in report.paths.entries) ...[
                  Text(
                    title(e.key),
                    style: Theme.of(dialog).textTheme.labelLarge,
                  ),
                  SelectableText(
                    e.value.join('\n'),
                    style: TextStyle(
                      fontFamily: dialog.appTypography.codeFontFamily,
                    ),
                  ),
                ],
                TextButton(
                  onPressed: () async {
                    final model = await ResponseDiffBuilder.build(
                      before!,
                      current,
                    );
                    if (!dialog.mounted) return;
                    await showResponsiveDialog<void>(
                      dialog,
                      handleEscape: true,
                      builder: (_) => ResponseDiffView(
                        model: model,
                        leftLabel: s.baselineTitle,
                        rightLabel: s.baselineCurrent,
                      ),
                    );
                  },
                  child: Text(s.compareResponse),
                ),
              ],
              if (before == null)
                Text(
                  '${s.baselineCurrent} · ${current.statusCode} '
                  '· ${current.durationMs} ms',
                ),
              if (!canSetBaseline(current)) Text(s.baselineLimit),
            ],
          ),
        ),
      ),
      actions: [
        if (before != null)
          TextButton(
            onPressed: () => confirm(remove: true),
            child: Text(s.removeBaseline),
          ),
        TextButton(
          onPressed: () => dismissCurrentDialog(dialog),
          child: Text(s.close),
        ),
        if (canSetBaseline(current))
          FilledButton(
            onPressed: () => confirm(remove: false),
            child: Text(label),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    if (tab.response == null) return const SizedBox.shrink();
    final hasHttpResponse = tab.response!.statusCode != 0;
    final hasInspector = _hasInspector(tab);
    final s = context.l10n;
    final operation = context.select<CollectionsBloc?, String?>(
      (bloc) => bloc?.state.library.operations[tab.collectionNodeId],
    );
    final changed = _report?.changed;
    final hint = changed == null
        ? s.baselineTitle
        : changed
        ? s.baselineChanged
        : s.baselineMatch;
    return Wrap(
      children: [
        if (operation != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: s.migrationCheck,
            onPressed: tab.isSending || !hasHttpResponse
                ? null
                : () => unawaited(_contract(operation, tab.response!)),
            icon: Icon(
              Icons.fact_check_outlined,
              size: context.appLayout.iconSize,
            ),
          ),
        if (hasInspector || _reserveInspector)
          Visibility(
            visible: hasInspector || tab.isSending,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: s.inspectorTitle,
              onPressed: tab.isSending || !hasInspector
                  ? null
                  : () => unawaited(showRequestInspector(context, tab)),
              icon: Icon(Icons.manage_search, size: context.appLayout.iconSize),
            ),
          ),
        if (_journal != null && tab.responseHistory.isNotEmpty)
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: s.workInsights,
            onPressed: tab.isSending
                ? null
                : () => unawaited(showInsights(context, tab)),
            icon: Icon(Icons.insights, size: context.appLayout.iconSize),
          ),
        if (_journal != null && tab.config.method == 'GET')
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: s.workPages,
            onPressed: tab.isSending || !hasHttpResponse
                ? null
                : () => unawaited(showPages(context, tab)),
            icon: Icon(Icons.skip_next, size: context.appLayout.iconSize),
          ),
        if (_journal != null && tab.playground == null)
          IconButton(
            key: const ValueKey('response_baseline'),
            visualDensity: VisualDensity.compact,
            tooltip: hint,
            onPressed: tab.isSending || !hasHttpResponse ? null : _details,
            icon: Icon(
              _failed
                  ? Icons.error_outline
                  : changed == null
                  ? Icons.outlined_flag
                  : changed
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_outline,
              size: context.appLayout.iconSize,
              color: changed == true
                  ? Theme.of(context).colorScheme.error
                  : null,
            ),
          ),
      ],
    );
  }
}
