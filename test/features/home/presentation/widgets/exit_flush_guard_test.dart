// Exit must wait for debounced saves before flushing the storage worker,
// and must not acknowledge the OS until that final flush has completed.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/storage/hive_boxes.dart';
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
import 'package:getman/features/history/data/datasources/history_local_data_source.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/history/data/repositories/history_repository_impl.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/memory_editor_library.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _Workspace extends Mock implements WorkspaceSyncService;

class _DataSource extends Mock implements WorkspaceCollectionsDataSource;

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;

class _Transport extends Mock implements TabsRepository;

class _SaveSettings extends Fake implements SaveSettingsUseCase {
  final limits = <int>[];

  @override
  Future<void> call(SettingsEntity settings) async {
    limits.add(settings.historyLimit);
  }
}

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

    Future<void> pump(
      WidgetTester tester, {
      SettingsBloc? preferences,
      EditorLibraryCubit? library,
    }) async {
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<CollectionsBloc>.value(value: collections),
            BlocProvider<SettingsBloc>.value(value: preferences ?? settings),
            BlocProvider<EnvironmentsBloc>.value(value: environments),
            if (library != null)
              BlocProvider<EditorLibraryCubit>.value(value: library),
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

    Future<void> editLimit() => showDialog<void>(
      context: page,
      builder: (_) => AlertDialog(
        content: SettingsNumberField(
          read: (settings) => settings.historyLimit,
          update: UpdateHistoryLimit.new,
        ),
      ),
    );

    Future<void> hide(WidgetTester tester) {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      return tester.pump();
    }

    Future<void> resume(WidgetTester tester) {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      return tester.pump();
    }

    testWidgets('a read failure only locks group and snippet edits', (
      tester,
    ) async {
      final repo = MemoryEditorLibrary()
        ..stored = const EditorLibrary(groups: {'x': 'Recovered'});
      final library = EditorLibraryCubit(repo, null);
      addTearDown(library.close);
      await pump(tester, library: library);
      expect(find.text(english.editorLibraryRead), findsOneWidget);
      unawaited(
        showDialog<void>(
          context: page,
          builder: (_) => const AlertDialog(
            content: SaveFailureNotice(preferencesOnly: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(english.editorLibraryRead), findsNothing);
      Navigator.pop(tester.element(find.byType(AlertDialog)));
      await tester.pumpAndSettle();
      await ExitFlushGuard.beforeUpdate(page);
      expect(repo.writes, isEmpty);
      expect(repo.reads, 0);
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pumpAndSettle();
      expect(repo.reads, 1);
      expect(library.state.data.groups['x'], 'Recovered');
      expect(find.text(english.persistenceRetry), findsNothing);
    });

    testWidgets('a late group edit during update needs its own storage drain', (
      tester,
    ) async {
      final repo = MemoryEditorLibrary();
      final library = EditorLibraryCubit(repo, const EditorLibrary());
      addTearDown(library.close);
      final gate = Completer<void>();
      var drains = 0;
      drainWorker = () async {
        drains++;
        if (drains == 1) {
          repo.beforeSave = (_) => gate.future;
          library.group('id', 'Local', 1);
        }
      };
      await pump(tester, library: library);
      var complete = false;
      final result = ExitFlushGuard.beforeUpdate(page)
          .then((_) => complete = true);
      await tester.pump();
      expect(complete, isFalse);
      expect(drains, 1);
      gate.complete();
      await tester.pump();
      await result;
      expect(drains, 2);
      expect(repo.stored.groups, {'id': 'Local'});
    });

    testWidgets('hide and exit keep failed snippet edits available for retry', (
      tester,
    ) async {
      final repo = MemoryEditorLibrary()
        ..beforeSave = (_) => throw StateError('/private/example');
      final library = EditorLibraryCubit(repo, const EditorLibrary());
      addTearDown(library.close);
      await pump(tester, library: library);
      library.snippet('sample', (kind: SnippetKind.body, text: 'example'));
      await tester.pumpAndSettle();
      expect(find.text(english.editorLibraryWrite), findsOneWidget);
      expect(find.textContaining('/private'), findsNothing);
      await hide(tester);
      await resume(tester);
      expect(repo.writes, hasLength(2));
      await expectLater(
        ExitFlushGuard.beforeUpdate(page),
        throwsA(isA<PersistenceFailure>()),
      );
      final exit = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      expect(find.text(english.persistenceExitLocal), findsOneWidget);
      await tester.tap(find.text(english.persistenceStay));
      await tester.pumpAndSettle();
      expect(await exit, AppExitResponse.cancel);
      expect(find.text(english.editorLibraryWrite), findsOneWidget);
      repo.beforeSave = null;
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pumpAndSettle();
      expect(repo.stored.snippets['sample']?.text, 'example');
      expect(find.text(english.persistenceRetry), findsNothing);
      expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    });

    for (final afterResume in [false, true]) {
      final timing = afterResume ? 'after resuming a slow hide' : 'before hide';
      testWidgets(
        'a pending reply keeps history while editing the limit $timing',
        (tester) async {
          // Exercise real history trimming in memory. A draft of 1 while
          // typing 100 would delete every row except the arriving response.
          expect(Hive.isBoxOpen(HiveBoxes.history), isFalse);
          final box = await Hive.openBox<HttpRequestConfig>(
            HiveBoxes.history,
            bytes: Uint8List(0),
          );
          addTearDown(box.close);
          final storage = HistoryLocalDataSourceImpl();
          final append = AddToHistoryUseCase(HistoryRepositoryImpl(storage));
          HttpRequestConfigEntity request(String id) =>
              HttpRequestConfigEntity(id: id, url: 'https://test.invalid/$id');
          await append(request('first'), 20);
          await append(request('second'), 20);
          final save = _SaveSettings();
          final live = SettingsBloc(
            saveSettingsUseCase: save,
            initialSettings: const SettingsEntity(historyLimit: 20),
          );
          addTearDown(live.close);
          final worker = Completer<void>();
          var drains = 0;
          drainWorker = () {
            drains++;
            return worker.future;
          };
          await pump(tester, preferences: live);
          final transport = _Transport();
          final reply = Completer<HttpResponseEntity>();
          final config = request('pending');
          when(
            () => transport.sendRequest(config, envVars: any(named: 'envVars')),
          ).thenAnswer((_) => reply.future);
          final send = SendRequestUseCase(
            tabsRepository: transport,
            addToHistoryUseCase: append,
            getSettingsUseCase: () async => live.state.settings,
          );
          final sent = send(config: config);
          final dialog = editLimit();
          await tester.pumpAndSettle();
          verify(
            () => transport.sendRequest(config, envVars: any(named: 'envVars')),
          ).called(1);
          final field = find.byType(TextField).hitTestable();
          if (!afterResume) await tester.enterText(field, '1');
          await hide(tester);
          expect(drains, 1);
          if (afterResume) {
            await resume(tester);
            await tester.enterText(field, '1');
            // A concurrent edit still requires a second pass while the
            // focused limit remains a draft throughout both passes.
            tabStates.add(
              const TabsState(
                panels: [
                  PanelEntity(id: 'p', name: 'P', tabs: [], activeTabId: ''),
                ],
                activePanelId: 'p',
              ),
            );
            await tester.pump();
          }
          worker.complete();
          await tester.pump();
          reply.complete(
            const HttpResponseEntity(
              statusCode: 200,
              body: 'ok',
              headers: {},
              durationMs: 1,
            ),
          );
          await sent;
          expect((await storage.getHistory()).map((row) => row.url), [
            request('first').url,
            request('second').url,
            config.url,
          ]);
          expect(live.state.settings.historyLimit, 20);
          expect(save.limits, isEmpty);
          expect(drains, afterResume ? 2 : 1);
          if (!afterResume) await resume(tester);
          final editable = tester.widget<EditableText>(
            find.byType(EditableText),
          );
          expect(editable.focusNode.hasFocus, isTrue);
          expect(editable.controller.text, '1');
          await tester.enterText(field, '100');
          editable.focusNode.unfocus();
          await tester.pump();
          expect(live.state.settings.historyLimit, 100);
          expect(save.limits, [100]);
          Navigator.pop(page);
          await tester.pumpAndSettle();
          await dialog;
        },
        variant: const TargetPlatformVariant({
          TargetPlatform.linux,
          TargetPlatform.android,
        }),
      );
    }

    for (final update in [false, true]) {
      testWidgets(
        '${update ? 'update' : 'exit'} commits a desktop draft while hidden',
        (tester) async {
          when(() => settings.isClosed).thenReturn(false);
          await pump(tester);
          final dialog = editLimit();
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), '27');
          final editable = tester.widget<EditableText>(
            find.byType(EditableText),
          );
          const selection = TextSelection(baseOffset: 1, extentOffset: 0);
          editable.controller.selection = selection;
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(editable.focusNode.hasFocus, isFalse);
          verifyNever(() => settings.add(const UpdateHistoryLimit(27)));
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          await tester.pump();
          verifyNever(() => settings.add(const UpdateHistoryLimit(27)));
          if (update) {
            await ExitFlushGuard.beforeUpdate(page);
          } else {
            expect(
              await tester.binding.handleRequestAppExit(),
              AppExitResponse.exit,
            );
          }
          verify(() => settings.add(const UpdateHistoryLimit(27))).called(1);
          await resume(tester);
          expect(editable.focusNode.hasFocus, isTrue);
          expect(editable.controller.selection, selection);
          expect(editable.controller.text, '27');
          Navigator.pop(page);
          await tester.pumpAndSettle();
          await dialog;
          verifyNever(() => settings.add(const UpdateHistoryLimit(27)));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    testWidgets(
      'a failed hide drains other saves and keeps a new draft local',
      (tester) async {
        when(() => settings.isClosed).thenReturn(false);
        final worker = Completer<void>();
        drainWorker = () => worker.future;
        await pump(tester);
        final dialog = editLimit();
        await tester.pumpAndSettle();
        await hide(tester);
        verify(tabs.flushPendingSaves).called(1);
        verify(collections.flushPendingSaves).called(1);
        verify(environments.flushPendingSaves).called(1);
        verify(settings.flushPendingSaves).called(1);
        await resume(tester);
        final field = find.byType(TextField).hitTestable();
        await tester.enterText(field, '2');
        worker.completeError(StateError('/private/disk'));
        await tester.pump();
        verifyNever(() => settings.add(const UpdateHistoryLimit(2)));
        expect(find.textContaining('/private'), findsNothing);
        expect(find.text(english.persistenceExitLocal), findsNothing);
        await tester.enterText(field, '250');
        Navigator.pop(page);
        await tester.pumpAndSettle();
        await dialog;
        verify(() => settings.add(const UpdateHistoryLimit(250))).called(1);
        expect(
          find.text(english.persistenceLocal).hitTestable(),
          findsOneWidget,
        );
        final retry = Completer<void>();
        drainWorker = () => retry.future;
        await tester.tap(find.text(english.persistenceRetry));
        await tester.pump();
        final secondDialog = editLimit();
        await tester.pumpAndSettle();
        await tester.enterText(field, '4');
        retry.complete();
        await tester.pump();
        verifyNever(() => settings.add(const UpdateHistoryLimit(4)));
        await tester.enterText(field, '40');
        Navigator.pop(page);
        await tester.pumpAndSettle();
        await secondDialog;
        verify(() => settings.add(const UpdateHistoryLimit(40))).called(1);
        expect(find.text(english.persistenceRetry), findsNothing);
      },
    );

    testWidgets(
      'the focused numeric draft reaches the guard without losing selection',
      (tester) async {
        when(() => settings.isClosed).thenReturn(false);
        await pump(tester);
        final dialog = editLimit();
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
