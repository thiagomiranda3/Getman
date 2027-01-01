import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/git/gh_service.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/core/navigation/app_router.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/conflict_service.dart';
import 'package:getman/features/collections/domain/pull_request_service.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/review_service.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/review_bloc.dart';
import 'package:getman/features/environments/domain/repositories/environments_repository.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/settings_repository.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/repositories/body_field_dictionary_repository.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:hive_ce/hive.dart';

/// Boots the real dependency graph (`di.init`) against a throwaway Hive
/// directory and resolves every root registration. Lazy singletons only run
/// their factory bodies on first resolution, so a wiring mistake (wrong
/// dependency, missing registration, bad constructor argument) surfaces here
/// instead of at first use in the running app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('getman_di_init_test');
  });

  tearDown(() async {
    await di.reset();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('automatic names follow language only when naming a panel', () async {
    final platform = TestWidgetsFlutterBinding.instance.platformDispatcher;
    addTearDown(platform.clearLocalesTestValue);
    platform.localesTestValue = const [Locale('de'), Locale('pt', 'BR')];
    await di.init(storageDirectoryOverride: tempDir.path);
    final settings = di.sl<SettingsBloc>();
    final tabs = di.sl<TabsBloc>();
    addTearDown(settings.close);
    addTearDown(tabs.close);
    Future<void> send(TabsEvent event) async {
      final applied = tabs.stream.firstWhere((state) => !state.isLoading);
      tabs.add(event);
      await applied;
    }

    await send(const LoadTabs());
    final original = tabs.state.panels.single;
    expect(original.name, 'Painel 1');
    await send(const AddPanel(name: 'Painel 2'));
    await send(const AddPanel());
    expect(tabs.state.panels.last.name, 'Painel 3');
    await send(MoveTabToNewPanel(original.tabs.single.tabId));
    expect(tabs.state.panels.last.name, 'Painel 4');
    final moved = tabs.state.panels.last.id;
    await send(RenamePanel(moved, 'Payment'));
    await send(RenamePanel(moved, '   '));
    expect(tabs.state.panels.last.name, 'Painel 4');

    // A saved choice wins over a Portuguese system language.
    settings.add(const UpdateLanguageCode('es'));
    await settings.stream.firstWhere((s) => s.settings.languageCode == 'es');
    await send(const AddPanel());
    expect(tabs.state.panels.last.name, 'Panel 1');
    await send(RenamePanel(moved, ''));
    expect(tabs.state.panels.singleWhere((p) => p.id == moved).name, 'Panel 2');
    await send(const AddPanel(name: 'Painel 4'));

    // Return to system languages and change them while the app stays open.
    settings.add(const UpdateLanguageCode(null));
    await settings.stream.firstWhere((s) => s.settings.languageCode == null);
    platform.localesTestValue = const [Locale('en', 'GB')];
    await send(const AddPanel());
    platform.localesTestValue = const [Locale('pt', 'PT')];
    await send(const AddPanel());
    expect(tabs.state.panels.first.id, original.id);
    expect(tabs.state.panels.map((p) => p.name), [
      'Painel 1',
      'Painel 2',
      'Painel 3',
      'Panel 2',
      'Panel 1',
      'Painel 4',
      'Panel 3',
      'Painel 5',
    ]);
    await tabs.flushPendingSaves();
    final saved = await di.sl<TabsRepository>().getPanels();
    expect(
      saved.map((p) => (p.id, p.name)),
      tabs.state.panels.map((p) => (p.id, p.name)),
    );
  });

  test(
    'first-frame boot reads saved settings without opening feature stores',
    () async {
      await di.initSettings(storageDirectoryOverride: tempDir.path);
      const saved = SettingsEntity(themeId: 'dracula', isDarkMode: true);
      await Hive.box<SettingsModel>(HiveBoxes.settings)
          .put('current', SettingsModel.fromEntity(saved));
      await di.reset();
      final settings = await di.initSettings(
        storageDirectoryOverride: tempDir.path,
      );
      expect(settings, saved);
      for (final box in [
        HiveBoxes.tabs,
        HiveBoxes.history,
        HiveBoxes.collections,
        HiveBoxes.cookies,
        HiveBoxes.environments,
        HiveBoxes.scriptTrust,
      ]) {
        expect(Hive.isBoxOpen(box), isFalse, reason: box);
      }
      expect(di.sl.isRegistered<NetworkService>(), isFalse);
      await di.initServices(settings);
      expect(
        Hive.isBoxOpen(HiveBoxes.cookies),
        isFalse,
        reason: 'feature boxes are owned by the storage worker',
      );
      expect(di.sl.isRegistered<NetworkService>(), isTrue);
      expect(di.sl<SettingsBloc>().state.settings, saved);
      await di.sl<SettingsBloc>().close();
    },
  );

  test('unread editor library survives a group edit and reboot', () async {
    final settings = await di.initSettings(
      storageDirectoryOverride: tempDir.path,
    );
    const key = 'editor_library_v1';
    // Model a profile written by an app with one additional snippet kind.
    const payload =
        '{"groups":{},"colors":{},"collapsed":[],'
        '"snippets":{"known":["body","keep this"],"new":["future","other"]}}';
    final meta = await Hive.openBox<dynamic>(HiveBoxes.tabsMeta);
    await meta.put(key, payload);
    await meta.close();
    await di.initServices(settings);
    final library = di.sl<EditorLibraryCubit>()..group('tab', 'Example', 1);
    await library.close();
    await di.reset();
    await di.initSettings(storageDirectoryOverride: tempDir.path);
    final reopened = await Hive.openBox<dynamic>(HiveBoxes.tabsMeta);
    expect(reopened.get(key), payload);
  });

  test(
    'dictionary wiring persists learned names through a full reboot',
    () async {
      await di.init(storageDirectoryOverride: tempDir.path);
      final dictionary = di.sl<BodyFieldDictionaryCubit>();
      await dictionary.recordUsage({'email': 2});
      expect(di.sl<BodyFieldDictionaryRepository>().entries, const [
        BodyFieldEntry(name: 'email', usageCount: 2),
      ]);
      await dictionary.close();
      await di.reset();
      await di.init(storageDirectoryOverride: tempDir.path);
      final reopened = di.sl<BodyFieldDictionaryCubit>();
      expect(reopened.state.entries, const [
        BodyFieldEntry(name: 'email', usageCount: 2),
      ]);
      await reopened.close();
    },
  );

  test(
    'init boots the full graph and every root registration resolves',
    () async {
      final settings = await di.init(storageDirectoryOverride: tempDir.path);

      // A fresh directory boots with default settings.
      expect(settings, const SettingsEntity());

      // Blocs (closed below so no controllers leak past the test).
      final settingsBloc = di.sl<SettingsBloc>();
      final historyBloc = di.sl<HistoryBloc>();
      final collectionsBloc = di.sl<CollectionsBloc>();
      final environmentsBloc = di.sl<EnvironmentsBloc>();
      final tabsBloc = di.sl<TabsBloc>();
      final realtimeBloc = di.sl<RealtimeBloc>();
      final mcpBloc = di.sl<McpBloc>();
      // Factory-registered git blocs: each resolution builds a new instance.
      final reviewBloc = di.sl<ReviewBloc>();
      final gitSyncBloc = di.sl<GitSyncBloc>();
      final pullRequestsBloc = di.sl<PullRequestsBloc>();
      final conflictBloc = di.sl<ConflictBloc>();

      // The bloc seeded from the freshly loaded settings starts on them.
      expect(settingsBloc.state.settings, settings);

      // Repositories resolve to their abstractions (BLoCs depend on these).
      expect(di.sl<SettingsRepository>(), isNotNull);
      expect(di.sl<HistoryRepository>(), isNotNull);
      expect(di.sl<CollectionsRepository>(), isNotNull);
      expect(di.sl<EnvironmentsRepository>(), isNotNull);
      expect(di.sl<TabsRepository>(), isNotNull);
      expect(di.sl<UpdateRepository>(), isNotNull);

      // Use cases + git/collab services + core singletons.
      expect(di.sl<GetSettingsUseCase>(), isNotNull);
      expect(di.sl<SaveSettingsUseCase>(), isNotNull);
      expect(di.sl<AddToHistoryUseCase>(), isNotNull);
      expect(di.sl<GetCollectionsUseCase>(), isNotNull);
      expect(di.sl<SaveCollectionsUseCase>(), isNotNull);
      expect(di.sl<SendRequestUseCase>(), isNotNull);
      expect(di.sl<TabDirtyChecker>(), isNotNull);
      expect(di.sl<WorkspaceSyncService>(), isNotNull);
      expect(di.sl<GitService>(), isNotNull);
      expect(di.sl<GhService>(), isNotNull);
      expect(di.sl<ReviewService>(), isNotNull);
      expect(di.sl<BranchService>(), isNotNull);
      expect(di.sl<ConflictService>(), isNotNull);
      expect(di.sl<PullRequestService>(), isNotNull);
      expect(di.sl<CookieStore>(), isNotNull);
      expect(di.sl<NetworkService>(), isNotNull);
      expect(di.sl<RealtimeService>(), isNotNull);
      expect(di.sl<McpService>(), isNotNull);
      expect(di.sl<UpdateController>(), isNotNull);
      expect(di.sl<UrlFocusRegistry>(), isNotNull);
      expect(di.sl<RequestSectionIndex>(), isNotNull);
      expect(di.sl<WorkspacePulseController>(), isNotNull);
      expect(di.sl<AppRouter>(), isNotNull);

      await Future.wait([
        settingsBloc.close(),
        historyBloc.close(),
        collectionsBloc.close(),
        environmentsBloc.close(),
        tabsBloc.close(),
        realtimeBloc.close(),
        mcpBloc.close(),
        reviewBloc.close(),
        gitSyncBloc.close(),
        pullRequestsBloc.close(),
        conflictBloc.close(),
      ]);
    },
  );

  test('a warm boot returns the previously saved settings', () async {
    await di.init(storageDirectoryOverride: tempDir.path);
    await di.sl<SaveSettingsUseCase>()(
      const SettingsEntity(historyLimit: 42, isDarkMode: true),
    );
    await di.reset();

    // Second init in the same directory: the adapter guard must skip
    // re-registration and the saved settings must come back.
    final settings = await di.init(storageDirectoryOverride: tempDir.path);

    expect(settings.historyLimit, 42);
    expect(settings.isDarkMode, isTrue);
  });

  test('boot never opens or changes retired rules data', () async {
    // A primitive seed suffices: retired data must not be decoded at all.
    Hive.init(tempDir.path);
    final legacy = await Hive.openBox<dynamic>('request_rules');
    await legacy.put('old', <String, String>{'source': 'unused'});
    await legacy.close();
    final file = File('${tempDir.path}/request_rules.hive');
    final before = await file.readAsBytes();
    await di.init(storageDirectoryOverride: tempDir.path);
    expect(Hive.isBoxOpen('request_rules'), isFalse);
    expect(await file.readAsBytes(), before);
  });

  test(
    'init without a storage override boots via the platform documents dir',
    () async {
      // Production path: Hive.initFlutter resolves the app documents dir
      // through path_provider — mock its channel to point at the temp dir.
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            ..setMockMethodCallHandler(channel, (_) async => tempDir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final settings = await di.init();

      expect(settings, const SettingsEntity());
      expect(
        Directory(tempDir.path).listSync(),
        isNotEmpty,
        reason: 'Hive must have created its boxes under the resolved dir',
      );
    },
  );
}
