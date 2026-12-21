// WORKSPACE-tab control for the Getman-owned git commit identity (name +
// email); see the class doc below for why it's never written to global git
// config.

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/settings_section.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/l10n/l10n.dart';

/// Settings control for the Getman-owned git commit identity: name + email
/// used to author commits Getman makes (Review Changes / pull-rebase /
/// conflict-resolve continue), passed inline via `git -c user.name=… -c
/// user.email=…` — never written to the user's git config. Lives next to the
/// WORKSPACE settings tile since it only matters once a workspace folder is
/// git-managed. Desktop/mobile only (there is no git on web).
class GitIdentitySettingsTile extends StatefulWidget {
  const new({super.key});

  @override
  State<GitIdentitySettingsTile> createState() =>
      _GitIdentitySettingsTileState();
}

class _GitIdentitySettingsTileState extends State<GitIdentitySettingsTile> {
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsBloc>().state.settings;
    _nameController = TextEditingController(text: s.gitUserName ?? '');
    _emailController = TextEditingController(text: s.gitUserEmail ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  // Multiple edits can arrive before the bloc emits. Always dispatch the
  // pair currently on screen so the second edit cannot undo the first.
  void _update(String _) {
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    context.read<SettingsBloc>().add(
      UpdateGitIdentity(
        name: name.isEmpty ? null : name,
        email: email.isEmpty ? null : email,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.tabSpacing,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSectionHeading(
            Icons.badge_outlined,
            context.l10n.commitIdentity,
          ),
          SizedBox(height: layout.tabSpacing),
          if (kIsWeb)
            Text(
              context.l10n.nativeOnly,
              style: settingsDescriptionStyle(context),
            )
          else ...[
            Text(
              context.l10n.commitIdentityHint,
              style: settingsDescriptionStyle(context),
            ),
            SizedBox(height: layout.tabSpacing),
            TextField(
              key: const ValueKey('git_identity_name_field'),
              controller: _nameController,
              style: settingsFieldStyle(context),
              decoration: InputDecoration(
                labelText: context.l10n.nameTitle,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: layout.inputPadding,
                  vertical: layout.inputPaddingVertical,
                ),
              ),
              onChanged: _update,
            ),
            SizedBox(height: layout.tabSpacing),
            TextField(
              key: const ValueKey('git_identity_email_field'),
              controller: _emailController,
              autocorrect: false,
              enableSuggestions: false,
              style: settingsFieldStyle(context),
              decoration: InputDecoration(
                labelText: context.l10n.emailTitle,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: layout.inputPadding,
                  vertical: layout.inputPaddingVertical,
                ),
              ),
              onChanged: _update,
            ),
          ],
        ],
      ),
    );
  }
}
