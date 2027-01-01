// Widget tests for RequestKindMethodSelector: kind/method dropdowns, dispatch
// on change. Uses a real TabsBloc with mocked repository + use case.

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_kind_method_selector.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

Future<TabsBloc> _loadedBloc(
  MockTabsRepository repository,
  MockSendRequestUseCase useCase,
  HttpRequestTabEntity tab,
) async {
  when(() => repository.getPanels()).thenAnswer(
    (_) async => [
      PanelEntity(
        id: 'p1',
        name: 'Panel 1',
        tabs: [tab],
        activeTabId: tab.tabId,
      ),
    ],
  );
  when(() => repository.getActivePanelId()).thenAnswer((_) async => 'p1');
  final bloc = TabsBloc(repository: repository, sendRequestUseCase: useCase)
    ..add(const LoadTabs());
  await bloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);
  return bloc;
}

Future<void> _pump(
  WidgetTester tester,
  TabsBloc bloc,
  String tabId, {
  bool isNarrow = false,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            // Give the selector a wide, unconstrained space so MethodBadge
            // rows in the dropdown overlay always fit without overflow.
            width: 400,
            child: BlocProvider.value(
              value: bloc,
              child: BlocBuilder<TabsBloc, TabsState>(
                builder: (context, state) {
                  final tab = state.tabs.byId(tabId);
                  if (tab == null) return const SizedBox.shrink();
                  return RequestKindMethodSelector(
                    tab: tab,
                    isNarrow: isNarrow,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // settle=false leaves the tree at its FIRST FRAME so tests can assert what
  // the user actually sees before any animation lands (testing.md Rule 1).
  if (settle) await tester.pumpAndSettle();
}

void main() {
  late MockTabsRepository repository;
  late MockSendRequestUseCase sendRequestUseCase;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
  });

  setUp(() {
    repository = MockTabsRepository();
    sendRequestUseCase = MockSendRequestUseCase();
    when(() => repository.saveTabs(any())).thenAnswer((_) async {});
    when(() => repository.putTab(any())).thenAnswer((_) async {});
    when(() => repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => repository.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => repository.putPanel(any())).thenAnswer((_) async {});
    when(() => repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
  });

  for (final field in ['method', 'kind']) {
    testWidgets('queued URL and body survive a $field change', (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 't',
        config: HttpRequestConfigEntity(id: 'id'),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      await _pump(tester, bloc, 't');
      bloc
        ..add(
          const EditTabText(
            't',
            TabTextField.url,
            'https://edited.invalid/path',
          ),
        )
        ..add(const EditTabText('t', TabTextField.body, 'updated'));
      if (field == 'method') {
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const ValueKey('method_selector')),
            )
            .onChanged!('POST');
      } else {
        tester
            .widget<DropdownButton<RequestKind>>(
              find.byKey(const ValueKey('request_kind_selector')),
            )
            .onChanged!(RequestKind.sse);
      }
      await tester.pumpAndSettle();
      final config = bloc.state.activeTab!.config;
      expect(config.url, 'https://edited.invalid/path');
      expect(config.body, 'updated');
      expect(config.method, field == 'method' ? 'POST' : 'GET');
      expect(config.kind, field == 'kind' ? RequestKind.sse : RequestKind.http);
      await tester.pump(const Duration(seconds: 11));
    });
  }

  testWidgets('shows HTTP kind selector and GET method badge by default', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 't1',
      config: HttpRequestConfigEntity(id: 't1'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't1');

    expect(find.byKey(const ValueKey('request_kind_selector')), findsOneWidget);
    expect(find.byKey(const ValueKey('method_selector')), findsOneWidget);
  });

  testWidgets('switching kind to WS hides the method selector', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 't2',
      config: HttpRequestConfigEntity(id: 't2'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't2');

    // Open the kind dropdown.
    await tester.tap(find.byKey(const ValueKey('request_kind_selector')));
    await tester.pumpAndSettle();

    // Select WS.
    await tester.tap(find.text('WS').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('method_selector')), findsNothing);
    expect(bloc.state.tabs.byId('t2')!.config.kind, RequestKind.webSocket);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('switching HTTP method dispatches UpdateTab with new method', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 't3',
      config: HttpRequestConfigEntity(id: 't3'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't3');

    // Open the method dropdown.
    await tester.tap(find.byKey(const ValueKey('method_selector')));
    await tester.pumpAndSettle();

    // Select POST.
    await tester.tap(find.text('POST').last);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();

    expect(bloc.state.tabs.byId('t3')!.config.method, 'POST');

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('no overflow', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 't4',
      config: HttpRequestConfigEntity(id: 't4'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't4');

    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'custom method PURGE (Postman/curl import) renders without asserting',
    (tester) async {
      // Reachable today: the Postman mapper stores arbitrary methods verbatim
      // and the curl parser's clamp passes HEAD/OPTIONS/PURGE/PROPFIND/...
      // through. DropdownButton asserts ('exactly one item with value') when
      // its value isn't among the items, so the selector must append the
      // current out-of-list method for the build.
      const tab = HttpRequestTabEntity(
        tabId: 't6',
        config: HttpRequestConfigEntity(id: 't6', method: 'PURGE'),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      // First-frame assert (testing.md Rule 1): no settle before expecting.
      await _pump(tester, bloc, 't6', settle: false);

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('method_selector')).hitTestable(),
        findsOneWidget,
      );
      // The selected face renders the custom method's badge.
      expect(find.text('PURGE').hitTestable(), findsOneWidget);

      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'picking GET while a custom method is selected dispatches normally',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 't7',
        config: HttpRequestConfigEntity(id: 't7', method: 'PURGE'),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 't7');

      // Open the method dropdown: canonical methods plus the appended PURGE
      // are all offered.
      await tester.tap(find.byKey(const ValueKey('method_selector')));
      await tester.pumpAndSettle();
      expect(find.text('GET').hitTestable(), findsWidgets);

      // Select GET.
      await tester.tap(find.text('GET').last);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();

      expect(bloc.state.tabs.byId('t7')!.config.method, 'GET');
      // The custom method was a per-build append, not a mutation of
      // HttpMethods.all: once replaced it is gone from the selector.
      expect(find.text('PURGE'), findsNothing);

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'no overflow when isNarrow=true and selected method is DELETE (wide badge)',
    (tester) async {
      // DELETE is the widest badge and was the overflow vector in the
      // selected-face before FittedBox was added to selectedItemBuilder.
      // isNarrow=true uses a 64 px SizedBox — the narrowest constrained width.
      const tab = HttpRequestTabEntity(
        tabId: 't5',
        config: HttpRequestConfigEntity(id: 't5', method: 'DELETE'),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 't5', isNarrow: true);

      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 11));
    },
  );
}
