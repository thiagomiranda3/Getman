// Cmd/Ctrl+K command palette: fuzzy jump to a saved request, history entry,
// environment, theme or open tab. A > prefix filters to executable actions.
// Reads bloc state at open time and dispatches through
// existing events (see CommandPalette class doc below for wiring details).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/processing/engine.dart';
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
import 'package:getman/features/tabs/domain/repositories/request_journal.dart'
    show requestOnly;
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
  final _resultsList = ValueNotifier<List<_Command>>(const []);
  final ValueNotifier<int> _selected = ValueNotifier<int>(0);
  final Debouncer _debouncer = Debouncer(
    duration: const Duration(milliseconds: 40),
  );
  late List<_Command> _commands;
  late FuzzyIndex<_Command> _actions;
  FuzzyIndex<_Command>? _small;
  List<String>? _labels;
  int _generation = 0;
  String? _renderedQuery;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _commands = _CommandCatalog(widget, context).build();
    _actions = FuzzyIndex(
      _commands.where((c) => c.action),
      (c) => c.searchText,
    );
    _small = null;
    _labels = null;
    _debouncer.cancel();
    unawaited(_search(_query.text));
  }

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
    _resultsList.dispose();
    _selected.dispose();
    _query.dispose();
    _resultsScrollController.dispose();
    super.dispose();
  }

  bool _largeSearch(String query) =>
      _commands.length >= 2000 &&
      query.trim().isNotEmpty &&
      !query.startsWith('>');

  void _onQueryChanged(String query) {
    _generation++;
    _debouncer.cancel();
    if (_largeSearch(query)) {
      _debouncer.run(() => unawaited(_search(query)));
    } else {
      unawaited(_search(query));
    }
  }

  Future<void> _search(String query, {bool submit = false}) async {
    final generation = ++_generation;
    final List<_Command> results;
    if (query.trim().isEmpty) {
      results = _commands;
    } else if (query.startsWith('>')) {
      results = _actions.search(query.substring(1).trimLeft());
    } else if (_largeSearch(query)) {
      // Only labels cross the port. Commands capture the UI and live blocs.
      final labels = _labels ??= [for (final c in _commands) c.searchText];
      final hits =
          await browserIndex(DocumentTask.rank, '', query, labels) ??
          await compute<(List<String>, String), List<int>>(_rankLabels, (
            labels,
            query,
          ), debugLabel: 'palette.rank');
      if (!mounted ||
          generation != _generation ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      results = [for (final i in hits) _commands[i]];
    } else {
      final index = _small ??= FuzzyIndex(_commands, (c) => c.searchText);
      results = index.search(query);
    }
    // A wheel/trackpad scroll can hide row zero without ever changing
    // _selected. Reset before publishing results, even if it is still zero.
    if (_renderedQuery != query && _resultsScrollController.hasClients) {
      _resultsScrollController.jumpTo(0);
    }
    _renderedQuery = query;
    _selected.value = 0;
    _resultsList.value = results;
    if (submit && results.isNotEmpty) _invoke(results.first);
  }

  void _moveSelection(int delta) {
    final results = _resultsList.value;
    if (results.isEmpty) return;
    _selected.value = (_selected.value + delta).clamp(0, results.length - 1);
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
    if (_query.text != _renderedQuery) {
      _debouncer.cancel();
      unawaited(_search(_query.text, submit: true));
      return;
    }
    final results = _resultsList.value;
    if (results.isNotEmpty) _invoke(results[_selected.value]);
  }

  void _invoke(_Command command) {
    _generation++;
    _debouncer.cancel();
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
              child: ValueListenableBuilder<List<_Command>>(
                valueListenable: _resultsList,
                builder: (context, results, _) => _results(context, results),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(BuildContext context, List<_Command> results) {
    final layout = context.appLayout;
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
      key: i == 0 ? _measuredRowKey : null,
      valueListenable: _selected,
      child: ListTile(
        // A press cannot finish on a different result that replaced this row.
        key: ObjectKey(c),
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
        onTap: () {
          // Ranking can be pending, or the new list may be awaiting a frame.
          if (_query.text == _renderedQuery &&
              identical(_resultsList.value.elementAtOrNull(i), c)) {
            _invoke(c);
          }
        },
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

List<int> _rankLabels((List<String>, String) input) {
  final (labels, query) = input;
  return FuzzyMatcher.filter(
    query,
    Iterable<int>.generate(labels.length),
    (i) => labels[i],
  );
}
