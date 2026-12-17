// Cmd/Ctrl+K command palette: fuzzy jump to a saved request, history entry,
// environment, theme or open tab. A > prefix filters to executable actions.
// Reads bloc state at open time and dispatches through
// existing events (see CommandPalette class doc below for wiring details).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/debouncer.dart';
import 'package:getman/core/utils/fuzzy_matcher.dart';
import 'package:getman/core/utils/request_conversion.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_time_machine.dart';
import 'package:getman/features/tabs/presentation/widgets/request_tools_menu.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

part 'package:getman/features/command_palette/presentation/widgets/command_catalog.dart';

/// Cmd/Ctrl+K palette: fuzzy-jump to a saved request, switch environment, or
/// change theme. Reads bloc state at open time (passed in by [show]) and
/// dispatches through the same events the rest of the app uses — no new bloc.
class CommandPalette extends StatefulWidget {
  const new({
    required this.tabsBloc,
    required this.collectionsBloc,
    required this.environmentsBloc,
    required this.settingsBloc,
    required this.historyBloc,
    this.shell,
    super.key,
  });
  final BuildContext? shell;
  final TabsBloc tabsBloc;
  final CollectionsBloc collectionsBloc;
  final EnvironmentsBloc environmentsBloc;
  final SettingsBloc settingsBloc;
  final HistoryBloc historyBloc;

