// Regression tests for WorkspaceSettingsTile's RELOAD FROM DISK action: a
// workspace read failure (e.g. one malformed .req.json) must surface an error
// and change nothing — treating it as an empty workspace dispatched
// ReplaceCollections(const []), wiping the in-app tree and (via the mirror)
// deleting the workspace files on disk. Plus the flush → suspended-read
// discipline (M8): both actions flush the pending mirror before reading
// (aborting when the write failed) and dispatch ReplaceCollections with
// mirroring suspended, so the reload is never mirrored straight back over
// hand-edited files.
//
// Plus behavior tests for the rest of the tile: DISCONNECT, the not-set and
// macOS needs-reconnect renders, and the CHOOSE FOLDER connect flows (the
// directory picker is driven through file_picker's mocked method channel).

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_target.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class _MockWorkspaceDataSource extends Mock
    implements WorkspaceCollectionsDataSource;

/// Recording fake over the REAL service: stubs the tile-facing disk I/O
/// ([flushPending]/[read]/[scheduleMirror]) and records the order the tile
/// calls it in, while inheriting the genuine `withMirroringSuspended` /
/// `isMirroringSuspended` gate semantics — which is exactly what the
/// suspension tests assert on (a hand-stubbed gate would only test itself).
class _FakeWorkspaceSyncService extends WorkspaceSyncService {
  new() : super(_MockWorkspaceDataSource());

  /// Tile-facing calls in the order they were made ('flushPending', 'read').
  final calls = <String>[];
  bool flushResult = true;
  Exception? readError;
  WorkspaceMirrorIssue? exportError;

  @override
  Future<WorkspaceMirrorIssue?> exportIssue(
    String root,
    List<CollectionNodeEntity> forest,
  ) async => exportError;
  List<CollectionNodeEntity> onDisk = const [];
  final scheduledMirrors = <(String, List<CollectionNodeEntity>)>[];

  String revision = 'snapshot';
  Completer<void>? inspection;

  @override
  Future<WorkspaceInspection> inspect(String root) async {
    calls.add('inspect');
    await inspection?.future;
    final error = readError;
    if (error != null) throw error;
    return (forest: onDisk, revision: revision);
  }

  @override
  Future<bool> flushPending() async {
    calls.add('flushPending');
    return flushResult;
  }

  @override
  Future<List<CollectionNodeEntity>> read(String root) async {
    calls.add('read');
    final error = readError;
    if (error != null) throw error;
    return onDisk;
  }

  @override
  void scheduleMirror(String root, List<CollectionNodeEntity> forest) {
    // Recorded instead of armed: the real debounce would leave a pending
    // timer at teardown, and no test here wants a disk write. Mirrors the
    // real gate: a mirror scheduled while suspended is dropped.
    if (isMirroringSuspended) return;
    scheduledMirrors.add((root, forest));
    flushResult = true;
  }
}

class _MockBranches extends Mock implements BranchService;

class MockCollectionsBloc extends Mock implements CollectionsBloc;

class MockSettingsBloc extends Mock implements SettingsBloc;

class _SaveSettings extends Mock implements SaveSettingsUseCase;

class _FakeCollectionsEvent extends Fake implements CollectionsEvent;

class _FakeSettingsEvent extends Fake implements SettingsEvent;

