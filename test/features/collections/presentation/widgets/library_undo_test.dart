// Exercise the same named items in the library dialogs and the local desktop
// command dispatcher. No agent session, file I/O or network is involved.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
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
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/snippet_library.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Tree extends Mock implements CollectionsRepository;
class _Library extends Mock implements EditorLibraryRepository;
class _Tabs extends Mock implements TabsBloc;
class _History extends Mock implements HistoryBloc;

void main() {
  const name = 'Sample';
  const snippet = (kind: SnippetKind.body, text: 'Original');
  const filter = 'method:PUT';
  late CollectionsBloc tree;
  late EditorLibraryCubit snippets;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(const EditorLibrary());
  });

  Future<void> boot(WidgetTester tester, double width) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 740);
    addTearDown(tester.view.reset);
    final repo = _Tree();
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
    tree = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repo),
      saveCollectionsUseCase: SaveCollectionsUseCase(repo),
      saveDebounce: const Duration(milliseconds: 5),
    )..add(const SaveSmartCollection(name, filter));
    addTearDown(tree.close);
    final library = _Library();
    when(() => library.save(any())).thenAnswer((_) async {});
    snippets = EditorLibraryCubit(
      library,
      const EditorLibrary(snippets: {name: snippet}),
    );
    final history = _History();
    when(() => history.state).thenReturn(const HistoryState());
    when(() => history.stream).thenAnswer((_) => const Stream.empty());
    final tabs = _Tabs();
    when(() => tabs.state).thenReturn(const TabsState());
    when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<CollectionsBloc>.value(value: tree),
          BlocProvider<EditorLibraryCubit>(
            create: (_) => snippets,
            lazy: false,
          ),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<HistoryBloc>.value(value: history),
        ],
        child: MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(body: SizedBox(key: agentShellKey)),
        ),
      ),
    );
    await tester.pump();
  }

  for (final smart in [true, false]) {
    final kind = smart ? 'smart collection' : 'snippet';
    Object? current() => smart
        ? tree.state.library.smart[name]
        : snippets.state.data.snippets[name];

    for (final width in [390.0, 900.0]) {
      testWidgets('Undo reaches a $kind inside its own dialog at $width', (
        tester,
      ) async {
        await boot(tester, width);
        final context = agentShellKey.currentContext!;
        final dialog = smart
            ? showLibrary(context, LibraryView.smart)
            : showSnippets(context, null);
        await tester.pumpAndSettle();
        if (!smart) {
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip(english.delete).hitTestable());
        await tester.pumpAndSettle();
        expect(current(), isNull);
        final undo = find.text(english.undo).hitTestable();
        expect(undo, findsOneWidget);
        tester.view.physicalSize = Size(width == 390 ? 900 : 390, 740);
        await tester.pump();
        expect(undo, findsOneWidget);
        await tester.tap(undo);
        await tester.pumpAndSettle();
        expect(current(), smart ? filter : snippet);
        expect(find.text(name).hitTestable(), findsOneWidget);
        await tester.tap(find.text(english.close).hitTestable());
        await tester.pumpAndSettle();
        expect(find.text(name), findsNothing);
        await dialog;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(snippets.isClosed, isTrue);
      });
    }

    testWidgets('a fresh $kind with the same name survives a pending Undo', (
      tester,
    ) async {
      await boot(tester, 900);
      final removed = executeDesktopCommand(
        smart ? AgentCommand.organize : AgentCommand.library,
        {'action': smart ? 'remove_smart' : 'delete', 'name': name},
        () => true,
      );
      await tester.pumpAndSettle();
      expect(await removed, {'ok': true});
      expect(current(), isNull);
      const updated = (kind: SnippetKind.body, text: 'New');
      if (smart) {
        tree.add(const SaveSmartCollection(name, 'method:PATCH'));
      } else {
        snippets.snippet(name, updated);
      }
      tester.widget<SnackBarAction>(find.byType(SnackBarAction)).onPressed();
      await tester.pumpAndSettle();
      expect(current(), smart ? 'method:PATCH' : updated);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(snippets.isClosed, isTrue);
    });
  }
}
