// "+" button at the end of the tab strip; dispatches AddTab on TabsBloc.

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/hover_highlight.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';

class AddTabButton extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final tooltip = kIsWeb || context.isPhone
        ? context.l10n.newTab
        : context.l10n.newTabTooltip(
            shortcutHint(AppShortcutAction.newTab, useMeta: useMetaShortcuts),
          );
    return HoverHighlight(
      decoration: (hovered) => BoxDecoration(
        color: hovered ? theme.hoverColor : theme.scaffoldBackgroundColor,
        border: Border(
          left: BorderSide(
            color: theme.dividerColor,
            width: layout.borderThick,
          ),
        ),
      ),
      child: context.appDecoration.wrapInteractive(
        child: IconButton(
          key: const ValueKey('add_tab_button'),
          tooltip: tooltip,
          icon: Icon(
            Icons.add,
            size: layout.addIconSize,
            color: theme.colorScheme.onSurface,
          ),
          onPressed: () => context.read<TabsBloc>().add(const AddTab()),
        ),
      ),
    );
  }
}
