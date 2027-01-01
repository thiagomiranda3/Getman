// HEADERS tab: lists the current response's headers as key/value rows
// (keys uppercased at render time), with a magnifier-toggled row filter
// (ResponseRowFilterBar) matching name+value case-insensitive contains — C1
// "find everywhere" for the table modes — and a COPY ALL button sharing that
// toolbar row (C3) that copies every header as an unfiltered `Key: value`
// line in original wire casing. Selects the displayed response by identity,
// not a headers map compare, since the response is replaced wholesale on
// every send; the filter is local widget state and never widens that gate.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_theme_access.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_row_filter_bar.dart';
import 'package:getman/l10n/l10n.dart';

/// HEADERS tab: lists the response headers as key/value rows with a
/// magnifier-toggled name+value row filter and a COPY ALL toolbar button.
class ResponseHeadersView extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<TabsBloc, TabsState, ResponseActionTarget>(
      selector: (state) => responseActionTarget(state, tabId),
      builder: (context, target) {
        final headers = target.value?.headers;
        if (headers == null || headers.isEmpty) {
          return PaneEmptyState(
            icon: Icons.view_list_outlined,
            title: context.l10n.noResponseHeaders,
          );
        }

        final allEntries = headers.entries.toList();
        return ResponseRowFilterBar(
          key: ValueKey((tabId, target.opening)),
          target: target,
          position: ResponseReadingPosition.of(target)?.headers,
          rows: allEntries,
          copyKey: const ValueKey('headers_copy_all_button'),
          copiedLabel: context.l10n.headersCopied,
          copyLine: (entry) => '${entry.key}: ${entry.value}',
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
