// GENERAL-tab auto-update settings block; see class doc below. Hidden on web.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';

/// GENERAL-tab settings block: "check on startup" toggle + a manual
/// "Check for updates" button. Hidden on web (no desktop updater there).
class UpdateSettingsSection extends StatelessWidget {
  const UpdateSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    final layout = context.appLayout;
    final controller = context.read<UpdateController>();
    final bloc = context.read<SettingsBloc>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BlocBuilder<SettingsBloc, SettingsState>(
          buildWhen: (p, n) =>
              p.settings.checkForUpdatesOnStartup !=
              n.settings.checkForUpdatesOnStartup,
          // A transparency Material gives the row its own ink surface. Under
          // the glass theme the settings dialog wraps its content in a frosted
          // card (a colored DecoratedBox); Flutter 3.44 asserts when a
          // ListTile's nearest background ancestor is that colored box rather
          // than a Material.
          builder: (context, state) => Material(
            type: MaterialType.transparency,
            child: ListTile(
              contentPadding: EdgeInsets.symmetric(
                horizontal: layout.inputPadding,
              ),
              leading: Icon(Icons.system_update, size: layout.iconSize),
              title: Text(
                context.l10n.startupUpdate,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                ),
              ),
              trailing: KeyedSubtree(
                key: const ValueKey('check_updates_switch'),
                child: context.appComponents.toggle(
                  context,
                  value: state.settings.checkForUpdatesOnStartup,
                  onChanged: (v) =>
                      bloc.add(UpdateCheckForUpdatesOnStartup(enabled: v)),
                ),
              ),
              onTap: () => bloc.add(
                UpdateCheckForUpdatesOnStartup(
                  enabled: !state.settings.checkForUpdatesOnStartup,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.inputPadding,
            vertical: layout.tabSpacing,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.updates,
                      style: TextStyle(
                        fontSize: layout.fontSizeNormal,
                        fontWeight: context.appTypography.titleWeight,
                      ),
                    ),
                    SizedBox(height: layout.inputPaddingVertical),
                    AnimatedBuilder(
                      animation: controller,
                      builder: (context, _) => Text(
                        controller.currentVersion == null
                            ? 'Getman'
                            : 'Getman ${controller.currentVersion}',
                        style: TextStyle(fontSize: layout.fontSizeSmall),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: layout.tabSpacing),
              TextButton(
                key: const ValueKey('check_updates_button'),
                onPressed: controller.checkNow,
                child: Text(context.l10n.checkUpdates),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
