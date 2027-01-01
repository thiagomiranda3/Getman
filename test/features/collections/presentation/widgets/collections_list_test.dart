// Widget tests for the collections tree:
//  - H2 fix: folders stay expanded across unrelated mutations.
//  - Import menu opens.
//  - Active-tab linkage: focusing a tab linked to a saved request auto-expands
//    its ancestor folders and highlights the matching row.
//  - D2: tree search matches name/URL/method; collapse-all button disabled
//    during active search and doesn't resurrect pre-search expansion state.

import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/openapi/operation_sync.dart';
import 'package:getman/core/utils/postman/migration_preview.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/review_service.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/review_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_row.dart';
import 'package:getman/features/collections/presentation/widgets/collections_list.dart';
import 'package:getman/features/collections/presentation/widgets/migration_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/node_drag_data.dart';
import 'package:getman/features/collections/presentation/widgets/openapi_sync_dialog.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import '../../../../support/test_file_picker.dart';

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class MockWorkspaceDataSource extends Mock
    implements WorkspaceCollectionsDataSource;

class MockReviewService extends Mock implements ReviewService;

class MockNetworkService extends Mock implements NetworkService;

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class MockEnvironmentsBloc
    extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;

class MockSettingsBloc extends Mock implements SettingsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

HttpRequestTabEntity _tab(String tabId, {String? linkedNodeId}) =>
    HttpRequestTabEntity(
      tabId: tabId,
      config: HttpRequestConfigEntity(id: tabId),
      collectionNodeId: linkedNodeId,
    );

TabsState _stateWith(HttpRequestTabEntity tab) => TabsState(tabs: [tab]);