  static Future<void> show(BuildContext context) async {
    final action = await showResponsiveDialog<VoidCallback>(
      context,
      builder: (_) => CommandPalette(
        shell: context,
        tabsBloc: context.read<TabsBloc>(),
        collectionsBloc: context.read<CollectionsBloc>(),
        environmentsBloc: context.read<EnvironmentsBloc>(),
        settingsBloc: context.read<SettingsBloc>(),
        historyBloc: context.read<HistoryBloc>(),
      ),
    );
    if (context.mounted) action?.call();
  }

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final TextEditingController _query = TextEditingController();
  // Debounced query drives only the results list, so typing doesn't rebuild the
  // whole dialog or re-run FuzzyMatcher over every command on each keystroke.
  final ValueNotifier<String> _queryText = ValueNotifier<String>('');
  // Index of the keyboard-highlighted row; reset to 0 whenever the query
  // changes (results reorder).
  final ValueNotifier<int> _selected = ValueNotifier<int>(0);
  final Debouncer _debouncer = Debouncer();
  late FuzzyIndex<_Command> _index;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _index = FuzzyIndex(
      _CommandCatalog(widget, context).build(),
      (c) => c.searchText,
    );
  }

  // Latest results, cached from the list builder so the key handlers can move
  // the selection / run a row without recomputing on every event.
  String? _renderedQuery;
  List<_Command> _currentResults = const [];

  // Keeps the keyboard-highlighted row scrolled into view. Rows may be
  // scrolled out of the ListView's lazy build range (not just clipped), so a
  // GlobalKey/Scrollable.ensureVisible approach can't reach them — an
  // explicit ScrollController offset can. `_rowExtent` is measured off the
  // first rendered row (every row shares the same dense two-line-tile shape)
  // rather than a hardcoded pixel literal; once known it's also fed back into
  // the ListView as a fixed `itemExtent` so `index * _rowExtent` stays exact.
  final ScrollController _resultsScrollController = ScrollController();
  final GlobalKey _measuredRowKey = GlobalKey();
  double? _rowExtent;

  @override
  void initState() {
    super.initState();
    _selected.addListener(_scrollSelectedIntoView);
  }

  @override
  void dispose() {
    _selected.removeListener(_scrollSelectedIntoView);
    _debouncer.dispose();
    _queryText.dispose();
    _selected.dispose();
    _query.dispose();
    _resultsScrollController.dispose();
    super.dispose();
  }

  List<_Command> _resultsFor(String query) => query.startsWith('>')
      ? _index.search(query.substring(1).trimLeft(), include: (c) => c.action)
      : _index.search(query);

  void _onQueryChanged(String v) {
    _debouncer.run(() {
      _queryText.value = v;
      _selected.value = 0;
    });
  }

  void _moveSelection(int delta) {
    if (_currentResults.isEmpty) return;
    _selected.value = (_selected.value + delta).clamp(
      0,
      _currentResults.length - 1,
    );
  }

  /// Reads the first row's laid-out height once, so scroll math has a real
  /// row extent instead of a guessed literal. A no-op once `_rowExtent` is
  /// set (rows are uniform, so one measurement is enough for the session).
  void _measureRowExtentIfNeeded() {
    if (_rowExtent != null) return;
    final renderObject = _measuredRowKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox) return;
    if (!renderObject.hasSize) return;
    setState(() => _rowExtent = renderObject.size.height);
  }

  /// Scrolls the results list just far enough that the highlighted row is
  /// fully within the viewport, in either direction. A no-op until the row
  /// extent is known or before the list has laid out.
  void _scrollSelectedIntoView() {
    final extent = _rowExtent;
    if (extent == null || !_resultsScrollController.hasClients) return;
    final position = _resultsScrollController.position;
    final top = _selected.value * extent;
    final bottom = top + extent;
    double? target;
    if (top < position.pixels) {
      target = top;
    } else if (bottom > position.pixels + position.viewportDimension) {
      target = bottom - position.viewportDimension;
    }
    if (target == null) return;

    _resultsScrollController.animateTo(
      target.clamp(0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
  }

  void _runSelected() {
    // The visible snapshot is valid unless Enter beats the debouncer.
    final visible = _query.text == _renderedQuery;
    final results = visible ? _currentResults : _resultsFor(_query.text);
    if (results.isEmpty) return;
    // The arrow-key index belongs to the DEBOUNCED result list; against a
    // fresh query it can point at a different row than the visible highlight
    // (the debounce handler resets it to 0 — mirror that here).
    final index = visible ? _selected.value : 0;
    _invoke(results[index.clamp(0, results.length - 1)]);
  }

  void _invoke(_Command command) {
    if (command.action && widget.shell != null) {
      Navigator.of(context).pop(command.run);
      return;
    }
    command.run();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    // Measured once the first row has actually laid out; a no-op on every
    // subsequent frame once `_rowExtent` is set.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureRowExtentIfNeeded();
    });
    // These Shortcuts sit between the focused search field and the root
    // DefaultTextEditingShortcuts, so they win the arrow/Enter keys (nearest
    // Shortcuts to the focus is resolved first) — arrow keys move the
    // highlight instead of the text caret.
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowDown): _MoveSelectionIntent(1),
        SingleActivator(LogicalKeyboardKey.arrowUp): _MoveSelectionIntent(-1),
        SingleActivator(LogicalKeyboardKey.enter): _RunSelectionIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): _RunSelectionIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _MoveSelectionIntent: CallbackAction<_MoveSelectionIntent>(
            onInvoke: (i) {
              _moveSelection(i.delta);
              return null;
            },
          ),
          _RunSelectionIntent: CallbackAction<_RunSelectionIntent>(
            onInvoke: (_) {
              _runSelected();
              return null;
            },
          ),
        },
        child: _buildScaffold(context),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final layout = context.appLayout;
    return ResponsiveDialogScaffold(
      title: DialogHeading(Icons.keyboard_command_key, context.l10n.palette),
      content: SizedBox(
        width: context.isDialogFullscreen ? double.maxFinite : 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('palette_search_field'),
              controller: _query,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                hintText: context.l10n.paletteSearch,
                prefixIcon: const Icon(Icons.search),
                isDense: true,
              ),
              onChanged: _onQueryChanged,
              // Enter via the soft keyboard action; physical Enter is handled
              // by the Shortcuts above. Both run the highlighted row.
              onSubmitted: (_) => _runSelected(),
            ),
            SizedBox(height: layout.sectionSpacing),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: layout.quickListMaxHeight),
              child: ValueListenableBuilder<String>(
                valueListenable: _queryText,
                builder: (context, query, _) => _results(context, query),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(BuildContext context, String query) {
    final layout = context.appLayout;
    final results = _resultsFor(query);
    _currentResults = results;
    _renderedQuery = query;
    if (results.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(layout.pagePadding),
        child: Text(
          context.l10n.noMatches,
          style: TextStyle(
            fontWeight: context.appTypography.titleWeight,
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: 0.6),
          ),
        ),
      );
    }

    return ListView.builder(
      controller: _resultsScrollController,
      shrinkWrap: true,
      itemExtent: _rowExtent,
      itemCount: results.length,
      itemBuilder: (context, i) => _result(context, i, results[i]),
    );
  }

  Widget _result(BuildContext context, int i, _Command c) {
    final layout = context.appLayout;
    return ValueListenableBuilder<int>(
      valueListenable: _selected,
      child: ListTile(
        // Only row 0 carries the measuring key — used
        // once to read the real rendered row height
        // (see `_measureRowExtentIfNeeded`) so arrow-key
        // scrolling has an accurate extent without a
        // hardcoded pixel literal.
        key: i == 0 ? _measuredRowKey : null,
        dense: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        ),
        horizontalTitleGap: layout.controlSpacing,
        minLeadingWidth: layout.iconSize,
        contentPadding: EdgeInsets.symmetric(horizontal: layout.controlSpacing),
        leading: Icon(
          c.icon,
          size: layout.iconSize,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        title: Text(
          c.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: context.appTypography.titleWeight),
        ),
        subtitle: Text(
          c.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => _invoke(c),
      ),

      builder: (context, selected, child) => Material(
        key: ValueKey('palette_result_$i'),
        borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        color: i == selected
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.1)
            : Colors.transparent,
        child: child,
      ),
    );
  }
}

class _MoveSelectionIntent extends Intent {
  const new(this.delta);
  final int delta;
}

class _RunSelectionIntent extends Intent {
  const new();
}
