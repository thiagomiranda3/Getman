// Desktop/tablet open-tabs list (D1): a list icon button at the right end of
// the tab strip opens an anchored, searchable dropdown of ALL open tabs
// grouped by panel — method badge + tab title + dirty star per row. Clicking
// a row or submitting search activates a tab by id. Esc or a barrier tap
// closes the list. Compact phones use TabSwitcherSheet instead.
//
// Follows panel_selector.dart's manually-managed OverlayEntry pattern (an
// anchored dropdown hosting a focused TextField can't ride PopupMenuButton).
// Gotchas: the overlay mounts above MaterialApp, so TabsBloc /
// CollectionsBloc / TabDirtyChecker / ThemeData are captured from the
// button's context and re-injected into the overlay subtree. Always
// _removeMenu() before assigning a new _menuEntry, or the orphaned barrier
// soft-locks input (see panel_selector.dart's D2 note).

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/field_hint.dart';
import 'package:getman/core/ui/widgets/method_badge.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/open_tab_groups.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_menu_anchor.dart';
import 'package:getman/l10n/l10n.dart';

/// The list icon button in the desktop/tablet tab strip that opens the
/// searchable, panel-grouped list of every open tab.
class OpenTabsDropdown extends StatefulWidget {
  const new({super.key});

  @override
  State<OpenTabsDropdown> createState() => _OpenTabsDropdownState();
}

class _OpenTabsDropdownState extends State<OpenTabsDropdown> {
  OverlayEntry? _menuEntry;

  @override
  void dispose() {
    _removeMenu();
    super.dispose();
  }

  void _removeMenu() {
    _menuEntry?.remove();
    _menuEntry?.dispose();
    _menuEntry = null;
  }

  void _toggleMenu() {
    if (_menuEntry != null) {
      _removeMenu();
      return;
    }
    _openMenu();
  }

  void _openMenu() {
    // Guard against an already-open menu: overwriting _menuEntry without
    // removing the old one would orphan its barrier (input soft-lock).
    _removeMenu();
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    final buttonBox = context.findRenderObject() as RenderBox?;
    if (overlayBox == null || buttonBox == null) return;

    final layout = context.appLayout;
    final anchor = TabMenuAnchor.fromButton(
      button: buttonBox,
      overlay: overlayBox,
      width: layout.openTabsMenuWidth,
      gap: layout.panelMenuGap,
    );

    // The overlay lives above MaterialApp: capture and re-inject everything
    // the rows need from the button's context.
    final tabsBloc = context.read<TabsBloc>();
    final collectionsBloc = context.read<CollectionsBloc>();
    final dirtyChecker = context.read<TabDirtyChecker>();

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _OpenTabsMenu(
        anchor: anchor,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        appTheme: Theme.of(context),
        onDismiss: () {
          // Escape, a tap and Enter can all arrive before removal paints.
          if (!identical(_menuEntry, entry)) return false;
          _removeMenu();
          return true;
        },
      ),
    );
    _menuEntry = entry;
    overlay.insert(entry);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return context.appDecoration.wrapInteractive(
      child: IconButton(
        key: const ValueKey('open_tabs_button'),
        icon: Icon(
          Icons.list,
          size: layout.iconSize,
          color: theme.colorScheme.onSurface,
        ),
        tooltip: context.l10n.openTabs,
        onPressed: _toggleMenu,
      ),
    );
  }
}

/// The overlay: full-screen dismiss barrier + anchored card. Re-injects the
/// captured theme, blocs, and dirty checker (the overlay is mounted above
/// MaterialApp, outside the app's provider tree).
class _OpenTabsMenu extends StatelessWidget {
  const new({
    required this.anchor,
    required this.tabsBloc,
    required this.collectionsBloc,
    required this.dirtyChecker,
    required this.appTheme,
    required this.onDismiss,
  });