void main() {
  installTestFilePicker();
  setUpAll(() {
    registerFallbackValue(_FakeCollectionsEvent());
    registerFallbackValue(_FakeSettingsEvent());
    registerFallbackValue(const SettingsEntity());
    registerFallbackValue(const <CollectionNodeEntity>[]);
  });

  late _FakeWorkspaceSyncService sync;
  late MockCollectionsBloc collectionsBloc;
  late MockSettingsBloc settingsBloc;
  late _MockBranches branches;

  void acknowledge(Invocation call) {
    final event = call.positionalArguments.single;
    if (event is ReplaceCollections) {
      final updated = CollectionsState(collections: event.rootNodes);
      when(() => collectionsBloc.state).thenReturn(updated);
      event.applied?.complete(updated.collections);
    }
  }

  setUp(() {
    sync = _FakeWorkspaceSyncService();
    branches = _MockBranches();
    when(() => branches.preview(any()))
        .thenAnswer((_) async => BranchStatus.none);
    collectionsBloc = MockCollectionsBloc();
    when(() => collectionsBloc.state).thenReturn(CollectionsState());
    when(() => collectionsBloc.stream).thenAnswer((_) => const Stream.empty());
    when(() => collectionsBloc.isClosed).thenReturn(false);
    when(() => collectionsBloc.add(any())).thenAnswer(acknowledge);
    when(collectionsBloc.flushPendingSaves).thenAnswer((_) async {});
    settingsBloc = MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(
      const SettingsState(settings: SettingsEntity(workspacePath: '/tmp/ws')),
    );
    when(() => settingsBloc.stream).thenAnswer((_) => const Stream.empty());
    when(() => settingsBloc.add(any())).thenReturn(null);
  });

  tearDown(() => sync.dispose());

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    bool settings = false,
    SettingsBloc? liveSettings,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        builder: (_, child) => MultiRepositoryProvider(
          providers: [
            RepositoryProvider<WorkspaceSyncService>.value(value: sync),
            RepositoryProvider<BranchService>.value(value: branches),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
              BlocProvider<SettingsBloc>.value(
                value: liveSettings ?? settingsBloc,
              ),
            ],
            child: child!,
          ),
        ),
        home: Scaffold(
          body: settings
              ? const Text('Home')
              : const SingleChildScrollView(child: WorkspaceSettingsTile()),
        ),
      ),
    );
    if (settings) {
      unawaited(
        SettingsDialog.show(
          tester.element(find.text('Home')),
          initialTab: SettingsTab.workspace,
        ),
      );
      await tester.pumpAndSettle();
    }
  }

  /// Answers file_picker's `dir` (directory picker) channel call with [path]
  /// — `null` means the user canceled the panel.
  void mockDirectoryPicker(WidgetTester tester, FutureOr<String?> path) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('miguelruivo.flutter.plugins.filepicker'),
      (call) => Future<String?>.value(call.method == 'dir' ? path : null),
    );
  }

  if (kIsWeb) {
    testWidgets('web explains the native workspace without exposing paths', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text(english.nativeOnly), findsOneWidget);
      expect(find.text('/tmp/ws'), findsNothing);
      expect(find.text(english.chooseFolder), findsNothing);
      expect(find.text(english.reloadDisk), findsNothing);
      verifyNever(() => branches.preview(any()));
      expect(sync.calls, isEmpty);
    });
    return;
  }

  for (final choose in [false, true]) {
    testWidgets('Git owns the folder during ${choose ? 'choose' : 'reload'}', (
      tester,
    ) async {
      mockDirectoryPicker(tester, '/picked/ws');
      await pump(tester);
      await sync.withMirroringSuspended(() async {
        await tester.tap(
          find.text(choose ? english.chooseFolder : english.reloadDisk),
        );
        await tester.pumpAndSettle();
        expect(sync.calls, isEmpty);
        expect(find.text(english.gitBusy), findsOneWidget);
      });
      verifyNever(() => collectionsBloc.add(any()));
      verifyNever(() => settingsBloc.add(any()));
      expect(sync.scheduledMirrors, isEmpty);
    });
  }

  testWidgets('a pending confirmation cannot replace a busy workspace', (
    tester,
  ) async {
    sync
      ..pauseWorkspace('/tmp/ws')
      ..onDisk = [const CollectionNodeEntity(id: 'disk', name: 'Disk')];
    await pump(tester);
    await tester.tap(find.text(english.reloadDisk));
    await tester.pumpAndSettle();
    await sync.withMirroringSuspended(() async {
      await tester.tap(find.text(english.importAction));
      await tester.pumpAndSettle();
      expect(find.text(english.gitBusy), findsOneWidget);
      expect(sync.calls, isEmpty);
    });
    expect(sync.isPaused('/tmp/ws'), isTrue);
    verifyNever(() => collectionsBloc.add(any()));
  });

  testWidgets('reload rechecks Git and pauses after flushing local edits', (
    tester,
  ) async {
    final saved = Completer<void>();
    when(collectionsBloc.flushPendingSaves).thenAnswer((_) => saved.future);
    await pump(tester);
    await tester.tap(find.text(english.reloadDisk));
    await tester.pumpAndSettle();
    await sync.withMirroringSuspended(() async {
      saved.complete();
      await tester.pumpAndSettle();
      expect(sync.calls, ['flushPending']);
      expect(find.text(english.gitBusy), findsOneWidget);
    });
    verifyNever(() => collectionsBloc.add(any()));
  });

  testWidgets('a newly paused workspace needs fresh reload consent', (
    tester,
  ) async {
    final saved = Completer<void>();
    when(collectionsBloc.flushPendingSaves).thenAnswer((_) => saved.future);
    await pump(tester);
    await tester.tap(find.text(english.reloadDisk));
    await tester.pumpAndSettle();
    sync.pauseWorkspace('/tmp/ws');
    saved.complete();
    await tester.pumpAndSettle();
    expect(sync.isPaused('/tmp/ws'), isTrue);
    expect(sync.calls, ['flushPending']);
    verifyNever(() => collectionsBloc.add(any()));
  });

  for (final choose in [false, true]) {
    testWidgets('a rejected ${choose ? 'import' : 'reload'} keeps the prior '
        'connection paused and reports no success', (tester) async {
      sync.onDisk = const [CollectionNodeEntity(id: 'n1', name: 'From disk')];
      when(() => collectionsBloc.add(any())).thenAnswer((call) {
        final replacement =
            call.positionalArguments.single as ReplaceCollections;
        expect(replacement.expected, same(collectionsBloc.state.collections));
        replacement.applied!.complete(null);
      });
      mockDirectoryPicker(tester, '/picked/ws');
      await pump(tester);
      await tester.tap(
        find.text(choose ? english.chooseFolder : english.reloadDisk),
      );
      await tester.pumpAndSettle();
      if (choose) {
        await tester.tap(find.text(english.importAction));
        await tester.pumpAndSettle();
      }
      verifyNever(() => settingsBloc.add(any()));
      expect(find.text(english.persistenceChanged), findsOneWidget);
      expect(find.textContaining('Reloaded'), findsNothing);
      expect(sync.isPaused('/tmp/ws'), isTrue);
      expect(sync.scheduledMirrors, isEmpty);
    });
  }

  testWidgets('a failed workspace read on RELOAD FROM DISK replaces nothing '
      'and shows an error', (tester) async {
    sync.readError = const FormatException('conflict markers in a.req.json');

    await pump(tester);
    await tester.tap(find.text('RELOAD FROM DISK'));
    await tester.pumpAndSettle();

    verifyNever(() => collectionsBloc.add(any()));
    expect(find.textContaining('Could not read the workspace'), findsOne);
  });

  for (final lang in ['en', 'es', 'pt']) {
    for (final invalid in [false, true]) {
      testWidgets('manual recovery in $lang, invalid data=$invalid', (
        tester,
      ) async {
        sync
          ..readError = invalid
              ? const FormatException('synthetic-detail')
              : Exception('synthetic-detail: malformed file')
          ..pauseWorkspace('/tmp/ws');
        final locale = Locale(lang);
        final strings = lookupAppLocalizations(locale);
        await pump(tester, locale: locale);
        await tester.tap(find.text(strings.reloadDisk));
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.importAction).hitTestable());
        await tester.pumpAndSettle();

        verifyNever(() => collectionsBloc.add(any()));
        verifyNever(() => settingsBloc.add(any()));
        expect(sync.isPaused('/tmp/ws'), isTrue);
        expect(sync.scheduledMirrors, isEmpty);
        expect(
          tester.widget<SnackBar>(find.byType(SnackBar)).duration,
          const Duration(seconds: 7),
        );
        _expectRecoveryMessage(tester, strings, invalid: invalid);
      });
    }
  }

  testWidgets('a failed local save never receives a reload success message', (
    tester,
  ) async {
    sync.onDisk = [const CollectionNodeEntity(id: 'n1', name: 'A')];
    when(collectionsBloc.flushPendingSaves)
        .thenThrow(const PersistenceFailure('/private'));
    await pump(tester);
    await tester.tap(find.text('RELOAD FROM DISK'));
    await tester.pumpAndSettle();
    expect(find.text(english.persistenceLocal), findsOneWidget);
    expect(find.textContaining('Reloaded'), findsNothing);
    expect(find.textContaining('/private'), findsNothing);
  });

  testWidgets('an edit during a delayed import save keeps the folder paused', (
    tester,
  ) async {
    final saved = Completer<void>();
    var flushes = 0;
    when(collectionsBloc.flushPendingSaves).thenAnswer((_) async {
      if (++flushes > 1) await saved.future;
    });
    sync.onDisk = [const CollectionNodeEntity(id: 'n1', name: 'Disk')];
    await pump(tester);
    await tester.tap(find.text(english.reloadDisk));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
    expect(flushes, 2);
    when(() => collectionsBloc.state).thenReturn(
      CollectionsState(
        collections: const [CollectionNodeEntity(id: 'n1', name: 'Newer edit')],
      ),
    );
    saved.complete();
    await tester.pumpAndSettle();
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(find.text(english.persistenceChanged), findsOneWidget);
    expect(find.textContaining('Reloaded'), findsNothing);
  });

  testWidgets('a successful read replaces the collections', (tester) async {
    final onDisk = [const CollectionNodeEntity(id: 'n1', name: 'A')];
    sync.onDisk = onDisk;

    await pump(tester);
    await tester.tap(find.text('RELOAD FROM DISK'));
    await tester.pumpAndSettle();

    final event =
        verify(() => collectionsBloc.add(captureAny())).captured.single
            as ReplaceCollections;
    expect(event.rootNodes, onDisk);
    expect(find.text('Reloaded 1 item(s) from disk'), findsOneWidget);
  });

  // M8: without the flush, a debounced/in-flight mirror write races the
  // reload's directory walk — the read imports a mixed old/new forest and
  // the next mirror writes it back over the user's newest edit.
  testWidgets('RELOAD FROM DISK flushes the pending mirror before reading', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('RELOAD FROM DISK'));
    await tester.pumpAndSettle();

    expect(sync.calls, ['flushPending', 'read']);
  });

  testWidgets('RELOAD FROM DISK dispatches ReplaceCollections with mirroring '
      'suspended, and releases the gate afterwards', (tester) async {
    bool? suspendedAtDispatch;
    when(() => collectionsBloc.add(any())).thenAnswer((call) {
      acknowledge(call);
      suspendedAtDispatch = sync.isMirroringSuspended;
    });

    await pump(tester);
    await tester.tap(find.text('RELOAD FROM DISK'));
    await tester.pumpAndSettle();

    // Suspended at dispatch: the state change must not be mirrored back
    // over the files just read. Released after: a leaked gate would
    // silently stop mirroring for the rest of the session.
    expect(suspendedAtDispatch, isTrue);
    expect(sync.isMirroringSuspended, isFalse);
  });

  testWidgets('a failed mirror flush aborts RELOAD FROM DISK — nothing read, '
      'nothing replaced', (tester) async {
    sync.flushResult = false;

    await pump(tester);
    await tester.tap(find.text('RELOAD FROM DISK'));
    await tester.pumpAndSettle();

    expect(sync.calls, ['flushPending']);
    verifyNever(() => collectionsBloc.add(any()));
    expect(find.textContaining('Could not write the workspace'), findsOne);
  });

  testWidgets('DISCONNECT clears the workspace path', (tester) async {
    await pump(tester);
    await tester.tap(find.text('DISCONNECT'));
    await tester.pump();

    verify(() => settingsBloc.add(const UpdateWorkspacePath(null))).called(1);
  });

  testWidgets('without a workspace only CHOOSE FOLDER is offered', (
    tester,
  ) async {
    when(() => settingsBloc.state)
        .thenReturn(const SettingsState(settings: SettingsEntity()));

    await pump(tester);

    expect(
      find.text('Not set — collections live only in-app.'),
      findsOneWidget,
    );
    expect(find.text('CHOOSE FOLDER'), findsOneWidget);
    expect(find.text('RELOAD FROM DISK'), findsNothing);
    expect(find.text('DISCONNECT'), findsNothing);
  });

  group('macOS security-scoped bookmark', () {
    // WorkspaceBookmarks.supported keys off defaultTargetPlatform — the
    // variant sets (and restores) the macOS override around each run.
    final onMacOS = TargetPlatformVariant.only(TargetPlatform.macOS);

    testWidgets(
      'lost access survives cancellation until the same folder reconnects',
      (tester) =>
          _checkReconnect(tester, (live) => pump(tester, liveSettings: live)),
      variant: onMacOS,
    );

    testWidgets(
      'a connected path with no stored bookmark asks for a reconnect',
      (tester) async {
        await pump(tester);

        expect(find.textContaining('Reconnect this folder'), findsOneWidget);
      },
      variant: onMacOS,
    );

    testWidgets('no reconnect warning once a bookmark is stored', (
      tester,
    ) async {
      when(() => settingsBloc.state).thenReturn(
        const SettingsState(
          settings: SettingsEntity(
            workspacePath: '/tmp/ws',
            workspaceBookmark: 'bm==',
          ),
        ),
      );

      await pump(tester);

      expect(find.textContaining('Reconnect this folder'), findsNothing);
    }, variant: onMacOS);
  });

  group('CHOOSE FOLDER', () {
    const repo = BranchStatus(
      isRepo: true,
      current: 'my-work',
      hasRemote: true,
      remoteNames: ['upstream', 'origin'],
    );

    Future<void> open(WidgetTester tester) async {
      mockDirectoryPicker(tester, '/picked/ws');
      await pump(tester);
      await tester.tap(find.text(english.chooseFolder));
      await tester.pumpAndSettle();
    }

    void untouched() {
      verifyNever(() => settingsBloc.add(any()));
      verifyNever(() => collectionsBloc.add(any()));
      expect(sync.scheduledMirrors, isEmpty);
      expect(sync.isMirroringSuspended, isFalse);
      expect(sync.issue.value, isNull);
    }

    Future<NavigatorState> chooseInSettings(
      WidgetTester tester, {
      bool phone = false,
      FutureOr<String?> path = '/picked/ws',
    }) async {
      if (phone) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
      }
      mockDirectoryPicker(tester, path);
      await pump(tester, settings: true);
      final navigator = Navigator.of(
        tester.element(find.byType(SettingsDialog)),
      );
      expect(find.byType(AlertDialog), phone ? findsNothing : findsOneWidget);
      await tester.tap(find.text(english.chooseFolder).hitTestable());
      await tester.pumpAndSettle();
      return navigator;
    }

    void cover(NavigatorState navigator) {
      unawaited(
        showDialog<void>(
          context: navigator.context,
          builder: (_) => const AlertDialog(title: Text('Other work')),
        ),
      );
    }

    void quiet() {
      expect(find.text(english.exportWorkspace), findsNothing);
      expect(find.text(english.importWorkspace), findsNothing);
      expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
      untouched();
    }

    for (final phone in [false, true]) {
      group('Settings route (phone: $phone)', () {
        testWidgets('closing during inspection prevents a late preview', (
          tester,
        ) async {
          final pending = Completer<void>();
          sync.inspection = pending;
          final navigator = await chooseInSettings(tester, phone: phone);
          expect(sync.calls, ['inspect']);
          final tile = tester.element(find.byType(WorkspaceSettingsTile));
          navigator.pop();
          expect(tile.mounted, isTrue);
          pending.complete();
          await tester.pump();
          quiet();
          await tester.pumpAndSettle();
          expect(find.text('Home').hitTestable(), findsOneWidget);
          quiet();
        });

        testWidgets('closing after approval cancels the final inspection', (
          tester,
        ) async {
          if (phone) {
            sync.onDisk = const [CollectionNodeEntity(id: 'n1', name: 'Disk')];
          }
          final navigator = await chooseInSettings(tester, phone: phone);
          final pending = Completer<void>();
          sync.inspection = pending;
          final action = phone ? english.importAction : english.exportAction;
          await tester.tap(find.text(action).hitTestable());
          await tester.pumpAndSettle();
          expect(sync.calls, ['inspect', 'flushPending', 'inspect']);
          navigator.pop();
          pending.complete();
          await tester.pump();
          quiet();
          await tester.pumpAndSettle();
          expect(find.text('Home').hitTestable(), findsOneWidget);
          quiet();
        });

        testWidgets('the expected confirmation can still connect once', (
          tester,
        ) async {
          await chooseInSettings(tester, phone: phone);
          await tester.tap(find.text(english.exportAction).hitTestable());
          await tester.pumpAndSettle();
          expect(sync.scheduledMirrors.single.$1, '/picked/ws');
          verify(
            () => settingsBloc.add(const UpdateWorkspacePath('/picked/ws')),
          ).called(1);
          expect(find.text(english.connectedWorkspace), findsOneWidget);
        });
      });
    }

    testWidgets('a covered picker stays cancelled on return and can retry', (
      tester,
    ) async {
      final pending = Completer<String?>();
      final navigator = await chooseInSettings(tester, path: pending.future);
      cover(navigator);
      await tester.pumpAndSettle();
      expect(find.text('Other work').hitTestable(), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
      pending.complete('/picked/ws');
      await tester.pumpAndSettle();
      expect(sync.calls, isEmpty);
      verifyNever(() => branches.preview(any()));
      quiet();
      await tester.tap(find.text(english.chooseFolder).hitTestable());
      await tester.pumpAndSettle();
      expect(sync.calls, ['inspect']);
      expect(find.text(english.exportAction).hitTestable(), findsOneWidget);
    });

    testWidgets('a failed inspection behind another route stays silent', (
      tester,
    ) async {
      final pending = Completer<void>();
      sync
        ..inspection = pending
        ..readError = const FormatException('unreadable');
      final navigator = await chooseInSettings(tester, path: '/tmp/ws');
      expect(sync.calls, ['flushPending', 'inspect']);
      cover(navigator);
      pending.complete();
      await tester.pump();
      quiet();
      await tester.pumpAndSettle();
      expect(find.text('Other work').hitTestable(), findsOneWidget);
      quiet();
    });

    testWidgets('a covered final inspection stays cancelled on return', (
      tester,
    ) async {
      final navigator = await chooseInSettings(tester, phone: true);
      final pending = Completer<void>();
      sync.inspection = pending;
      await tester.tap(find.text(english.exportAction).hitTestable());
      await tester.pumpAndSettle();
      expect(sync.calls, ['inspect', 'flushPending', 'inspect']);
      cover(navigator);
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      pending.complete();
      await tester.pump();
      quiet();
      await tester.pumpAndSettle();
      quiet();
    });

    testWidgets('a failed local save stays with the original chooser', (
      tester,
    ) async {
      final pending = Completer<void>();
      when(collectionsBloc.flushPendingSaves).thenAnswer((_) => pending.future);
      final navigator = await chooseInSettings(tester);
      await tester.tap(find.text(english.exportAction).hitTestable());
      await tester.pumpAndSettle();
      verify(collectionsBloc.flushPendingSaves).called(1);
      navigator.pop();
      pending.completeError(const PersistenceFailure('private'));
      await tester.pumpAndSettle();
      quiet();
    });

    testWidgets('an accepted import finishes quietly after Settings closes', (
      tester,
    ) async {
      sync.onDisk = const [CollectionNodeEntity(id: 'n1', name: 'Disk')];
      final pending = Completer<void>();
      var saves = 0;
      when(collectionsBloc.flushPendingSaves).thenAnswer((_) async {
        if (++saves == 2) await pending.future;
      });
      final navigator = await chooseInSettings(tester);
      await tester.tap(find.text(english.importAction).hitTestable());
      await tester.pumpAndSettle();
      expect(saves, 2);
      verify(() => collectionsBloc.add(any())).called(1);
      verify(() => settingsBloc.add(const UpdateWorkspacePath('/picked/ws')))
          .called(1);
      navigator.pop();
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Home').hitTestable(), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(sync.isMirroringSuspended, isFalse);
    });

    testWidgets('review local Git target and cancel without connecting', (
      tester,
    ) async {
      when(() => branches.preview('/picked/ws')).thenAnswer((_) async => repo);
      await open(tester);
      for (final value in [
        '/picked/ws',
        'my-work',
        'upstream, origin',
        'fetch',
        'push',
      ]) {
        expect(find.textContaining(value), findsOneWidget);
      }
      await tester.tap(find.text(english.cancel));
      await tester.pumpAndSettle();
      expect(sync.calls, ['inspect']);
      verify(() => branches.preview('/picked/ws')).called(1);
      untouched();
    });

    testWidgets(
      'changed files at confirmation never import even at the same count',
      (tester) async {
        sync.onDisk = [
          const CollectionNodeEntity(id: 'node', name: 'Original'),
        ];
        await open(tester);
        sync.revision = 'replacement';
        await tester.tap(find.text(english.importAction));
        await tester.pumpAndSettle();
        expect(find.textContaining('changed'), findsOneWidget);
        untouched();
      },
    );

    for (final status in [
      const BranchStatus(
        isRepo: true,
        current: 'main',
        hasRemote: true,
        remoteNames: ['upstream', 'origin'],
      ),
      const BranchStatus(
        isRepo: true,
        current: 'my-work',
        hasRemote: true,
        remoteNames: ['elsewhere'],
      ),
      const BranchStatus(
        isRepo: true,
        current: 'my-work',
        hasRemote: true,
        remoteNames: ['upstream', 'origin'],
        rebaseInProgress: true,
      ),
      BranchStatus.none,
    ]) {
      testWidgets('check Git again before export to ${status.props}', (
        tester,
      ) async {
        when(() => branches.preview(any())).thenAnswer((_) async => repo);
        await open(tester);
        when(() => branches.preview(any())).thenAnswer((_) async => status);
        await tester.tap(find.text(english.exportAction));
        await tester.pumpAndSettle();
        expect(find.textContaining('changed'), findsOneWidget);
        untouched();
      });
    }

    testWidgets(
      'collections edited during confirmation stay in the old workspace',
      (tester) async {
        await open(tester);
        when(() => collectionsBloc.state).thenReturn(
          CollectionsState(
            collections: const [CollectionNodeEntity(id: 'n1', name: 'Edit')],
          ),
        );
        await tester.tap(find.text(english.exportAction));
        await tester.pumpAndSettle();
        expect(find.textContaining('changed'), findsOneWidget);
        untouched();
      },
    );

    testWidgets('a reconnect to the same path invalidates a pending choice', (
      tester,
    ) async {
      await open(tester);
      sync
        ..workspaceChanged(null)
        ..workspaceChanged('/tmp/ws');
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      untouched();
    });

    testWidgets('an edit during the last inspection blocks the write', (
      tester,
    ) async {
      await open(tester);
      final pending = Completer<void>();
      sync.inspection = pending;
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      expect(sync.calls.last, 'inspect');
      when(() => collectionsBloc.state).thenReturn(
        CollectionsState(
          collections: const [
            CollectionNodeEntity(id: 'a', name: 'From elsewhere'),
          ],
        ),
      );
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text(english.workspacePreviewChanged), findsOneWidget);
      untouched();
    });

    testWidgets('restore a paused connection only after a verified export', (
      tester,
    ) async {
      mockDirectoryPicker(tester, '/tmp/ws');
      sync
        ..pauseWorkspace('/tmp/ws')
        ..flushResult = false;
      await pump(tester);
      await tester.tap(find.text(english.chooseFolder));
      await tester.pumpAndSettle();
      expect(sync.calls, ['flushPending', 'inspect']);
      expect(sync.issue.value, WorkspaceMirrorIssue.reload);
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      expect(sync.calls, [
        'flushPending',
        'inspect',
        'flushPending',
        'inspect',
        'flushPending',
      ]);
      expect(sync.scheduledMirrors.single.$1, '/tmp/ws');
      expect(sync.issue.value, isNull);
    });

    testWidgets('an unreadable active target after approval stays paused', (
      tester,
    ) async {
      mockDirectoryPicker(tester, '/tmp/ws');
      await pump(tester);
      await tester.tap(find.text(english.chooseFolder));
      await tester.pumpAndSettle();
      sync.readError = const FormatException('broken input');
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      expect(sync.isPaused('/tmp/ws'), isTrue);
      expect(sync.scheduledMirrors, isEmpty);
      verifyNever(() => settingsBloc.add(any()));
      verifyNever(() => collectionsBloc.add(any()));
      expect(find.textContaining('broken input'), findsNothing);
    });

    test('path characters cannot produce extra Git labels', () {
      final summary = workspaceTarget(
        english,
        '/foo\nGit branch · other\u202e',
        const BranchStatus(
          isRepo: true,
          current: 'real',
          remoteNames: ['origin\nfalse'],
        ),
      );
      expect(summary.split('\n'), hasLength(3));
      expect(summary, contains(r'\u000a'));
      expect(summary, contains(r'\u202e'));
      expect(summary, contains(english.workspaceBranch('real')));
    });

    testWidgets('a different connection invalidates a pending choice', (
      tester,
    ) async {
      await open(tester);
      when(() => settingsBloc.state).thenReturn(
        const SettingsState(settings: SettingsEntity(workspacePath: '/moved')),
      );
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      untouched();
    });

    testWidgets('a private git failure after confirmation is not displayed', (
      tester,
    ) async {
      await open(tester);
      when(() => branches.preview(any()))
          .thenThrow(Exception('private-response'));
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      expect(find.text(english.folderFailed), findsOneWidget);
      expect(find.textContaining('private-response'), findsNothing);
      untouched();
    });

    testWidgets('one pending choice, closing settings cancels it', (
      tester,
    ) async {
      final pending = Completer<void>();
      sync.inspection = pending;
      await open(tester);
      await tester.tap(find.text(english.chooseFolder));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      pending.complete();
      await tester.pumpAndSettle();
      expect(sync.calls.where((c) => c == 'inspect'), hasLength(1));
      untouched();
    });

    testWidgets('Git suspension disallows connecting even after review', (
      tester,
    ) async {
      await open(tester);
      await sync.withMirroringSuspended(() async {
        await tester.tap(find.text(english.exportAction));
        await tester.pumpAndSettle();
        expect(find.text(english.gitBusy), findsOneWidget);
      });
      untouched();
    });

    for (final locale in const [Locale('pt'), Locale('es')]) {
      testWidgets(
        'long paths, detached branch and a paused rebase in $locale',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(320, 550));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final path = '/picked/${'x' * 155}/ws';
          mockDirectoryPicker(tester, path);
          final strings = lookupAppLocalizations(locale);
          when(() => branches.preview(any())).thenAnswer(
            (_) async =>
                const BranchStatus(isRepo: true, rebaseInProgress: true),
          );
          await pump(tester, locale: locale);
          await tester.tap(find.text(strings.chooseFolder));
          await tester.pumpAndSettle();
          expect(find.textContaining(path), findsOneWidget);
          expect(find.textContaining('HEAD'), findsOneWidget);
          expect(find.textContaining('rebase'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text(strings.cancel));
          await tester.pumpAndSettle();
          untouched();
        },
      );
    }

    testWidgets('do not connect if a workspace appeared under a chosen slug', (
      tester,
    ) async {
      await open(tester);
      expect(find.text(english.exportWorkspace), findsOneWidget);
      sync.exportError = WorkspaceMirrorIssue.overlap;
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      expect(find.text(english.workspaceOverlap), findsOneWidget);
      untouched();
    });

    testWidgets('do not connect a folder overlapping another workspace', (
      tester,
    ) async {
      mockDirectoryPicker(tester, '/another/private');
      sync.exportError = WorkspaceMirrorIssue.overlap;
      await pump(tester);
      await tester.tap(find.text('CHOOSE FOLDER'));
      await tester.pumpAndSettle();
      expect(find.text(english.workspaceOverlap), findsOneWidget);
      expect(find.textContaining('/another/private'), findsNothing);
      expect(sync.scheduledMirrors, isEmpty);
      verifyNever(() => settingsBloc.add(any()));
      verifyNever(() => collectionsBloc.add(any()));
    });
    testWidgets(
      'a folder with content asks before importing, then replaces and '
      'connects',
      (tester) async {
        mockDirectoryPicker(tester, '/picked/ws');
        final onDisk = [const CollectionNodeEntity(id: 'n1', name: 'A')];
        sync.onDisk = onDisk;

        await pump(tester);
        await tester.tap(find.text('CHOOSE FOLDER'));
        await tester.pumpAndSettle();

        // Previewing a different folder never forces a pending write.
        expect(sync.calls, ['inspect']);
        expect(find.text('IMPORT WORKSPACE'), findsOneWidget);
        expect(find.textContaining('1 top-level item'), findsOneWidget);
        expect(find.textContaining('/picked/ws'), findsOneWidget);
        expect(
          find.textContaining('replace your current collections'),
          findsOneWidget,
        );

        await tester.tap(find.text('IMPORT'));
        await tester.pumpAndSettle();

        final event =
            verify(() => collectionsBloc.add(captureAny())).captured.single
                as ReplaceCollections;
        expect(event.rootNodes, onDisk);
        verify(() => settingsBloc.add(const UpdateWorkspacePath('/picked/ws')))
            .called(1);
        expect(find.text('Workspace connected'), findsOneWidget);
      },
    );

    testWidgets(
      'the import confirm dispatches ReplaceCollections with mirroring '
      'suspended, and releases the gate afterwards',
      (tester) async {
        mockDirectoryPicker(tester, '/picked/ws');
        sync.onDisk = [const CollectionNodeEntity(id: 'n1', name: 'A')];
        bool? suspendedAtDispatch;
        when(() => collectionsBloc.add(any())).thenAnswer((call) {
          acknowledge(call);
          suspendedAtDispatch = sync.isMirroringSuspended;
        });

        await pump(tester);
        await tester.tap(find.text('CHOOSE FOLDER'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('IMPORT'));
        await tester.pumpAndSettle();

        expect(suspendedAtDispatch, isTrue);
        expect(sync.isMirroringSuspended, isFalse);
      },
    );

    testWidgets(
      'a failed mirror flush aborts CHOOSE FOLDER when re-picking the '
      'CURRENT folder — nothing read, nothing connected',
      (tester) async {
        // Same path as the connected workspace ('/tmp/ws' in setUp): a
        // half-written tree there is exactly what the read must not walk.
        mockDirectoryPicker(tester, '/tmp/ws');
        sync.flushResult = false;

        await pump(tester);
        await tester.tap(find.text('CHOOSE FOLDER'));
        await tester.pumpAndSettle();

        expect(sync.calls, ['flushPending']);
        verifyNever(() => settingsBloc.add(any()));
        verifyNever(() => collectionsBloc.add(any()));
        expect(find.textContaining('Could not write the workspace'), findsOne);
      },
    );

    testWidgets(
      'a failed flush does NOT veto choosing a DIFFERENT folder — the '
      'failure only poisons the old root, and blocking here would wedge '
      'the user on an unwritable workspace',
      (tester) async {
        mockDirectoryPicker(tester, '/picked/ws');
        sync.flushResult = false;

        await pump(tester);
        await tester.tap(find.text('CHOOSE FOLDER'));
        await tester.pumpAndSettle();

        // Empty on-disk folder → export + connect, exactly as with a
        // healthy flush.
        expect(sync.scheduledMirrors, isEmpty);
        await tester.tap(find.text(english.exportAction));
        await tester.pumpAndSettle();
        expect(sync.calls.where((call) => call == 'inspect'), hasLength(2));
        expect(sync.calls.last, 'flushPending');
        verify(() => settingsBloc.add(const UpdateWorkspacePath('/picked/ws')))
            .called(1);
        expect(find.text('Workspace connected'), findsOneWidget);
      },
    );

    testWidgets(
      'a paused folder cannot replace local edits without confirmation',
      (tester) async {
        mockDirectoryPicker(tester, '/tmp/ws');
        sync
          ..pauseWorkspace('/tmp/ws')
          ..flushResult = false
          ..onDisk = [const CollectionNodeEntity(id: 'disk', name: 'Disk')];
        await pump(tester);
        await tester.tap(find.text(english.chooseFolder));
        await tester.pumpAndSettle();
        await tester.tap(find.text(english.cancel));
        await tester.pumpAndSettle();
        verifyNever(() => collectionsBloc.add(any()));
        expect(sync.issue.value, WorkspaceMirrorIssue.reload);
        expect(sync.scheduledMirrors, isEmpty);
      },
    );

    testWidgets('an empty folder exports the current collections into it', (
      tester,
    ) async {
      mockDirectoryPicker(tester, '/picked/ws');

      await pump(tester);
      await tester.tap(find.text('CHOOSE FOLDER'));
      await tester.pumpAndSettle();

      expect(find.text('IMPORT WORKSPACE'), findsNothing);
      expect(
        find.textContaining('write your current collections'),
        findsOneWidget,
      );
      expect(find.textContaining('Local folder'), findsOneWidget);
      expect(sync.scheduledMirrors, isEmpty);
      verifyNever(() => settingsBloc.add(any()));
      await tester.tap(find.text(english.exportAction));
      await tester.pumpAndSettle();
      expect(sync.scheduledMirrors, hasLength(1));
      expect(sync.scheduledMirrors.single.$1, '/picked/ws');
      verifyNever(() => collectionsBloc.add(any()));
      verify(() => settingsBloc.add(const UpdateWorkspacePath('/picked/ws')))
          .called(1);
      expect(find.text('Workspace connected'), findsOneWidget);
    });

    testWidgets('a failed read never connects the workspace', (tester) async {
      mockDirectoryPicker(tester, '/picked/ws');
      sync.readError = const FormatException('broken .req.json');

      await pump(tester);
      await tester.tap(find.text('CHOOSE FOLDER'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Could not read that folder'), findsOneWidget);
      // The failed read must also not leak the suspension gate.
      expect(sync.isMirroringSuspended, isFalse);
      verifyNever(() => settingsBloc.add(any()));
      verifyNever(() => collectionsBloc.add(any()));
    });

    testWidgets('canceling the picker changes nothing', (tester) async {
      mockDirectoryPicker(tester, null);

      await pump(tester);
      await tester.tap(find.text('CHOOSE FOLDER'));
      await tester.pumpAndSettle();

      expect(sync.calls, isEmpty);
      verifyNever(() => branches.preview(any()));
      verifyNever(() => settingsBloc.add(any()));
    });
  });
}

