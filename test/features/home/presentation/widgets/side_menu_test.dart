// Widget tests for SideMenu: renders COLLECTIONS and HISTORY tabs; the
// new-folder button opens a dialog, and the settings button opens settings.

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/review_service.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/review_bloc.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/home/presentation/widgets/side_menu.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _Updates extends Mock implements UpdateRepository;

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class MockWorkspaceDataSource extends Mock
    implements WorkspaceCollectionsDataSource;

class MockReviewService extends Mock implements ReviewService;

class MockHistoryRepository extends Mock implements HistoryRepository;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

void main() {
  late MockCollectionsRepository collectionsRepo;
  late MockHistoryRepository historyRepo;
  late MockSaveSettingsUseCase saveSettingsUseCase;
  late MockTabsBloc tabsBloc;

  setUpAll(() {
    registerFallbackValue(_FakeTabsEvent());
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(const SettingsEntity());
  });

  setUp(() {
    collectionsRepo = MockCollectionsRepository();
    when(() => collectionsRepo.getCollections()).thenAnswer((_) async => []);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((_) async {});

    historyRepo = MockHistoryRepository();
    when(() => historyRepo.watchHistory()).thenAnswer((_) => Stream.value([]));

    saveSettingsUseCase = MockSaveSettingsUseCase();
    when(() => saveSettingsUseCase(any())).thenAnswer((_) async {});

    tabsBloc = MockTabsBloc();
    when(() => tabsBloc.state).thenReturn(const TabsState());
  });

  Widget buildHost() {
    final collectionsBloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
      saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
      saveDebounce: const Duration(milliseconds: 5),
    );
    final historyBloc = HistoryBloc(
      watchHistoryUseCase: WatchHistoryUseCase(historyRepo),
      deleteHistoryEntryUseCase: DeleteHistoryEntryUseCase(historyRepo),
      clearHistoryUseCase: ClearHistoryUseCase(historyRepo),
      restoreHistoryEntriesUseCase: RestoreHistoryEntriesUseCase(historyRepo),
    );
    final settingsBloc = SettingsBloc(
      saveSettingsUseCase: saveSettingsUseCase,
      initialSettings: const SettingsEntity(),
    );

    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: RepositoryProvider<WorkspaceSyncService>(
          create: (_) => WorkspaceSyncService(MockWorkspaceDataSource()),
          child: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: collectionsBloc),
              BlocProvider.value(value: historyBloc),
              BlocProvider.value(value: settingsBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<ReviewBloc>(
                create: (_) => ReviewBloc(service: MockReviewService()),
              ),
            ],
            child: const SizedBox(width: 320, height: 600, child: SideMenu()),
          ),
        ),
      ),
    );
  }

  testWidgets('renders GETMAN brand header', (tester) async {
    await tester.pumpWidget(buildHost());
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('GETMAN'), findsOneWidget);
  });

  testWidgets('renders COLLECTIONS and HISTORY tab labels', (tester) async {
    await tester.pumpWidget(buildHost());
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('COLLECTIONS'), findsOneWidget);
    expect(find.text('HISTORY'), findsOneWidget);
  });

  testWidgets('new folder button is present', (tester) async {
    await tester.pumpWidget(buildHost());
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('new_folder_button')), findsOneWidget);
  });

  testWidgets('a background update marks Settings without moving it', (
    tester,
  ) async {
    final updates = UpdateController(_Updates());
    addTearDown(updates.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(value: updates, child: buildHost()),
    );
    final settings = find.byKey(const ValueKey('settings_button'));
    final target = tester.getRect(settings);
    expect(find.byTooltip('SETTINGS'), findsOneWidget);
    updates.announceUpdate('1.2.0');
    await tester.pump();
    expect(find.byTooltip('SETTINGS · UPDATE AVAILABLE'), findsOneWidget);
    expect(tester.getRect(settings), target);
    expect(
      tester
          .widget<Badge>(
            find.descendant(of: settings, matching: find.byType(Badge)),
          )
          .isLabelVisible,
      isTrue,
    );
    updates.checkNow();
    await tester.pump();
    expect(find.byTooltip('SETTINGS'), findsOneWidget);
  });

  testWidgets('settings button is present', (tester) async {
    await tester.pumpWidget(buildHost());
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('settings_button')), findsOneWidget);
  });

  testWidgets('tapping new folder button opens NEW FOLDER dialog', (
    tester,
  ) async {
    await tester.pumpWidget(buildHost());
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byKey(const ValueKey('new_folder_button')));
    await tester.pump(const Duration(milliseconds: 50));

    // NamePromptDialog appears with a NEW FOLDER title
    expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
  });

  testWidgets('tapping HISTORY tab switches to the history section', (
    tester,
  ) async {
    await tester.pumpWidget(buildHost());
    await tester.pump(const Duration(milliseconds: 50));

    // Initially, COLLECTIONS tab is selected (index 0).
    final controller = DefaultTabController.of(
      tester.element(find.byType(TabBarView)),
    );
    expect(controller.index, 0);

    // Tap the HISTORY tab label.
    await tester.tap(find.text('HISTORY'));
    await tester.pump(const Duration(milliseconds: 50));

    // The DefaultTabController should now be at index 1 (HISTORY).
    expect(controller.index, 1);
  });

  testWidgets(
    'tapping COLLECTIONS tab after HISTORY switches back to index 0',
    (tester) async {
      await tester.pumpWidget(buildHost());
      await tester.pump(const Duration(milliseconds: 50));

      final controller = DefaultTabController.of(
        tester.element(find.byType(TabBarView)),
      );

      // Switch to HISTORY first.
      await tester.tap(find.text('HISTORY'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.index, 1);

      // Switch back to COLLECTIONS.
      await tester.tap(find.text('COLLECTIONS'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.index, 0);
    },
  );
}
