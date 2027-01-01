// Real panel commands across an open dialog and the final TabsBloc queue.
// Identical IDs and empty panels make a reload invisible to tab comparisons.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_switcher_sheet.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;
class _Send extends Fake implements SendRequestUseCase;

const _tab = HttpRequestTabEntity(
  tabId: 't',
  config: HttpRequestConfigEntity(id: 'request'),
);

class _Store extends Fake implements TabsRepository {
  final names = <String>[];
  final removed = <String>[];

  @override
  Future<List<PanelEntity>> getPanels() async => const [
    PanelEntity(id: 'a', name: 'Alpha', tabs: [], activeTabId: ''),
    PanelEntity(id: 'b', name: 'Beta', tabs: [_tab], activeTabId: 't'),
  ];

  @override
  Future<String?> getActivePanelId() async => 'a';
  @override
  Future<void> putPanel(PanelEntity panel) async => names.add(panel.name);
  @override
  Future<void> deletePanels(List<String> ids) async => removed.addAll(ids);
  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}
  @override
  Future<void> deleteTabs(List<String> ids) async {}
  @override
  Future<void> savePanelMeta(List<String> order, String active) async {}
}

class _Queue extends TabsBloc {
  new(this.store) : super(repository: store, sendRequestUseCase: _Send());

  final _Store store;
  TabsEvent? beforeCommit;

  // A competing action reached the queue just before our dialog confirmed.
  @override
  void add(TabsEvent event) {
    if (event is RenamePanel || event is RemovePanel) {
      final other = beforeCommit;
      beforeCommit = null;
      if (other != null) super.add(other);
    }
    super.add(event);
  }
}

enum _Host {
  selector,
  phone;

