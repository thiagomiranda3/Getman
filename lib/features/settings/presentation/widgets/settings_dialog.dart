// The five-tab SETTINGS dialog (GENERAL/APPEARANCE/NETWORK/WORKSPACE/
// SHORTCUTS); SettingsDialog.show(initialTab:) deep-links a specific pane.
// Keep the certificate Undo above the modal barrier across width changes.

import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/widgets/settings_network_tab.dart';
import 'package:getman/features/settings/presentation/widgets/settings_shortcuts_tab.dart';
import 'package:getman/features/settings/presentation/widgets/settings_tabs.dart';
import 'package:getman/l10n/l10n.dart';

/// The settings panes, in tab order. Callers deep-link a pane by passing one to
/// [SettingsDialog.show] (e.g. the Review Changes button sends a user with no
/// workspace connected straight to [SettingsTab.workspace]).
enum SettingsTab { general, appearance, network, workspace, shortcuts }

class SettingsDialog extends StatefulWidget {
  const new({this.initialTab = SettingsTab.general, super.key});

  final SettingsTab initialTab;

  static Future<void> show(
    BuildContext context, {
    SettingsTab initialTab = SettingsTab.general,
  }) {
    final bloc = context.read<SettingsBloc>();
    return showDialogWithFeedback(
      context,
      builder: (_) => BlocProvider.value(
        value: bloc,
        child: SettingsDialog(initialTab: initialTab),
      ),
    );
  }

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog>
    with SingleTickerProviderStateMixin {
  // Order must match SettingsTab (its index selects the tab + the pane).
  List<String> get _tabLabels => <String>[
    context.l10n.general,
    context.l10n.appearance,
    context.l10n.network,
    context.l10n.workspace,
    context.l10n.shortcuts,
  ];

  late final TabController _tabController;
  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: SettingsTab.values.length,
      initialIndex: widget.initialTab.index,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final fullscreen = context.isDialogFullscreen;
    final media = MediaQuery.sizeOf(context);

    final tabDivider = Divider(
      height: layout.settingsDividerThickness,
      thickness: layout.settingsDividerThickness,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.2),
    );

    final tabbed = Column(
      children: [
        // Breathing room under the SETTINGS title before the tab bar.
        SizedBox(height: layout.tabSpacing),
        tabDivider,
        BrandedTabBar(
          controller: _tabController,
          labels: _tabLabels,
          isScrollable: true,
          tabKeyPrefix: 'settingstab',
          tabIds: const [
            'GENERAL',
            'APPEARANCE',
            'NETWORK',
            'WORKSPACE',
            'SHORTCUTS',
          ],
          // The tab strip is already framed by a divider above and below; a
          // tab top border would double up against the upper divider.
          topIndicatorBorder: false,
          // Center the tabs with equal space on both sides instead of the
          // scrollable default's leading offset (which pushes them right).
          tabAlignment: TabAlignment.center,
        ),
        tabDivider,
        SizedBox(height: layout.tabSpacing),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              SettingsGeneralTab(tabs: _tabController),
              const SettingsAppearanceTab(),
              const SettingsNetworkTab(),
              const SettingsWorkspaceTab(),
              const SettingsShortcutsTab(),
            ],
          ),
        ),
        const SaveFailureNotice(preferencesOnly: true),
      ],
    );

    final content = fullscreen
        ? tabbed
        : SizedBox(
            width: math.min(layout.settingsDialogWidth, media.width),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(
                  layout.settingsDialogHeight,
                  media.height * 0.7,
                ),
              ),
              child: tabbed,
            ),
          );

    return ResponsiveDialogScaffold(
      title: Text(context.l10n.settings),
      contentPadding: EdgeInsets.zero,
      content: content,
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(context),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }
}
