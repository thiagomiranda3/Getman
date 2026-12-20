// Paints the saved theme while native storage opens in parallel.
// The initializer starts exactly once during mount; no
// provider/shortcut can send requests before cookies and environments are ready.
// Failures keep the window visible instead of leaving an invisible failed boot.
import 'dart:async';

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:getman/l10n/l10n.dart';

class StartupGate extends StatefulWidget {
  const new({
    required this.settings,
    required this.initialize,
    this.vault,
    super.key,
  });

  final SettingsEntity settings;
  final VaultRepository? vault;
  final Future<Widget> Function() initialize;

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  Widget? _app;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.vault?.locked != true) unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      final app = await widget.initialize();
      if (mounted) setState(() => _app = app);
    } on Object catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack, library: 'startup'),
      );
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_app != null) return _app!;
    final settings = widget.settings;
    return MaterialApp(
      title: 'GETMAN',
      locale: languageOverride(settings.languageCode),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      localeListResolutionCallback: resolveLanguage,
      debugShowCheckedModeBanner: false,
      themeAnimationDuration: Duration.zero,
      theme: resolveThemeData(
        settings.themeId,
        settings.isDarkMode ? Brightness.dark : Brightness.light,
        isCompact: settings.isCompactMode,
      ),
      // No routes, overlays or scaffold until the editor is ready.
      home: widget.vault?.locked == true
          ? _Unlock(vault: widget.vault!, onReady: _initialize)
          : null,
      builder: (context, child) =>
          child ??
          ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Center(
              child: _failed
                  ? Text(context.l10n.startupFailed)
                  : const CircularProgressIndicator(),
            ),
          ),
    );
  }
}

class _Unlock extends StatefulWidget {
  const new({required this.vault, required this.onReady});
  final VaultRepository vault;
  final Future<void> Function() onReady;
  @override
  State<_Unlock> createState() => _UnlockState();
}

class _UnlockState extends State<_Unlock> {
  bool _busy = false;
  bool _invalid = false;
  String _password = '';

  Future<void> _submit() async {
    if (_busy || _password.isEmpty) return;
    setState(() => _busy = true);
    final ok = await widget.vault.unlock(_password);
    if (!mounted) return;
    if (ok) {
      _password = '';
      await widget.onReady();
    } else {
      setState(() {
        _busy = false;
        _invalid = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return Scaffold(
      body: Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(context.appLayout.inputPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: context.appLayout.tabSpacing,
              children: [
                Text(s.vaultTitle),
                if (_busy)
                  const LinearProgressIndicator()
                else ...[
                  TextField(
                    autofocus: true,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      labelText: s.backupPassword,
                      errorText: _invalid ? s.vaultError : null,
                    ),
                    onChanged: (value) => _password = value,
                    onSubmitted: (_) => unawaited(_submit()),
                  ),
                  FilledButton(onPressed: _submit, child: Text(s.vaultUnlock)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
