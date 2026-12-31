// HEADERS and COOKIES share a table whose filter lives exactly as long as
// its field. Removing the table on an empty response drops both together.
// The caller supplies the original rows for COPY ALL, even while filtering.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/l10n/l10n.dart';

class ResponseRowFilterBar<T> extends StatefulWidget {
  const new({
    required this.rows,
    required this.matches,
    required this.rowBuilder,
    required this.copyKey,
    required this.copyLine,
    required this.copiedLabel,
    super.key,
  });

  final List<T> rows;
  final bool Function(T row, String query) matches;
  final Widget Function(BuildContext context, T row) rowBuilder;
  final Key copyKey;
  final String Function(T row) copyLine;
  final String copiedLabel;

  @override
  State<ResponseRowFilterBar<T>> createState() =>
      _ResponseRowFilterBarState<T>();
}

class _ResponseRowFilterBarState<T> extends State<ResponseRowFilterBar<T>> {
  // A null query means the field is closed.
  String? _query;

  void _toggle() => setState(() => _query = _query == null ? '' : null);

  void _change(String raw) {
    final query = raw.trim().toLowerCase();
    if (query != _query) setState(() => _query = query);
  }

  @override
  Widget build(BuildContext context) {
    final query = _query ?? '';
    final rows = query.isEmpty
        ? widget.rows
        : widget.rows.where((row) => widget.matches(row, query)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) =>
              _toolbar(context, constraints.maxWidth, rows.length),
        ),
        Expanded(
          child: rows.isEmpty
              ? PaneEmptyState(
                  key: const ValueKey('row_filter_no_matches'),
                  icon: Icons.search_off,
                  title: context.l10n.noMatches,
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) =>
                      widget.rowBuilder(context, rows[index]),
                ),
        ),
      ],
    );
  }

  Widget _toolbar(BuildContext context, double width, int count) {
    final layout = context.appLayout;
    final open = _query != null;
    final narrow = width < layout.responseFilterMinWidth;
    final gap = narrow ? layout.tabSpacing : layout.inputPadding;
    final style = TextStyle(
      fontSize: layout.fontSizeSmall,
      fontWeight: context.appTypography.titleWeight,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: gap,
        vertical: layout.tabSpacing,
      ),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('row_filter_toggle'),
            tooltip: open ? context.l10n.close : context.l10n.filterRows,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              open ? Icons.search_off : Icons.search,
              size: layout.iconSize,
            ),
            onPressed: _toggle,
          ),
          if (open)
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): _toggle,
                },
                child: TextField(
                  key: const ValueKey('row_filter_field'),
                  selectAllOnFocus: false,
                  autofocus: true,
                  onChanged: _change,
                  decoration: InputDecoration(
                    hintText: context.l10n.filter,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: gap,
                      vertical: layout.inputPaddingVertical,
                    ),
                  ),
                ),
              ),
            )
          else
            const Spacer(),
          if (!narrow && open) ...[
            SizedBox(width: gap),
            Text('$count / ${widget.rows.length}', style: style),
          ],
          SizedBox(width: gap),
          CopyFeedback(
            source: widget.rows,
            builder: (copy, status) {
              final icon = Icon(
                status ?? Icons.copy_all_outlined,
                size: layout.smallIconSize,
              );
              void copyAll() => copy(
                widget.rows.map(widget.copyLine).join('\n'),
                widget.copiedLabel,
              );
              if (narrow) {
                return IconButton(
                  key: widget.copyKey,
                  tooltip: context.l10n.copyAll,
                  onPressed: copyAll,
                  icon: icon,
                );
              }
              return TextButton.icon(
                key: widget.copyKey,
                onPressed: copyAll,
                icon: icon,
                label: Text(context.l10n.copyAll, style: style),
              );
            },
          ),
        ],
      ),
    );
  }
}