  Future<_Queue> mount(WidgetTester tester) async {
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = this == phone
          ? const Size(375, 760)
          : const Size(960, 640);
    final tabs = _Queue(_Store())..add(const LoadTabs());
    addTearDown(tabs.close);
    final tree = _Collections();
    when(() => tree.state).thenReturn(CollectionsState());
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<CollectionsBloc>.value(value: tree),
          RepositoryProvider.value(value: const TabDirtyChecker()),
        ],
        child: MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: this == selector
                ? const PanelSelector()
                : Builder(
                    builder: (context) => TextButton(
                      onPressed: () => TabSwitcherSheet.show(
                        context,
                        onRequestClose: (_) async => true,
                      ),
                      child: const Text('OPEN'),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (this == phone) {
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
    }
    return tabs;
  }

  Finder get _button => find.byKey(const ValueKey('panel_selector_button'));

  Future<void> menu(WidgetTester tester) async {
    if (this == selector) {
      await tester.tap(_button);
      await tester.pumpAndSettle();
    }
  }

  Future<void> rename(WidgetTester tester, {bool doubleTap = false}) async {
    if (doubleTap) {
      final at = tester.getCenter(
        this == selector ? _button : find.text('Alpha'),
      );
      await tester.tapAt(at);
      await tester.pump();
      await tester.tapAt(at);
    } else {
      await menu(tester);
      await tester.tap(
        this == selector
            ? find.byKey(const ValueKey('panel_rename_a'))
            : find.byIcon(Icons.edit).first,
      );
    }
    await tester.pumpAndSettle();
    expect(_field.hitTestable(), findsOneWidget);
    await tester.enterText(_field, 'Draft name');
  }

  Future<void> close(WidgetTester tester, {String id = 'a'}) async {
    await menu(tester);
    final key = this == selector ? 'panel_close_$id' : 'sheet_close_panel_$id';
    await tester.tap(find.byKey(ValueKey(key)).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('CLOSE').hitTestable(), findsOneWidget);
  }
}

final Finder _field = find.byKey(const ValueKey('name_prompt_field'));
const _changed = 'The panel changed. Review it before closing.';

void main() {
  testWidgets('phone rename accepts the keyboard action in a short window', (
    tester,
  ) async {
    final tabs = await _Host.phone.mount(tester);
    await _Host.phone.rename(tester);
    tester.view
      ..physicalSize = const Size(375, 540)
      ..viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(tabs.state.panels.byId('a')?.name, 'Draft name');
    expect(tabs.store.names, ['Draft name']);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(find.text('Draft name').hitTestable(), findsOneWidget);
  });

  for (final host in _Host.values) {
    group('Panel intent ${host.name}', () {
      testWidgets('two taps cannot combine across a reload', (tester) async {
        final tabs = await host.mount(tester);
        final button = host == _Host.selector
            ? find.byKey(const ValueKey('panel_selector_button'))
            : find.text('Alpha');
        final at = tester.getCenter(button);
        await tester.tapAt(at);
        await tester.pump();
        tabs.add(const LoadTabs());
        await tester.pump();
        await tester.pump();
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        expect(_field, findsNothing);
        expect(tabs.store.names, isEmpty);
      });

      for (final close in [false, true]) {
        testWidgets('a held press expires on reload, close=$close', (
          tester,
        ) async {
          final tabs = await host.mount(tester);
          await host.menu(tester);
          final button = switch (host) {
            _Host.selector => find.byKey(
              ValueKey(close ? 'panel_close_a' : 'panel_rename_a'),
            ),
            _Host.phone =>
              close
                  ? find.byKey(const ValueKey('sheet_close_panel_a'))
                  : find.byIcon(Icons.edit).first,
          };
          final down = await tester.startGesture(tester.getCenter(button));
          final opening = tabs.state.workspaceOpening;
          tabs.add(const LoadTabs());
          await tester.pump();
          await tester.pump();
          expect(tabs.state.workspaceOpening, isNot(same(opening)));
          await down.up();
          await tester.pumpAndSettle();
          expect(_field, findsNothing);
          expect(find.text('CLOSE PANEL?'), findsNothing);
          expect(tabs.store.removed, isEmpty);
          expect(tabs.store.names, isEmpty);
        });
      }

      for (final reload in [false, true]) {
        final before = reload
            ? const LoadTabs()
            : const RenamePanel('a', 'Latest');
        final retained = reload ? 'Alpha' : 'Latest';
        final change = reload ? 'same-ID reload' : 'rename';
        for (final queued in [false, true]) {
          testWidgets('keeps the newer name after a $change, queued=$queued', (
            tester,
          ) async {
            final tabs = await host.mount(tester);
            await host.rename(tester, doubleTap: queued);
            if (queued) {
              tabs.beforeCommit = before;
            } else {
              tabs.add(before);
              await tester.pump();
            }
            await tester.tap(find.text('SAVE').hitTestable());
            await tester.pump();
            expect(tabs.state.panels.byId('a')?.name, retained);
            expect(tabs.store.names, isNot(contains('Draft name')));
            await tester.pumpAndSettle();
            expect(
              find.text(english.collectionDraftConflict).hitTestable(),
              findsOneWidget,
            );
            expect(
              tester.widget<TextField>(_field).controller!.text,
              'Draft name',
            );
            await tester.tap(find.text('CANCEL').hitTestable());
            await tester.pumpAndSettle();
            expect(_field, findsNothing);
            expect(find.byType(SnackBar), findsNothing);
          });

          testWidgets('empty panel survives a $change, queued=$queued', (
            tester,
          ) async {
            final tabs = await host.mount(tester);
            await host.close(tester);
            expect(find.text('Close "Alpha"?'), findsOneWidget);
            if (queued) {
              tabs.beforeCommit = before;
            } else {
              tabs.add(before);
              await tester.pump();
            }
            await tester.tap(find.text('CLOSE').hitTestable());
            await tester.pump();
            expect(tabs.state.panels.byId('a')?.name, retained);
            expect(tabs.store.removed, isEmpty);
            await tester.pumpAndSettle();
            expect(find.text(_changed).hitTestable(), findsOneWidget);
            await host.close(tester);
            await tester.tap(find.text('CLOSE').hitTestable());
            await tester.pumpAndSettle();
            expect(tabs.state.panels.single.id, 'b');
            expect(tabs.store.removed, ['a']);
          });
        }
      }

      testWidgets('cancel stays quiet after a concurrent rename', (
        tester,
      ) async {
        final tabs = await host.mount(tester);
        await host.close(tester);
        tabs.add(const RenamePanel('a', 'Elsewhere'));
        await tester.pump();
        await tester.tap(find.text('CANCEL').hitTestable());
        await tester.pumpAndSettle();
        expect(tabs.state.panels.byId('a')?.name, 'Elsewhere');
        expect(tabs.store.removed, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('adding tabs and changing selection keep a rename valid', (
        tester,
      ) async {
        final tabs = await host.mount(tester);
        await host.rename(tester);
        tabs
          ..add(const AddTab())
          ..add(const SetActivePanel('b'));
        await tester.pump();
        await tester.tap(find.text('SAVE').hitTestable());
        await tester.pumpAndSettle();
        final panel = tabs.state.panels.byId('a')!;
        expect(panel.name, 'Draft name');
        expect(panel.tabs, hasLength(1));
        expect(tabs.state.activePanelId, 'b');
        expect(_field, findsNothing);
      });

      testWidgets('a response change keeps a close valid', (tester) async {
        final tabs = await host.mount(tester);
        await host.close(tester, id: 'b');
        tabs.add(
          UpdateTab(
            _tab.copyWith(
              response: const HttpResponseEntity(
                statusCode: 200,
                body: 'ok',
                headers: {},
                durationMs: 1,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tabs.state.findTab('t')?.response?.body, 'ok');
        await tester.tap(find.text('CLOSE').hitTestable());
        await tester.pumpAndSettle();
        expect(tabs.state.panels.single.id, 'a');
        expect(tabs.store.removed, ['b']);
        expect(find.byType(SnackBar), findsNothing);
        await tabs.flushPendingSaves();
      });
    });
  }
}
