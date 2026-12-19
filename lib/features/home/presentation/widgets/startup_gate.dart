// Paints the saved theme while native storage opens in parallel.
// The initializer starts exactly once during mount; no
// provider/shortcut can send requests before cookies and environments are ready.
// Failures keep the window visible instead of leaving an invisible failed boot.
import 'dart:async';

import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/l10n/l10n.dart';

class StartupGate extends StatefulWidget {
  const new({required this.settings, required this.initialize, super.key});

  final SettingsEntity settings;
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
    unawaited(_initialize());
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
      builder: (context, _) => ColoredBox(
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
