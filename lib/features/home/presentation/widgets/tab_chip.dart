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

    final strings = context.l10n;
    return BlocSelector<
      TabsBloc,
      TabsState,
      ({String? panelName, int index, int count, String title})
    >(
      selector: (state) => (
        panelName: state.activePanel?.name,
        index: state.activeIndex,
        count: state.tabs.length,
        title:
            state.activeTab?.titleWithFallback(strings.newRequest) ??
            strings.noTabs,
      ),
      builder: (context, selection) {
        final panelName = selection.panelName;

        return InkWell(
          onTap: panelName == null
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
                      panelName == null
                          ? '0'
                          : selection.count == 0
                          ? '$panelName · 0 ▾'
                          : '$panelName · ${selection.index + 1}/${selection.count} ▾',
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
                    selection.title,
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