Future<void> _checkReconnect(
  WidgetTester tester,
  Future<void> Function(SettingsBloc) mount,
) async {
  const original = SettingsEntity(
    workspacePath: '/tmp/ws',
    workspaceBookmark: 'saved',
  );
  final save = _SaveSettings();
  when(() => save.call(any())).thenAnswer((_) async {});
  final live = SettingsBloc(
    saveSettingsUseCase: save,
    initialSettings: original,
  )..add(const WorkspaceAccessResolved(null));
  addTearDown(live.close);
  await live.flushPendingSaves();
  await mount(live);
  final hint = find.text(english.reconnect);
  expect(hint.hitTestable(), findsOneWidget);

  Map<String, String>? result;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('getman/workspace_bookmark'),
    (call) async {
      expect(call.method, 'pickDirectory');
      return result;
    },
  );
  Future<void> choose() async {
    await tester.tap(find.text(english.chooseFolder));
    await tester.pumpAndSettle();
  }

  await choose(); // Dismiss the picker.
  expect(live.state.settings, original);
  expect(hint, findsOneWidget);
  result = {'path': '/tmp/ws', 'bookmark': 'saved'};
  await choose();
  await tester.tap(find.text(english.cancel));
  await tester.pumpAndSettle();
  expect(hint, findsOneWidget);
  expect(live.state.settings, original);
  verifyNever(() => save.call(any()));

  await choose();
  await tester.tap(find.text(english.exportAction));
  await tester.pumpAndSettle();
  expect(hint, findsNothing);
  expect(live.state.settings, original);
  verify(() => save.call(original)).called(1);
}

void _expectRecoveryMessage(
  WidgetTester tester,
  AppLocalizations strings, {
  required bool invalid,
}) {
  final message = find.descendant(
    of: find.byType(SnackBar),
    matching: find.byType(Text),
  );
  final content = tester.widgetList<Text>(message).map((t) => t.data).join(' ');
  expect(content, isNot(contains('synthetic-detail')));
  expect(content, contains(strings.reloadDisk));
  expect(content, invalid ? contains('JSON') : isNot(contains('JSON')));
  expect(content.toLowerCase(), isNot(matches('remove|remova|elimina')));
  if (!invalid) {
    expect(content.toLowerCase(), matches('folder|pasta|carpeta'));
    expect(content.toLowerCase(), matches('access|acesso|acceso'));
  }
}