void main() {
  installTestFilePicker();
  late MockCollectionsRepository repo;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(_FakeTabsEvent());
  });

  setUp(() {
    repo = MockCollectionsRepository();
    when(() => repo.getCollections()).thenAnswer((_) async => const []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
  });

  CollectionsBloc build() => CollectionsBloc(
    getCollectionsUseCase: GetCollectionsUseCase(repo),
    saveCollectionsUseCase: SaveCollectionsUseCase(repo),
    saveDebounce: const Duration(milliseconds: 5),
  );

  // Builds the widget under a CollectionsBloc + a MockTabsBloc.
  // [tabsStates], if given, are emitted so the active-tab listener fires.
  Widget host(
    CollectionsBloc collections,
    MockTabsBloc tabs, {
    TabsState tabsInitial = const TabsState(),
    List<TabsState> tabsStates = const [],
    Stream<TabsState>? updates,
    bool drawer = false,
    CollectionsListSession? session,
  }) {
    when(() => tabs.state)
        .thenReturn(tabsStates.isNotEmpty ? tabsStates.last : tabsInitial);
    whenListen(
      tabs,
      updates ?? Stream<TabsState>.fromIterable(tabsStates),
      initialState: tabsInitial,
    );
    final settings = MockSettingsBloc();
    when(() => settings.state)
        .thenReturn(const SettingsState(settings: SettingsEntity()));
    when(() => settings.stream).thenAnswer((_) => const Stream.empty());
    final environments = MockEnvironmentsBloc();
    whenListen(
      environments,
      const Stream<EnvironmentsState>.empty(),
      initialState: const EnvironmentsState(),
    );
    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<WorkspaceSyncService>(
              create: (_) => WorkspaceSyncService(MockWorkspaceDataSource()),
            ),
            RepositoryProvider<NetworkService>(
              create: (_) => MockNetworkService(),
            ),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<CollectionsBloc>.value(value: collections),
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<EnvironmentsBloc>.value(value: environments),
              BlocProvider<ReviewBloc>(
                create: (_) => ReviewBloc(service: MockReviewService()),
              ),
            ],
            child: drawer
                ? const Scaffold(
                    body: DrawerButton(),
                    drawer: Drawer(child: CollectionsList()),
                  )
                : CollectionsList(session: session),
          ),
        ),
      ),
    );
  }

  _treeReadingTests(build, host);
  _sidebarSearchTests(build, host);
  _emptyCollectionRecoveryTests(() => repo, build, host);

  group('selection reveal', () {
    late StreamController<TabsState> updates;
    late CollectionsBloc collections;
    late ScrollController scroll;
    late double height;
    String key(int i) => 'request-${i.toString().padLeft(2, '0')}';
    Finder row(int i) => find.byKey(ValueKey(key(i)));
    List<CollectionNodeEntity> requests(int count) => [
      for (var i = 0; i < count; i++)
        CollectionNodeEntity(
          id: key(i),
          name: key(i),
          isFolder: false,
          config: HttpRequestConfigEntity(id: key(i)),
        ),
    ];
    ScrollController verticalScroll(WidgetTester tester) {
      final tree = tester.widget<TreeView<dynamic>>(
        find.byWidgetPredicate((w) => w is TreeView<dynamic>),
      );
      return tree.verticalDetails.controller!;
    }

    Future<void> mount(
      WidgetTester tester, {
      bool reduced = false,
      int count = 50,
    }) async {
      if (reduced) {
        final platform = tester.binding.platformDispatcher;
        addTearDown(platform.clearAccessibilityFeaturesTestValue);
        platform.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        tester.view.physicalSize = const Size(390, 750);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      }
      collections = build();
      addTearDown(collections.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);
      updates = StreamController<TabsState>.broadcast(sync: true);
      addTearDown(updates.close);
      collections.add(ReplaceCollections(requests(count)));
      await collections.stream.first;
      await tester.pumpWidget(host(collections, tabs, updates: updates.stream));
      await tester.pump();
      scroll = verticalScroll(tester);
      height = tester.getSize(row(0)).height;
    }

    Future<void> select(WidgetTester tester, int? index) async {
      final id = index == null ? null : key(index);
      updates.add(_stateWith(_tab('tab-$id', linkedNodeId: id)));
      await tester.pump();
    }

    for (final reduced in [false, true]) {
      testWidgets(
        'preserves fractional offsets on visible rows, reduced=$reduced',
        (tester) async {
          await mount(tester, reduced: reduced);
          final before = 8.5 * height;
          scroll.jumpTo(before);
          await tester.pump();
          expect(row(11).hitTestable(), findsOneWidget);
          await select(tester, 11);
          expect(tester.widget<CollectionNodeRow>(row(11)).isSelected, isTrue);
          expect(scroll.position.isScrollingNotifier.value, isFalse);
          expect(scroll.offset, before);
          await tester.pumpAndSettle();
          expect(scroll.offset, before);
        },
      );

      testWidgets('reveals only the hidden edge, reduced=$reduced', (
        tester,
      ) async {
        await mount(tester, reduced: reduced);
        final screen = scroll.position.viewportDimension;
        // Partial clipping at either edge and a large jump to the final row.
        for (final index in [24, 4, 49, 0]) {
          final expected = index == 0 || index == 4
              ? index * height
              : (index + 1) * height - screen;
          if (index == 24 || index == 4) {
            scroll.jumpTo(expected + (index == 4 ? height : -height) / 3);
            await tester.pump();
          }
          await select(tester, index);
          if (reduced) {
            expect(scroll.position.isScrollingNotifier.value, isFalse);
            expect(scroll.offset, closeTo(expected, 0.01));
            expect(row(index).hitTestable(), findsOneWidget);
          } else {
            await tester.pumpAndSettle();
          }
          expect(scroll.offset, closeTo(expected, 0.01));
          expect(row(index).hitTestable(), findsOneWidget);
        }
      });
    }

    testWidgets('restores a tab loaded before its tree only on first load', (
      tester,
    ) async {
      final pending = Completer<List<CollectionNodeEntity>>();
      when(() => repo.getCollections()).thenAnswer((_) => pending.future);
      collections = build()..add(const LoadCollections());
      addTearDown(collections.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);
      await tester.pumpWidget(
        host(
          collections,
          tabs,
          tabsInitial: _stateWith(_tab('initial', linkedNodeId: key(49))),
        ),
      );
      await tester.pump();
      expect(collections.state.isLoading, isTrue);
      pending.complete([
        CollectionNodeEntity(
          id: 'folder',
          name: 'Folder',
          children: requests(50),
        ),
      ]);
      await tester.pumpAndSettle();
      expect(row(49).hitTestable(), findsOneWidget);
      final controller = verticalScroll(tester)..jumpTo(0);
      await tester.pump();
      collections.add(const RenameNode('folder', 'Renamed'));
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      expect(row(0).hitTestable(), findsOneWidget);
    });

    testWidgets('uses the new extent after a reload in the same frame', (
      tester,
    ) async {
      await mount(tester, reduced: true, count: 6);
      expect(scroll.position.maxScrollExtent, 0);
      collections.add(ReplaceCollections(requests(50)));
      await collections.stream.first;
      await select(tester, 49);
      await tester.pump();
      expect(row(49).hitTestable(), findsOneWidget);
      expect(scroll.offset, scroll.position.maxScrollExtent);
    });

    testWidgets('only the final focus in one frame changes the offset', (
      tester,
    ) async {
      await mount(tester, reduced: true);
      final before = 8.5 * height;
      scroll.jumpTo(before);
      await tester.pump();
      updates.add(_stateWith(_tab('intermediate', linkedNodeId: key(40))));
      await select(tester, 11);
      expect(row(11).hitTestable(), findsOneWidget);
      expect(scroll.offset, before);
      await tester.pumpAndSettle();
      expect(scroll.offset, before);
    });

    for (final unlinked in [false, true]) {
      testWidgets(
        'interrupts a previous reveal on a new selection, unlinked=$unlinked',
        (tester) async {
          await mount(tester);
          await select(tester, 40);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 35));
          final before = scroll.offset;
          expect(before, greaterThan(0));
          final visible = (before / height).ceil() + 1;
          // Flutter blocks pointer hits during a driven scroll. The row must
          // become interactive the first frame after stopping the reveal.
          expect(row(visible), findsOneWidget);
          await select(tester, unlinked ? null : visible);
          expect(scroll.position.isScrollingNotifier.value, isFalse);
          expect(row(visible).hitTestable(), findsOneWidget);
          await tester.pumpAndSettle();
          expect(scroll.offset, before);
        },
      );
    }
  });

  testWidgets('folder stays expanded after a child inside it is renamed', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const child = CollectionNodeEntity(
      id: 'C',
      name: 'ChildReq',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'C'),
    );
    const folder = CollectionNodeEntity(
      id: 'F',
      name: 'Folder',
      children: [child],
    );
    const sibling = CollectionNodeEntity(
      id: 'S',
      name: 'Sibling',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'S'),
    );

    bloc.add(const ReplaceCollections([folder, sibling]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    expect(find.text('ChildReq'), findsNothing);

    await tester.tap(find.text('Folder'));
    await tester.pumpAndSettle();
    expect(find.text('ChildReq'), findsOneWidget);

    bloc.add(const RenameNode('C', 'ChildRenamed'));
    await bloc.stream.first;
    await tester.pumpAndSettle();

    expect(find.text('ChildRenamed'), findsOneWidget);
  });

  testWidgets('import button opens a menu with Postman + OpenAPI entries', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.file_upload));
    await tester.pumpAndSettle();

    expect(find.text('FROM POSTMAN'), findsOneWidget);
    expect(find.text('FROM OPENAPI / SWAGGER'), findsOneWidget);
  });

  testWidgets(
    'focusing a tab linked to a request inside a collapsed folder reveals + '
    'highlights it',
    (tester) async {
      final bloc = build();
      addTearDown(bloc.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);

      const child = CollectionNodeEntity(
        id: 'req-1',
        name: 'GetUser',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'req-1'),
      );
      const folder = CollectionNodeEntity(
        id: 'F',
        name: 'ApiFolder',
        children: [child],
      );

      bloc.add(const ReplaceCollections([folder]));
      await bloc.stream.first;

      // Emit a state whose active tab is linked to the nested request.
      await tester.pumpWidget(
        host(
          bloc,
          tabs,
          tabsStates: [_stateWith(_tab('t1', linkedNodeId: 'req-1'))],
        ),
      );
      await tester.pumpAndSettle();

      // The folder auto-expanded → the nested request row is now rendered.
      expect(find.text('GetUser'), findsOneWidget);

      // And that row is marked selected.
      final row = tester.widget<CollectionNodeRow>(
        find.byType(CollectionNodeRow).last,
      );
      expect(row.node.id, 'req-1');
      expect(row.isSelected, isTrue);
    },
  );

  testWidgets('resizing across the phone breakpoint keeps the filtered tree', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 600);
    addTearDown(tester.view.reset);
    bloc.add(
      const ReplaceCollections([
        CollectionNodeEntity(
          id: 'f',
          name: 'Folder',
          children: [
            CollectionNodeEntity(
              id: 'r',
              name: 'Invoices',
              isFolder: false,
              config: HttpRequestConfigEntity(id: 'r'),
            ),
          ],
        ),
      ]),
    );
    await bloc.stream.first;
    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'invoice');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    for (final width in [390.0, 1100.0]) {
      tester.view.physicalSize = Size(width, 600);
      await tester.pumpAndSettle();
      expect(find.text('Invoices'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('tree search matches the request method (case-insensitive)', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const getReq = CollectionNodeEntity(
      id: 'g',
      name: 'FetchUsers',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'g', url: 'https://api.dev/users'),
    );
    const postReq = CollectionNodeEntity(
      id: 'p',
      name: 'CreateUser',
      isFolder: false,
      config: HttpRequestConfigEntity(
        id: 'p',
        method: 'POST',
        url: 'https://api.dev/users',
      ),
    );

    bloc.add(const ReplaceCollections([getReq, postReq]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'post');
    // Past the search Debouncer.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('CreateUser'), findsOneWidget);
    expect(find.text('FetchUsers'), findsNothing);
  });

  testWidgets('collapse-all button collapses every expanded folder', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const child = CollectionNodeEntity(
      id: 'C2',
      name: 'NestedReq',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'C2'),
    );
    const folder = CollectionNodeEntity(
      id: 'F2',
      name: 'ApiFolder2',
      children: [child],
    );

    bloc.add(const ReplaceCollections([folder]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    await tester.tap(find.text('ApiFolder2'));
    await tester.pumpAndSettle();
    expect(find.text('NestedReq'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('collections_collapse_all')));
    await tester.pumpAndSettle();

    expect(find.text('NestedReq'), findsNothing);
  });

  testWidgets('collapse-all button is disabled while search query is active', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const child = CollectionNodeEntity(
      id: 'C3',
      name: 'NestedReq',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'C3'),
    );
    const folder = CollectionNodeEntity(
      id: 'F3',
      name: 'ApiFolder',
      children: [child],
    );

    bloc.add(const ReplaceCollections([folder]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    // Button is enabled initially.
    var button = tester.widget<IconButton>(
      find.byKey(const ValueKey('collections_collapse_all')),
    );
    expect(button.onPressed, isNotNull);

    // Type a search query.
    await tester.enterText(find.byType(TextField), 'Nested');
    // Past the search Debouncer (400ms).
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // Button is disabled during active search.
    button = tester.widget<IconButton>(
      find.byKey(const ValueKey('collections_collapse_all')),
    );
    expect(button.onPressed, isNull);

    // Escape cancels pending input and restores the collapsed tree.
    expect(find.text('NestedReq'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  Nested  ');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('NestedReq'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'something else');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('NestedReq'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ApiFolder'), findsOneWidget);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'no-such-node');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('NO RESULTS FOUND'), findsOneWidget);
    expect(
      find.text('Try a name, URL, method or tag.').hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Clear text'));
    await tester.pump();
    expect(find.text('ApiFolder'), findsOneWidget);
    expect(find.text('NO RESULTS FOUND'), findsNothing);

    // Button is enabled again.
    button = tester.widget<IconButton>(
      find.byKey(const ValueKey('collections_collapse_all')),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets(
    'collapse-all after search + clear fully collapses and does not resurrect '
    'pre-search expansion',
    (tester) async {
      final bloc = build();
      addTearDown(bloc.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);

      const child = CollectionNodeEntity(
        id: 'C4',
        name: 'NestedReq',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'C4'),
      );
      const folder = CollectionNodeEntity(
        id: 'F4',
        name: 'ApiFolder',
        children: [child],
      );

      bloc.add(const ReplaceCollections([folder]));
      await bloc.stream.first;

      await tester.pumpWidget(host(bloc, tabs));
      await tester.pumpAndSettle();

      // Manually expand the folder.
      await tester.tap(find.text('ApiFolder'));
      await tester.pumpAndSettle();
      expect(find.text('NestedReq'), findsOneWidget);

      // Type a search query.
      await tester.enterText(find.byType(TextField), 'Nested');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Collapse-all is disabled during search (button unresponsive).
      expect(
        find.text('NestedReq'),
        findsOneWidget,
      ); // still visible due to search
      final button = tester.widget<IconButton>(
        find.byKey(const ValueKey('collections_collapse_all')),
      );
      expect(button.onPressed, isNull);

      // Clear the search.
      await tester.enterText(find.byType(TextField), '');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Folder reverts to pre-search state (expanded).
      expect(find.text('NestedReq'), findsOneWidget);

      // Now collapse-all works and fully collapses the tree.
      await tester.tap(find.byKey(const ValueKey('collections_collapse_all')));
      await tester.pumpAndSettle();

      expect(find.text('NestedReq'), findsNothing);

      // Verify it stays collapsed by triggering a rebuild via an unrelated
      // tree mutation — not a no-op ReplaceCollections. Bloc.emit() skips
      // emitting a state that equals the current one (bloc_base.dart), so
      // re-adding the identical `folder` value would never complete
      // `bloc.stream.first`. _preSearchExpandedIds must not resurrect the old
      // expansion on this rebuild.
      bloc.add(const RenameNode('F4', 'ApiFolderRenamed'));
      await bloc.stream.first;
      await tester.pumpAndSettle();

      expect(find.text('NestedReq'), findsNothing);
    },
  );

  testWidgets(
    'tree search by method-only match auto-expands ancestor folders',
    (tester) async {
      final bloc = build();
      addTearDown(bloc.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);

      const nested = CollectionNodeEntity(
        id: 'DEEP',
        // Deliberately no "post" substring in the name — this must match by
        // config.method alone, not piggyback on a name match.
        name: 'CreateUserRecord',
        isFolder: false,
        config: HttpRequestConfigEntity(
          id: 'DEEP',
          method: 'POST',
          url: 'https://api.dev/users',
        ),
      );
      const middleFolder = CollectionNodeEntity(
        id: 'MID',
        name: 'Users',
        children: [nested],
      );
      const rootFolder = CollectionNodeEntity(
        id: 'ROOT',
        name: 'Api',
        children: [middleFolder],
      );

      bloc.add(const ReplaceCollections([rootFolder]));
      await bloc.stream.first;

      await tester.pumpWidget(host(bloc, tabs));
      await tester.pumpAndSettle();

      // Both ancestor folders are collapsed: the root folder always renders
      // (TreeView roots are active regardless of expansion), but its child
      // folder — and the doubly-nested request — are inactive until an
      // ancestor expands.
      expect(find.text('Api'), findsOneWidget);
      expect(find.text('Users'), findsNothing);
      expect(find.text('CreateUserRecord'), findsNothing);

      // Search by method only (no name match).
      await tester.enterText(find.byType(TextField), 'post');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Ancestor folders auto-expanded to show the method-matched request.
      expect(find.text('Users'), findsOneWidget);
      expect(find.text('CreateUserRecord'), findsOneWidget);
    },
  );

  testWidgets('empty tree shows the No collections yet empty state', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    expect(find.text('No collections yet'), findsOneWidget);
    expect(find.text('Save a request or import a collection.'), findsOneWidget);
    final collapse = tester.widget<IconButton>(
      find.byKey(const ValueKey('collections_collapse_all')),
    );
    expect(collapse.onPressed, isNull);
  });

  testWidgets('shows a progress indicator while collections are loading', (
    tester,
  ) async {
    final gate = Completer<List<CollectionNodeEntity>>();
    when(() => repo.getCollections()).thenAnswer((_) => gate.future);
    final bloc = build()..add(const LoadCollections());
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    await tester.pumpWidget(host(bloc, tabs));
    // Bounded pumps only — the spinner animates forever, so pumpAndSettle
    // would never return.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete(const [CollectionNodeEntity(id: 'F', name: 'Loaded')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Loaded'), findsOneWidget);
  });

  testWidgets('tree search matches the request URL', (tester) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const byUrl = CollectionNodeEntity(
      id: 'u',
      name: 'Health',
      isFolder: false,
      config: HttpRequestConfigEntity(
        id: 'u',
        url: 'https://status.internal.dev/ping',
      ),
    );
    const other = CollectionNodeEntity(
      id: 'o',
      name: 'Users',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'o', url: 'https://api.dev/users'),
    );

    bloc.add(const ReplaceCollections([byUrl, other]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'status.internal');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Health'), findsOneWidget);
    expect(find.text('Users'), findsNothing);
  });

  testWidgets('tapping an expanded folder collapses it again', (tester) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const child = CollectionNodeEntity(
      id: 'C5',
      name: 'InsideReq',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'C5'),
    );
    const folder = CollectionNodeEntity(
      id: 'F5',
      name: 'ToggleFolder',
      children: [child],
    );

    bloc.add(const ReplaceCollections([folder]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    await tester.tap(find.text('ToggleFolder'));
    await tester.pumpAndSettle();
    expect(find.text('InsideReq'), findsOneWidget);

    await tester.tap(find.text('ToggleFolder'));
    await tester.pumpAndSettle();
    expect(find.text('InsideReq'), findsNothing);
  });

  _workspaceGestureTests(build, host);

  testWidgets('Escape cancels a collection drag before a folder drop', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);
    const request = CollectionNodeEntity(
      id: 'request',
      name: 'My request',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'request'),
    );
    const folder = CollectionNodeEntity(id: 'folder', name: 'Target');
    bloc.add(const ReplaceCollections([folder, request]));
    await bloc.stream.first;
    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      tester.getCenter(find.text('My request')),
    );
    await drag.moveTo(tester.getCenter(find.text('Target')));
    await tester.pump();
    expect(find.text('My request'), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('My request'), findsOneWidget);
    await drag.up();
    await tester.pumpAndSettle();
    expect(bloc.state.collections, const [folder, request]);
    verifyNever(() => tabs.add(any()));
  });

  testWidgets('dropping a node on the list-level target moves it to the root', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    const child = CollectionNodeEntity(
      id: 'C6',
      name: 'NestedReq',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'C6'),
    );
    const folder = CollectionNodeEntity(
      id: 'F6',
      name: 'HoldingFolder',
      children: [child],
    );

    bloc.add(const ReplaceCollections([folder]));
    await bloc.stream.first;

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    // The list-level root drop target is the outermost DragTarget (the
    // rows' own targets are its descendants).
    final rootTarget = tester.widget<DragTarget<NodeDragData>>(
      find.byType(DragTarget<NodeDragData>).first,
    );
    rootTarget.onAcceptWithDetails!(
      DragTargetDetails<NodeDragData>(
        data: const NodeDragData('C6'),
        offset: Offset.zero,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      bloc.state.collections.map((n) => n.id),
      containsAll(<String>['F6', 'C6']),
      reason: 'the nested request should now sit at the root',
    );
    final holding = bloc.state.collections.firstWhere((n) => n.id == 'F6');
    expect(holding.children, isEmpty);
  });

  testWidgets(
    'FROM POSTMAN imports a collection with empty script placeholders',
    (tester) async {
      // Mock the file_picker channel: picking returns one in-memory Postman
      // v2.1 collection file.
      final fileBytes = utf8.encode(
        jsonEncode({
          'info': {
            'name': 'Imported API',
            'schema':
                'https://schema.getpostman.com/json/collection/'
                'v2.1.0/collection.json',
          },
          'item': [
            {
              'name': 'Request with unused hook',
              'event': [
                {
                  'listen': 'prerequest',
                  'script': {
                    'type': 'text/javascript',
                    'exec': [''],
                  },
                },
              ],
              'request': {'method': 'GET', 'url': 'https://example.com/items'},
            },
          ],
        }),
      );
      const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method != 'custom') return null;
        return [
          {
            'path': null,
            'name': 'imported.postman_collection.json',
            'bytes': fileBytes,
            'size': fileBytes.length,
            'identifier': null,
          },
        ];
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final bloc = build();
      addTearDown(bloc.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);

      await tester.pumpWidget(host(bloc, tabs));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.file_upload));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FROM POSTMAN'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        bloc.state.collections.map((n) => n.name),
        contains('Imported API'),
      );
      final imported = bloc.state.collections.firstWhere(
        (node) => node.name == 'Imported API',
      );
      expect(imported.children.single.name, 'Request with unused hook');
      expect(imported.children.single.config!.url, 'https://example.com/items');
      // The imported root shows in the tree and the summary snackbar.
      expect(find.text('Imported API'), findsOneWidget);
      expect(find.textContaining('Imported 1 collection'), findsOneWidget);
    },
  );

  testWidgets(
    'Postman batch reports skipped files and pending writes together',
    (tester) async {
      final gate = Completer<void>();
      when(() => repo.saveCollections(any())).thenAnswer(
        (_) => gate.isCompleted ? Future<void>.value() : gate.future,
      );
      const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => [
          {
            'name': 'valid.json',
            'bytes': utf8.encode(
              '{"info":{"name":"Demo","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},"item":[]}',
            ),
          },
          {
            'name': 'broken.json',
            'bytes': utf8.encode('synthetic-private-content'),
          },
          {
            'name': 'hooks.json',
            'bytes': utf8.encode(
              '{"info":{"name":"Hooks","schema":'
              '"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},'
              '"event":[{"script":{"exec":["synthetic-private-source"]}}]}',
            ),
          },
        ],
      );
      final bloc = build();
      addTearDown(bloc.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);
      await tester.pumpWidget(host(bloc, tabs));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.file_upload));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FROM POSTMAN'));
      await tester.pumpAndSettle();
      final early = find.byType(SnackBar).evaluate().isNotEmpty;
      gate.completeError(const PersistenceFailure('private-storage'));
      await tester.pumpAndSettle();
      expect(early, isFalse);
      expect(bloc.state.collections.single.name, 'Demo');
      expect(bloc.state.saveFailed, isTrue);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Imported 1 collection'), findsNothing);
      expect(find.textContaining('Retry'), findsOneWidget);
      expect(find.textContaining('broken.json'), findsOneWidget);
      expect(
        find.textContaining('Postman scripts are not supported'),
        findsOneWidget,
      );
      expect(find.textContaining('private'), findsNothing);
    },
  );

  testWidgets('Postman v3 preview is read only until confirmation', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);
    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();
    final preview = previewPostmanV3({
      'hello.request.yaml': 'method: GET\nurl: https://example.org/hello',
      'hello.resources/scripts/test.js': '',
    });
    final context = tester.element(find.byType(CollectionsList));
    unawaited(showMigrationPreview(context, preview, directory: true));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('hello.resources/scripts/test.js'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'CANCEL'));
    await tester.pumpAndSettle();
    expect(bloc.state.collections, isEmpty);
    expect(bloc.state.library.sourceOrder, isEmpty);
  });

  testWidgets('ambiguous links are opt-in, cancel writes nothing', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);
    const root = CollectionNodeEntity(
      id: 'root',
      name: 'Store',
      children: [
        CollectionNodeEntity(
          id: 'a',
          name: 'A',
          isFolder: false,
          config: HttpRequestConfigEntity(id: 'a', url: '{{baseUrl}}/pets/42'),
        ),
      ],
    );
    bloc.add(const ReplaceCollections([root]));
    await bloc.stream.first;
    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();
    final input = (
      root: bloc.state.collections.single,
      baselines: bloc.state.library.operations,
      spec: '''
openapi: 3.1.0
paths:
  /pets/42:
    get: {operationId: pet}
  /pets/{id}:
    get: {operationId: pet}
''',
    );
    final plan = planAttachments((input: input, baseUrl: '{{baseUrl}}'));
    final context = tester.element(find.byType(CollectionsList));
    for (final accept in [false, true]) {
      unawaited(showAttachmentPreview(context, input, plan, bloc));
      await tester.pumpAndSettle();
      expect(find.textContaining('Duplicate operationId'), findsOneWidget);
      expect(find.text('Attach OpenAPI (0)'), findsOneWidget);
      await tester.tap(find.text('GET /pets/42'));
      await tester.pumpAndSettle();
      expect(find.text('Attach OpenAPI (1)'), findsOneWidget);
      await tester.tap(find.text('Attach OpenAPI (1)'));
      await tester.pumpAndSettle();
      expect(bloc.state.library.operations, isEmpty);
      await tester.tap(
        find.widgetWithText(TextButton, accept ? 'Attach OpenAPI' : 'CANCEL'),
      );
      await tester.pumpAndSettle();
      expect(bloc.state.library.operations.length, accept ? 1 : 0);
      expect(bloc.state.collections.single, same(input.root));
    }
  });

  testWidgets('FROM OPENAPI / SWAGGER opens the spec import dialog', (
    tester,
  ) async {
    final bloc = build();
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);

    await tester.pumpWidget(host(bloc, tabs));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.file_upload));
    await tester.pumpAndSettle();
    await tester.tap(find.text('FROM OPENAPI / SWAGGER'));
    await tester.pumpAndSettle();

    expect(find.text('IMPORT API SPEC'), findsOneWidget);
  });
}

