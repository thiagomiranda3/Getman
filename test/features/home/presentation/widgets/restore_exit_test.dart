// The pending restore belongs to the UI isolate. Draining the storage worker
// cannot acknowledge cancellation, including after the Settings route closes.
import 'dart:async';
import 'dart:ui';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/backup_settings_tile.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class _Backup extends Fake implements BackupRepository {
  @override
  bool restorePending = true;
  bool removePending = true;
  int calls = 0;
  Completer<void>? cancellation;

  @override
  Future<void> cancelRestore() async {
    calls++;
    await cancellation?.future;
    if (removePending) restorePending = false;
  }
}

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;
class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;
class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;
class _Workspace extends Mock implements WorkspaceSyncService;

void main() {
  installTestFilePicker();
  late _Backup backups;
  late _Tabs tabs;
  late _Collections collections;
  late _Settings settings;
  late _Workspace workspace;
  late BuildContext page;
  late Future<void> Function() drain;

  setUp(() {
    backups = _Backup();
    tabs = _Tabs();
    collections = _Collections();
    settings = _Settings();
    workspace = _Workspace();
    final issue = ValueNotifier<WorkspaceMirrorIssue?>(null);
    addTearDown(tabs.close);
    addTearDown(collections.close);
    addTearDown(settings.close);
    addTearDown(issue.dispose);
    when(() => workspace.issue).thenReturn(issue);
    when(workspace.flushPending).thenAnswer((_) async => true);
    when(() => tabs.state).thenReturn(const TabsState());
    when(() => collections.state).thenReturn(CollectionsState());
    when(() => settings.state).thenReturn(SettingsState.initial());
    when(tabs.flushPendingSaves).thenAnswer((_) async {});
    when(collections.flushPendingSaves).thenAnswer((_) async {});
    when(settings.flushPendingSaves).thenAnswer((_) async {});
    drain = () async {};
  });

  Future<void> mount(WidgetTester tester) => tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<CollectionsBloc>.value(value: collections),
        BlocProvider<SettingsBloc>.value(value: settings),
      ],
      child: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<WorkspaceSyncService>.value(value: workspace),
          RepositoryProvider<BackupRepository>.value(value: backups),
        ],
        child: ExitFlushGuard(
          flushStorage: () => drain(),
          child: MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  page = context;
                  return const SaveFailureNotice();
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> openSettings(WidgetTester tester, String label) async {
    unawaited(SettingsDialog.show(page, initialTab: SettingsTab.workspace));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(label));
    await tester.pump();
  }

  Future<void> cancelAndClose(WidgetTester tester) async {
    await openSettings(tester, english.cancelRestore);
    await tester.tap(find.text(english.cancelRestore));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(BackupSettingsTile, skipOffstage: false), findsNothing);
  }

  testWidgets('Quit waits after leaving Settings during cancellation', (
    tester,
  ) async {
    final cancel = backups.cancellation = Completer<void>();
    await mount(tester);
    await cancelAndClose(tester);
    expect(backups.calls, 1);
    AppExitResponse? result;
    final quit = tester.binding.handleRequestAppExit().then((v) => result = v);
    await tester.pump();
    expect(result, isNull, reason: 'the restore is still scheduled');
    cancel.complete();
    await tester.pump();
    expect(await quit, AppExitResponse.exit);
    expect(backups.restorePending, isFalse);
  });

  testWidgets('a failed cancel must block installer handoff after Settings', (
    tester,
  ) async {
    final cancel = backups.cancellation = Completer<void>();
    await mount(tester);
    await cancelAndClose(tester);
    cancel.completeError(StateError('/private/restore'));
    await tester.pump();
    expect(backups.restorePending, isTrue);
    await expectLater(
      ExitFlushGuard.beforeUpdate(page),
      throwsA(isA<PersistenceFailure>()),
    );
    expect(
      ExitFlushGuard.updateFailureMessage(page),
      english.cancelRestoreUpdateBlocked,
    );
  });

  testWidgets('cancellation must retire the pending restore before updating', (
    tester,
  ) async {
    backups.removePending = false;
    await mount(tester);
    await cancelAndClose(tester);
    expect(backups.restorePending, isTrue);
    await expectLater(
      ExitFlushGuard.beforeUpdate(page),
      throwsA(isA<PersistenceFailure>()),
    );
  });

  testWidgets('a failed cancellation prompts once and retry clears the risk', (
    tester,
  ) async {
    final cancel = backups.cancellation = Completer<void>();
    await mount(tester);
    await cancelAndClose(tester);
    final quit = tester.binding.handleRequestAppExit();
    final repeated = tester.binding.handleRequestAppExit();
    await tester.pump();
    cancel.completeError(StateError('/private/restore'));
    await tester.pumpAndSettle();
    expect(
      find.text(english.cancelRestoreExitTitle).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.text(english.cancelRestoreExitWarning).hitTestable(),
      findsOneWidget,
    );
    expect(find.text(english.persistenceExitLocal), findsNothing);
    expect(find.textContaining('/private'), findsNothing);
    await tester.tap(find.text(english.persistenceStay));
    await tester.pumpAndSettle();
    expect(await quit, AppExitResponse.cancel);
    expect(await repeated, AppExitResponse.cancel);

    backups.cancellation = null;
    await cancelAndClose(tester);
    expect(backups.calls, 2);
    expect(backups.restorePending, isFalse);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await ExitFlushGuard.beforeUpdate(page);
    expect(ExitFlushGuard.updateFailureMessage(page), english.updateSaveFailed);
  });

  testWidgets('a slow cancel cannot invite a restart or trap the user', (
    tester,
  ) async {
    final cancel = backups.cancellation = Completer<void>();
    final worker = Completer<void>();
    drain = () => worker.future;
    await mount(tester);
    await openSettings(tester, english.cancelRestore);
    await tester.tap(find.text(english.cancelRestore));
    await tester.pump();
    expect(
      find
          .text(english.cancelRestoreWaiting(english.importBackup))
          .hitTestable(),
      findsOneWidget,
    );
    expect(find.text(english.restoreReady), findsNothing);
    final quit = tester.binding.handleRequestAppExit();
    Object? updateFailure;
    final update = ExitFlushGuard.beforeUpdate(page)
        .onError<Object>((error, _) {
          updateFailure = error;
        });
    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    expect(find.text(english.cancelRestoreExitTitle), findsNothing);
    worker.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 450));
    expect(updateFailure, isA<PersistenceFailure>());
    expect(
      find.text(english.cancelRestoreExitWarning).hitTestable(),
      findsOneWidget,
    );
    await update;
    await tester.tap(find.text(english.persistenceQuit));
    await tester.pump();
    expect(await quit, AppExitResponse.exit);
    cancel.complete();
    await tester.pumpAndSettle();
    expect(
      find.text(english.cancelRestoreWaiting(english.importBackup)),
      findsNothing,
    );
    expect(find.text(english.importBackup), findsOneWidget);
  });

  testWidgets('a local save error cannot hide the restore warning', (
    tester,
  ) async {
    final cancel = backups.cancellation = Completer<void>();
    when(tabs.flushPendingSaves)
        .thenThrow(const PersistenceFailure('/private/tab'));
    await mount(tester);
    await cancelAndClose(tester);
    cancel.completeError(StateError('/private/restore'));
    await tester.pump();
    final quit = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(
      find.textContaining(english.cancelRestoreExitWarning),
      findsOneWidget,
    );
    expect(find.textContaining(english.persistenceExitLocal), findsOneWidget);
    expect(find.textContaining('/private'), findsNothing);
    await tester.tap(find.text(english.persistenceStay));
    await tester.pumpAndSettle();
    expect(await quit, AppExitResponse.cancel);
  });

  testWidgets('update includes cancellation started during worker drain', (
    tester,
  ) async {
    final cancel = backups.cancellation = Completer<void>();
    final worker = Completer<void>();
    drain = () => worker.future;
    await mount(tester);
    var handedOff = false;
    final update = ExitFlushGuard.beforeUpdate(page)
        .then((_) => handedOff = true);
    await tester.pump();
    await cancelAndClose(tester);
    worker.complete();
    await tester.pump();
    expect(
      handedOff,
      isFalse,
      reason: 'cancel started while the worker was busy',
    );
    when(() => tabs.state)
        .thenReturn(const TabsState(activePanelId: 'changed'));
    cancel.complete();
    await tester.pump();
    expect(await update, isTrue);
    expect(backups.restorePending, isFalse);
    verify(tabs.flushPendingSaves).called(2);
  });

  testWidgets('a verified restore still allows an intentional restart', (
    tester,
  ) async {
    await mount(tester);
    await openSettings(tester, english.cancelRestore);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await ExitFlushGuard.beforeUpdate(page);
    expect(backups.restorePending, isTrue);
    expect(backups.calls, 0);

    await tester.ensureVisible(find.text(english.exportBackup));
    await tester.tap(find.text(english.exportBackup));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(TextField).hitTestable(), findsNWidgets(2));
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await ExitFlushGuard.beforeUpdate(page);
    expect(backups.calls, 0);
  });

  testWidgets('a file picker does not count as a cancellation', (tester) async {
    final picker = Completer<void>();
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          await picker.future;
          return null;
        });
    backups.restorePending = false;
    await mount(tester);
    await openSettings(tester, english.importBackup);
    await tester.tap(find.text(english.importBackup));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await ExitFlushGuard.beforeUpdate(page);
    picker.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(backups.calls, 0);
  });
}
