// Desktop/drawer side menu: header (logo + new-folder/settings buttons) over
// a COLLECTIONS/HISTORY BrandedTabBar + TabBarView.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collections_list.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';
import 'package:getman/features/history/presentation/widgets/history_list.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/widgets/request_tools_menu.dart';
import 'package:getman/l10n/l10n.dart';

class SideMenu extends StatelessWidget {
  const SideMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return DefaultTabController(
      length: 2,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
        ),
        child: Column(
          children: [
            const _SideMenuHeader(),
            Container(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: theme.dividerColor,
                    width: layout.borderThick,
                  ),
                ),
              ),
              child: BrandedTabBar(
                labels: [context.l10n.collections, context.l10n.history],
                padding: EdgeInsets.zero,
                labelPadding: EdgeInsets.symmetric(
                  horizontal: layout.tabSpacing / 2,
                ),
                tabKeyPrefix: 'menutab',
                tabIds: const ['COLLECTIONS', 'HISTORY'],
              ),
            ),
            const Expanded(
              child: TabBarView(
                children: [
                  CollectionsList(),
                  HistoryList(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideMenuHeader extends StatelessWidget {
  const _SideMenuHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.headerPaddingVertical,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (context.read<EditorLibraryCubit?>() != null) ...[
                    const RequestToolsMenu(),
                    SizedBox(width: layout.tabSpacing),
                  ],
                  Text(
                    'GETMAN',
                    style: TextStyle(
                      fontWeight: context.appTypography.displayWeight,
                      fontSize: layout.headerFontSize,
                      color: theme.colorScheme.onSurface,
                      letterSpacing: -1,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(width: layout.tabSpacing),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              context.appDecoration.wrapInteractive(
                child: IconButton(
                  key: const ValueKey('developer_toolbox_button'),
                  icon: Icon(
                    Icons.handyman_outlined,
                    color: theme.colorScheme.onSurface,
                    size: layout.iconSize,
                  ),
                  tooltip: context.l10n.developerToolbox,
                  onPressed: () =>
                      unawaited(DeveloperToolboxDialog.show(context)),
                ),
              ),
              context.appDecoration.wrapInteractive(
                child: IconButton(
                  key: const ValueKey('new_folder_button'),
                  icon: Icon(
                    Icons.create_new_folder,
                    color: theme.colorScheme.onSurface,
                    size: layout.iconSize,
                  ),
                  tooltip: context.l10n.newFolder,
                  onPressed: () => _showNewFolderDialog(context),
                ),
              ),
              context.appDecoration.wrapInteractive(
                child: IconButton(
                  key: const ValueKey('settings_button'),
                  icon: Icon(
                    Icons.settings,
                    color: theme.colorScheme.onSurface,
                    size: layout.iconSize,
                  ),
                  tooltip: context.l10n.settings,
                  onPressed: () => _showSettingsDialog(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showNewFolderDialog(BuildContext context) {
    final bloc = context.read<CollectionsBloc>();
    unawaited(
      NamePromptDialog.show(
        context,
        title: context.l10n.newFolder,
        hintText: context.l10n.folderName,
        confirmLabel: context.l10n.create,
        onConfirm: (name) => bloc.add(AddFolder(name)),
      ),
    );
  }

  void _showSettingsDialog(BuildContext context) {
    unawaited(SettingsDialog.show(context));
  }
}
