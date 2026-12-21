// Narrow-layout stand-in for the full tab strip; see class doc below.

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_switcher_sheet.dart';
import 'package:getman/l10n/l10n.dart';

/// Compact tab indicator for narrow layouts: shows "active/total" + the active
/// tab title, and opens the [TabSwitcherSheet] on tap.
class TabChip extends StatelessWidget {
  const new({required this.onRequestClose, super.key});
  final Future<bool> Function(BuildContext, String) onRequestClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return BlocBuilder<TabsBloc, TabsState>(
      // Subscribes on its own (the shell gates out per-tab changes) so the
      // chip title tracks the URL while the user types.
      buildWhen: (prev, next) =>
          prev.activeIndex != next.activeIndex ||
          prev.tabs.length != next.tabs.length ||
          prev.activePanelId != next.activePanelId ||
          prev.activePanel?.name != next.activePanel?.name ||
          prev.activeTab?.displayTitle != next.activeTab?.displayTitle,
      builder: (context, state) {
        final tabs = state.tabs;
        final activeIndex = state.activeIndex;
        final panelName = state.activePanel?.name ?? '';
        final title =
            state.activeTab?.titleWithFallback(context.l10n.newRequest) ??
            context.l10n.noTabs;

        return InkWell(
          onTap: state.activePanel == null
              ? null
              : () => TabSwitcherSheet.show(
                  context,
                  onRequestClose: (tabId) => onRequestClose(context, tabId),
                ),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
            child: Row(
              children: [
                Flexible(
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: layout.tabSpacing,
                      vertical: layout.tabSpacing / 2,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      border: Border.all(
                        color: theme.dividerColor,
                        width: layout.borderThin,
                      ),
                      borderRadius: BorderRadius.circular(
                        context.appShape.panelRadius,
                      ),
                    ),
                    child: Text(
                      state.activePanel == null
                          ? '0'
                          : tabs.isEmpty
                          ? '$panelName · 0 ▾'
                          : '$panelName · ${activeIndex + 1}/${tabs.length} ▾',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.colorScheme.onPrimary,
                        fontSize: layout.fontSizeNormal,
                        fontWeight: context.appTypography.displayWeight,
                      ),
                    ),
                  ),
                ),
                SizedBox(width: layout.tabSpacing),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: layout.fontSizeNormal,
                      fontWeight: context.appTypography.titleWeight,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
