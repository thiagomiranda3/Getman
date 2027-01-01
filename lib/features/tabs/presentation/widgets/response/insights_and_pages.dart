// Page links create reviewable GET tabs. No automatic network activity.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/logic/response_analysis.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showInsights(
  BuildContext context,
  HttpRequestTabEntity tab,
) async {
  final s = context.l10n;
  final history = tab.responseHistory;
  final entries = history.isEmpty && tab.response != null
      ? [ResponseHistoryEntry(id: '', response: tab.response!, capturedAt: 0)]
      : history;
  final list = await compute(responseSamples, entries);
  final failures = entries.length - list.length;
  if (!context.mounted) return;
  String stamp(int value) => value == 0
      ? ''
      : DateTime.fromMillisecondsSinceEpoch(value).toString().split('.').first;
  final statuses = <int, int>{};
  for (final item in list) {
    statuses.update(item.status, (n) => n + 1, ifAbsent: () => 1);
  }
  final peakTime = list.fold(1, (v, e) => v > e.time ? v : e.time);
  final peakSize = list.fold(1, (v, e) => max(v, e.bytes ?? 0));
  final mean = list.isEmpty
      ? 0
      : (list.fold(0, (v, e) => v + e.time) / list.length).round();
  await showResponsiveDialog<void>(
    context,
    handleEscape: true,
    builder: (ctx) => ToolDialog(s.workInsights, [
      if (failures > 0) Text('${s.noHttp} · $failures'),
      if (entries.isEmpty) Text(s.workNoData),
      if (list.isNotEmpty) ...[
        Text(
          '${s.workMean} · $mean ms    Max · $peakTime ms',
          style: Theme.of(ctx).textTheme.titleMedium,
        ),
        for (final e in statuses.entries)
          _Measure(
            '${s.status} ${e.key} · ${e.value}/${list.length}',
            e.value / list.length,
          ),
        Text(s.workInspectHistory, style: Theme.of(ctx).textTheme.titleSmall),
        for (final item in list) ...[
          Text(
            '${item.status}   ${stamp(item.at)}',
            style: Theme.of(ctx).textTheme.labelLarge,
          ),
          _Measure('${s.time} · ${item.time} ms', item.time / peakTime),
          if (item.bytes case final bytes?)
            _Measure(
              '${s.size} · ${formatBytes(bytes)}',
              bytes / peakSize,
              color: Theme.of(ctx).colorScheme.secondary,
            )
          else
            Text('${s.size} · —'),
          if (item != list.last) Divider(height: ctx.appLayout.tabSpacing),
        ],
      ],
    ], icon: Icons.insights),
  );
}

class _Measure extends StatelessWidget {
  const new(this.label, this.value, {this.color});
  final String label;
  final double value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: context.appLayout.tabSpacing,
    children: [
      Text(label),
      LinearProgressIndicator(value: value, color: color),
    ],
  );
}

Future<void> showPages(BuildContext context, HttpRequestTabEntity tab) async {
  final s = context.l10n;
  final live = liveTab(context, tab.tabId) ?? tab;
  final r = live.response;
  final base = withHttpScheme(
    EnvironmentResolver.resolve(
      live.config.url,
      currentVariables(context, live),
    ),
  );
  final sent = live.viewedHistoryEntryId == null
      ? live.inspection?.hops.lastOrNull
      : null;
  final origin = Uri.tryParse(base);
  final endpoint = Uri.tryParse(sent?.url ?? base);
  final compatible =
      origin != null &&
      endpoint != null &&
      origin.scheme == endpoint.scheme &&
      origin.host == endpoint.host &&
      origin.port == endpoint.port;
  final links = r == null || !compatible || live.config.method != 'GET'
      ? <PageDirection, String>{}
      : await compute(pageLinks, (url: sent?.url ?? base, response: r));
  if (!context.mounted) return;
  await showResponsiveDialog<void>(
    context,
    handleEscape: true,
    builder: (ctx) => ToolDialog(s.workPages, [
      Text(links.isEmpty ? s.workNoPages : s.workPageHint),
      for (final e in links.entries)
        ListTile(
          leading: Icon(
            e.key == PageDirection.next
                ? Icons.navigate_next
                : Icons.navigate_before,
          ),
          title: Text(e.key == PageDirection.next ? s.workNext : s.workPrev),
          subtitle: Text(Uri.parse(e.value).path),
          onTap: () {
            final uri = Uri.parse(e.value);
            if (liveTab(context, live.tabId)?.config != live.config) return;
            final raw = live.config.url;
            final template = raw.split(RegExp('[?#]')).first;
            final keep = Uri.parse(base).path == uri.path;
            final address = keep
                ? template + (uri.hasQuery ? '?${uri.query}' : '')
                : e.value;
            context.read<TabsBloc>().add(
              StartPlayground(tab.tabId, pageUrl: address),
            );
            Navigator.pop(ctx);
          },
        ),
    ], icon: Icons.skip_next),
  );
}
