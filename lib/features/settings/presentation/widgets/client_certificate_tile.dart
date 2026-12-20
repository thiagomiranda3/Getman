// NETWORK-tab control for the client-certificate (mTLS) trio: pick cert/key
// files + passphrase; see the class doc below for platform gating.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/client_certificate.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';

/// Settings control for a client certificate (mutual TLS). Picks a PEM cert +
/// PEM key file and an optional passphrase; the native Dio adapter builds a
/// SecurityContext from these. Desktop/mobile only — browsers own TLS, so the
/// web build shows a notice instead.
class ClientCertificateTile extends StatefulWidget {
  const new({super.key});

  @override
  State<ClientCertificateTile> createState() => _ClientCertificateTileState();
}

class _ClientCertificateTileState extends State<ClientCertificateTile> {
  late final TextEditingController _passphraseController;

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsBloc>().state.settings;
    _passphraseController = TextEditingController(
      text: s.clientCertPassphrase ?? '',
    );
  }

  @override
  void dispose() {
    _passphraseController.dispose();
    super.dispose();
  }

  String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;

  Future<void> _pick(BuildContext context, {required bool isCert}) async {
    final settings = context.read<SettingsBloc>();
    final current = settings.state.settings;
    final result = await FilePicker.pickFile(
      dialogTitle: isCert ? context.l10n.pickCert : context.l10n.pickKey,
    );
    if (result == null) return;
    final path = result.path;
    if (path == null) return;
    settings.add(
      UpdateClientCertificate(
        certPath: isCert ? path : current.clientCertPath,
        keyPath: isCert ? current.clientKeyPath : path,
        passphrase: current.clientCertPassphrase,
      ),
    );
  }

  Future<void> _bind() => NamePromptDialog.show(
    context,
    title: context.l10n.editorAssignHost,
    hintText: 'api.example.com:443',
    onConfirm: (text) {
      if (!mounted) return;
      final bloc = context.read<SettingsBloc>();
      final s = bloc.state.settings;
      final authority = ClientCertificate.normalize(text);
      final cert = s.clientCertPath;
      final key = s.clientKeyPath;
      if (authority == null ||
          cert == null ||
          key == null ||
          s.clientCertificates.any((c) => c.authority == authority)) {
        showAppSnackBar(context, context.l10n.editorHostError);
        return;
      }
      bloc.add(
        BindClientCertificate(
          ClientCertificate(
            authority: authority,
            certificate: cert,
            privateKey: key,
            passphrase: s.clientCertPassphrase,
          ),
        ),
      );
      _passphraseController.clear();
    },
  );

  void _remove(ClientCertificate identity) {
    final bloc = context.read<SettingsBloc>()
      ..add(UnbindClientCertificate(identity.authority));
    showAppSnackBar(
      context,
      context.l10n.deletedNamed(identity.authority),
      duration: const Duration(seconds: 5),
      actionLabel: context.l10n.undo,
      onAction: () {
        if (!bloc.isClosed) {
          bloc.add(BindClientCertificate(identity, undo: true));
        }
      },
    );
  }

  void _clear(BuildContext context) {
    _passphraseController.clear();
    context.read<SettingsBloc>().add(const UpdateClientCertificate());
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);

    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, n) =>
          p.settings.clientCertificates != n.settings.clientCertificates ||
          p.settings.clientCertPath != n.settings.clientCertPath ||
          p.settings.clientKeyPath != n.settings.clientKeyPath,
      builder: (context, state) {
        final certPath = state.settings.clientCertPath;
        final keyPath = state.settings.clientKeyPath;
        final hasAny = certPath != null || keyPath != null;

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.inputPadding,
            vertical: layout.tabSpacing,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.verified_user_outlined, size: layout.iconSize),
                  SizedBox(width: layout.tabSpacing),
                  Text(
                    context.l10n.clientCert,
                    style: TextStyle(
                      fontSize: layout.fontSizeNormal,
                      fontWeight: context.appTypography.titleWeight,
                    ),
                  ),
                ],
              ),
              SizedBox(height: layout.tabSpacing),
              if (kIsWeb)
                Text(
                  context.l10n.nativeOnly,
                  style: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                )
              else ...[
                for (final identity in state.settings.clientCertificates)
                  ListTile(
                    title: Text(identity.authority),
                    subtitle: Text(_fileName(identity.certificate)),
                    trailing: IconButton(
                      tooltip: context.l10n.delete,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _remove(identity),
                    ),
                  ),
                Text(context.l10n.editorCertScope),
                Text(
                  certPath == null
                      ? context.l10n.noCert
                      : context.l10n.certFile(_fileName(certPath)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                  ),
                ),
                Text(
                  keyPath == null
                      ? context.l10n.noKey
                      : context.l10n.keyFile(_fileName(keyPath)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                  ),
                ),
                SizedBox(height: layout.tabSpacing),
                TextField(
                  controller: _passphraseController,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: context.l10n.passphrase,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: layout.inputPadding,
                      vertical: layout.inputPaddingVertical,
                    ),
                  ),
                  onChanged: (val) {
                    final trimmed = val.trim();
                    context.read<SettingsBloc>().add(
                      UpdateClientCertificate(
                        certPath: certPath,
                        keyPath: keyPath,
                        passphrase: trimmed.isEmpty ? null : trimmed,
                      ),
                    );
                  },
                ),
                SizedBox(height: layout.tabSpacing),
                Wrap(
                  spacing: layout.tabSpacing,
                  children: [
                    TextButton(
                      onPressed: () => _pick(context, isCert: true),
                      child: Text(context.l10n.chooseCert),
                    ),
                    TextButton(
                      onPressed: () => _pick(context, isCert: false),
                      child: Text(context.l10n.chooseKey),
                    ),
                    if (certPath != null && keyPath != null)
                      FilledButton(
                        onPressed: _bind,
                        child: Text(context.l10n.editorAssignHost),
                      ),
                    if (hasAny)
                      TextButton(
                        onPressed: () => _clear(context),
                        child: Text(context.l10n.clear),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
