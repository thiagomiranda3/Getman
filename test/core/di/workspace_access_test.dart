// Exercise startup with an isolated settings profile and a synthetic macOS
// channel. Never mount MyApp or connect the folder to the mirror.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/main.dart' show MyApp, prepareStartup;
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

class _StartupSettings extends Mock implements SettingsBloc;

class _SettingsWrite extends Fake implements SaveSettingsUseCase {
  bool writable = false;
  final attempts = <SettingsEntity>[];

  @override
  Future<void> call(SettingsEntity settings) async {
    attempts.add(settings);
    if (!writable) throw StateError('synthetic-write-failed');
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('getman/workspace_bookmark');
  const initial = SettingsEntity(
    workspacePath: '/synthetic/original',
    workspaceBookmark: 'bookmark-1',
    checkForUpdatesOnStartup: false,
  );
  late Directory profile;
  late List<Object?> calls;

  void respond(FutureOr<Map<String, Object>?> result) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'resolveBookmark');
      calls.add(call.arguments);
      return await result;
    });
  }

  Future<MyApp> start() async {
    final gate = await prepareStartup(storageDirectoryOverride: profile.path);
    return await gate.initialize() as MyApp;
  }

  Future<MyApp> moveAfter(Future<void> Function() beforeResolve) async {
    final waiting = Completer<Map<String, Object>>();
    respond(waiting.future);
    final pending = start();
    try {
      for (var i = 0; i < 500 && !di.sl.isRegistered<SettingsBloc>(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await beforeResolve();
    } finally {
      waiting.complete({'path': '/synthetic/moved', 'bookmark': 'late'});
    }
    return await pending;
  }

  Future<void> stop() async {
    if (di.sl.isRegistered<SettingsBloc>()) await di.sl<SettingsBloc>().close();
    await di.reset();
  }

  setUp(() async {
    calls = [];
    profile = await Directory.systemTemp.createTemp('getman_access_');
    await di.initSettings(storageDirectoryOverride: profile.path);
    await Hive.box<SettingsModel>(HiveBoxes.settings)
        .put('current', SettingsModel.fromEntity(initial));
    await di.reset();
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    await stop();
    await profile.delete(recursive: true);
  });

  for (final move in [false, true]) {
    test(
      'resolved workspace survives a later preference and reboot, moved=$move',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        final expected = initial.copyWith(
          workspacePath: move ? '/synthetic/moved' : initial.workspacePath,
          workspaceBookmark: move ? initial.workspaceBookmark : 'bookmark-2',
        );
        respond({
          'path': expected.workspacePath!,
          'bookmark': expected.workspaceBookmark!,
          'stale': !move,
        });
        final app = await start();
        expect(app.initialSettings, expected);
        final settings = di.sl<SettingsBloc>();
        expect(settings.state.settings, expected);
        settings.add(const UpdateDarkMode(isDarkMode: true));
        await settings.flushPendingSaves();
        await stop();
        respond({'path': expected.workspacePath!});
        final next = await start();
        expect(next.initialSettings, expected.copyWith(isDarkMode: true));
        expect(di.sl<SettingsBloc>().state.settings, next.initialSettings);
        expect(calls, [
          {'bookmark': initial.workspaceBookmark},
          {'bookmark': expected.workspaceBookmark},
        ]);
      },
    );
  }

  test(
    'a late startup result cannot overwrite a newer folder choice',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final app = await moveAfter(() async {
        final settings = di.sl<SettingsBloc>()
          ..add(
            const UpdateWorkspacePath('/synthetic/other', bookmark: 'manual'),
          );
        await settings.flushPendingSaves();
      });
      final choice = initial.copyWith(
        workspacePath: '/synthetic/other',
        workspaceBookmark: 'manual',
      );
      expect(app.initialSettings, choice);
      expect(di.sl<SettingsBloc>().state.settings, choice);
      expect(
        Hive.box<SettingsModel>(HiveBoxes.settings).get('current')!.toEntity(),
        choice,
      );
      expect(calls, hasLength(1));
    },
  );

  test('a failed settings read still prevents startup', () async {
    final invalid = File('${profile.path}/not-a-directory')..createSync();
    final gate = await prepareStartup(storageDirectoryOverride: invalid.path);
    await expectLater(gate.initialize(), throwsA(isA<FileSystemException>()));
    expect(di.sl.isRegistered<SettingsBloc>(), isFalse);
    expect(calls, isEmpty);
  });

  test('a valid grant cannot mask a failure opening storage', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    respond({'path': '/synthetic/moved'});
    final gate = await prepareStartup(storageDirectoryOverride: profile.path);
    await Hive.box<SettingsModel>(HiveBoxes.settings).close();
    await expectLater(
      gate.initialize(),
      throwsA(isA<ParallelWaitError<Object?, Object?>>()),
    );
    expect(di.sl.isRegistered<SettingsBloc>(), isFalse);
    expect(calls, hasLength(1));
  });

  for (final tracked in [false, true]) {
    final cause = tracked ? 'an unrelated error' : 'an untracked save failure';
    test('startup still stops on $cause', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final error = tracked
          ? StateError('unrelated')
          : const PersistenceFailure('untracked');
      final bloc = _StartupSettings();
      when(() => bloc.state)
          .thenReturn(SettingsState(settings: initial, saveFailed: tracked));
      when(bloc.flushPendingSaves).thenThrow(error);
      when(bloc.close).thenAnswer((_) async {});
      await expectLater(
        moveAfter(() async {
          await di.sl.unregister<SettingsBloc>();
          di.sl.registerSingleton<SettingsBloc>(bloc);
        }),
        throwsA(same(error)),
      );
    });
  }

  testWidgets('a moved workspace stays usable when saving needs Retry', (
    tester,
  ) async {
    final save = _SettingsWrite();
    final app = await tester.runAsync(
      () => moveAfter(() async {
        await di.sl.unregister<SaveSettingsUseCase>();
        di.sl.registerSingleton<SaveSettingsUseCase>(save);
      }),
    );
    expect(tester.takeException(), isNull);
    final resolved = initial.copyWith(
      workspacePath: '/synthetic/moved',
      workspaceBookmark: 'late',
    );
    final settings = di.sl<SettingsBloc>();
    expect(app?.initialSettings, resolved);
    expect(settings.state.settings, resolved);
    expect(settings.state.saveFailed, isTrue);
    expect(settings.state.workspaceAccessFailed, isFalse);
    expect(save.attempts, isNotEmpty);
    expect(save.attempts, everyElement(resolved));

    // Mount only the shell's normal save notice and retry path.
    final workspace = di.sl<WorkspaceSyncService>();
    addTearDown(workspace.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: settings),
          BlocProvider(create: (_) => di.sl<TabsBloc>()),
          BlocProvider(create: (_) => di.sl<CollectionsBloc>()),
        ],
        child: RepositoryProvider.value(
          value: workspace,
          child: ExitFlushGuard(
            child: MaterialApp(
              theme: brutalistTheme(Brightness.light),
              home: const Scaffold(body: SaveFailureNotice()),
            ),
          ),
        ),
      ),
    );
    final retry = find.text(english.persistenceRetry).hitTestable();
    expect(retry, findsOneWidget);
    expect(
      find.text(english.persistenceSettings).hitTestable(),
      findsOneWidget,
    );
    expect(find.textContaining('synthetic'), findsNothing);
    final failedAttempts = save.attempts.length;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(save.attempts, hasLength(failedAttempts + 1));
    expect(settings.state.saveFailed, isTrue);
    expect(retry, findsOneWidget);
    expect(settings.state.settings, resolved);

    final before = save.attempts.length;
    save.writable = true;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(save.attempts, hasLength(before + 1));
    expect(save.attempts, everyElement(resolved));
    expect(settings.state.saveFailed, isFalse);
    expect(retry, findsNothing);
    expect(find.text(english.persistenceSettings), findsNothing);
    expect(calls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('an unresolved bookmark keeps its path and shows reconnect', (
    tester,
  ) async {
    respond(null);
    final app = (await tester.runAsync(start))!;
    final settings = di.sl<SettingsBloc>();
    expect(app.initialSettings, initial);
    expect(settings.state.settings, initial);
    expect(calls, [
      {'bookmark': initial.workspaceBookmark},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider.value(
            value: settings,
            child: const WorkspaceSettingsTile(),
          ),
        ),
      ),
    );
    expect(find.text(english.reconnect).hitTestable(), findsOneWidget);
    expect(find.textContaining('bookmark-1'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
