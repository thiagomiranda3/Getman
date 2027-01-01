// Workspace navigation. Global tools stay reachable from either sidebar tab.
// Collection commands belong to the tree and follow its search field.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/features/collections/presentation/widgets/collections_list.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';
import 'package:getman/features/history/presentation/widgets/history_list.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/widgets/request_tools_menu.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';

/// The drawer and inline sidebar share navigation for this workspace only.
class SideMenuSession {
  int _activeSection = 0;
  final _collections = CollectionsListSession();
  final _history = SidebarListSession();
}

class SideMenu extends StatelessWidget {
  const new({this.session, super.key});

  final SideMenuSession? session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return DefaultTabController(
      length: 2,
      initialIndex: session?._activeSection ?? 0,
      child: Material(
        color: context.appDecoration.navigationSurface == null
            ? theme.colorScheme.surface
            : Colors.transparent,
        child: Column(
          children: [
            const _SideMenuHeader(),
            BrandedTabBar(
              labels: [context.l10n.collections, context.l10n.history],
              padding: EdgeInsets.zero,
              labelPadding: EdgeInsets.symmetric(
                horizontal: layout.tabSpacing / 2,
              ),
              tabKeyPrefix: 'menutab',
              tabIds: const ['COLLECTIONS', 'HISTORY'],
            ),
            Divider(
              height: layout.borderThin,
              thickness: layout.borderThin,
              color: theme.dividerColor,
            ),
            Expanded(child: _MenuPages(session)),
            // Opening Settings or the palette should not discard the active
            // editor's focus history on desktop pointer-down.
            const TextFieldTapRegion(child: _WorkspaceFooter()),
          ],
        ),
      ),
    );
  }
}

class _MenuPages extends StatefulWidget {
  const new(this.session);
  final SideMenuSession? session;

  @override
  State<_MenuPages> createState() => _MenuPagesState();
}

class _MenuPagesState extends State<_MenuPages> {
  TabController? _tabs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.of(context);
    if (identical(tabs, _tabs)) return;
    _tabs?.removeListener(_remember);
    _tabs = tabs..addListener(_remember);
  }

  void _remember() => widget.session?._activeSection = _tabs!.index;

  @override
  void dispose() {
    _tabs?.removeListener(_remember);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TabBarView(
    children: [
      CollectionsList(session: widget.session?._collections),
      HistoryList(session: widget.session?._history),
    ],
  );
}

class _SideMenuHeader extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints(minHeight: layout.tabBarHeight),
      padding: EdgeInsetsDirectional.only(
        start: layout.inputPadding,
        end: layout.tabSpacing,
      ),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(
                        context.appShape.buttonRadius,
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(layout.brandInset),
                      child: CustomPaint(
                        size: Size.square(layout.iconSize),
                        painter: _GetmanMark(colors.onPrimary),
                      ),
                    ),
                  ),
                  SizedBox(width: layout.tabSpacing),
                  Text(
                    'GETMAN',
                    style: TextStyle(
                      fontWeight: context.appTypography.displayWeight,
                      fontSize: layout.headerFontSize,
                      color: colors.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (context.read<EditorLibraryCubit?>() != null)
            const RequestToolsMenu(),
          context.appDecoration.wrapInteractive(
            child: IconButton(
              key: const ValueKey('developer_toolbox_button'),
              icon: Icon(Icons.handyman_outlined, size: layout.iconSize),
              tooltip: context.l10n.developerToolbox,
              onPressed: () => unawaited(DeveloperToolboxDialog.show(context)),
            ),
          ),
        ],
      ),
    );
  }
}

// Original G from assets/brand/icon_small.svg, in its 1024-unit viewBox.
// The theme provides the same foreground contrast as the primary action.
class _GetmanMark extends CustomPainter {
  const new(this.ink);
  final Color ink;

  static final _glyph = Path()
    ..moveTo(928, 96)
    ..lineTo(96, 96)
    ..lineTo(96, 928)
    ..lineTo(928, 928)
    ..lineTo(928, 480)
    ..lineTo(512, 480)
    ..lineTo(512, 640)
    ..lineTo(768, 640)
    ..lineTo(768, 768)
    ..lineTo(256, 768)
    ..lineTo(256, 256)
    ..lineTo(928, 256)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 1024)
      ..drawPath(_glyph, Paint()..color = ink)
      ..restore();
  }

  @override
  bool shouldRepaint(_GetmanMark oldDelegate) => oldDelegate.ink != ink;
}

class _WorkspaceFooter extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final strings = context.l10n;
    final update = context.select<UpdateController?, bool>(
      (controller) => controller?.backgroundVersion != null,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.dividerColor, width: layout.borderThin),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(layout.tabSpacing),
        child: Row(
          children: [
            const Expanded(child: _PaletteButton()),
            SizedBox(width: layout.tabSpacing),
            context.appDecoration.wrapInteractive(
              child: IconButton(
                key: const ValueKey('settings_button'),
                icon: Badge(
                  isLabelVisible: update,
                  backgroundColor: theme.colorScheme.primary,
                  smallSize: layout.smallIconSize / 2,
                  child: Icon(Icons.settings_outlined, size: layout.iconSize),
                ),
                tooltip: update
                    ? '${strings.settings} · ${strings.updateAvailable}'
                    : strings.settings,
                onPressed: () => unawaited(SettingsDialog.show(context)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaletteButton extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final strings = context.l10n;
    final theme = Theme.of(context);
    final hint = shortcutHint(
      AppShortcutAction.commandPalette,
      useMeta: useMetaShortcuts,
    );
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: layout.fontSizeNormal,
    );
    final hintStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: layout.fontSizeSmall,
      color: theme.colorScheme.onSurface.withValues(alpha: .75),
    );
    // Prefer the full translated title to a shortcut that would truncate it.
    final textWidth = TextPainter.computeWidth(
      text: TextSpan(
        text: strings.paletteTitle,
        style: labelStyle,
        children: [TextSpan(text: hint, style: hintStyle)],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final fullWidth = textWidth + layout.smallIconSize + 4 * layout.tabSpacing;
    return LayoutBuilder(
      builder: (context, constraints) => Tooltip(
        message: strings.paletteTitle,
        child: TextButton(
          key: const ValueKey('sidebar_palette'),
          style: TextButton.styleFrom(
            textStyle: labelStyle,
            foregroundColor: theme.colorScheme.onSurface,
            backgroundColor: theme.colorScheme.onSurface.withValues(alpha: .05),
            padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                context.appShape.buttonRadius,
              ),
            ),
          ),
          onPressed: () {
            Scaffold.maybeOf(context)?.closeDrawer();
            Actions.invoke(context, const CommandPaletteIntent());
          },
          child: Row(
            spacing: layout.tabSpacing,
            children: [
              Icon(Icons.search, size: layout.smallIconSize),
              Expanded(
                child: Text(
                  strings.paletteTitle,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
              if (!context.isPhone && constraints.maxWidth >= fullWidth)
                Text(hint, style: hintStyle),
            ],
          ),
        ),
      ),
    );
  }
}
