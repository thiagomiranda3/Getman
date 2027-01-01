// A restore is staged for next launch. Its pending state belongs to the
// repository even when the Settings → Workspace pane has been disposed.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/backup_settings_tile.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart' show when;

import '../../../../support/test_file_picker.dart';

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;

class _Vault extends Fake implements VaultRepository {
  int calls = 0;

  @override
  bool get pending => false;
  @override
  bool get enabled => false;
  @override
  Future<void> setPassword(String password) async => calls++;
}

class _Backup extends Fake implements BackupRepository {
  int? pending;
  Completer<void>? validation;
  Completer<void>? cancellation;
  int restores = 0;
  int cancels = 0;

  @override
  bool get restorePending => pending != null;

  @override
  Future<void> scheduleRestore(Uint8List file, String password) async {
    restores++;
    await validation?.future;
    pending = file.single;
  }

  @override
  Future<void> cancelRestore() async {
    cancels++;
    await cancellation?.future;
    pending = null;
  }
}

// Give Workspace a fresh element, as when closing and reopening Settings.
Future<void> _open(
  WidgetTester tester,
  _Backup backup, {
  Locale locale = const Locale('en'),
}) => tester.pumpWidget(
  RepositoryProvider<BackupRepository>.value(
    key: UniqueKey(),
    value: backup,
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: brutalistTheme(Brightness.light),
      home: const Scaffold(body: BackupSettingsTile()),
    ),
  ),
);

Future<void> _transition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.text(english.importBackup));
  await _transition(tester);
  await tester.enterText(find.byType(TextField).hitTestable(), 'test-password');
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, english.importBackup));
  await _transition(tester);
  await tester.tap(find.widgetWithText(TextButton, english.importBackup));
  await _transition(tester);
}

