// General, appearance and workspace panes. Only options rendered by each
// pane can refresh it. Numeric editors subscribe to their own values.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/appearance_preview.dart';
import 'package:getman/features/settings/presentation/widgets/backup_settings_tile.dart';
import 'package:getman/features/settings/presentation/widgets/git_identity_settings_tile.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/settings/presentation/widgets/settings_pane.dart';
import 'package:getman/features/updates/presentation/widgets/update_settings_section.dart';
import 'package:getman/l10n/l10n.dart';

class SettingsGeneralTab extends StatelessWidget {
  const new({this.tabs, super.key});
  final TabController? tabs;

  @override
  Widget build(BuildContext context) {
    final languageCode = context.select<SettingsBloc, String?>(
      (b) => b.state.settings.languageCode,
    );
    final saveResponseInHistory = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.saveResponseInHistory,
    );
    final alwaysPrettifyLargeResponses = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.alwaysPrettifyLargeResponses,
    );
    final saveLargeResponsesInHistory = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.saveLargeResponsesInHistory,
    );
    final bloc = context.read<SettingsBloc>();
    return settingsPane(context, [
      SettingsChoice(
        title: context.l10n.language,
        icon: Icons.language,
        fieldKey: const ValueKey('language_dropdown'),
        value: languageOverride(languageCode)?.languageCode ?? '',
        items: [
          DropdownMenuItem(value: '', child: Text(context.l10n.systemDefault)),
          for (final locale in AppLocalizations.supportedLocales)
            DropdownMenuItem(
              value: locale.languageCode,
              child: Text(lookupAppLocalizations(locale).languageName),
            ),
        ],
        onChanged: (code) {
          if (code != null) {
            bloc.add(UpdateLanguageCode(code.isEmpty ? null : code));
          }
        },
      ),
      SettingRow(
        title: context.l10n.historyLimit,
        icon: Icons.history_toggle_off,
        trailing: SettingsNumberField(
          read: (s) => s.historyLimit,
          update: UpdateHistoryLimit.new,
          fieldKey: const ValueKey('history_limit_field'),
        ),
      ),
      settingsToggle(
        context,
        title: context.l10n.saveResponseTitle,
        icon: Icons.save_outlined,
        value: saveResponseInHistory,
        onChanged: (v) => bloc.add(UpdateSaveResponseInHistory(save: v)),
      ),
      settingsToggle(
        context,
        title: context.l10n.prettifyLarge,
        icon: Icons.data_object,
        subtitle: context.l10n.prettifyHint,
        value: alwaysPrettifyLargeResponses,
        onChanged: (v) =>
            bloc.add(UpdateAlwaysPrettifyLargeResponses(value: v)),
      ),
      SettingRow(
        title: context.l10n.responseLimit,
        icon: Icons.history,
        subtitle: context.l10n.responseLimitHint,
        trailing: SettingsNumberField(
          read: (s) => s.responseHistoryLimit,
          update: UpdateResponseHistoryLimit.new,
          fieldKey: const ValueKey('response_history_limit_field'),
        ),
      ),
      settingsToggle(
        context,
        switchKey: const ValueKey('save_large_responses_switch'),
        title: context.l10n.saveLarge,
        icon: Icons.save_alt,
        subtitle: context.l10n.saveLargeHint,
        value: saveLargeResponsesInHistory,
        onChanged: (v) => bloc.add(UpdateSaveLargeResponsesInHistory(value: v)),
      ),
      UpdateSettingsSection(tabs: tabs),
    ]);
  }
}

class SettingsAppearanceTab extends StatelessWidget {
  const new({super.key});
  @override
  Widget build(BuildContext context) {
    final isDarkMode = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.isDarkMode,
    );
    final themeId = context.select<SettingsBloc, String>(
      (b) => b.state.settings.themeId,
    );
    final isCompactMode = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.isCompactMode,
    );
    final bloc = context.read<SettingsBloc>();
    return settingsPane(context, [
      settingsToggle(
        context,
        title: context.l10n.darkMode,
        icon: isDarkMode ? Icons.dark_mode : Icons.light_mode,
        value: isDarkMode,
        onChanged: (v) => bloc.add(UpdateDarkMode(isDarkMode: v)),
      ),
      SettingsChoice(
        title: context.l10n.theme,
        icon: Icons.palette_outlined,
        fieldKey: const ValueKey('theme_dropdown'),
        value: resolveThemeDescriptor(themeId).id,
        items: [
          for (final descriptor in appThemes.values)
            DropdownMenuItem(
              value: descriptor.id,
              child: Text(descriptor.displayName),
            ),
        ],
        onChanged: (value) {
          if (value != null) bloc.add(UpdateThemeId(value));
        },
      ),
      settingsToggle(
        context,
        title: context.l10n.compactMode,
        icon: Icons.view_compact,
        value: isCompactMode,
        onChanged: (v) => bloc.add(UpdateCompactMode(isCompactMode: v)),
      ),
      AppearancePreview(
        themeName: resolveThemeDescriptor(themeId).displayName,
        dark: isDarkMode,
        compact: isCompactMode,
      ),
    ]);
  }
}

class SettingsWorkspaceTab extends StatelessWidget {
  const new({super.key});
  @override
  Widget build(BuildContext context) {
    return settingsPane(context, const [
      WorkspaceSettingsTile(),
      GitIdentitySettingsTile(),
      BackupSettingsTile(),
    ]);
  }
}
