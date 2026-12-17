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
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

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
  final data = cubit.state.data;
  final current = data.groups[id];
  var color = data.colors[current] ?? 0;
  final colors = groupColors(context);
  await showResponsiveDialog<void>(
    context,
    builder: (dialog) => StatefulBuilder(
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
                leading: Icon(Icons.circle, color: tabColor(ctx, data, group)),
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
                      color == i ? Icons.check_circle : Icons.circle_outlined,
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
    ),
  );
}

class GroupRow extends StatelessWidget {
  const new(this.library, this.tabs, {super.key});
  final EditorLibrary library;
  final List<HttpRequestTabEntity> tabs;
  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final tab in tabs) {
      final name = library.groups[tab.tabId];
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

class QuickSwitcher {
  OverlayEntry? _overlay;
  List<HttpRequestTabEntity> _tabs = const [];
  int _index = 0;
  TabsBloc? _bloc;
  void step(BuildContext context, int direction) {
    if (_overlay == null) {
      final bloc = context.read<TabsBloc>();
      _tabs = bloc.recentTabs;
      if (_tabs.length < 2) return;
      _bloc = bloc;
      _index = 0;
      HardwareKeyboard.instance.addHandler(_key);
      _overlay = OverlayEntry(
        builder: (ctx) {
          final current = _tabs[_index];
          return Stack(
            children: [
              ModalBarrier(
                onDismiss: dispose,
                color: Theme.of(ctx).colorScheme.scrim.withValues(alpha: 0.3),
              ),
              Center(
                child: Card(
                  child: SizedBox(
                    width: ctx.appLayout.dialogWidth,
                    child: Padding(
                      padding: EdgeInsets.all(ctx.appLayout.pagePadding),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${ctx.l10n.workQuick} · ${_index + 1}/${_tabs.length}',
                          ),
                          for (var offset = -1; offset <= 1; offset++)
                            if (_tabs.length > 2 || offset >= 0)
                              _preview(ctx, (_index + offset) % _tabs.length),
                          if (current.response case final response?)
                            Text(
                              '${response.statusCode} · '
                              '${response.durationMs} ms',
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
      Overlay.of(context).insert(_overlay!);
    }
    _index = (_index + direction) % _tabs.length;
    _overlay?.markNeedsBuild();
  }

  Widget _preview(BuildContext ctx, int index) {
    final tab = _tabs[index];
    return ListTile(
      selected: index == _index,
      leading: Text(tab.config.method),
      title: Text(
        tab.titleWithFallback(ctx.l10n.newRequest),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        tab.config.url.split('?').first,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => _select(index),
    );
  }

  void _select(int index) {
    _bloc?.add(ActivateTab(_tabs[index].tabId));
    dispose();
  }

  bool _key(KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent &&
        (key == LogicalKeyboardKey.controlLeft ||
            key == LogicalKeyboardKey.controlRight)) {
      _select(_index);
    } else if (key == LogicalKeyboardKey.escape) {
      dispose();
      return true;
    }
    return false;
  }

  void dispose() {
    if (_overlay == null) return;
    HardwareKeyboard.instance.removeHandler(_key);
    _overlay
      ?..remove()
      ..dispose();
    _overlay = null;
    _tabs = const [];
    _bloc = null;
  }
}

Future<void> showRecentTabs(BuildContext context) async {
  final bloc = context.read<TabsBloc>();
  final s = context.l10n;
  await showResponsiveDialog<void>(
    context,
    builder: (ctx) => ToolDialog(s.workQuick, [
      for (final t in bloc.recentTabs)
        ListTile(
          leading: Text(t.config.method),
          title: Text(t.titleWithFallback(s.newRequest)),
          subtitle: Text(t.config.url.split('?').first),
          onTap: () {
            bloc.add(ActivateTab(t.tabId));
            Navigator.pop(ctx);
          },
        ),
    ], icon: Icons.tab),
  );
}
