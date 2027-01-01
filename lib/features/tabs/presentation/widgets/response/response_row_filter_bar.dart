// HEADERS and COOKIES share a table. A mounted filter follows resends.
// After removal, only the same result can restore its query and position.
// The caller supplies the original rows for COPY ALL, even while filtering.
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/hover_copy_row.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
import 'package:getman/l10n/l10n.dart';

class ResponseRowFilterBar<T> extends StatefulWidget {
  const new({
    required this.target,
    required this.rows,
    required this.matches,
    required this.rowBuilder,
    required this.copyKey,
    required this.copyLine,
    required this.copiedLabel,
    this.position,
    super.key,
  });

  final ResponseActionTarget target;
  final ResponseTablePosition? position;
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
  late final TextEditingController _input;
  late final ScrollController _scroll;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    final saved = widget.position;
    _input = TextEditingController.fromValue(saved?.filter);
    _query = saved?.filter?.text.trim().toLowerCase();
    _scroll = ScrollController(
      initialScrollOffset: saved?.top ?? 0,
      keepScrollOffset: false,
    );
  }

  @override
  void deactivate() {
    final saved = widget.position;
    if (saved != null) {
      // A pasted document can be searched, but must not live in an evicted
      // tab. Never restore a truncated filter or an unrelated row offset.
      final oversized = _input.text.length > 4096;
      saved
        ..filter = _query == null || oversized
            ? null
            : _input.value.copyWith(composing: TextRange.empty)
        ..top = !oversized && _scroll.hasClients
            ? _scroll.offset.clamp(0.0, double.infinity)
            : 0;
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  bool _canCopy() => widget.target.isCurrent(context.read<TabsBloc>().state);

  void _toggle() {
    if (_query == null) {
      // An explicit press should take typing from the URL field. Request
      // focus on attach. Resuming an existing filter leaves focus alone.
      _focus.requestFocus();
      setState(() => _query = '');
    } else {
      _input.clear();
      setState(() => _query = null);
    }
  }

  void _change(String raw) {
    final query = raw.trim().toLowerCase();
    if (query != _query) setState(() => _query = query);
  }

  @override
  Widget build(BuildContext context) {
    final query = _query ?? '';
    // Keep the original row index through filtering. Equal values can
    // belong to different headers or cookies. Keep values out of keys.
    final matches = query.isEmpty
        ? null
        : [
            for (final (index, row) in widget.rows.indexed)
              if (widget.matches(row, query)) index,
          ];
    final count = matches?.length ?? widget.rows.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) =>
              _toolbar(context, constraints.maxWidth, count),
        ),
        Expanded(
          child: count == 0
              ? PaneEmptyState(
                  key: const ValueKey('row_filter_no_matches'),
                  icon: Icons.search_off,
                  title: context.l10n.noMatches,
                )
              : ListView.builder(
                  controller: _scroll,
                  itemCount: count,
                  itemBuilder: (context, index) {
                    final row = matches?[index] ?? index;
                    return RowCopyScope(
                      source: (widget.target, row),
                      canCopy: _canCopy,
                      child: widget.rowBuilder(context, widget.rows[row]),
                    );
                  },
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
                  controller: _input,
                  selectAllOnFocus: false,
                  focusNode: _focus,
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
            key: ValueKey(widget.target),
            source: widget.target.value,
            builder: (copy, status) {
              final icon = Icon(
                status ?? Icons.copy_all_outlined,
                size: layout.smallIconSize,
              );
              void copyAll() {
                if (!_canCopy()) return;
                copy(
                  widget.rows.map(widget.copyLine).join('\n'),
                  widget.copiedLabel,
                );
              }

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