void main() {
  installTestFilePicker();
  late _Backup backup;
  late int picks;
  setUp(() {
    backup = _Backup();
    picks = 0;
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => [
            {
              'name': 'sample.getman',
              'bytes': Uint8List.fromList([++picks]),
            },
          ],
        );
  });

  testWidgets('Escape can close Settings and a new route sees the result', (
    tester,
  ) async {
    final validation = backup.validation = Completer<void>();
    final settings = _Settings();
    addTearDown(settings.close);
    when(() => settings.state).thenReturn(SettingsState.initial());
    await tester.pumpWidget(
      RepositoryProvider<BackupRepository>.value(
        value: backup,
        child: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => SettingsDialog.show(
                    context,
                    initialTab: SettingsTab.workspace,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> openSettings() async {
      await tester.tap(find.text('open'));
      await _transition(tester);
      await tester.ensureVisible(find.text(english.importBackup));
      await tester.pump();
    }

    await openSettings();
    await _confirm(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _transition(tester);
    expect(find.byType(BackupSettingsTile, skipOffstage: false), findsNothing);
    await openSettings();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    validation.complete();
    await tester.pump();
    expect(find.text(english.cancelRestore).hitTestable(), findsOneWidget);
    await tester.tap(find.text(english.cancelRestore));
    await tester.pump();
    expect(backup.pending, isNull);
    expect(backup.cancels, 1);
  });

  testWidgets(
    'a second restore cannot overtake the first before cancellation',
    (tester) async {
      final validation = backup.validation = Completer<void>();
      await _open(tester, backup);
      await _confirm(tester);
      expect(backup.restores, 1);
      await _open(tester, backup);
      await tester.tap(find.text(english.importBackup));
      await _transition(tester);
      expect(picks, 1);
      expect(find.byType(TextField), findsNothing);

      validation.complete();
      await tester.pump();
      expect(backup.pending, 1);
      expect(find.text(english.restoreReady).hitTestable(), findsOneWidget);
      final cancel = find.widgetWithText(TextButton, english.cancelRestore);
      expect(cancel.hitTestable(), findsOneWidget);
      final oldCancel = tester.widget<TextButton>(cancel).onPressed!;
      await tester.tap(cancel);
      await tester.pump();
      expect(backup.pending, isNull);
      expect(find.text(english.importBackup).hitTestable(), findsOneWidget);

      await _confirm(tester);
      expect(backup.pending, 2);
      oldCancel();
      await tester.pump();
      expect(backup.pending, 2);
      expect(backup.cancels, 1);
    },
  );

  testWidgets('validation stays visible and can be retried after failure', (
    tester,
  ) async {
    final validation = backup.validation = Completer<void>();
    await _open(tester, backup);
    await _confirm(tester);
    await _open(tester, backup);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text(english.exportBackup));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);

    validation.completeError(StateError('/private/file'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text(english.backupError).hitTestable(), findsOneWidget);
    expect(find.textContaining('/private'), findsNothing);
    expect(find.text(english.restoreReady), findsNothing);
    backup.validation = null;
    await _confirm(tester);
    expect(backup.pending, 2);
    expect(find.text(english.backupError), findsNothing);
    expect(find.text(english.cancelRestore).hitTestable(), findsOneWidget);
  });

  testWidgets(
    'a slow cancel stays exclusive and failures keep the pending restore',
    (tester) async {
      backup.pending = 1;
      final cancellation = backup.cancellation = Completer<void>();
      await _open(tester, backup);
      await tester.tap(find.text(english.cancelRestore));
      await _open(tester, backup);
      await tester.tap(find.text(english.cancelRestore));
      expect(backup.cancels, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      cancellation.completeError(StateError('/private/file'));
      await tester.pump();
      for (final locale in AppLocalizations.supportedLocales) {
        final strings = lookupAppLocalizations(locale);
        await _open(tester, backup, locale: locale);
        expect(
          find.text(strings.cancelRestoreError).hitTestable(),
          findsOneWidget,
        );
        expect(find.text(strings.cancelRestore).hitTestable(), findsOneWidget);
        expect(find.text(strings.restoreReady), findsNothing);
        expect(find.text(strings.backupError), findsNothing);
        expect(find.text(strings.importBackup), findsNothing);
      }

      backup.cancellation = null;
      await _open(tester, backup);
      await tester.tap(find.text(english.cancelRestore));
      await tester.pump();
      expect(backup.cancels, 2);
      expect(backup.pending, isNull);
      expect(find.text(english.cancelRestoreError), findsNothing);
      expect(find.text(english.importBackup).hitTestable(), findsOneWidget);
    },
  );

  testWidgets('a password prompt cannot apply to a replaced destination', (
    tester,
  ) async {
    final vault = _Vault();
    Future<void> show(_Vault current) => tester.pumpWidget(
      RepositoryProvider<BackupRepository>.value(
        value: backup,
        child: RepositoryProvider<VaultRepository>.value(
          value: current,
          child: MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: const Scaffold(body: BackupSettingsTile()),
          ),
        ),
      ),
    );
    await show(vault);
    await tester.tap(find.text(english.vaultEnable));
    await _transition(tester);
    final replacement = _Vault();
    await show(replacement);
    for (final finder in [
      find.byType(TextField).first,
      find.byType(TextField).last,
    ]) {
      await tester.enterText(finder, 'test-password');
    }
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, english.vaultEnable));
    await _transition(tester);
    expect(vault.calls, 0);
    expect(replacement.calls, 0);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('one repository cannot lock or update another one', (
    tester,
  ) async {
    final validation = backup.validation = Completer<void>();
    await _open(tester, backup);
    await _confirm(tester);
    final other = _Backup();
    await _open(tester, other);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await _confirm(tester);
    expect(other.pending, 2);
    validation.completeError(StateError('/private/file'));
    await tester.pump();
    expect(find.text(english.backupError), findsNothing);
    expect(find.text(english.cancelRestore).hitTestable(), findsOneWidget);
    await _open(tester, backup);
    expect(find.text(english.backupError).hitTestable(), findsOneWidget);
    expect(find.text(english.importBackup).hitTestable(), findsOneWidget);
  });
}
