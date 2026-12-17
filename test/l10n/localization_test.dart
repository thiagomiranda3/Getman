// Language matching, catalog coverage and compatibility with legacy settings.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/l10n/l10n.dart';

void main() {
  const supported = AppLocalizations.supportedLocales;
  test('system locales match by language in preference order', () {
    expect(languageOverride(null), isNull);
    expect(languageOverride('es'), const Locale('es'));
    expect(languageOverride('obsolete'), const Locale('en'));
    expect(resolveLanguage(null, supported), const Locale('en'));
    expect(resolveLanguage(const [], supported), const Locale('en'));
    expect(
      resolveLanguage(const [Locale('ja'), Locale('fr')], supported),
      const Locale('en'),
    );
    expect(
      resolveLanguage(const [
        Locale('de'),
        Locale('pt', 'PT'),
        Locale('es', 'ES'),
      ], supported),
      const Locale('pt'),
    );
    expect(
      resolveLanguage(const [Locale('es', 'AR')], supported),
      const Locale('es'),
    );
  });

  test('legacy settings follow the OS and explicit choices round-trip', () {
    final legacy = SettingsModel.fromJson({'historyLimit': 10}).toEntity();
    expect(legacy.languageCode, isNull);
    final saved = legacy.copyWith(languageCode: 'pt');
    final model = SettingsModel.fromEntity(saved);
    expect(SettingsModel.fromJson(model.toJson()).toEntity(), saved);
    expect(model.copyWith(historyLimit: 25).languageCode, 'pt');
    expect(saved.copyWith(languageCode: null), legacy);
    expect(model.copyWith(languageCode: null).toEntity(), legacy);
  });

  test('each supported language supplies every English message', () {
    Map<String, dynamic> catalog(String code) {
      final json = File('lib/l10n/app_$code.arb').readAsStringSync();
      final entries = jsonDecode(json) as Map<String, dynamic>;
      expect(entries['@@locale'], code);
      return entries..removeWhere((key, _) => key.startsWith('@'));
    }

    final template = catalog('en');
    for (final locale in supported) {
      final entries = catalog(locale.languageCode);
      expect(entries.keys, unorderedEquals(template.keys), reason: '$locale');
      for (final entry in entries.entries) {
        expect(
          (entry.value as String).trim(),
          isNotEmpty,
          reason: '$locale / ${entry.key}',
        );
      }
    }
  });

  test('translated messages preserve names, placeholders and plural forms', () {
    final pt = lookupAppLocalizations(const Locale('pt'));
    final es = lookupAppLocalizations(const Locale('es'));
    expect(pt.closeNamedTabs(1, 'API'), 'Fechar "API" e sua aba?');
    expect(es.closeNamedTabs(2, 'API'), '¿Cerrar "API" y sus 2 pestañas?');
    expect(pt.extractVar, 'Extrair para {{var}}');
    expect(es.extractVar, 'Extraer a {{var}}');
    expect(english.saveChanges('API'), "SAVE CHANGES TO 'API'?");
  });
}
