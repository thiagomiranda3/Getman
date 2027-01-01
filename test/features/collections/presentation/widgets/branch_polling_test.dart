// Exercise the real GitSyncBloc with a simulated workspace, view lifecycle
// and controlled branch service completions. No git processes or network.
// BranchChip is intentionally inert on web (covered in branch_chip_test).
@TestOn('vm')
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_event.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_state.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/widgets/branch_chip.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _MockBranchService extends Mock implements BranchService;

class _MockWorkspaceService extends Mock implements WorkspaceSyncService;

class _MockSettingsBloc extends Mock implements SettingsBloc;

class _MockConflictBloc extends MockBloc<ConflictEvent, ConflictState>
    implements ConflictBloc;

void main() {
  const root = '/ws';
  late _MockSettingsBloc settings;
  late _MockConflictBloc conflictBloc;

  group('live branch updates', () {
    const other = '/other';
    const main = BranchStatus(
      isRepo: true,
      current: 'main',
      branches: ['main', 'next'],
      hasRemote: true,
    );
    const second = BranchStatus(
      isRepo: true,
      current: 'second',
      branches: ['second'],
      hasRemote: true,
    );
    late _MockBranchService service;
    late GitSyncBloc git;
    late StreamController<String> mirrors;
    late StreamController<SettingsState> changes;
    late _MockWorkspaceService sync;
    late SettingsState current;

    void connect(String? path) {
      current = SettingsState(settings: SettingsEntity(workspacePath: path));
      changes.add(current);
    }

    Widget live({bool visible = true, bool mounted = true, Key? key}) =>
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: RepositoryProvider<WorkspaceSyncService>.value(
              value: sync,
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<GitSyncBloc>(create: (_) => git),
                  BlocProvider<SettingsBloc>.value(value: settings),
                  BlocProvider<ConflictBloc>.value(value: conflictBloc),
                ],
                child: TickerMode(
                  enabled: visible,
                  child: mounted ? BranchChip(key: key) : const SizedBox(),
                ),
              ),
            ),
          ),
        );

    void setupSession() {
      // Construct the BLoC and streams inside testWidgets' fake clock.
      settings = _MockSettingsBloc();
      conflictBloc = _MockConflictBloc();
      when(() => conflictBloc.state)
          .thenReturn(const ConflictState(status: ConflictStatus.ready));
      current = const SettingsState(
        settings: SettingsEntity(workspacePath: root),
      );
      changes = StreamController<SettingsState>.broadcast();
      addTearDown(changes.close);
      when(() => settings.state).thenAnswer((_) => current);
      when(() => settings.stream).thenAnswer((_) => changes.stream);
      mirrors = StreamController<String>.broadcast();
      addTearDown(mirrors.close);
      sync = _MockWorkspaceService();
      when(() => sync.mirrored).thenAnswer((_) => mirrors.stream);
      service = _MockBranchService();
      when(() => service.status(root)).thenAnswer((_) async => main);
      when(() => service.status(other)).thenAnswer((_) async => second);
      when(() => service.fetch(any())).thenAnswer((_) async {});
      when(() => service.fetchInBackground(any())).thenAnswer((_) async {});
      when(() => service.push(any())).thenAnswer((_) async {});
      when(() => service.create(any(), any())).thenAnswer((_) async {});
      git = GitSyncBloc(service: service);
    }

    testWidgets('a same-frame chip replacement keeps the new view active', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live(key: const ValueKey('sidebar')));
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);
      await tester.pumpWidget(live(key: const ValueKey('drawer')));
      await tester.pump();
      verifyNever(() => service.fetchInBackground(any()));
      await tester.pump(kAutoFetchInterval);
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets('a dirty prompt cannot stash after a same-frame reconnect', (
      tester,
    ) async {
      setupSession();
      when(() => service.isDirty(root)).thenAnswer((_) async => true);
      when(() => service.stash(root, any())).thenAnswer((_) async {});
      await tester.pumpWidget(live());
      await tester.pump();
      git.add(const SwitchBranch(root, 'next'));
      await tester.pumpAndSettle();
      connect(null);
      connect(root);
      await tester.idle();
      await tester.pump();
      await tester.tap(find.text('STASH CHANGES'));
      await tester.pumpAndSettle();
      verifyNever(() => service.stash(any(), any()));
      expect(find.text('main').hitTestable(), findsOneWidget);
    });

    testWidgets('a menu cannot outlive a same-frame reconnect', (tester) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_chip')));
      await tester.pumpAndSettle();
      connect(null);
      connect(root);
      await tester.idle();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_menu_push')));
      await tester.pumpAndSettle();
      verifyNever(() => service.push(any()));
      expect(find.text('main').hitTestable(), findsOneWidget);
    });

    testWidgets(
      'a delayed fetch error only opens a dialog for an explicit FETCH',
      (tester) async {
        setupSession();
        final gate = Completer<void>();
        when(() => service.fetchInBackground(root))
            .thenAnswer((_) => gate.future);
        await tester.pumpWidget(live());
        await tester.pump();
        gate.completeError(GitException('unavailable'));
        when(() => service.fetch(root)).thenThrow(GitException('unavailable'));
        when(() => service.status(root)).thenThrow(GitException('offline'));
        await tester.idle();
        await tester.pump();
        expect(find.byKey(const ValueKey('branch_error_dialog')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('branch_chip')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('branch_menu_fetch')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('branch_error_dialog')),
          findsOneWidget,
        );
        expect(find.textContaining('unavailable'), findsOneWidget);
        verify(() => service.fetchInBackground(root)).called(1);
        verify(() => service.fetch(root)).called(1);
      },
    );

    testWidgets('a failed manual FETCH covers a tick that expired during it', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      clearInteractions(service);
      final gate = Completer<void>();
      when(() => service.fetch(root)).thenAnswer((_) => gate.future);
      git.add(const FetchRemote(root));
      await tester.pump();
      expect(git.state.isBusy, isTrue);
      await tester.pump(kAutoFetchInterval);
      gate.completeError(GitException('offline'));
      await tester.idle();
      await tester.pump();
      verify(() => service.fetch(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('branch_error_dialog')), findsOneWidget);
      await tester.pump(kAutoFetchInterval);
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets('a slow first read is followed by one automatic fetch', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      verifyNever(() => service.fetchInBackground(any()));
      gate.complete(main);
      await tester.idle();
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);
      expect(find.text('main').hitTestable(), findsOneWidget);
      await tester.pumpWidget(live(mounted: false));
      await tester.pumpWidget(live());
      await tester.pump();
      verifyNever(() => service.fetchInBackground(any()));
      await tester.pump(kAutoFetchInterval);
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets('hidden and unfocused time coalesces to one catch-up', (
      tester,
    ) async {
      setupSession();
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await tester.pumpWidget(live());
      await tester.pump(kAutoFetchInterval * 3);
      verifyNever(() => service.status(any()));
      verifyNever(() => service.fetchInBackground(any()));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);

      void focus(int id, ui.ViewFocusState state) {
        binding.handleViewFocusChanged(
          ui.ViewFocusEvent(
            viewId: id,
            state: state,
            direction: ui.ViewFocusDirection.undefined,
          ),
        );
      }

      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(kAutoFetchInterval * 2);
      verifyNever(() => service.fetchInBackground(any()));
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);

      final id = tester.view.viewId;
      focus(id, ui.ViewFocusState.unfocused);
      await tester.pump(kAutoFetchInterval * 3);
      focus(id + 1, ui.ViewFocusState.focused);
      await tester.pump();
      verifyNever(() => service.fetchInBackground(any()));
      focus(id, ui.ViewFocusState.focused);
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);
      for (var i = 0; i < 3; i++) {
        binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
      }
      verifyNever(() => service.fetchInBackground(any()));
      await tester.pumpWidget(live(visible: false));
      await tester.pump(kAutoFetchInterval * 3);
      verifyNever(() => service.fetchInBackground(any()));
      await tester.pumpWidget(live());
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets('focus return refreshes a branch within the fetch cooldown', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      expect(find.text('main').hitTestable(), findsOneWidget);
      clearInteractions(service);
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      when(() => service.status(root)).thenAnswer((_) async => second);
      await tester.pump(const Duration(minutes: 1));
      verifyNever(() => service.status(any()));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.idle();
      await tester.pump();
      expect(find.text('second').hitTestable(), findsOneWidget);
      verify(() => service.status(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
    });

    testWidgets('a manual command finishing in the background cannot '
        'consume the resume check', (tester) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      final gate = Completer<void>();
      when(() => service.push(root)).thenAnswer((_) => gate.future);
      git.add(const PushChanges(root));
      await tester.pump();
      expect(git.state.isBusy, isTrue);
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await tester.pump();
      gate.complete();
      await tester.pump();
      expect(git.state.isBusy, isFalse);
      clearInteractions(service);
      when(() => service.status(root)).thenAnswer((_) async => second);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.idle();
      await tester.pump();
      expect(find.text('second').hitTestable(), findsOneWidget);
      verify(() => service.status(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
    });

    testWidgets('a paused rebase discovered on resume prevents a due fetch', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      clearInteractions(service);
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      final pending = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => pending.future);
      await tester.pump(kAutoFetchInterval * 2);
      verifyNever(() => service.fetchInBackground(any()));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      verify(() => service.status(root)).called(1);
      pending.complete(
        const BranchStatus(
          isRepo: true,
          hasRemote: true,
          rebaseInProgress: true,
        ),
      );
      await tester.idle();
      await tester.pump();
      expect(find.text('REBASE PAUSED').hitTestable(), findsOneWidget);
      verifyNever(() => service.fetchInBackground(any()));
      verifyNever(() => conflictBloc.add(const LoadConflicts(root)));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a local status failure prevents a due automatic fetch', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      clearInteractions(service);
      when(() => service.status(root)).thenThrow(GitException('private'));
      await tester.pump(kAutoFetchInterval);
      verify(() => service.status(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byKey(const ValueKey('branch_error_dialog')), findsNothing);
      when(() => service.status(root)).thenAnswer((_) async => main);
      await tester.pump(kAutoFetchInterval);
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets('a delayed local read cannot start a fetch while inactive', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      gate.complete(main);
      await tester.pump();
      verifyNever(() => service.fetchInBackground(any()));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets(
      'polling skips repositories without a remote and paused rebases',
      (tester) async {
        setupSession();
        when(() => service.status(root)).thenAnswer(
          (_) async => const BranchStatus(isRepo: true, current: 'local'),
        );
        await tester.pumpWidget(live());
        await tester.pump(kAutoFetchInterval);
        verifyNever(() => service.fetchInBackground(any()));
        expect(find.text('local').hitTestable(), findsOneWidget);
        when(() => service.status(root)).thenAnswer(
          (_) async => const BranchStatus(isRepo: true, rebaseInProgress: true),
        );
        mirrors.add(root);
        await tester.pump(kAutoFetchInterval);
        await tester.pump();
        expect(find.text('REBASE PAUSED').hitTestable(), findsOneWidget);
        verifyNever(() => service.fetchInBackground(any()));
        verifyNever(() => conflictBloc.add(const LoadConflicts(root)));
      },
    );

    testWidgets('background read errors stay quiet and retry next interval', (
      tester,
    ) async {
      setupSession();
      when(() => service.status(root)).thenThrow(Exception('unavailable'));
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('branch_error_dialog')), findsNothing);
      when(() => service.status(root)).thenAnswer((_) async => main);
      await tester.pump(kAutoFetchInterval);
      await tester.pump();
      expect(find.text('main').hitTestable(), findsOneWidget);
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets('only the current mirror refreshes and inactive writes merge', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      clearInteractions(service);
      mirrors.add(other);
      await tester.pump();
      verifyNever(() => service.status(any()));
      await tester.pumpWidget(live(visible: false));
      mirrors
        ..add(root)
        ..add(root);
      await tester.pump();
      verifyNever(() => service.status(any()));
      await tester.pumpWidget(live());
      await tester.pump();
      verify(() => service.status(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
    });

    testWidgets('a popup on main cannot push a newly discovered branch', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_chip')));
      await tester.pumpAndSettle();
      when(() => service.status(root)).thenAnswer((_) async => second);
      mirrors.add(root);
      await tester.pumpAndSettle();
      expect(git.state.branch, second);
      await tester.tap(find.byKey(const ValueKey('branch_menu_push')));
      await tester.pumpAndSettle();
      verifyNever(() => service.push(any()));
      expect(find.text('second').hitTestable(), findsOneWidget);
    });

    testWidgets('a popup remains valid through a fresh ahead count', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_chip')));
      await tester.pumpAndSettle();
      when(() => service.status(root)).thenAnswer(
        (_) async => const BranchStatus(
          isRepo: true,
          current: 'main',
          branches: ['main', 'next'],
          hasRemote: true,
          ahead: 2,
        ),
      );
      mirrors.add(root);
      await tester.pumpAndSettle();
      expect(git.state.branch.ahead, 2);
      await tester.tap(find.byKey(const ValueKey('branch_menu_push')));
      await tester.pumpAndSettle();
      verify(() => service.push(root)).called(1);
    });

    testWidgets('a new branch prompt cannot follow an external switch', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NEW BRANCH…'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('name_prompt_field')),
        'feat/example',
      );
      when(() => service.status(root)).thenAnswer((_) async => second);
      mirrors.add(root);
      await tester.pumpAndSettle();
      expect(git.state.branch, second);
      await tester.tap(find.widgetWithText(TextButton, 'CREATE'));
      await tester.pumpAndSettle();
      verifyNever(() => service.create(any(), any()));
    });

    testWidgets('a stale popup cannot send PUSH to either folder', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_chip')));
      await tester.pumpAndSettle();
      connect(other);
      await tester.idle();
      await tester.pump();
      final oldChipVisible = find.text('main').evaluate().length > 1;
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('branch_menu_push')));
      await tester.pumpAndSettle();
      verifyNever(() => service.push(any()));
      expect(oldChipVisible, isFalse);
      expect(find.text('second').hitTestable(), findsOneWidget);
    });

    testWidgets(
      'a name prompt remains obsolete after reconnecting the same folder',
      (tester) async {
        setupSession();
        await tester.pumpWidget(live());
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('branch_chip')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('NEW BRANCH…'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('name_prompt_field')),
          'feat/test',
        );
        connect(null);
        await tester.pump();
        connect(root);
        await tester.pump();
        await tester.tap(find.widgetWithText(TextButton, 'CREATE'));
        await tester.pumpAndSettle();
        verifyNever(() => service.create(any(), any()));
      },
    );

    testWidgets('a stale status and mirror cannot replace the new folder', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      connect(other);
      await tester.pump();
      await tester.pump();
      gate.complete(main);
      await tester.pump();
      mirrors.add(root);
      await tester.pump();
      expect(find.text('main'), findsNothing);
      expect(find.text('second').hitTestable(), findsOneWidget);
      verify(() => service.status(root)).called(1);
      verifyNever(() => service.fetchInBackground(root));
    });

    testWidgets('a late conflict from an old pull leaves the new chip alone', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<PullOutcome>();
      when(() => service.pull(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      git.add(const PullChanges(root));
      await tester.pump();
      connect(other);
      await tester.pump();
      gate.complete(PullOutcome.conflicted);
      await tester.pump();
      await tester.pump();
      verifyNever(() => conflictBloc.add(const LoadConflicts(root)));
      verifyNever(() => conflictBloc.add(const LoadConflicts(other)));
      expect(find.text('second').hitTestable(), findsOneWidget);
      expect(git.state.conflictToken, 0);
    });

    testWidgets('returning from history re-reads a paused rebase locally', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.pumpWidget(live(mounted: false));
      clearInteractions(service);
      when(() => service.status(root)).thenAnswer(
        (_) async => const BranchStatus(isRepo: true, rebaseInProgress: true),
      );
      await tester.pumpWidget(live());
      await tester.pump();
      expect(find.text('REBASE PAUSED').hitTestable(), findsOneWidget);
      verify(() => service.status(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
      verifyNever(() => conflictBloc.add(const LoadConflicts(root)));
    });

    testWidgets('the old rebase confirmation is inert after a folder change', (
      tester,
    ) async {
      setupSession();
      when(() => service.status(any())).thenAnswer(
        (_) async => const BranchStatus(isRepo: true, rebaseInProgress: true),
      );
      await tester.pumpWidget(live());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rebase_paused_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rebase_menu_abort')));
      await tester.pumpAndSettle();
      connect(other);
      await tester.idle();
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'ABORT REBASE'));
      await tester.pumpAndSettle();
      verifyNever(() => conflictBloc.add(const AbortRebase(root)));
      verifyNever(() => conflictBloc.add(const AbortRebase(other)));
    });

    testWidgets('a fetch finishing while hidden defers its local read', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<void>();
      when(() => service.fetchInBackground(root))
          .thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      verify(() => service.status(root)).called(1);
      await tester.pumpWidget(live(visible: false));
      gate.complete();
      await tester.pump();
      verifyNever(() => service.status(any()));
      await tester.pumpWidget(live());
      await tester.pump();
      verify(() => service.status(root)).called(1);
      verify(() => service.fetchInBackground(root)).called(1);
    });

    testWidgets(
      'overlapping mirror notifications refresh once after a slow read',
      (tester) async {
        setupSession();
        await tester.pumpWidget(live());
        await tester.pump();
        clearInteractions(service);
        final gate = Completer<BranchStatus>();
        when(() => service.status(root)).thenAnswer((_) => gate.future);
        mirrors.add(root);
        await tester.pump();
        mirrors
          ..add(root)
          ..add(root);
        await tester.pump();
        verify(() => service.status(root)).called(1);
        when(() => service.status(root)).thenAnswer((_) async => second);
        gate.complete(main);
        await tester.idle();
        await tester.pump();
        verify(() => service.status(root)).called(1);
        verifyNever(() => service.fetchInBackground(any()));
        expect(find.text('second').hitTestable(), findsOneWidget);
      },
    );

    Future<void> pushWhileReading(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('branch_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('branch_menu_push')));
      await tester.pump();
      expect(git.state.isBusy, isTrue);
      verifyNever(() => service.push(any()));
    }

    testWidgets('a pending PUSH cannot follow a local branch change', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      mirrors.add(root);
      await tester.pump();
      await pushWhileReading(tester);
      gate.complete(second);
      await tester.idle();
      await tester.pump();
      verifyNever(() => service.push(any()));
      expect(git.state.isBusy, isFalse);
      expect(find.text('second').hitTestable(), findsOneWidget);
      expect(find.text(english.gitActionCanceled), findsOneWidget);
      expect(find.byKey(const ValueKey('branch_error_dialog')), findsNothing);
      await tester.pumpAndSettle();

      // The user can now choose the new target explicitly.
      git.add(const PushChanges(root));
      await tester.pump();
      verify(() => service.push(root)).called(1);
    });

    testWidgets('a status read started before PUSH cannot approve it', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      mirrors.add(root);
      await tester.pump();
      await pushWhileReading(tester);

      // The initial read had already captured the branch while gathering
      // stash and remote details. The branch changed before the user acted.
      when(() => service.status(root)).thenAnswer((_) async => second);
      gate.complete(main);
      await tester.idle();
      await tester.pump();
      verifyNever(() => service.push(any()));
      expect(find.text('second').hitTestable(), findsOneWidget);
      expect(find.text(english.gitActionCanceled), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a PUSH behind fetch rechecks the target after it returns', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<void>();
      when(() => service.fetchInBackground(root))
          .thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      await pushWhileReading(tester);
      when(() => service.status(root)).thenAnswer((_) async => second);
      gate.complete();
      await tester.idle();
      await tester.pump();
      verifyNever(() => service.push(any()));
      expect(find.text('second').hitTestable(), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a queued PUSH stops quietly if verification fails', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(live());
      await tester.pump();
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      mirrors.add(root);
      await tester.pump();
      await pushWhileReading(tester);
      gate.completeError(GitException('private detail'));
      await tester.idle();
      await tester.pump();
      verifyNever(() => service.push(any()));
      expect(git.state.isBusy, isFalse);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('private detail'), findsNothing);
      expect(find.byKey(const ValueKey('branch_error_dialog')), findsNothing);
      await tester.pumpAndSettle();

      // Retrying from a visible but unverified chip must not bypass the
      // check if the command would now run on a different branch.
      when(() => service.status(root)).thenAnswer((_) async => second);
      git.add(const PushChanges(root));
      await tester.idle();
      await tester.pump();
      verifyNever(() => service.push(any()));
      expect(find.text('second').hitTestable(), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a manual PUSH waits for the silent fetch without being lost', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      when(() => service.fetchInBackground(root))
          .thenAnswer((_) => gate.future);
      await tester.pumpWidget(live());
      await tester.pump();
      await pushWhileReading(tester);
      gate.complete();
      await tester.pump();
      verify(() => service.push(root)).called(1);
      await tester.pumpAndSettle();
    });
  });
}