  final TabMenuAnchor anchor;
  final TabsBloc tabsBloc;
  final CollectionsBloc collectionsBloc;
  final TabDirtyChecker dirtyChecker;
  final ThemeData appTheme;
  final bool Function() onDismiss;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: appTheme,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
        ],
        child: RepositoryProvider<TabDirtyChecker>.value(
          value: dirtyChecker,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDismiss,
                ),
              ),
              anchor.position(
                onDismiss: onDismiss,
                child: _OpenTabsMenuCard(onDismiss: onDismiss),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The card: search field on top, panel-grouped tab rows below.
class _OpenTabsMenuCard extends StatefulWidget {
  const new({required this.onDismiss});
  final bool Function() onDismiss;

  @override
  State<_OpenTabsMenuCard> createState() => _OpenTabsMenuCardState();
}

class _OpenTabsMenuCardState extends State<_OpenTabsMenuCard> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final GlobalKey _firstTitle = GlobalKey();
  final _search = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _onKey);
  late ({TabsState tabs, String query, String? first}) _shown;
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _tap(String tabId, Object? opening) {
    // The old rows can still receive pointer-up before a refilter paints.
    if (_shown.query == _query) _activate(tabId, opening);
  }

  void _activate(String tabId, Object? opening) {
    if (!mounted) return;
    final bloc = context.read<TabsBloc>();
    final current = bloc.state;
    if (!identical(current.openings[tabId], opening) ||
        current.findTab(tabId) == null) {
      return;
    }
    if (widget.onDismiss()) bloc.add(ActivateTab(tabId, opening: opening));
  }

  void _toStart() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels != position.minScrollExtent ||
        position.isScrollingNotifier.value) {
      position.jumpTo(position.minScrollExtent);
    }
  }

  void _onChanged(String text) {
    final query = text.trim().toLowerCase();
    if (query == _query) return;
    _toStart();
    setState(() => _query = query);
  }

  // Panel headers and tab rows have different heights, especially at zoom.
  // Check the title itself. A row can be cached with only its padding visible.
  bool _ensureFirstVisible() {
    final title = _firstTitle.currentContext?.findRenderObject();
    if (title is RenderBox && title.hasSize) {
      final viewport = RenderAbstractViewport.of(title);
      final top = title.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top + title.size.height > 0) {
        if (top < _scroll.position.viewportDimension) return true;
        // A very short viewport may only fit the panel heading.
        _scroll.position.ensureVisible(title);
        return false;
      }
    }
    _toStart();
    return false;
  }

  String? _firstMatch(TabsState tabs) => filterOpenTabGroups(
    tabs.panels,
    _query,
    untitled: context.l10n.newRequest,
  ).firstOrNull?.tabs.first.tabId;

  void _submit(String value) {
    if (!mounted || value != _search.text) return;
    // Enter can follow typing before the next frame. Resolve the new query
    // on the displayed snapshot, then reject a different live match.
    final fresh = _shown.query != _query;
    final id = fresh ? _firstMatch(_shown.tabs) : _shown.first;
    if (id == null) return;
    final current = context.read<TabsBloc>().state;
    if (!identical(_shown.tabs.panels, current.panels) &&
        _firstMatch(current) != id) {
      return;
    }
    if (!fresh && !_ensureFirstVisible()) return;
    _activate(id, _shown.tabs.openings[id]);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed ||
        keys.isControlPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (!_search.value.composing.isCollapsed) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is KeyDownEvent) _submit(_search.text);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return Material(
      type: MaterialType.transparency,
      child: Container(
        decoration: context.appDecoration.panelBox(context),
        constraints: BoxConstraints(maxHeight: layout.quickListMaxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.all(layout.tabSpacing),
              child: Semantics(
                label: context.l10n.searchTabs,
                child: TextField(
                  key: const ValueKey('open_tabs_search_field'),
                  selectAllOnFocus: false,
                  focusNode: _focus,
                  controller: _search,
                  onChanged: _onChanged,
                  textInputAction: TextInputAction.search,
                  // With no matches leave the field focused for corrections.
                  onEditingComplete: () {},
                  onSubmitted: _submit,
                  autofocus: true,
                  decoration: InputDecoration(
                    hint: fieldHint(
                      context,
                      context.l10n.searchTabs,
                      inputStyle: TextStyle(
                        fontSize: layout.fontSizeSmall,
                        fontWeight: context.appTypography.displayWeight,
                      ),
                    ),
                    prefixIcon: Icon(
                      Icons.search,
                      size: layout.iconSize,
                      color: theme.colorScheme.onSurface,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        context.appShape.panelRadius,
                      ),
                      borderSide: BorderSide(
                        color: theme.dividerColor,
                        width: layout.borderThin,
                      ),
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: layout.controlSpacing,
                      vertical: layout.inputPaddingVertical,
                    ),
                    isDense: true,
                  ),
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: context.appTypography.titleWeight,
                  ),
                ),
              ),
            ),
            Divider(height: layout.borderThin, color: theme.dividerColor),
            Flexible(
              child: BlocBuilder<TabsBloc, TabsState>(
                buildWhen: (p, n) =>
                    p.panels != n.panels ||
                    !identical(p.openings, n.openings) ||
                    p.activePanelId != n.activePanelId ||
                    p.activeIndex != n.activeIndex,
                builder: (context, state) {
                  final groups = filterOpenTabGroups(
                    state.panels,
                    _query,
                    untitled: context.l10n.newRequest,
                  );
                  final first = groups.firstOrNull?.tabs.first;
                  _shown = (tabs: state, query: _query, first: first?.tabId);
                  if (groups.isEmpty) {
                    return Padding(
                      padding: EdgeInsets.all(layout.inputPadding),
                      child: Text(
                        state.panels.every((panel) => panel.tabs.isEmpty)
                            ? context.l10n.noOpenTabs
                            : context.l10n.noMatchingTabs,
                        style: TextStyle(
                          fontSize: layout.fontSizeSmall,
                          fontWeight: context.appTypography.displayWeight,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    );
                  }
                  return ListView(
                    controller: _scroll,
                    shrinkWrap: true,
                    padding: EdgeInsets.symmetric(
                      vertical: layout.tabSpacing / 2,
                    ),
                    children: [
                      for (final group in groups) ...[
                        _GroupHeader(
                          panelId: group.panel.id,
                          name: group.panel.name,
                          count: group.tabs.length,
                        ),
                        for (final tab in group.tabs)
                          _OpenTabRow(
                            key: ValueKey('open_tabs_row_${tab.tabId}'),
                            tab: tab,
                            opening: state.openings[tab.tabId],
                            marker: identical(first, tab) ? _firstTitle : null,
                            onTap: _tap,
                          ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A panel section header: uppercased panel name + tab count.
class _GroupHeader extends StatelessWidget {
  const new({required this.panelId, required this.name, required this.count});
  final String panelId;
  final String name;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Padding(
      key: ValueKey('open_tabs_group_$panelId'),
      padding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.tabSpacing / 2,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name.toUpperCase(),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.displayWeight,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Text(
            '$count',
            style: TextStyle(
              fontSize: layout.fontSizeSmall,
              fontWeight: context.appTypography.titleWeight,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// One tab row: method badge + ellipsized title + dirty star. The star
/// mirrors request_tab_chip.dart: TabDirtyChecker against
/// CollectionsState.configById via a narrow BlocSelector.
class _OpenTabRow extends StatelessWidget {
  const new({
    required this.tab,
    required this.opening,
    required this.marker,
    required this.onTap,
    super.key,
  });
  final Object? opening;
  final Key? marker;
  final HttpRequestTabEntity tab;
  final void Function(String, Object?) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final dirtyChecker = context.read<TabDirtyChecker>();
    return InkWell(
      key: ObjectKey(opening),
      onTap: () => onTap(tab.tabId, opening),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: layout.inputPadding,
          vertical: layout.inputPaddingVertical,
        ),
        child: Row(
          children: [
            MethodBadge(method: tab.config.method, small: true),
            SizedBox(width: layout.tabSpacing),
            Expanded(
              child: Text(
                tab.titleWithFallback(context.l10n.newRequest),
                key: marker,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            BlocSelector<CollectionsBloc, CollectionsState, bool>(
              selector: (collState) =>
                  dirtyChecker(tab: tab, savedConfigs: collState.configById),
              builder: (context, isDirty) => isDirty
                  ? Padding(
                      padding: EdgeInsets.only(left: layout.dirtyStarGap),
                      child: Text(
                        '*',
                        style: TextStyle(
                          color: theme.colorScheme.secondary,
                          fontSize: layout.dirtyStarSize,
                          fontWeight: context.appTypography.displayWeight,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
