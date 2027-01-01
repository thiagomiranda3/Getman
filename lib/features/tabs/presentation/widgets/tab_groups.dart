// Colored group controls and keyboard MRU preview. Tab order stays stable
// for drag/drop and Ctrl+number even while a group is collapsed.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/editor_library_retry.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';

List<Color> groupColors(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return [
    scheme.primary,
    scheme.secondary,
    scheme.tertiary,
    scheme.error,
    context.appPalette.variableResolved,
    context.appPalette.variableUnresolved,
  ];
}

Color tabColor(BuildContext context, EditorLibrary data, String group) {
  final colors = groupColors(context);
  return colors[(data.colors[group] ?? 0) % colors.length];
}

Future<void> showTabGroups(BuildContext context, String id) async {
  final cubit = context.read<EditorLibraryCubit>();
  final s = context.l10n;
  final colors = groupColors(context);
  await showResponsiveDialog<void>(
    context,
    builder: (dialog) => BlocSelector<EditorLibraryCubit, LibraryState, bool>(
      bloc: cubit,
      selector: (state) => state.loadFailed,
      builder: (ctx, unread) {
        if (unread) {
          return ToolDialog(s.workGroups, [EditorLibraryRetry(cubit)]);
        }
        final data = cubit.state.data;
        final current = data.groups[id];
        var color = data.colors[current] ?? 0;
        return StatefulBuilder(
          builder: (ctx, update) {
            void assign(String? name, {bool fresh = false}) {
              if (liveTab(ctx, id) == null) return;
              cubit.group(id, name, fresh ? color : data.colors[name] ?? color);
              Navigator.pop(ctx);
            }

            return ToolDialog(
              s.workGroups,
              [
                Text(s.workGroupHint),
                if (current != null)
                  ListTile(
                    leading: const Icon(Icons.link_off),
                    title: Text(s.workUngroup),
                    onTap: () => assign(null),
                  ),
                for (final group in data.colors.keys)
                  ListTile(
                    leading: Icon(
                      Icons.circle,
                      color: tabColor(ctx, data, group),
                    ),
                    title: Text(group),
                    selected: group == current,
                    onTap: () => assign(group),
                  ),
                if (current != null || data.colors.isNotEmpty) const Divider(),
                Wrap(
                  spacing: ctx.appLayout.tabSpacing,
                  runSpacing: ctx.appLayout.tabSpacing,
                  children: [
                    for (var i = 0; i < colors.length; i++)
                      IconButton(
                        onPressed: () => update(() => color = i),
                        icon: Icon(
                          color == i
                              ? Icons.check_circle
                              : Icons.circle_outlined,
                          color: colors[i],
                        ),
                      ),
                  ],
                ),
              ],
              icon: Icons.folder_copy_outlined,
              actions: [
                FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(s.workNewGroup),
                  onPressed: () => unawaited(
                    NamePromptDialog.show(
                      ctx,
                      title: s.workNewGroup,
                      onConfirm: (name) => assign(name.trim(), fresh: true),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}

class GroupRow extends StatelessWidget {
  const new(this.library, this.tabIds, {super.key});
  final EditorLibrary library;
  final List<String> tabIds;
  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final id in tabIds) {
      final name = library.groups[id];
      if (name != null) counts[name] = (counts[name] ?? 0) + 1;
    }
    if (counts.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(vertical: context.appLayout.tabSpacing),
      child: Row(
        children: [
          for (final name in counts.keys)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.appLayout.tabSpacing,
              ),
              child: ActionChip(
                avatar: Icon(
                  library.collapsed.contains(name)
                      ? Icons.chevron_right
                      : Icons.expand_more,
                  color: tabColor(context, library, name),
                ),
                label: Text(
                  '$name · '
                  '${counts[name]}',
                ),
                onPressed: () =>
                    context.read<EditorLibraryCubit>().collapse(name),
              ),
            ),
        ],
      ),
    );
  }
}

// Keep the order and labels shown when the user started switching. A tab
// itself can retain a large request body, the response and its history.
class _TabPreview {
  new(HttpRequestTabEntity tab, this.opening, AppLocalizations strings)
    : id = tab.tabId,
      method = tab.config.method,
      title = tab.titleWithFallback(strings.newRequest),
      name = tab.collectionName,
      url = tab.config.url,
      status = tab.response == null
          ? null
          : strings.statusWithTime(tab.response!);

  final String id;
  final Object? opening;
  final String method;
  final String title;
  final String? name;
  final String url;
  final String? status;

  String get address {
    final end = url.indexOf('?');
    return end < 0 ? url : url.substring(0, end);
  }

  void activate(TabsBloc bloc) {
    if (bloc.isClosed ||
        !identical(bloc.state.openings[id], opening) ||
        bloc.state.findTab(id) == null) {
      return;
    }
    bloc.add(ActivateTab(id, opening: opening));
  }
}

List<_TabPreview> _previews(
  TabsBloc bloc,
  List<HttpRequestTabEntity> recent,
  AppLocalizations strings,
) => [
  for (final tab in recent)
    _TabPreview(tab, bloc.state.openings[tab.tabId], strings),
];

class QuickSwitcher with WidgetsBindingObserver {
  // This overlay is not a route. A pending editor action can still see
  // ModalRoute.isCurrent even while our preview owns the keyboard.
  static final _visits = Expando<Object>();

  /// Capture the foreground interaction before a clipboard or worker wait.
  /// A fresh identity on dismissal also closes the gap before ActivateTab.
  static bool Function() watchEditor(TabsBloc bloc) {
    final visit = _visits[bloc];
    return () => visit is! QuickSwitcher && identical(visit, _visits[bloc]);
  }

  OverlayEntry? _overlay;
  List<_TabPreview> _tabs = const [];
  int _index = 0;
  int _revision = 0;
  TabsBloc? _bloc;
  void step(BuildContext context, int direction) {
    if (_overlay == null) {
      final bloc = context.read<TabsBloc>();
      // The shell outlives the current response and its timeline. A no-op
      // has no overlay to dismiss, so never retain that snapshot.
      final recent = bloc.recentTabs;
      if (recent.length < 2) return;
      _tabs = _previews(bloc, recent, context.l10n);
      _bloc = bloc;
      _visits[bloc] = this;
      _index = 0;
      // An overlay barrier only blocks pointers. Claim keys before the
      // focused editor and the page actions can see a command for the old tab.
      WidgetsBinding.instance.addObserver(this);
      FocusManager.instance.addEarlyKeyEventHandler(_key);
      _overlay = OverlayEntry(
        builder: (ctx) {
          return FocusScope(
            autofocus: true,
            child: Stack(
              children: [
                ModalBarrier(
                  onDismiss: dispose,
                  color: Theme.of(ctx).colorScheme.scrim.withValues(alpha: 0.3),
                ),
                SafeArea(
                  child: Padding(
                    padding: MediaQuery.viewInsetsOf(ctx),
                    child: Center(
                      child: Card(
                        child: SizedBox(
                          width: ctx.appLayout.dialogWidth,
                          child: LayoutBuilder(builder: _card),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
      Overlay.of(context).insert(_overlay!);
    }
    _advance(direction);
  }

  void _advance(int direction) {
    _revision++;
    _index = (_index + direction) % _tabs.length;
    _overlay?.markNeedsBuild();
  }

  Widget _card(BuildContext context, BoxConstraints bounds) {
    final layout = context.appLayout;
    final font = layout.fontSizeNormal;
    final scale = MediaQuery.textScalerOf(context).scale(font) / font;
    final short = bounds.maxHeight < layout.quickListMaxHeight * scale;
    final many = _tabs.length > 2;
    final current = _tabs[_index];
    final position = '${_index + 1}/${_tabs.length}';
    final title = context.l10n.workQuick;
    final name = current.name;
    // Keep one status across layout changes. Read the short saved name
    // and position, leaving the URL and response details for exploration.
    final choice = [
      current.method,
      if (name != null && name.isNotEmpty) name,
    ].join(' ');
    // A fresh step starts with the selected row visible. In a low window
    // put it first and let the rest of the preview scroll into view.
    return Semantics(
      liveRegion: true,
      container: true,
      explicitChildNodes: true,
      label: '$title · $position · $choice',
      child: SingleChildScrollView(
        key: ValueKey((_revision, bounds.biggest, scale)),
        primary: false,
        padding: EdgeInsets.symmetric(
          horizontal: layout.pagePadding,
          vertical: short ? layout.tabSpacing : layout.pagePadding,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(' · $position'),
                ],
              ),
            ),
            if (many && !short) _preview(context, (_index - 1) % _tabs.length),
            _preview(context, _index),
            _preview(context, (_index + 1) % _tabs.length),
            if (many && short) _preview(context, (_index - 1) % _tabs.length),
            if (current.status case final status?) Text(status),
          ],
        ),
      ),
    );
  }

  Widget _preview(BuildContext ctx, int index) {
    final revision = _revision;
    final tab = _tabs[index];
    return ListTile(
      selected: index == _index,
      leading: Text(tab.method),
      title: Text(tab.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(tab.address, maxLines: 1, overflow: TextOverflow.ellipsis),
      // The pointer may be released after a key changes the preview but
      // before Flutter replaces the old rows, even after a full wrap.
      onTap: () {
        if (revision == _revision) _select(index);
      },
    );
  }

  void _select(int index) {
    if (_bloc case final bloc?) _tabs[index].activate(bloc);
    dispose();
  }

  KeyEventResult _key(KeyEvent event) {
    if (_overlay == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent &&
        (key == LogicalKeyboardKey.controlLeft ||
            key == LogicalKeyboardKey.controlRight) &&
        !keyboard.isControlPressed) {
      if (event.synthesized) {
        dispose();
      } else {
        _select(_index);
      }
    } else if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (key == LogicalKeyboardKey.escape) {
        dispose();
      } else if (key == LogicalKeyboardKey.tab &&
          keyboard.isControlPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isMetaPressed) {
        _advance(keyboard.isShiftPressed ? -1 : 1);
      }
    }
    return KeyEventResult.handled;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) dispose();
  }

  void dispose() {
    if (_overlay == null) return;
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _overlay
      ?..remove()
      ..dispose();
    _overlay = null;
    final bloc = _bloc;
    if (bloc != null && identical(_visits[bloc], this)) {
      _visits[bloc] = Object();
    }
    _tabs = const [];
    _bloc = null;
  }
}

Future<void> showRecentTabs(BuildContext context) async {
  final bloc = context.read<TabsBloc>();
  final s = context.l10n;
  final tabs = _previews(bloc, bloc.recentTabs, s);
  await showResponsiveDialog<void>(
    context,
    builder: (ctx) => ToolDialog(s.workQuick, [
      for (final t in tabs)
        ListTile(
          leading: Text(t.method),
          title: Text(t.title),
          subtitle: Text(t.address),
          onTap: () {
            if (ModalRoute.of(ctx)?.isCurrent != true) return;
            t.activate(bloc);
            Navigator.pop(ctx);
          },
        ),
    ], icon: Icons.tab),
  );
}
