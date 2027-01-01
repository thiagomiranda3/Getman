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
import 'package:getman/core/ui/widgets/field_hint.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/debouncer.dart';
import 'package:getman/core/utils/fuzzy_matcher.dart';
import 'package:getman/core/utils/request_conversion.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/new_folder_dialog.dart';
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
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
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
      handleEscape: true,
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
  Future<List<int>>? _ranking;
  int _generation = 0;
  int _pendingIndex = 0;
  String? _renderedQuery;
  AppLocalizations? _strings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A resize or text-scale change can alter the viewport without
    // changing any command. Keep the active search and its chosen row.
    final strings = context.l10n;
    if (identical(_strings, strings)) return;
    _strings = strings;
    _refreshCommands();
  }

  void _refreshCommands() {
    _commands = _CommandCatalog(widget, context).build();
    _actions = FuzzyIndex(
      _commands.where((c) => c.action),
      (c) => c.searchText,
    );
    _small = null;
    _labels = null;
    _ranking = null;
    _pendingIndex = 0;
    _debouncer.cancel();
    unawaited(_search(_query.text));
  }

  // A prototype follows the system text size, density and theme. Its
  // exact height also works for rows outside the lazy list's build range.
  // The dialog and full-screen presentations can have equal viewport
  // heights. A newly mounted scroll position still needs the selected row.
  late final _resultsScrollController = ScrollController(
    onAttach: (_) => _dimensions = null,
  );
  (double, double)? _dimensions;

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
    _awaitingChoice = false;
    if (_updated) setState(() => _updated = false);
    _generation++;
    _ranking = null;
    _pendingIndex = 0;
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
      // An early Enter can skip the debounce. Once ranking has started,
      // reuse its work until the text or catalog changes. Only the latest
      // waiter can submit, even if pointer and keyboard events coincide.
      final hits = await (_ranking ??= _rank(query));
      if (!mounted || generation != _generation) return;
      _ranking = null;
      // A covering route should block activation, not lose this ranking.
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
    final index = results.isEmpty
        ? 0
        : _pendingIndex.clamp(0, results.length - 1);
    _pendingIndex = 0;
    _selected.value = index;
    _resultsList.value = results;
    if (_awaitingChoice) {
      if (!_updated) setState(() => _updated = true);
      // Keep a simultaneous tap or Enter bound to the old list until the
      // refreshed choices are visible, including a worker-ranked catalog.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _generation) _awaitingChoice = false;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    if (submit && results.isNotEmpty && !_composing) _invoke(results[index]);
  }

  Future<List<int>> _rank(String query) async {
    // Only labels cross the port. Commands capture the UI and live blocs.
    final labels = _labels ??= [for (final c in _commands) c.searchText];
    return await browserIndex(DocumentTask.rank, '', query, labels) ??
        await compute<(List<String>, String), List<int>>(_rankLabels, (
          labels,
          query,
        ), debugLabel: 'palette.rank');
  }

  void _moveSelection(int delta) {
    // Never navigate an old result set while the next one is ranking.
    // Replay the user's choice only for this query, within its bounds.
    if (_query.text != _renderedQuery) {
      _pendingIndex = (_pendingIndex + delta).clamp(0, _commands.length - 1);
      return;
    }
    final results = _resultsList.value;
    if (results.isEmpty) return;
    final next = (_selected.value + delta).clamp(0, results.length - 1);
    if (_selected.value == next) {
      _scrollSelectedIntoView();
    } else {
      _selected.value = next;
    }
  }

  /// Follow the highlight immediately. An outstanding animation could
  /// otherwise finish after a direction change and hide the new selection.
  void _scrollSelectedIntoView() {
    if (!_resultsScrollController.hasClients) return;
    final count = _resultsList.value.length;
    final position = _resultsScrollController.position;
    if (!position.hasContentDimensions || count == 0) return;
    // Uniform prototype rows and zero padding give exact total height.
    // A GlobalKey on the prototype cannot move between two slivers when
    // the dialog becomes a full-screen page.
    final extent =
        (position.maxScrollExtent + position.viewportDimension) / count;
    final top = _selected.value * extent;
    final bottom = top + extent;
    final height = position.viewportDimension;
    if (top >= position.pixels && bottom <= position.pixels + height) return;
    final target = top < position.pixels || extent >= height
        ? top
        : bottom - height;
    _resultsScrollController.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  bool _invoking = false;
  bool _awaitingChoice = false;
  bool _updated = false;

  bool get _composing {
    final range = _query.value.composing;
    return range.isValid && !range.isCollapsed;
  }

  void _runSelected() {
    if (_invoking || _awaitingChoice || _composing) return;
    if (_query.text != _renderedQuery) {
      _debouncer.cancel();
      unawaited(_search(_query.text, submit: true));
      return;
    }
    final results = _resultsList.value;
    if (results.isNotEmpty) _invoke(results[_selected.value]);
  }

  void _invoke(_Command command) {
    if (_invoking ||
        _awaitingChoice ||
        !mounted ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final run = command.resolve();
    if (run == null) {
      _awaitingChoice = true;
      _renderedQuery = null;
      _refreshCommands();
      return;
    }
    _invoking = true;
    _generation++;
    _debouncer.cancel();
    if (command.action && widget.shell != null) {
      Navigator.of(context).pop(run);
      return;
    }
    run();
    // Pointer and keyboard activations may both arrive before the
    // Navigator finishes popping. An embedded palette can be reused on
    // the next frame when no route was dismissed.
    final navigator = Navigator.of(context);
    unawaited(
      navigator.maybePop().then((popped) {
        if (popped || !mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _invoking = false;
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    // These Shortcuts sit between the focused search field and the root
    // DefaultTextEditingShortcuts, so they win the arrow/Enter keys (nearest
    // Shortcuts to the focus is resolved first) — arrow keys move the
    // highlight instead of the text caret.
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowDown): _MoveSelectionIntent(1),
        SingleActivator(LogicalKeyboardKey.arrowUp): _MoveSelectionIntent(-1),
        SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            _RunSelectionIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
            _RunSelectionIntent(),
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
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            // Native IMEs own confirmation and candidate navigation until
            // the composing range closes. Let the platform see these keys.
            final key = event.logicalKey;
            if (_composing &&
                (key == LogicalKeyboardKey.enter ||
                    key == LogicalKeyboardKey.numpadEnter ||
                    key == LogicalKeyboardKey.arrowDown ||
                    key == LogicalKeyboardKey.arrowUp)) {
              return KeyEventResult.skipRemainingHandlers;
            }
            return KeyEventResult.ignored;
          },
          child: _buildScaffold(context),
        ),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final layout = context.appLayout;
    return ResponsiveDialogScaffold(
      contentHandlesScroll: true,
      title: Semantics(
        liveRegion: _updated,
        child: DialogHeading(
          _updated ? Icons.refresh : Icons.keyboard_command_key,
          _updated ? context.l10n.paletteUpdated : context.l10n.palette,
        ),
      ),
      content: SizedBox(
        width: context.isDialogFullscreen ? double.maxFinite : 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: context.l10n.paletteTitle,
              child: TextField(
                key: const ValueKey('palette_search_field'),
                groupId: _query,
                controller: _query,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hint: fieldHint(
                    context,
                    context.l10n.paletteSearch,
                    instruction: true,
                  ),
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                ),
                onChanged: _onQueryChanged,
                // Enter via the soft keyboard action; physical Enter is handled
                // by the Shortcuts above. Both run the highlighted row.
                onEditingComplete: _query.clearComposing,
                onSubmitted: (_) => _runSelected(),
              ),
            ),
            SizedBox(height: layout.sectionSpacing),
            Flexible(
              // Browsing this list is part of editing the query. A web
              // pointer down must leave arrows routed to the palette.
              child: TextFieldTapRegion(
                groupId: _query,
                // Keep the search field anchored as matches come and go.
                // Flexible still gives space back to the on-screen keyboard.
                child: SizedBox(
                  height: layout.quickListMaxHeight,
                  child: ValueListenableBuilder<List<_Command>>(
                    valueListenable: _resultsList,
                    builder: (context, results, _) =>
                        _results(context, results),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(BuildContext context, List<_Command> results) {
    if (results.isEmpty) {
      return PaneEmptyState(
        icon: Icons.search_off,
        title: context.l10n.noMatches,
        hint: _renderedQuery?.startsWith('>') ?? false
            ? context.l10n.paletteActionsMiss
            : context.l10n.paletteSearchMiss,
      );
    }

    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        // The before/after extents also change during a manual scroll.
        // Let the pointer browse freely until the geometry changes.
        final metrics = notification.metrics;
        final size = (metrics.maxScrollExtent, metrics.viewportDimension);
        if (_dimensions != size) {
          _dimensions = size;
          _scrollSelectedIntoView();
        }
        return false;
      },
      child: ListView.builder(
        controller: _resultsScrollController,
        padding: EdgeInsets.zero,
        prototypeItem: _tile(context),
        itemCount: results.length,
        itemBuilder: (context, i) => _result(context, i, results[i]),
      ),
    );
  }

  Widget _tile(
    BuildContext context, {
    Key? key,
    _Command? command,
    VoidCallback? onTap,
  }) {
    final layout = context.appLayout;
    return ListTile(
      key: key,
      dense: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(context.appShape.inputRadius),
      ),
      horizontalTitleGap: layout.controlSpacing,
      minLeadingWidth: layout.iconSize,
      contentPadding: EdgeInsets.symmetric(horizontal: layout.controlSpacing),
      leading: Icon(
        command?.icon,
        size: layout.iconSize,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      title: Text(
        command?.label ?? ' ',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: context.appTypography.titleWeight),
      ),
      subtitle: Text(
        command?.subtitle ?? ' ',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onTap,
    );
  }

  Widget _result(BuildContext context, int i, _Command c) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(context.appShape.inputRadius);
    return ValueListenableBuilder<int>(
      valueListenable: _selected,
      child: _tile(
        context,
        // A press cannot finish on a different result that replaced this row.
        key: ObjectKey(c),
        command: c,
        onTap: () {
          // Ranking can be pending, or the new list may be awaiting a frame.
          if (_query.text == _renderedQuery &&
              identical(_resultsList.value.elementAtOrNull(i), c)) {
            _invoke(c);
          }
        },
      ),

      builder: (context, selected, child) => MergeSemantics(
        child: Semantics(
          selected: i == selected,
          child: Material(
            key: ValueKey('palette_result_$i'),
            animationDuration: Duration.zero,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: i == selected
                  ? BorderSide(
                      color: colors.onSurface,
                      width: layout.borderThin,
                    )
                  : BorderSide.none,
            ),
            color: i == selected
                ? colors.primary.withValues(alpha: 0.1)
                : Colors.transparent,
            child: child,
          ),
        ),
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
