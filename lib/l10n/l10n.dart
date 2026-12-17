// Flutter generates the delegates and supported locales from app_*.arb.
// Keep the system preference live until an explicit language is saved.
import 'package:flutter/widgets.dart';
import 'package:getman/l10n/generated/app_localizations.dart';

export 'package:getman/l10n/generated/app_localizations.dart';

const _fallback = Locale('en');
final AppLocalizations english = lookupAppLocalizations(_fallback);

extension LocalizedContext on BuildContext {
  // Standalone widget harnesses can omit the application delegates.
  AppLocalizations get l10n => AppLocalizations.of(this) ?? english;
}

Locale? languageOverride(String? code) {
  if (code == null) return null;
  return AppLocalizations.supportedLocales.firstWhere(
    (locale) => locale.languageCode == code,
    orElse: () => _fallback,
  );
}

Locale resolveLanguage(List<Locale>? preferred, Iterable<Locale> supported) {
  for (final requested in preferred ?? const <Locale>[]) {
    for (final locale in supported) {
      if (requested.languageCode == locale.languageCode) return locale;
    }
  }
  return _fallback;
}
