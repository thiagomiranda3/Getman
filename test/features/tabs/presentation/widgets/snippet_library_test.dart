// Dialog ownership and keyboard/pointer safety for local snippets. Exercise
// desktop commands in memory without launching a server or the native app.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/snippet_library.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/memory_editor_library.dart';

class _Tabs extends Mock implements TabsBloc;
class _RealtimeBloc extends Fake implements RealtimeBloc;
class _McpBloc extends Fake implements McpBloc;
class _CollectionsBloc extends Fake implements CollectionsBloc;
class _EnvironmentsBloc extends Fake implements EnvironmentsBloc;
class _SettingsBloc extends Fake implements SettingsBloc;
class _RequestJournal extends Fake implements RequestJournal;

void main() {
  const name = 'Sample';
  const original = (kind: SnippetKind.body, text: 'first');
  const updated = (kind: SnippetKind.body, text: 'later');
  const initial = EditorLibrary(
    groups: {'tab': 'Sales'},
    colors: {'Sales': 0},
    snippets: {name: original},
  );
  late MemoryEditorLibrary repo;
  late EditorLibraryCubit library;
  Future<void> boot(
    WidgetTester tester, {
    bool unread = false,
    double width = 900,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 780);
    addTearDown(tester.view.reset);
    repo = MemoryEditorLibrary()..stored = initial;
    library = EditorLibraryCubit(repo, unread ? null : initial);
    addTearDown(library.close);
    final tabs = _Tabs();
    const tab = HttpRequestTabEntity(
      tabId: 'tab',
      config: HttpRequestConfigEntity(id: 'request'),
    );
    when(() => tabs.state).thenReturn(
      const TabsState(
        tabs: [tab],
        activePanelId: 'panel',
        panels: [
          PanelEntity(
            id: 'panel',
            name: 'Main',
            tabs: [tab],
            activeTabId: 'tab',
          ),
        ],
      ),
    );
    when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<EditorLibraryCubit>.value(value: library),
          BlocProvider<TabsBloc>.value(value: tabs),
          // The desktop workspace also resolves these services on a tab lookup.
          RepositoryProvider<RealtimeBloc>.value(value: _RealtimeBloc()),
          RepositoryProvider<McpBloc>.value(value: _McpBloc()),
          RepositoryProvider<CollectionsBloc>.value(value: _CollectionsBloc()),
          RepositoryProvider<EnvironmentsBloc>.value(
            value: _EnvironmentsBloc(),
          ),
          RepositoryProvider<SettingsBloc>.value(value: _SettingsBloc()),
          RepositoryProvider<RequestJournal>.value(value: _RequestJournal()),
        ],
        child: MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(body: SizedBox(key: agentShellKey)),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester) async {
    unawaited(showSnippets(agentShellKey.currentContext!, null));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  for (final width in [390.0, 900.0]) {
    for (final groups in [true, false]) {
      testWidgets('unread library retries in place at $width, groups=$groups', (
        tester,
      ) async {
        await boot(tester, width: width, unread: true);
        final context = agentShellKey.currentContext!;
        unawaited(
          groups ? showTabGroups(context, 'tab') : showSnippets(context, null),
        );
        await tester.pumpAndSettle();
        expect(find.text(english.editorLibraryRead), findsOneWidget);
        expect(
          find.text(groups ? english.workNewGroup : english.workNewSnippet),
          findsNothing,
        );
        repo.beforeRead = () => throw StateError('/private/path');
        final retry = find.text(english.persistenceRetry).hitTestable();
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.textContaining('/private'), findsNothing);
        expect(retry, findsOneWidget);
        repo.beforeRead = null;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(
          find.text(groups ? 'Sales' : name).hitTestable(),
          findsOneWidget,
        );
        expect(retry, findsNothing);
        expect(repo.writes, isEmpty);
        expect(repo.reads, 2);
      });
    }

    testWidgets('delete and undo stay inside Snippet library at $width', (
      tester,
    ) async {
      await boot(tester, width: width);
      await open(tester);
      await tester.tap(find.byTooltip(english.delete));
      await tester.pumpAndSettle();
      expect(library.state.data.snippets, isEmpty);
      final undo = find.text(english.undo).hitTestable();
      expect(undo, findsOneWidget);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(library.state.data.snippets[name], original);
      expect(find.text(name).hitTestable(), findsOneWidget);
    });

    testWidgets(
      'an edit keeps its draft when the saved snippet changed at $width',
      (tester) async {
        await boot(tester, width: width);
        await open(tester);
        await tester.tap(find.byTooltip(english.editSnippet));
        await tester.pumpAndSettle();
        final body = find.byType(TextField).last;
        await tester.enterText(body, 'my draft');
        library.snippet(name, updated);
        final save = find.widgetWithText(FilledButton, english.save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text(english.snippetChanged), findsOneWidget);
        expect(find.text('my draft'), findsOneWidget);
        expect(library.state.data.snippets[name], updated);
        await tester.enterText(find.byType(TextField).first, 'Mine');
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(library.state.data.snippets[name], updated);
        expect(library.state.data.snippets['Mine']?.text, 'my draft');
      },
    );
  }

  for (final painted in [false, true]) {
    testWidgets(
      'a held delete never removes a newer snippet, painted=$painted',
      (tester) async {
        await boot(tester);
        await open(tester);
        final remove = find.byTooltip(english.delete);
        final press = await tester.startGesture(tester.getCenter(remove));
        library.snippet(name, updated);
        if (painted) await tester.pump(Duration.zero);
        await press.up();
        await tester.pumpAndSettle();
        expect(library.state.data.snippets[name], updated);
        expect(find.text(english.undo), findsNothing);
      },
    );
  }

  testWidgets('an unsaved change is retryable next to an unaffected Undo', (
    tester,
  ) async {
    await boot(tester);
    await open(tester);
    repo.beforeSave = (_) => throw StateError('disk');
    await tester.tap(find.byTooltip(english.delete));
    await tester.pumpAndSettle();
    expect(find.text(english.editorLibraryWrite), findsOneWidget);
    expect(find.text(english.undo).hitTestable(), findsOneWidget);
    repo.beforeSave = null;
    await tester.tap(find.text(english.persistenceRetry).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(english.editorLibraryWrite), findsNothing);
    expect(repo.stored.snippets, isEmpty);
    await tester.tap(find.text(english.undo));
    await tester.pumpAndSettle();
    expect(repo.stored.snippets, initial.snippets);
  });

  testWidgets('an unread library never acknowledges a desktop mutation', (
    tester,
  ) async {
    await boot(tester, unread: true);
    for (final action in ['list', 'save', 'delete', 'group']) {
      final result = await executeDesktopCommand(
        action == 'group' ? AgentCommand.tab : AgentCommand.library,
        {
          'action': action,
          'tab': 'tab',
          'name': name,
          'kind': 'body',
          'text': 'sample',
        },
        () => true,
      );
      expect(
        result['error'],
        action == 'group'
            ? 'Tab groups unavailable'
            : 'Snippet library unavailable',
      );
    }
    expect(repo.writes, isEmpty);
    expect(repo.stored, initial);
  });

  testWidgets('a later desktop save also takes precedence over Undo', (
    tester,
  ) async {
    await boot(tester);
    final remove = executeDesktopCommand(AgentCommand.library, {
      'action': 'delete',
      'name': name,
    }, () => true);
    await tester.pumpAndSettle();
    expect(await remove, {'ok': true});
    library.snippet(name, updated);
    await tester.tap(find.text(english.undo).hitTestable());
    await tester.pumpAndSettle();
    expect(library.state.data.snippets[name], updated);
  });
}
