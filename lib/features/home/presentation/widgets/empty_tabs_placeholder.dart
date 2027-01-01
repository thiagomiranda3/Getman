// Zero-tabs empty state (shown when a panel has no open tabs, incl. a
// freshly-added panel — there is no auto-seed). See class doc below.

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';

/// Empty-state shown in the content area when no tabs are open: a hint + a
/// "NEW REQUEST" button.
class EmptyTabsPlaceholder extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    if (context.select<TabsBloc, bool>((b) => b.state.workspaceUnread)) {
      final strings = context.l10n;
      return Semantics(
        liveRegion: true,
        child: PaneEmptyState(
          icon: Icons.folder_off_outlined,
          title: strings.tabsReadError,
          hint: strings.tabsReadHelp,
          footer: context.appDecoration.wrapInteractive(
            child: ElevatedButton.icon(
              icon: Icon(Icons.refresh, size: context.appLayout.smallIconSize),
              onPressed: () => context.read<TabsBloc>().add(const LoadTabs()),
              label: Text(strings.persistenceRetry),
            ),
          ),
        ),
      );
    }
    final layout = context.appLayout;
    final largeLabels = PaneEmptyState.compactActionInsets(context);
    return PaneEmptyState(
      icon: Icons.tab_outlined,
      title: context.l10n.noOpenTabs,
      // Browsers reserve Ctrl/⌘+N for their own New Window command.
      hint: kIsWeb || context.isPhone
          ? null
          : context.l10n.newRequestHint(
              shortcutHint(AppShortcutAction.newTab, useMeta: useMetaShortcuts),
            ),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: layout.tabSpacing,
        children: [
          context.appDecoration.wrapInteractive(
            child: ElevatedButton.icon(
              icon: Icon(Icons.add, size: layout.smallIconSize),
              onPressed: () => context.read<TabsBloc>().add(const AddTab()),
              style: ElevatedButton.styleFrom(
                padding: largeLabels
                    ? EdgeInsets.all(layout.tabSpacing)
                    : EdgeInsets.symmetric(
                        horizontal: layout.buttonPaddingHorizontal,
                        vertical: layout.buttonPaddingVertical,
                      ),
              ),
              label: Text(context.l10n.newRequest, textAlign: TextAlign.center),
            ),
          ),
          if (context.read<TabsBloc>().canReopenClosedTab)
            TextButton.icon(
              icon: Icon(Icons.restore, size: layout.smallIconSize),
              style: largeLabels
                  ? TextButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: layout.tabSpacing,
                      ),
                    )
                  : null,
              label: Text(context.l10n.reopenTab, textAlign: TextAlign.center),
              onPressed: () =>
                  context.read<TabsBloc>().add(const ReopenClosedTab()),
            ),
        ],
      ),
    );
  }
}
