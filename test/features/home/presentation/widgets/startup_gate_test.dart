import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/startup_gate.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:google_fonts/google_fonts.dart';

class _Vault extends Fake implements VaultRepository {
  @override
  bool locked = true;
  @override
  Future<bool> unlock(String password) async {
    locked = password != 'correct';
    return !locked;
  }
}

void main() {
  testWidgets('locked vault gates services until a successful retry', (
    tester,
  ) async {
    var starts = 0;
    await tester.pumpWidget(
      StartupGate(
        settings: const SettingsEntity(),
        vault: _Vault(),
        initialize: () async {
          starts++;
          return const MaterialApp(home: Text('Ready'));
        },
      ),
    );
    await tester.pump();
    expect(starts, 0);
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    await tester.enterText(find.byType(TextField), 'incorrect');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(starts, 0);
    expect(find.text('Unable to unlock. Check your password.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'correct');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(find.text('Ready'), findsOneWidget);
  });
  setUp(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('first frame uses saved appearance while services start', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    var starts = 0;
    await tester.pumpWidget(
      StartupGate(
        settings: const SettingsEntity(
          themeId: 'dracula',
          isDarkMode: true,
          languageCode: 'es',
        ),
        initialize: () {
          starts++;
          return ready.future;
        },
      ),
    );
    final spinner = find.byType(CircularProgressIndicator).hitTestable();
    expect(spinner, findsOneWidget);
    expect(Localizations.localeOf(tester.element(spinner)), const Locale('es'));
    expect(Theme.of(tester.element(spinner)).brightness, Brightness.dark);
    expect(
      Theme.of(tester.element(spinner)).colorScheme,
      resolveThemeData(
        'dracula',
        Brightness.dark,
        isCompact: false,
      ).colorScheme,
    );
    expect(starts, 1, reason: 'storage overlaps the first frame');
    await tester.pump(const Duration(milliseconds: 1));
    expect(starts, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(starts, 1, reason: 'rebuilds must not initialize DI twice');
    ready.complete(const MaterialApp(home: Text('Ready')));
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Ready'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a failed initialization leaves a visible error', (tester) async {
    final ready = Completer<Widget>();
    await tester.pumpWidget(
      StartupGate(
        settings: const SettingsEntity(),
        initialize: () => ready.future,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    ready.completeError(StateError('storage unavailable'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.takeException(), isA<StateError>());
    expect(
      find.text('Unable to start Getman. Please restart the app.'),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('dispose while loading ignores late completion', (tester) async {
    final ready = Completer<Widget>();
    await tester.pumpWidget(
      StartupGate(
        settings: const SettingsEntity(),
        initialize: () => ready.future,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    ready.complete(const Text('Late'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Late'), findsNothing);
  });
}
