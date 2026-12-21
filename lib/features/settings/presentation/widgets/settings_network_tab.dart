// Network pane. The proxy writes through on each edit without rebuilding
// the surrounding timeout, certificate and redirect controls.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/cookies/presentation/widgets/cookie_manager_dialog.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/client_certificate_tile.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/settings/presentation/widgets/settings_pane.dart';
import 'package:getman/l10n/l10n.dart';

class SettingsNetworkTab extends StatelessWidget {
  const new({super.key});
  @override
  Widget build(BuildContext context) {
    final followRedirects = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.followRedirects,
    );
    final verifySsl = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.verifySsl,
    );
    final bloc = context.read<SettingsBloc>();

    return settingsPane(context, [
      SettingRow(
        title: context.l10n.connectTimeout,
        icon: Icons.timer_outlined,
        trailing: SettingsNumberField(
          read: (s) => s.connectTimeoutMs,
          update: UpdateConnectTimeout.new,
        ),
      ),
      SettingRow(
        title: context.l10n.sendTimeout,
        icon: Icons.upload_outlined,
        trailing: SettingsNumberField(
          read: (s) => s.sendTimeoutMs,
          update: UpdateSendTimeout.new,
        ),
      ),
      SettingRow(
        title: context.l10n.receiveTimeout,
        icon: Icons.download_outlined,
        trailing: SettingsNumberField(
          read: (s) => s.receiveTimeoutMs,
          update: UpdateReceiveTimeout.new,
          fieldKey: const ValueKey('receive_timeout_field'),
        ),
      ),
      settingsToggle(
        context,
        title: context.l10n.followRedirects,
        icon: Icons.alt_route,
        value: followRedirects,
        onChanged: (v) => bloc.add(UpdateFollowRedirects(value: v)),
      ),
      if (followRedirects)
        SettingRow(
          title: context.l10n.maxRedirects,
          icon: Icons.repeat,
          trailing: SettingsNumberField(
            read: (s) => s.maxRedirects,
            update: UpdateMaxRedirects.new,
          ),
        ),
      settingsToggle(
        context,
        title: context.l10n.verifySsl,
        icon: Icons.lock_outline,
        value: verifySsl,
        onChanged: (v) => bloc.add(UpdateVerifySsl(value: v)),
      ),
      const _ProxyField(),
      const ClientCertificateTile(),
      SettingRow(
        title: context.l10n.cookies,
        icon: Icons.cookie_outlined,
        below: Wrap(
          spacing: context.appLayout.tabSpacing,
          runSpacing: context.appLayout.tabSpacing,
          children: [
            TextButton(
              key: const ValueKey('cookies_manage_button'),
              onPressed: () => CookieManagerDialog.show(context),
              child: Text(context.l10n.manage),
            ),
            TextButton(
              onPressed: () => _confirmClearCookies(context),
              child: Text(context.l10n.clear),
            ),
          ],
        ),
      ),
    ]);
  }

  void _confirmClearCookies(BuildContext context) {
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.clearCookies,
        message: context.l10n.clearCookieWarning,
        confirmLabel: context.l10n.clear,
        onConfirm: () async {
          final messenger = ScaffoldMessenger.of(context);
          final strings = context.l10n;
          final store = context.read<CookieStore>();
          await store.clear();
          showAppSnackBarVia(messenger, strings.cookiesCleared);
        },
      ),
    );
  }
}

class _ProxyField extends StatefulWidget {
  const new();
  @override
  State<_ProxyField> createState() => _ProxyFieldState();
}

class _ProxyFieldState extends State<_ProxyField> {
  late final TextEditingController _proxyController;
  @override
  void initState() {
    super.initState();
    _proxyController = TextEditingController(
      text: context.read<SettingsBloc>().state.settings.proxyUrl ?? '',
    );
  }

  @override
  void dispose() {
    _proxyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<SettingsBloc>();
    return SettingRow(
      title: context.l10n.proxy,
      icon: Icons.lan_outlined,
      below: Semantics(
        label: context.l10n.proxy,
        child: TextField(
          controller: _proxyController,
          style: settingsFieldStyle(context),
          autocorrect: false,
          enableSuggestions: false,
          decoration: settingsInputDecoration(
            context,
            hint: context.l10n.proxyExample,
          ),
          onChanged: (val) {
            final trimmed = val.trim();
            bloc.add(UpdateProxyUrl(trimmed.isEmpty ? null : trimmed));
          },
        ),
      ),
    );
  }
}