void _emptyCollectionRecoveryTests(
  MockCollectionsRepository Function() repository,
  CollectionsBloc Function() build,
  Widget Function(CollectionsBloc, MockTabsBloc, {required bool drawer}) host,
) {
  testWidgets('an unconfirmed last deletion retries the write, not a reload', (
    tester,
  ) async {
    final repo = repository();
    when(repo.getCollections).thenAnswer(
      (_) async => const [CollectionNodeEntity(id: '1', name: 'Saved')],
    );
    when(() => repo.saveCollections(any()))
        .thenThrow(const PersistenceFailure('private write failure'));
    final bloc = build()..add(const LoadCollections());
    addTearDown(bloc.close);
    final tabs = MockTabsBloc();
    addTearDown(tabs.close);
    await tester.pumpWidget(host(bloc, tabs, drawer: true));
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    expect(find.text('Saved').hitTestable(), findsOneWidget);
    bloc.add(const DeleteNode('1'));
    await tester.idle();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    final retry = find.text('Retry');
    expect(retry.hitTestable(), findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('No collections yet'), findsNothing);
    expect(find.textContaining('private write failure'), findsNothing);
    expect(retry.hitTestable(), findsOneWidget);
    final gate = Completer<void>();
    when(() => repo.saveCollections(any())).thenAnswer((_) => gate.future);
    await tester.tap(retry);
    await tester.tap(retry);
    await tester.pump();
    expect(find.text('No collections yet'), findsNothing);
    gate.complete();
    await tester.idle();
    await tester.pump();
    expect(find.text('No collections yet').hitTestable(), findsOneWidget);
    expect(retry, findsNothing);
    verify(repo.getCollections).called(1);
    verify(() => repo.saveCollections(const [])).called(3);
    await tester.pumpAndSettle();
  });

  for (final drawer in [false, true]) {
    testWidgets(
      'an unread collection tree is not a fresh start, drawer=$drawer',
      (tester) async {
        if (drawer) {
          tester.view.physicalSize =
              const Size(390, 680) * tester.view.devicePixelRatio;
          addTearDown(tester.view.resetPhysicalSize);
        }
        final repo = repository();
        when(repo.getCollections)
            .thenThrow(const PersistenceFailure('private details'));
        final bloc = build()..add(const LoadCollections());
        addTearDown(bloc.close);
        final tabs = MockTabsBloc();
        addTearDown(tabs.close);
        await tester.pumpWidget(host(bloc, tabs, drawer: drawer));
        if (drawer) await tester.tap(find.byType(DrawerButton));
        await tester.pumpAndSettle();
        expect(find.text('No collections yet'), findsNothing);
        expect(find.textContaining('private details'), findsNothing);
        expect(
          find.text('Could not verify saved collections.').hitTestable(),
          findsOneWidget,
        );
        final field = find.byKey(const ValueKey('collections_search_field'));
        await tester.enterText(field, 'old');
        await tester.pump(const Duration(milliseconds: 400));
        final retry = find.text('Retry');
        final gate = Completer<List<CollectionNodeEntity>>();
        when(repo.getCollections).thenAnswer((_) => gate.future);
        if (drawer) {
          // The workspace banner is behind the drawer barrier.
          expect(retry.hitTestable(), findsOneWidget);
          bool focused() => Focus.of(tester.element(retry)).hasFocus;
          for (var i = 0; !focused() && i < 10; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          expect(focused(), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          // The global Retry is already reachable in a persistent sidebar.
          expect(retry, findsNothing);
          unawaited(bloc.flushPendingSaves());
        }
        await tester.idle();
        await tester.pump();
        expect(bloc.state.isLoading, isTrue);
        await tester.enterText(field, 'new');
        await tester.pump(const Duration(milliseconds: 400));
        gate.complete(const [
          CollectionNodeEntity(id: '1', name: 'Old saved'),
          CollectionNodeEntity(id: '2', name: 'New saved'),
        ]);
        await tester.idle();
        await tester.pump();
        expect(tester.widget<TextField>(field).controller!.text, 'new');
        expect(find.text('New saved').hitTestable(), findsOneWidget);
        expect(find.text('Old saved'), findsNothing);
        expect(retry, findsNothing);
        verify(repo.getCollections).called(2);
        verifyNever(() => repo.saveCollections(any()));
        await tester.pumpAndSettle();
      },
    );
  }
}

void _sidebarSearchTests(
  CollectionsBloc Function() build,
  Widget Function(
    CollectionsBloc,
    MockTabsBloc, {
    required TabsState tabsInitial,
    Stream<TabsState>? updates,
  })
  host,
) {
  group('sidebar search updates', () {
    const pause = Duration(milliseconds: 250);
    final search = find.byKey(const ValueKey('collections_search_field'));
    TreeView<dynamic> tree(WidgetTester tester) =>
        tester.widget<TreeView<dynamic>>(
          find.byWidgetPredicate((w) => w is TreeView<dynamic>),
        );
    CollectionNodeEntity request(String id, {String method = 'GET'}) =>
        CollectionNodeEntity(
          id: id,
          name: id,
          isFolder: false,
          config: HttpRequestConfigEntity(id: id, method: method),
        );
    late CollectionsBloc bloc;

    Future<void> mount(
      WidgetTester tester,
      List<CollectionNodeEntity> children, {
      String? active,
      Stream<TabsState>? updates,
    }) async {
      bloc = build();
      addTearDown(bloc.close);
      final tabs = MockTabsBloc();
      addTearDown(tabs.close);
      bloc.add(
        ReplaceCollections([
          CollectionNodeEntity(
            id: 'folder',
            name: 'Endpoints',
            children: children,
          ),
        ]),
      );
      await bloc.stream.first;
      await tester.pumpWidget(
        host(
          bloc,
          tabs,
          tabsInitial: _stateWith(_tab('tab', linkedNodeId: active)),
          updates: updates,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(search);
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String query) async {
      await tester.enterText(search, query);
      await tester.pump(pause);
    }

    testWidgets('unchanged matches keep the tree, focus and selection', (
      tester,
    ) async {
      await mount(tester, [
        for (var i = 0; i < 50; i++)
          request('Read ${i.toString().padLeft(2, '0')}'),
        request('Write', method: 'POST'),
      ], active: 'Read 06');
      await type(tester, 'g');
      final first = tree(tester);
      final scroll = first.verticalDetails.controller!..jumpTo(107.5);
      await tester.pump();
      final selected = find.byKey(const ValueKey('Read 06')).hitTestable();
      final row = tester.widget<CollectionNodeRow>(selected);
      expect(row.isSelected, isTrue);
      final focus = FocusManager.instance.primaryFocus;
      for (final query in ['ge', 'get', 'GET', 'ge', 'g', 'get']) {
        await type(tester, query);
        expect(tree(tester), same(first));
        expect(tester.widget<CollectionNodeRow>(selected), same(row));
        expect(FocusManager.instance.primaryFocus, same(focus));
        expect(scroll.offset, 107.5);
      }
      bloc.add(const SetNodeTags('Write', {'internal'}));
      await bloc.stream.first;
      await tester.pump();
      expect(tree(tester), same(first));
      bloc.add(const RenameNode('Read 06', 'Read 06 updated'));
      await bloc.stream.first;
      await tester.pump();
      expect(find.text('Read 06 updated').hitTestable(), findsOneWidget);
      expect(tester.widget<CollectionNodeRow>(selected).isSelected, isTrue);
      await type(tester, 'post');
      expect(find.text('Write').hitTestable(), findsOneWidget);
      expect(find.text('Read 06 updated'), findsNothing);
    });

    testWidgets(
      'switching to a hidden request preserves the filtered viewport',
      (tester) async {
        final changes = StreamController<TabsState>.broadcast(sync: true);
        addTearDown(changes.close);
        await mount(tester, [
          request('Read'),
          CollectionNodeEntity(
            id: 'nested',
            name: 'Hidden',
            children: [request('Write', method: 'POST')],
          ),
        ], updates: changes.stream);
        await type(tester, 'get');
        final before = tree(tester);
        changes.add(_stateWith(_tab('hidden', linkedNodeId: 'Write')));
        await tester.pump();
        expect(tree(tester), same(before));
        expect(find.text('Read').hitTestable(), findsOneWidget);
        expect(find.text('Write'), findsNothing);
        await tester.tap(find.text('Endpoints'));
        await tester.pumpAndSettle();
        expect(find.text('Read'), findsNothing);
        changes.add(_stateWith(_tab('visible', linkedNodeId: 'Read')));
        await tester.pump();
        final selected = find.byKey(const ValueKey('Read')).hitTestable();
        expect(tester.widget<CollectionNodeRow>(selected).isSelected, isTrue);
      },
    );

    testWidgets('clearing a pending search leaves the current tree attached', (
      tester,
    ) async {
      await mount(tester, [request('Read')]);
      final before = tree(tester);
      await tester.enterText(search, 'missing');
      await tester.pump(const Duration(milliseconds: 80));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(tree(tester), same(before));
      await tester.pump(pause);
      expect(tree(tester), same(before));
      expect(find.text('Endpoints').hitTestable(), findsOneWidget);
      expect(find.text('Read'), findsNothing);
    });

    testWidgets(
      'pending refinements incorporate renamed rows and changed tags',
      (tester) async {
        await mount(tester, [request('alpha'), request('beta')]);
        await type(tester, 'alp');
        expect(find.text('alpha').hitTestable(), findsOneWidget);
        await tester.enterText(search, 'alpha2');
        bloc.add(const RenameNode('beta', 'alpha2 extra'));
        await bloc.stream.first;
        await tester.pump();
        expect(find.text('alpha2 extra').hitTestable(), findsOneWidget);
        await tester.pump(pause);
        expect(find.text('alpha'), findsNothing);
        expect(find.text('alpha2 extra').hitTestable(), findsOneWidget);

        await type(tester, '#pri');
        expect(find.text('NO RESULTS FOUND'), findsOneWidget);
        await tester.enterText(search, '#priority');
        bloc.add(const SetNodeTags('folder', {'priority'}));
        await bloc.stream.first;
        await tester.pump();
        expect(find.text('alpha').hitTestable(), findsOneWidget);
        await tester.pump(pause);
        expect(find.text('alpha2 extra').hitTestable(), findsOneWidget);
        bloc.add(const SetNodeTags('folder', {}));
        await bloc.stream.first;
        await tester.pump();
        expect(find.text('NO RESULTS FOUND'), findsOneWidget);
        await type(tester, '');
        expect(find.text('Endpoints').hitTestable(), findsOneWidget);
        expect(find.text('alpha2 extra'), findsNothing);
      },
    );

    testWidgets(
      'fresh import order reaches reused descendants and search results',
      (tester) async {
        await mount(tester, [request('alpha'), request('beta')]);
        await tester.tap(find.text('Endpoints'));
        await tester.pumpAndSettle();
        double top(String text) =>
            tester.getTopLeft(find.text(text).hitTestable()).dy;
        expect(top('alpha'), lessThan(top('beta')));
        bloc.add(
          const ImportCollections(
            [CollectionNodeEntity(id: 'other', name: 'Other')],
            sourceOrder: {'alpha': 1, 'beta': 0},
          ),
        );
        await bloc.stream.first;
        await tester.pump();
        expect(top('beta'), lessThan(top('alpha')));
        await type(tester, 'get');
        expect(top('beta'), lessThan(top('alpha')));
        await type(tester, '');
        expect(top('beta'), lessThan(top('alpha')));
      },
    );
  });
}

void _workspaceGestureTests(
  CollectionsBloc Function() build,
  Widget Function(CollectionsBloc, MockTabsBloc) host,
) {
  group('collection action workspace', () {
    late CollectionsBloc bloc;
    late MockTabsBloc tabs;
    String id(int i) => 'read-$i';
    Finder row(int i) => find.byKey(ValueKey(id(i)));
    CollectionNodeEntity request(int i, {String? address}) =>
        CollectionNodeEntity(
          id: id(i),
          name: id(i),
          isFolder: false,
          config: HttpRequestConfigEntity(
            id: id(i),
            url: address ?? 'https://example.test/$i',
          ),
        );
    Future<void> change(WidgetTester tester, CollectionsEvent event) async {
      bloc.add(event);
      await bloc.stream.first;
      await tester.pump();
    }

    Future<void> mount(
      WidgetTester tester, {
      required List<CollectionNodeEntity> nodes,
    }) async {
      bloc = build();
      addTearDown(bloc.close);
      tabs = MockTabsBloc();
      addTearDown(tabs.close);
      bloc.add(ReplaceCollections(nodes));
      await bloc.stream.first;
      await tester.pumpWidget(host(bloc, tabs));
      await tester.pump();
    }

    for (final painted in [false, true]) {
      testWidgets(
        'a held request cannot link across workspaces, painted=$painted',
        (tester) async {
          await mount(tester, nodes: [request(0)]);
          final down = await tester.startGesture(tester.getCenter(row(0)));
          const next = 'https://example.test/other';
          bloc.add(ReplaceCollections([request(0, address: next)]));
          await bloc.stream.first;
          if (painted) await tester.pump();
          await down.up();
          await tester.pump();
          verifyNever(() => tabs.add(any()));
          await tester.tap(row(0));
          final opened =
              verify(() => tabs.add(captureAny())).captured.single as AddTab;
          expect(opened.config!.url, next);
        },
      );
    }

    for (final menu in ['right click', 'trailing button']) {
      testWidgets('$menu cannot delete a replacement request', (tester) async {
        await mount(tester, nodes: [request(0)]);
        if (menu == 'right click') {
          await tester.tap(row(0), buttons: kSecondaryMouseButton);
        } else {
          await tester.tap(find.byKey(ValueKey('node_menu_${id(0)}')));
        }
        await tester.pumpAndSettle();
        expect(find.text('DELETE').hitTestable(), findsOneWidget);
        final replacement = request(0, address: 'https://example.test/other');
        await change(tester, ReplaceCollections([replacement]));
        await tester.tap(find.text('DELETE'));
        await tester.pumpAndSettle();
        expect(bloc.state.collections, [replacement]);
        expect(bloc.state.library.trash, isEmpty);
        expect(find.text('UNDO'), findsNothing);
      });
    }

    testWidgets(
      'a favorite queued behind a branch change is not applied or celebrated',
      (tester) async {
        const folder = CollectionNodeEntity(id: 'folder', name: 'Folder');
        await mount(tester, nodes: [folder]);
        await tester.tap(find.text('Folder'), buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        final down = await tester.startGesture(
          tester.getCenter(find.text('FAVORITE')),
        );
        bloc.add(const ReplaceCollections([folder]));
        await down.up();
        await tester.pumpAndSettle();
        expect(bloc.state.collections, const [folder]);
        expect(find.text('Added to favorites'), findsNothing);
      },
    );

    testWidgets(
      'a queued workspace switch wins over favorite and move handlers',
      (tester) async {
        const parent = CollectionNodeEntity(id: 'folder', name: 'A');
        const child = CollectionNodeEntity(id: 'child', name: 'B');
        const nodes = [parent, child];
        await mount(tester, nodes: nodes);
        final origin = CollectionActionOrigin.capture(
          tester.element(find.text('A')),
          bloc,
        );
        final favorite = Completer<bool?>();
        final moved = Completer<bool>();
        bloc
          ..add(const CollectionWorkspaceChanged())
          ..add(
            ToggleFavorite(
              parent.id,
              canApply: origin.current,
              result: favorite,
            ),
          )
          ..add(
            MoveNode(
              child.id,
              parent.id,
              canApply: origin.current,
              accepted: moved,
            ),
          );
        await tester.pump();
        expect(origin.current(), isFalse);
        expect(await favorite.future, isNull);
        expect(await moved.future, isFalse);
        expect(bloc.state.collections, nodes);
      },
    );

    for (final menu in [false, true]) {
      testWidgets(
        'a stale Postman import stays out of this workspace ($menu)',
        (tester) async {
          await mount(tester, nodes: [request(0)]);
          final picker = Completer<Object?>();
          var picks = 0;
          const channel = MethodChannel(
            'miguelruivo.flutter.plugins.filepicker',
          );
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (_) {
              picks++;
              return picker.future;
            },
          );
          await tester.tap(find.byIcon(Icons.file_upload));
          await tester.pumpAndSettle();
          if (menu) await change(tester, const CollectionWorkspaceChanged());
          await tester.tap(find.text('FROM POSTMAN'));
          await tester.pumpAndSettle();
          if (!menu) {
            final settings = tester.element(row(0)).read<SettingsBloc>();
            when(() => settings.state).thenReturn(
              const SettingsState(
                settings: SettingsEntity(workspacePath: 'synthetic/new'),
              ),
            );
          }
          picker.complete([
            {
              'name': 'demo.json',
              'bytes': utf8.encode(
                '{"info":{"name":"Old","schema":"https://schema.getpostman.com/'
                'json/collection/v2.1.0/collection.json"},"item":[]}',
              ),
            },
          ]);
          await tester.pumpAndSettle();
          expect(picks, menu ? 0 : 1);
          expect(bloc.state.collections, [request(0)]);
          expect(find.textContaining('Imported'), findsNothing);
        },
      );
    }

    testWidgets('a settings path change alone invalidates a pending press', (
      tester,
    ) async {
      await mount(tester, nodes: [request(0)]);
      final settings = tester.element(row(0)).read<SettingsBloc>();
      final down = await tester.startGesture(tester.getCenter(row(0)));
      when(() => settings.state).thenReturn(
        const SettingsState(
          settings: SettingsEntity(workspacePath: 'synthetic/other'),
        ),
      );
      await down.up();
      await tester.pump();
      verifyNever(() => tabs.add(any()));
    });

    testWidgets(
      'keyboard focus cannot transfer to another branch with identical rows',
      (tester) async {
        final nodes = [request(0)];
        await mount(tester, nodes: nodes);
        final key = Focus.of(tester.element(find.text(id(0))))..requestFocus();
        await tester.pump();
        expect(key.hasPrimaryFocus, isTrue);
        bloc.add(ReplaceCollections(nodes));
        await bloc.stream.first;
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        verifyNever(() => tabs.add(any()));
        await tester.tap(row(0));
        verify(() => tabs.add(any())).called(1);
      },
    );

    testWidgets('the held example belongs to its original workspace', (
      tester,
    ) async {
      final example = SavedExampleEntity(
        id: 'only',
        name: 'Sample',
        capturedAt: DateTime.utc(2027),
        config: const HttpRequestConfigEntity(id: 'snapshot'),
      );
      final nodes = [
        request(0).copyWith(examples: [example]),
      ];
      await mount(tester, nodes: nodes);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_right));
      await tester.pumpAndSettle();
      final sample = find.text('Sample');
      final down = await tester.startGesture(tester.getCenter(sample));
      bloc.add(ReplaceCollections(nodes));
      await bloc.stream.first;
      await down.up();
      await tester.pump();
      verifyNever(() => tabs.add(any()));
      await tester.tap(sample);
      verify(() => tabs.add(any())).called(1);
    });
    for (final where in ['folder', 'root', 'queue']) {
      testWidgets('a drag to $where belongs only to the original workspace', (
        tester,
      ) async {
        final nodes = [
          const CollectionNodeEntity(id: 'destination', name: 'A Target'),
          CollectionNodeEntity(
            id: 'parent',
            name: 'B Source',
            children: [request(1)],
          ),
          request(0),
        ];
        await mount(tester, nodes: nodes);
        await tester.tap(find.text('B Source'));
        await tester.pumpAndSettle();
        Future<TestGesture> dragFromParent() async {
          final drag = await tester.startGesture(tester.getCenter(row(1)));
          await drag.moveBy(const Offset(48, 0));
          await tester.pump();
          expect(find.text(id(1)), findsNWidgets(2));
          return drag;
        }

        Future<void> release(
          TestGesture drag, {
          bool replaceBeforeUp = false,
        }) async {
          final target = where == 'root'
              ? tester.getBottomLeft(
                      find.byWidgetPredicate((w) => w is TreeView<dynamic>),
                    ) +
                    const Offset(60, -20)
              : tester.getCenter(find.text('A Target'));
          await drag.moveTo(target);
          await tester.pump();
          if (replaceBeforeUp) bloc.add(ReplaceCollections(nodes));
          await drag.up();
          await tester.pumpAndSettle();
        }

        final stale = await dragFromParent();
        if (where != 'queue') await change(tester, ReplaceCollections(nodes));
        await release(stale, replaceBeforeUp: where == 'queue');
        expect(bloc.state.collections[1].children.single.id, id(1));
        final fresh = await dragFromParent();
        await change(tester, RenameNode(id(0), 'Unrelated rename'));
        await release(fresh);
        final moved = bloc.state.collections;
        expect(moved[1].children, isEmpty);
        expect(
          (where == 'root' ? moved : moved.first.children).map((n) => n.id),
          contains(id(1)),
        );
        verifyNever(() => tabs.add(any()));
      });
    }
  });
}

void _treeReadingTests(
  CollectionsBloc Function() build,
  Widget Function(
    CollectionsBloc,
    MockTabsBloc, {
    CollectionsListSession? session,
    Stream<TabsState>? updates,
  })
  host,
) {
  group('collection reading position', () {
    late CollectionsBloc bloc;
    late MockTabsBloc tabs;
    late CollectionsListSession session;
    late double extent;
    String id(int i) => 'read-${i.toString().padLeft(3, '0')}';
    Finder row(int i) => find.byKey(ValueKey(id(i)));
    CollectionNodeEntity request(int i, {String? address}) =>
        CollectionNodeEntity(
          id: id(i),
          name: id(i),
          isFolder: false,
          config: HttpRequestConfigEntity(
            id: id(i),
            url: address ?? 'https://example.test/$i',
          ),
        );
    List<CollectionNodeEntity> library() => [
      for (var i = 0; i < 90; i++) request(i),
    ];
    ScrollController scroll(WidgetTester tester) => tester
        .widget<TreeView<dynamic>>(
          find.byWidgetPredicate((w) => w is TreeView<dynamic>),
        )
        .verticalDetails
        .controller!;
    Future<void> change(WidgetTester tester, CollectionsEvent event) async {
      bloc.add(event);
      await bloc.stream.first;
      await tester.pump();
    }

    Future<void> mount(
      WidgetTester tester, {
      double at = 42.25,
      Stream<TabsState>? updates,
      List<CollectionNodeEntity>? nodes,
    }) async {
      session = CollectionsListSession();
      bloc = build();
      addTearDown(bloc.close);
      tabs = MockTabsBloc();
      addTearDown(tabs.close);
      bloc.add(ReplaceCollections(nodes ?? library()));
      await bloc.stream.first;
      await tester.pumpWidget(
        host(bloc, tabs, session: session, updates: updates),
      );
      await tester.pump();
      extent = tester.getSize(find.byType(CollectionNodeRow).first).height;
      scroll(tester).jumpTo(at * extent);
      await tester.pump();
    }

    AddTab opened() =>
        verify(() => tabs.add(captureAny())).captured.single as AddTab;

    const added = AddFolder('A folder', id: 'earlier');

    for (final manual in [false, true]) {
      testWidgets('a tree edit follows the current reveal, manual=$manual', (
        tester,
      ) async {
        final updates = StreamController<TabsState>.broadcast(sync: true);
        addTearDown(updates.close);
        await mount(tester, at: 0, updates: updates.stream);
        final controller = scroll(tester);
        updates.add(_stateWith(_tab('focused', linkedNodeId: id(45))));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(controller.position.isScrollingNotifier.value, isTrue);
        if (manual) {
          controller.jumpTo(extent * 5.25);
          await tester.pump();
        }
        await change(tester, added);
        await tester.pumpAndSettle();
        final end = manual
            ? 6.25 * extent
            : 47 * extent - controller.position.viewportDimension;
        expect(controller.offset, closeTo(end, 0.01));
        expect(row(manual ? 7 : 45).hitTestable(), findsOneWidget);
      });
    }

    testWidgets(
      'the old pointer still opens the same row after insertion and deletion',
      (tester) async {
        await mount(tester);
        final old = tester.getCenter(row(45));
        await change(tester, added);
        await tester.tapAt(old);
        expect(opened().collectionNodeId, id(45));
        expect(tester.getCenter(row(45)), old);
        await change(tester, const DeleteNode('earlier'));
        await tester.tapAt(old);
        expect(opened().collectionNodeId, id(45));
        expect(scroll(tester).offset, closeTo(42.25 * extent, 0.01));
      },
    );

    testWidgets('an earlier removal keeps the focused request on Enter', (
      tester,
    ) async {
      await mount(tester);
      final focus = Focus.of(tester.element(find.text(id(46))))..requestFocus();
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue);
      await change(tester, DeleteNode(id(5)));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opened().collectionNodeId, id(46));
      expect(focus.hasPrimaryFocus, isTrue);
    });

    testWidgets(
      'a closed drawer follows its place after changes above and narrows',
      (tester) async {
        await mount(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await change(tester, added);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 690);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(host(bloc, tabs, session: session));
        final changedExtent = tester.getSize(row(45)).height;
        expect(scroll(tester).offset, closeTo(43.25 * changedExtent, 0.01));
        expect(row(45).hitTestable(), findsOneWidget);
      },
    );

    testWidgets(
      'a replacement menu takes the live position before the old one disposes',
      (tester) async {
        await mount(tester);
        await tester.pumpWidget(
          KeyedSubtree(
            key: const ValueKey('desktop'),
            child: host(bloc, tabs, session: session),
          ),
        );
        expect(scroll(tester).offset, closeTo(42.25 * extent, 0.01));
        scroll(tester).jumpTo(15.5 * extent);
        await tester.pump();
        await change(tester, added);
        expect(scroll(tester).offset, closeTo(16.5 * extent, 0.01));
        expect(row(18).hitTestable(), findsOneWidget);
      },
    );
    testWidgets(
      'clear restores the unfiltered place after searching elsewhere',
      (tester) async {
        await mount(tester);
        final search = find.byKey(const ValueKey('collections_search_field'));
        await tester.enterText(search, 'read-08');
        await tester.pump(const Duration(milliseconds: 320));
        expect(row(80).hitTestable(), findsOneWidget);
        await change(tester, added);
        await tester.enterText(search, '');
        await tester.pump();
        expect(scroll(tester).offset, closeTo(43.25 * extent, 0.01));
        expect(row(45).hitTestable(), findsOneWidget);
      },
    );
    testWidgets('a stable held click follows the same row through removal', (
      tester,
    ) async {
      await mount(tester);
      final old = tester.getCenter(row(45));
      final down = await tester.startGesture(old);
      await change(tester, DeleteNode(id(42)));
      await down.up();
      await tester.pump();
      expect(tester.getCenter(row(45)), old);
      expect(opened().collectionNodeId, id(45));
    });

    testWidgets(
      'a narrowed result follows its row and retains keyboard activation',
      (tester) async {
        await mount(
          tester,
          nodes: [
            for (var i = 0; i < 90; i++)
              request(
                i,
                address: i < 14 ? null : 'https://example.test/visible/$i',
              ),
          ],
        );
        final old = tester.getCenter(row(45));
        await tester.enterText(
          find.byKey(const ValueKey('collections_search_field')),
          'visible',
        );
        await tester.pump(const Duration(milliseconds: 320));
        expect(tester.getCenter(row(45)), old);
        final focus = Focus.of(tester.element(find.text(id(45))))
          ..requestFocus();
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        await change(tester, DeleteNode(id(26)));
        expect(tester.getCenter(row(45)), old);
        expect(focus.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(opened().collectionNodeId, id(45));
      },
    );

    testWidgets('top follows insertions and the latest manual scroll wins', (
      tester,
    ) async {
      await mount(tester, at: 0);
      await change(tester, added);
      expect(scroll(tester).offset, 0);
      expect(find.text('A folder').hitTestable(), findsOneWidget);
      scroll(tester).jumpTo(45 * extent);
      await tester.pump();
      bloc.add(const DeleteNode('earlier'));
      await bloc.stream.first;
      scroll(tester).jumpTo(24.5 * extent);
      await tester.pump();
      expect(scroll(tester).offset, 24.5 * extent);
      expect(row(25).hitTestable(), findsOneWidget);
    });

    testWidgets(
      'example places use both the request and example across folder edits',
      (tester) async {
        CollectionNodeEntity sample(int i) => request(i).copyWith(
          examples: [
            SavedExampleEntity(
              id: 'same',
              name: 'Sample $i',
              capturedAt: DateTime.utc(2027),
              config: HttpRequestConfigEntity(
                id: 'sample-$i',
                url: 'https://example.test/example/$i',
              ),
            ),
          ],
        );
        await mount(
          tester,
          at: 0,
          nodes: [
            const CollectionNodeEntity(
              id: 'parent',
              name: 'A parent',
              children: [CollectionNodeEntity(id: 'child', name: 'Child')],
            ),
            ...(library()
              ..[42] = sample(42)
              ..[43] = sample(43)),
          ],
        );
        await tester.tap(find.text('A parent'));
        await tester.pumpAndSettle();
        scroll(tester).jumpTo(42 * extent);
        await tester.pump();
        for (final i in [42, 43]) {
          await tester.tap(
            find.descendant(
              of: row(i),
              matching: find.byIcon(Icons.keyboard_arrow_right),
            ),
          );
          await tester.pumpAndSettle();
        }
        scroll(tester).jumpTo(47.25 * extent);
        await tester.pump();
        final target = find.text('Sample 43');
        final old = tester.getCenter(target);
        await change(
          tester,
          const AddFolder('Another child', id: 'earlier', parentId: 'parent'),
        );
        expect(tester.getCenter(target), old);
        await tester.tapAt(old);
        expect(opened().config!.url, 'https://example.test/example/43');
      },
    );

    testWidgets('deleting a whole folder preserves the first surviving row', (
      tester,
    ) async {
      await mount(
        tester,
        at: 38,
        nodes: [
          for (var i = 0; i < 40; i++)
            CollectionNodeEntity(id: 'a$i', name: 'A $i'),
          const CollectionNodeEntity(
            id: 'group',
            name: 'Group',
            children: [
              CollectionNodeEntity(id: 'a', name: 'A'),
              CollectionNodeEntity(id: 'b', name: 'B'),
              CollectionNodeEntity(id: 'c', name: 'C'),
              CollectionNodeEntity(id: 'd', name: 'D'),
              CollectionNodeEntity(id: 'e', name: 'E'),
            ],
          ),
          ...library(),
        ],
      );
      await tester.tap(find.text('Group'));
      await tester.pumpAndSettle();
      scroll(tester).jumpTo(42.25 * extent);
      await tester.pump();
      final old = tester.getCenter(row(0).hitTestable());
      await change(tester, const DeleteNode('group'));
      expect(tester.getCenter(row(0).hitTestable()), old);
      await tester.tapAt(old);
      expect(opened().collectionNodeId, id(0));
    });
    testWidgets(
      'changing a folder child preserves keyboard focus on the folder',
      (tester) async {
        await mount(
          tester,
          at: 0,
          nodes: [
            const CollectionNodeEntity(id: 'parent', name: 'Subtree'),
            ...library(),
          ],
        );
        final focus = Focus.of(tester.element(find.text('Subtree')))
          ..requestFocus();
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        await change(
          tester,
          const AddFolder('Child', parentId: 'parent', id: 'nested'),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Child').hitTestable(), findsOneWidget);
        expect(focus.hasPrimaryFocus, isTrue);
      },
    );

    testWidgets('a removed row cannot open a stale link before paint', (
      tester,
    ) async {
      await mount(tester);
      final down = await tester.startGesture(tester.getCenter(row(45)));
      bloc.add(DeleteNode(id(45)));
      await bloc.stream.first;
      await down.up();
      await tester.pump();
      verifyNever(() => tabs.add(any()));
      expect(row(45), findsNothing);
    });

    testWidgets(
      'releasing before paint still opens an untouched neighboring request',
      (tester) async {
        await mount(tester);
        final down = await tester.startGesture(tester.getCenter(row(45)));
        bloc.add(DeleteNode(id(6)));
        await bloc.stream.first;
        await down.up();
        await tester.pump();
        expect(opened().collectionNodeId, id(45));
      },
    );
    testWidgets(
      'a removed example cannot open its stale snapshot before paint',
      (tester) async {
        final item = SavedExampleEntity(
          id: 'example',
          name: 'Example',
          capturedAt: DateTime.utc(2027),
          config: const HttpRequestConfigEntity(id: 'record'),
        );
        await mount(
          tester,
          at: 0,
          nodes: [
            request(0).copyWith(examples: [item]),
          ],
        );
        await tester.tap(find.byIcon(Icons.keyboard_arrow_right));
        await tester.pumpAndSettle();
        final focus = Focus.of(tester.element(find.text('Example')))
          ..requestFocus();
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        final down = await tester.startGesture(
          tester.getCenter(find.text('Example')),
        );
        bloc.add(DeleteExample(id(0), item.id));
        await bloc.stream.first;
        await down.up();
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        // InkWell can retain a removed row until its ripple fades out.
        expect(find.text('Example').hitTestable(), findsNothing);
        expect(focus.hasPrimaryFocus, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        verifyNever(() => tabs.add(any()));
        await tester.pumpAndSettle();
        expect(find.text('Example'), findsNothing);
      },
    );
    testWidgets(
      'a removed focused request never transfers Enter to its replacement',
      (tester) async {
        await mount(tester);
        final focus = Focus.of(tester.element(find.text(id(45))))
          ..requestFocus();
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        final old = tester.getCenter(row(45));
        await change(tester, DeleteNode(id(45)));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        verifyNever(() => tabs.add(any()));
        await tester.tapAt(old);
        expect(opened().collectionNodeId, id(46));
      },
    );
  });
}
