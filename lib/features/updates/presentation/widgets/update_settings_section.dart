// GENERAL-tab auto-update settings block; see class doc below. Hidden on web.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';

/// GENERAL-tab settings block: "check on startup" toggle + a manual
/// "Check for updates" button. Hidden on web (no desktop updater there).
class UpdateSettingsSection extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || const bool.fromEnvironment('GETMAN_PORTABLE')) {
      return const SizedBox.shrink();
    }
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
          builder: (context, state) => settingsToggle(
            context,
            title: context.l10n.startupUpdate,
            icon: Icons.system_update,
            switchKey: const ValueKey('check_updates_switch'),
            value: state.settings.checkForUpdatesOnStartup,
            onChanged: (v) =>
                bloc.add(UpdateCheckForUpdatesOnStartup(enabled: v)),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.inputPadding,
            vertical: layout.tabSpacing,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: layout.tabSpacing,
              runSpacing: layout.tabSpacing,
              children: [
                Column(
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
                      builder: (context, _) {
                        final current = controller.currentVersion;
                        final latest = controller.backgroundVersion;
                        return Text(
                          current == null
                              ? 'Getman'
                              : latest == null
                              ? 'Getman $current'
                              : context.l10n.versionAvailable(current, latest),
                          style: TextStyle(fontSize: layout.fontSizeSmall),
                        );
                      },
                    ),
                  ],
                ),
                TextButton(
                  key: const ValueKey('check_updates_button'),
                  onPressed: controller.checkNow,
                  child: Text(context.l10n.checkUpdates),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
