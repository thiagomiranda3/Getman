// A press or confirmation in Trash must keep the exact capture the user saw.
// Exercise the same real collection event queue as a second desktop action.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/storage/backup_codec.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _History extends Mock implements HistoryBloc;

class _Tabs extends Mock implements TabsBloc;

class _Store implements CollectionsRepository, CollectionLibraryRepository {
  List<CollectionNodeEntity> roots = const [];
  String? json;

  @override
  Future<List<CollectionNodeEntity>> getCollections() async => roots;

  @override
  Future<void> saveCollections(List<CollectionNodeEntity> collections) async {
    roots = collections;
  }

  @override
  Future<CollectionLibrary> load() async => BackupCodec.decodeLibrary(json);

  @override
  Future<void> save(CollectionLibrary library) async {
    json = BackupCodec.encodeLibrary(library);
  }
}

const _item = CollectionNodeEntity(
  id: 'item',
  name: 'Invoice',
  isFolder: false,
  config: HttpRequestConfigEntity(id: 'request'),
);
const _other = CollectionNodeEntity(id: 'other', name: 'Other');
const _target = CollectionNodeEntity(id: 'target', name: 'Target');

void main() {
  late CollectionsBloc bloc;
  late RestoreNodeSubtree first;
  late _Store store;
  final restore = find.byTooltip(english.workTrashRestore);
  final delete = find.byTooltip(english.workTrashPurge);
  final clear = find.widgetWithText(TextButton, english.clearAll);
  final confirm = find.widgetWithText(TextButton, english.workTrashPurge);

  Future<void> open(WidgetTester tester, {bool phone = false}) async {
    if (phone) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 760);
      addTearDown(tester.view.reset);
    }
    final tabs = _Tabs();
    when(() => tabs.state).thenReturn(const TabsState());
    when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
    final history = _History();
    when(() => history.state).thenReturn(const HistoryState());
    when(() => history.stream).thenAnswer((_) => const Stream.empty());
    store = _Store();
    final undo = Completer<RestoreNodeSubtree?>();
    bloc =
        CollectionsBloc(
            getCollectionsUseCase: GetCollectionsUseCase(store),
            saveCollectionsUseCase: SaveCollectionsUseCase(store),
            library: store,
          )
          ..add(const ReplaceCollections([_item, _target, _other]))
          ..add(const SetNodeTags('item', {'keep'}))
          ..add(DeleteNode('item', undo: undo));
    addTearDown(bloc.close);
    first = (await undo.future)!;
    await bloc.flushPendingSaves();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<CollectionsBloc>.value(value: bloc),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<HistoryBloc>.value(value: history),
        ],
        child: MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(body: SizedBox(key: agentShellKey)),
        ),
      ),
    );
    unawaited(showLibrary(agentShellKey.currentContext!, LibraryView.trash));
    await tester.pumpAndSettle();
    expect(restore.hitTestable(), findsOneWidget);
  }

  void removeAgain() {
    bloc
      ..add(first)
      ..add(const MoveNode('item', 'target'))
      ..add(const DeleteNode('item'));
  }

  void expectLatest() {
    expect(
      CollectionsTreeHelper.findNode(bloc.state.collections, 'item'),
      isNull,
    );
    final entry = bloc.state.library.trash['item'];
    expect(entry?.ancestors, ['target']);
    expect(bloc.state.library.tags['item'], {'keep'});
  }

  for (final all in [true, false]) {
    for (final queued in [true, false]) {
      testWidgets('a newer deletion beats a purge (all=$all, queued=$queued)', (
        tester,
      ) async {
        await open(tester, phone: all);
        if (all) {
          bloc.add(const DeleteNode('other'));
          await tester.pumpAndSettle();
        }
        await tester.tap(all ? clear : delete);
        await tester.pumpAndSettle();
        final approve = tester.widget<TextButton>(confirm).onPressed!;
        removeAgain();
        if (queued) {
          // Both decisions reach the bloc in the same turn.
          approve();
        } else {
          await tester.pumpAndSettle();
          await tester.tap(confirm);
        }
        await tester.pumpAndSettle();
        expectLatest();
        if (all) expect(bloc.state.library.trash, contains('other'));
        expect(find.byType(ConfirmDialog), findsNothing);
        expect(
          find.text(english.workTrashChanged).hitTestable(),
          findsOneWidget,
        );
        await bloc.flushPendingSaves();
        expect((await store.load()).trash['item']?.ancestors, ['target']);
      });
    }
  }

  for (final action in ['restore', 'delete', 'clear']) {
    for (final painted in [false, true]) {
      testWidgets('held $action expires on recapture, painted=$painted', (
        tester,
      ) async {
        await open(tester);
        final button = switch (action) {
          'restore' => restore,
          'delete' => delete,
          _ => clear,
        };
        final gesture = await tester.startGesture(tester.getCenter(button));
        removeAgain();
        await bloc.waitForPendingEdits();
        if (painted) await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expectLatest();
        expect(find.byType(ConfirmDialog), findsNothing);
      });
    }
  }

  for (final source in ['row', 'Undo', 'desktop']) {
    testWidgets('queued re-deletion retires the earlier $source restore', (
      tester,
    ) async {
      await open(tester);
      final press = tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.restore))
          .onPressed!;
      removeAgain();
      switch (source) {
        case 'row':
          press();
        case 'Undo':
          bloc.add(first);
        case 'desktop':
          final reply = executeDesktopCommand(AgentCommand.organize, {
            'action': 'restore',
            'node': 'item',
          }, () => true);
          await tester.pumpAndSettle();
          expect(await reply, contains('error'));
      }
      await tester.pumpAndSettle();
      expectLatest();
      // A fresh, explicit choice still restores this version to its parent.
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(
        CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'item'),
        'target',
      );
      expect(bloc.state.library.trash, isEmpty);
    });
  }

  testWidgets('a deliberate restore uses the nearest surviving ancestor', (
    tester,
  ) async {
    await open(tester);
    bloc.add(
      const ReplaceCollections([
        CollectionNodeEntity(id: 'parent', name: 'Parent', children: [_target]),
      ]),
    );
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    bloc
      ..add(const MoveNode('item', 'target'))
      ..add(const DeleteNode('item'))
      ..add(
        const ReplaceCollections([
          CollectionNodeEntity(id: 'parent', name: 'Parent'),
        ]),
      );
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(
      CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'item'),
      'parent',
    );
    expect(bloc.state.library.trash, isEmpty);
  });

  testWidgets('identical data reloaded from disk retires old actions', (
    tester,
  ) async {
    await open(tester);
    final previous = bloc.state.library.trash['item']!;
    expect(store.json, isNot(contains('receipt')));
    await tester.tap(delete);
    await tester.pumpAndSettle();
    bloc.add(const LoadCollections());
    await tester.pumpAndSettle();
    final loaded = bloc.state.library.trash['item']!;
    expect(loaded.node, previous.node);
    expect(loaded.deletedAt, previous.deletedAt);
    expect(loaded.receipt, isNot(same(previous.receipt)));
    await tester.tap(confirm);
    bloc.add(first);
    await tester.pumpAndSettle();
    expect(bloc.state.library.trash['item']?.receipt, same(loaded.receipt));
    expect(find.text(english.workTrashChanged).hitTestable(), findsOneWidget);
  });

  testWidgets('workspace switch rejects a queued restore until chosen again', (
    tester,
  ) async {
    await open(tester);
    final press = tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.restore))
        .onPressed!;
    bloc.add(const CollectionWorkspaceChanged());
    press();
    await tester.pumpAndSettle();
    expect(bloc.state.library.trash, contains('item'));
    expect(find.text(english.workTrashChanged).hitTestable(), findsOneWidget);
    final reply = executeDesktopCommand(AgentCommand.organize, {
      'action': 'restore',
      'node': 'item',
    }, () => true);
    await tester.pumpAndSettle();
    expect(await reply, {'ok': true});
    expect(bloc.state.collections, contains(_item));
    expect(bloc.state.library.trash, isEmpty);
  });

  testWidgets('ending the agent session before dispatch cancels restore', (
    tester,
  ) async {
    await open(tester);
    var active = true;
    final reply = executeDesktopCommand(AgentCommand.organize, {
      'action': 'restore',
      'node': 'item',
    }, () => active);
    active = false;
    await tester.pumpAndSettle();
    expect(await reply, {'error': 'Session ended'});
    expect(bloc.state.library.trash, contains('item'));
    expect(bloc.state.collections, isNot(contains(_item)));
  });

  testWidgets('a live duplicate keeps the original conflict explanation', (
    tester,
  ) async {
    await open(tester);
    bloc.add(const ReplaceCollections([_item]));
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(find.text(english.workTrashConflict).hitTestable(), findsOneWidget);
    expect(bloc.state.library.trash, contains('item'));
    expect(bloc.state.collections, [_item]);
  });

  testWidgets('Clear All spares later additions and cancel stays silent', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    bloc.add(const DeleteNode('other'));
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(bloc.state.library.trash.keys, ['other']);
    expect(bloc.state.library.tags, isEmpty);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.cancel));
    await tester.pumpAndSettle();
    expect(bloc.state.library.trash.keys, ['other']);
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(bloc.state.library.trash, isEmpty);
  });
}
