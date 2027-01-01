// Exit must wait for debounced saves before flushing the storage worker,
// and must not acknowledge the OS until that final flush has completed.
import 'dart:async';
import 'dart:ui';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _Workspace extends Mock implements WorkspaceSyncService;

class _DataSource extends Mock implements WorkspaceCollectionsDataSource;

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;

class _Environments extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;

void main() {
  group('save recovery', () {
    late _Tabs tabs;
    late _Collections collections;
    late _Settings settings;
    late _Environments environments;
    late _DataSource source;
    late WorkspaceSyncService workspace;
    late BuildContext page;
    late Future<void> Function() drainWorker;
    late StreamController<TabsState> tabStates;

    setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));
    setUp(() {
      tabs = _Tabs();
      collections = _Collections();
      settings = _Settings();
      environments = _Environments();
      source = _DataSource();
      workspace = WorkspaceSyncService(source);
      tabStates = StreamController<TabsState>.broadcast();
      addTearDown(tabStates.close);
      addTearDown(workspace.dispose);
      addTearDown(tabs.close);
      addTearDown(collections.close);
      addTearDown(settings.close);
      addTearDown(environments.close);
      when(() => environments.state).thenReturn(const EnvironmentsState());
      when(environments.flushPendingSaves).thenAnswer((_) async {});
      when(settings.flushPendingSaves).thenAnswer((_) async {});
      whenListen(tabs, tabStates.stream, initialState: const TabsState());
      when(() => collections.state).thenReturn(CollectionsState());
      when(() => settings.state).thenReturn(
        const SettingsState(
          settings: SettingsEntity(workspacePath: '/private'),
        ),
      );
      when(tabs.flushPendingSaves).thenAnswer((_) async {});
      when(collections.flushPendingSaves).thenAnswer((_) async {});
      drainWorker = () async {};
    });

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<CollectionsBloc>.value(value: collections),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<EnvironmentsBloc>.value(value: environments),
          ],
          child: RepositoryProvider<WorkspaceSyncService>.value(
            value: workspace,
            child: ExitFlushGuard(
              flushStorage: () => drainWorker(),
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
    }

    testWidgets(
      'installer waits for settings and environments before storage',
      (tester) async {
        final first = Completer<void>();
        final second = Completer<void>();
        var drained = 0;
        when(settings.flushPendingSaves).thenAnswer((_) => first.future);
        when(environments.flushPendingSaves).thenAnswer((_) => second.future);
        drainWorker = () async => drained++;
        await pump(tester);
        final update = ExitFlushGuard.beforeUpdate(page);
        await tester.pump();
        expect(drained, 0);
        first.complete();
        await tester.pump();
        expect(drained, 0);
        second.complete();
        await update;
        expect(drained, 1);
        expect(find.text(english.persistenceRetry), findsNothing);
      },
    );

    testWidgets(
      'a change during the worker drain requires fresh confirmations',
      (tester) async {
        var drains = 0;
        drainWorker = () async {
          if (++drains == 1) {
            when(() => settings.state).thenReturn(
              const SettingsState(settings: SettingsEntity(languageCode: 'pt')),
            );
          } else if (drains == 2) {
            when(() => environments.state).thenReturn(
              EnvironmentsState(
                environments: [EnvironmentEntity(name: 'edited')],
              ),
            );
          }
        };
        await pump(tester);
        await ExitFlushGuard.beforeUpdate(page);
        expect(drains, 3);
        verify(settings.flushPendingSaves).called(3);
        verify(environments.flushPendingSaves).called(3);
      },
    );

    testWidgets(
      'failed preferences block exit and handoff without leaking details',
      (tester) async {
        final changes = StreamController<SettingsState>.broadcast();
        addTearDown(changes.close);
        whenListen(
          settings,
          changes.stream,
          initialState: const SettingsState(
            settings: SettingsEntity(),
            saveFailed: true,
          ),
        );
        when(settings.flushPendingSaves).thenThrow(StateError('/private/user'));
        await pump(tester);
        expect(
          find.text(english.persistenceSettings).hitTestable(),
          findsOneWidget,
        );
        await expectLater(
          ExitFlushGuard.beforeUpdate(page),
          throwsA(isA<PersistenceFailure>()),
        );
        final exit = tester.binding.handleRequestAppExit();
        await tester.pumpAndSettle();
        expect(find.text(english.persistenceExitLocal), findsOneWidget);
        expect(find.textContaining('/private/user'), findsNothing);
        await tester.tap(find.text(english.persistenceStay));
        await tester.pumpAndSettle();
        expect(await exit, AppExitResponse.cancel);
        verify(environments.flushPendingSaves).called(2);
        when(settings.flushPendingSaves).thenAnswer((_) async {
          changes.add(SettingsState.initial());
        });
        await tester.tap(find.text(english.persistenceRetry));
        await tester.pumpAndSettle();
        expect(find.text(english.persistenceRetry), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        await ExitFlushGuard.beforeUpdate(page);
      },
    );

    testWidgets(
      'a failed read or environment save stays actionable until recovery',
      (tester) async {
        final stream = StreamController<EnvironmentsState>.broadcast();
        addTearDown(stream.close);
        whenListen(
          environments,
          stream.stream,
          initialState: const EnvironmentsState(loadFailed: true),
        );
        when(environments.flushPendingSaves)
            .thenThrow(const PersistenceFailure('/private/variable'));
        await pump(tester);
        expect(
          find.text(english.persistenceEnvironmentRead).hitTestable(),
          findsOneWidget,
        );
        await expectLater(
          ExitFlushGuard.beforeUpdate(page),
          throwsA(isA<PersistenceFailure>()),
        );
        stream.add(const EnvironmentsState(saveFailed: true));
        await tester.pump();
        await tester.pump();
        expect(
          find.text(english.persistenceEnvironments).hitTestable(),
          findsOneWidget,
        );
        expect(find.textContaining('/private/variable'), findsNothing);
        expect(find.text(english.persistenceRetry), findsOneWidget);
        when(environments.flushPendingSaves).thenAnswer((_) async {
          stream.add(const EnvironmentsState());
        });
        await tester.tap(find.text(english.persistenceRetry));
        await tester.pumpAndSettle();
        expect(find.text(english.persistenceRetry), findsNothing);
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
      },
    );

    testWidgets('a watch failure during the final flush stops the handoff', (
      tester,
    ) async {
      drainWorker = () async {
        when(() => environments.state)
            .thenReturn(const EnvironmentsState(loadFailed: true));
      };
      await pump(tester);
      await expectLater(
        ExitFlushGuard.beforeUpdate(page),
        throwsA(isA<PersistenceFailure>()),
      );
    });

    testWidgets('a modal owns the recovery action and can close during retry', (
      tester,
    ) async {
      final first = Completer<void>();
      when(() => settings.state).thenReturn(
        const SettingsState(settings: SettingsEntity(), saveFailed: true),
      );
      when(settings.flushPendingSaves).thenAnswer((_) => first.future);
      await pump(tester);
      final dialog = showDialog<void>(
        context: page,
        builder: (_) => const AlertDialog(
          content: SaveFailureNotice(preferencesOnly: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(english.persistenceRetry), findsOneWidget);
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pump();
      Navigator.pop(page);
      await tester.pumpAndSettle();
      await dialog;
      first.complete();
      await tester.pump();
      expect(find.text(english.persistenceRetry).hitTestable(), findsOneWidget);
      verify(settings.flushPendingSaves).called(1);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the focused numeric draft reaches the guard without losing selection',
      (tester) async {
        when(() => settings.isClosed).thenReturn(false);
        await pump(tester);
        final dialog = showDialog<void>(
          context: page,
          builder: (_) => AlertDialog(
            content: SettingsNumberField(
              read: (settings) => settings.historyLimit,
              update: UpdateHistoryLimit.new,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await tester.enterText(field, '27');
        final editable = tester.widget<EditableText>(find.byType(EditableText));
        const selection = TextSelection(baseOffset: 0, extentOffset: 1);
        editable.controller.selection = selection;
        verifyNever(() => settings.add(const UpdateHistoryLimit(27)));
        await ExitFlushGuard.beforeUpdate(page);
        expect(editable.focusNode.hasFocus, isTrue);
        expect(editable.controller.selection, selection);
        expect(editable.controller.text, '27');
        verifyInOrder([
          () => settings.add(const UpdateHistoryLimit(27)),
          settings.flushPendingSaves,
        ]);
        await ExitFlushGuard.beforeUpdate(page);
        verifyNever(() => settings.add(const UpdateHistoryLimit(27)));
        await tester.enterText(field, '89');
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
        verify(() => settings.add(const UpdateHistoryLimit(89))).called(1);
        await tester.enterText(field, '');
        await ExitFlushGuard.beforeUpdate(page);
        expect(editable.controller.text, isEmpty);
        Navigator.pop(page);
        await tester.pumpAndSettle();
        await dialog;
      },
    );

    testWidgets('the initial tab read has one recovery action in the editor', (
      tester,
    ) async {
      await pump(tester);
      tabStates.add(const TabsState(saveFailed: true));
      await tester.pumpAndSettle();
      expect(find.text(english.persistenceLocal), findsNothing);
      expect(find.text(english.persistenceRetry), findsNothing);
    });

    testWidgets('a tab failure stays actionable at narrow widths until retry', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(300, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pump(tester);
      expect(find.text(english.persistenceRetry), findsNothing);
      tabStates.add(
        const TabsState(
          saveFailed: true,
          panels: [
            PanelEntity(id: 'p', name: 'Work', tabs: [], activeTabId: ''),
          ],
          activePanelId: 'p',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(english.persistenceLocal), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);

      final retry = Completer<void>();
      when(tabs.flushPendingSaves).thenAnswer((_) => retry.future);
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pump();
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pump();
      verify(tabs.flushPendingSaves).called(1);
      expect(find.text(english.persistenceLocal), findsOneWidget);
      tabStates.add(const TabsState());
      retry.complete();
      await tester.pumpAndSettle();
      expect(find.text(english.persistenceLocal), findsNothing);
    });

    testWidgets('installer handoff fails safely and still drains the worker', (
      tester,
    ) async {
      var drains = 0;
      drainWorker = () async => drains++;
      when(collections.flushPendingSaves)
          .thenThrow(const PersistenceFailure('/private/demo'));
      await pump(tester);
      await expectLater(
        ExitFlushGuard.beforeUpdate(page),
        throwsA(
          isA<PersistenceFailure>().having(
            (failure) => failure.message,
            'message',
            isNot(contains('/private')),
          ),
        ),
      );
      expect(drains, 1);
      verify(tabs.flushPendingSaves).called(1);
      await tester.pump();
      expect(find.textContaining('/private'), findsNothing);
      expect(find.text(english.persistenceLocal), findsOneWidget);

      when(collections.flushPendingSaves).thenAnswer((_) async {});
      await ExitFlushGuard.beforeUpdate(page);
      await tester.pump();
      expect(find.text(english.persistenceLocal), findsNothing);
    });

    testWidgets(
      'a worker failure lets the user stay, retry, then quit safely',
      (tester) async {
        drainWorker = () async => throw StateError('/private/demo');
        await pump(tester);
        final exit = tester.binding.handleRequestAppExit();
        await tester.pumpAndSettle();
        expect(find.textContaining('/private'), findsNothing);
        await tester.tap(find.text(english.persistenceStay));
        await tester.pumpAndSettle();
        expect(await exit, AppExitResponse.cancel);
        expect(find.text(english.persistenceLocal), findsOneWidget);
        drainWorker = () async {};
        await tester.tap(find.text(english.persistenceRetry));
        await tester.pumpAndSettle();
        expect(find.text(english.persistenceLocal), findsNothing);
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
      },
    );

    testWidgets('workspace overlap explains how to recover without a path', (
      tester,
    ) async {
      await pump(tester);
      when(() => source.write(any(), any()))
          .thenThrow(const WorkspaceOverlap());
      workspace.scheduleMirror('/private', const []);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text(english.workspaceOverlap), findsOneWidget);
      expect(find.textContaining('/private'), findsNothing);
      when(() => source.write(any(), any())).thenAnswer((_) async {});
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pumpAndSettle();
      expect(find.text(english.workspaceOverlap), findsNothing);
      verify(() => source.write('/private', any())).called(2);
    });

    testWidgets('background workspace failure retries with current data only', (
      tester,
    ) async {
      await pump(tester);
      when(() => source.write(any(), any())).thenThrow(Exception('/private'));
      workspace.scheduleMirror('/private', const []);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text(english.persistenceFolder), findsOneWidget);
      expect(find.textContaining('/private'), findsNothing);
      await expectLater(
        ExitFlushGuard.beforeUpdate(page),
        throwsA(isA<PersistenceFailure>()),
      );
      const edited = [CollectionNodeEntity(id: 'latest', name: 'Latest')];
      when(() => collections.state)
          .thenReturn(CollectionsState(collections: edited));
      when(() => source.write(any(), any())).thenAnswer((_) async {});
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pumpAndSettle();
      verify(() => source.write('/private', edited)).called(1);
      expect(find.text(english.persistenceFolder), findsNothing);
    });

    testWidgets(
      'a durable pause allows exit and offers a direct review action',
      (tester) async {
        when(() => collections.state).thenReturn(
          CollectionsState(
            library: const CollectionLibrary(workspacePaused: true),
          ),
        );
        workspace.pauseWorkspace('/private');
        await pump(tester);
        expect(find.text(english.persistenceReload), findsOneWidget);
        await tester.tap(find.text(english.reloadDisk));
        await tester.pumpAndSettle();
        expect(find.text(english.persistenceReplace), findsOneWidget);
        await tester.tap(find.text(english.cancel));
        await tester.pumpAndSettle();
        verifyNever(() => source.read(any()));
        verifyNever(() => source.write(any(), any()));
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
      },
    );

    testWidgets('a stalled folder cannot trap a user who confirms quitting', (
      tester,
    ) async {
      await pump(tester);
      final gate = Completer<void>();
      when(() => source.write(any(), any())).thenAnswer((_) => gate.future);
      workspace.scheduleMirror('/private', const []);
      final exit = tester.binding.handleRequestAppExit();
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text(english.persistenceExitFolder), findsOneWidget);
      expect(find.textContaining('/private'), findsNothing);
      await tester.tap(find.text(english.persistenceQuit));
      await tester.pumpAndSettle();
      expect(await exit, AppExitResponse.exit);
      gate.complete();
      await tester.pump();
    });
  });

  testWidgets('exit waits for pending saves and then the worker flush', (
    tester,
  ) async {
    final tabs = _Tabs();
    final collections = _Collections();
    final workspace = _Workspace();
    when(() => tabs.state).thenReturn(const TabsState());
    when(() => collections.state).thenReturn(CollectionsState());
    final tabSave = Completer<void>();
    final collectionSave = Completer<void>();
    final mirrorSave = Completer<bool>();
    final storageFlush = Completer<void>();
    when(tabs.flushPendingSaves).thenAnswer((_) => tabSave.future);
    when(collections.flushPendingSaves)
        .thenAnswer((_) => collectionSave.future);
    when(workspace.flushPending).thenAnswer((_) => mirrorSave.future);
    addTearDown(tabs.close);
    addTearDown(collections.close);
    var storageStarted = false;
    var exitCompleted = false;
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<CollectionsBloc>.value(value: collections),
        ],
        child: RepositoryProvider<WorkspaceSyncService>.value(
          value: workspace,
          child: ExitFlushGuard(
            flushStorage: () {
              storageStarted = true;
              return storageFlush.future;
            },
            child: const SizedBox(),
          ),
        ),
      ),
    );
    final exit = tester.binding.handleRequestAppExit().then((response) {
      exitCompleted = true;
      return response;
    });
    await tester.pump();
    expect(storageStarted, isFalse);
    expect(exitCompleted, isFalse);
    tabSave.complete();
    collectionSave.complete();
    await tester.pump();
    expect(storageStarted, isFalse, reason: 'workspace write is still pending');
    mirrorSave.complete(true);
    await tester.pump();
    expect(storageStarted, isTrue);
    expect(exitCompleted, isFalse, reason: 'Hive flush is still pending');
    storageFlush.complete();
    await tester.pump();
    expect(await exit, AppExitResponse.exit);
  });
}
