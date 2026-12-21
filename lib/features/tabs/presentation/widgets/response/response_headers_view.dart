// HEADERS tab: lists the current response's headers as key/value rows
// (keys uppercased at render time), with a magnifier-toggled row filter
// (ResponseRowFilterBar) matching name+value case-insensitive contains — C1
// "find everywhere" for the table modes — and a COPY ALL button sharing that
// toolbar row (C3) that copies every header as an unfiltered `Key: value`
// line in original wire casing. Gates its BlocBuilder on response identity,
// not a headers map compare, since the response is replaced wholesale on
// every send; the filter is local widget state and never widens that gate.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_theme_access.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_row_filter_bar.dart';
import 'package:getman/l10n/l10n.dart';

/// HEADERS tab: lists the response headers as key/value rows with a
/// magnifier-toggled name+value row filter and a COPY ALL toolbar button.
class ResponseHeadersView extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  /// Copies every header as a `Key: value` line (original wire casing,
  /// `\n`-joined, ALL rows regardless of the active filter) — the C3 COPY
  /// ALL payload contract.
  static Future<void> _copyAll(
    BuildContext context,
    List<MapEntry<String, String>> entries,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final text = [for (final e in entries) '${e.key}: ${e.value}'].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (messenger.mounted) showAppSnackBarVia(messenger, strings.headersCopied);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        // response is replaced wholesale on each send, so a reference check is
        // an O(1) gate — no MapEquality over headers on every state emission.
        return !identical(
          prev.tabs.byId(tabId)?.response,
          next.tabs.byId(tabId)?.response,
        );
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        final headers = tab?.response?.headers;
        if (headers == null || headers.isEmpty) {
          return PaneEmptyState(
            icon: Icons.view_list_outlined,
            title: context.l10n.noResponseHeaders,
          );
        }

        final allEntries = headers.entries.toList();
        return ResponseRowFilterBar(
          key: ValueKey(tabId),
          rows: allEntries,
          copyKey: const ValueKey('headers_copy_all_button'),
          onCopyAll: () => unawaited(_copyAll(context, allEntries)),
          matches: (e, query) =>
              e.key.toLowerCase().contains(query) ||
              e.value.toLowerCase().contains(query),
          rowBuilder: (context, e) => context.appComponents.dataRow(
            context,
            label: e.key.toUpperCase(),
            value: e.value,
          ),
        );
      },
    );
  }
}
