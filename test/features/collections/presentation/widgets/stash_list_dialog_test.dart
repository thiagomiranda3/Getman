import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/features/collections/presentation/widgets/stash_list_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _MockGitSyncBloc extends MockBloc<GitSyncEvent, GitSyncState>
    implements GitSyncBloc;

class _MockService extends Mock implements BranchService;

void main() {
  const root = '/ws';

  Widget host(GitSyncState state, _MockGitSyncBloc bloc) {
    when(() => bloc.isClosed).thenReturn(false);
    when(() => bloc.state).thenReturn(state);
    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: BlocProvider<GitSyncBloc>.value(
        value: bloc,
        child: const Scaffold(body: StashListBody(root: root)),
      ),
    );
  }

  const selected = StashInfo(
    index: 0,
    oid: 'a',
    message: 'WIP on main: getman',
  );
  const replacement = StashInfo(
    index: 0,
    oid: 'b',
    message: 'WIP on main: getman',
  );
  setUpAll(() {
    registerFallbackValue(selected);
    registerFallbackValue(const LoadBranchStatus(root));
  });

  const withStashes = GitSyncState(
    status: GitSyncStatus.ready,
    branch: BranchStatus(isRepo: true, current: 'main', stashes: [selected]),
  );

  testWidgets('lists stashes', (tester) async {
    final bloc = _MockGitSyncBloc();
    await tester.pumpWidget(host(withStashes, bloc));
    await tester.pumpAndSettle();

    expect(find.textContaining('WIP on main'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('POP dispatches PopStash', (tester) async {
    final bloc = _MockGitSyncBloc();
    await tester.pumpWidget(host(withStashes, bloc));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('stash_pop_0')));
    await tester.pumpAndSettle();

    verify(() => bloc.add(const PopStash(root, selected))).called(1);
  });

  testWidgets('DROP confirms before dispatching DropStash', (tester) async {
    final bloc = _MockGitSyncBloc();
    await tester.pumpWidget(host(withStashes, bloc));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('stash_drop_0')));
    await tester.pumpAndSettle();

    // The confirm dialog is up; nothing dispatched until the user confirms.
    expect(find.text('DROP STASH'), findsOneWidget);
    verifyNever(() => bloc.add(any(that: isA<DropStash>())));

    // Confirm button carries the same 'DROP' label; it is the later one in
    // the tree (the dialog overlay sits above the row button).
    await tester.tap(find.widgetWithText(TextButton, 'DROP').last);
    await tester.pumpAndSettle();

    verify(() => bloc.add(const DropStash(root, selected))).called(1);
  });

  const inserted = GitSyncState(
    status: GitSyncStatus.ready,
    branch: BranchStatus(
      isRepo: true,
      current: 'main',
      stashes: [
        replacement,
        StashInfo(index: 1, oid: 'a', message: 'WIP on main: getman'),
      ],
    ),
  );

  testWidgets('a covered POP cannot act and Escape cancels DROP quietly', (
    tester,
  ) async {
    final bloc = _MockGitSyncBloc();
    await tester.pumpWidget(host(withStashes, bloc));
    final pop = tester.widget<TextButton>(
      find.byKey(const ValueKey('stash_pop_0')),
    );
    await tester.tap(find.byKey(const ValueKey('stash_drop_0')));
    await tester.pumpAndSettle();
    expect(find.text('DROP STASH').hitTestable(), findsOneWidget);
    // A delayed activation must not reach through a newer modal route.
    pop.onPressed!();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('DROP STASH'), findsNothing);
    verifyNever(() => bloc.add(any()));
  });

  testWidgets('DROP never confirms the replacement at the old index', (
    tester,
  ) async {
    final service = _MockService();
    when(() => service.status(root))
        .thenAnswer((_) async => withStashes.branch);
    when(() => service.dropStash(root, any())).thenAnswer((_) async {});
    final bloc = GitSyncBloc(service: service);
    addTearDown(bloc.close);
    bloc.add(const LoadBranchStatus(root));
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: BlocProvider<GitSyncBloc>.value(
          value: bloc,
          child: const Scaffold(body: StashListBody(root: root)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('stash_drop_0')));
    await tester.pumpAndSettle();
    expect(find.text('DROP STASH').hitTestable(), findsOneWidget);
    when(() => service.status(root)).thenAnswer((_) async => inserted.branch);
    bloc.add(const LoadBranchStatus(root));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stash_drop_1')), findsOneWidget);
    expect(bloc.state.branch, inserted.branch);
    await tester.tap(find.widgetWithText(TextButton, 'DROP').last);
    await tester.pumpAndSettle();
    verifyNever(() => service.dropStash(root, any()));
    expect(
      find.text(english.stashSelectionChanged).hitTestable(),
      findsOneWidget,
    );
    expect(bloc.state.reloadToken, 0);

    // An intentional second choice is accepted, and clears the notice.
    await tester.tap(find.byKey(const ValueKey('stash_drop_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'DROP').last);
    await tester.pumpAndSettle();
    verify(() => service.dropStash(root, inserted.branch.stashes.last))
        .called(1);
    expect(bloc.state.status, GitSyncStatus.ready);
    expect(find.text(english.stashSelectionChanged), findsNothing);
  });

  testWidgets('a DROP confirmation cannot outlive the stash dialog', (
    tester,
  ) async {
    final bloc = _MockGitSyncBloc();
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    when(() => bloc.isClosed).thenReturn(false);
    when(() => bloc.state).thenReturn(withStashes);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: BlocProvider<GitSyncBloc>.value(
          value: bloc,
          child: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, open, _) => open
                  ? const StashListBody(root: root)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('stash_drop_0')));
    await tester.pumpAndSettle();
    visible.value = false;
    await tester.pump();
    expect(find.byType(StashListBody), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'DROP').last);
    await tester.pumpAndSettle();
    verifyNever(() => bloc.add(any(that: isA<DropStash>())));
  });

  for (final locale in [const Locale('pt'), const Locale('es')]) {
    testWidgets('the stale warning leaves both actions reachable in $locale', (
      tester,
    ) async {
      final bloc = _MockGitSyncBloc();
      when(() => bloc.state)
          .thenReturn(inserted.copyWith(status: GitSyncStatus.stashChanged));
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: BlocProvider<GitSyncBloc>.value(
            value: bloc,
            child: const Scaffold(body: StashListBody(root: root)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final labels = lookupAppLocalizations(locale);
      expect(
        find.text(labels.stashSelectionChanged).hitTestable(),
        findsOneWidget,
      );
      expect(find.text(labels.popStash).hitTestable(), findsNWidgets(2));
      expect(find.text(labels.drop).hitTestable(), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('POP released after insertion cannot target another row', (
    tester,
  ) async {
    final bloc = _MockGitSyncBloc();
    final changes = StreamController<GitSyncState>.broadcast();
    addTearDown(changes.close);
    final widget = host(withStashes, bloc);
    whenListen(bloc, changes.stream, initialState: withStashes);
    await tester.pumpWidget(widget);
    final press = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('stash_pop_0'))),
    );
    await tester.pump();
    changes.add(inserted);
    await tester.pumpAndSettle();
    expect(bloc.state, inserted);
    await press.up();
    await tester.pumpAndSettle();
    verifyNever(() => bloc.add(any(that: isA<PopStash>())));
    await tester.tap(find.byKey(const ValueKey('stash_pop_0')));
    verify(() => bloc.add(const PopStash(root, replacement))).called(1);
  });

  testWidgets('a replacement with the same subject cannot inherit focus', (
    tester,
  ) async {
    final bloc = _MockGitSyncBloc();
    final changes = StreamController<GitSyncState>.broadcast(sync: true);
    addTearDown(changes.close);
    final widget = host(withStashes, bloc);
    whenListen(bloc, changes.stream, initialState: withStashes);
    await tester.pumpWidget(widget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    expect(
      focus?.context?.findAncestorWidgetOfExactType<TextButton>()?.key,
      const ValueKey('stash_pop_0'),
    );
    changes.add(
      const GitSyncState(
        status: GitSyncStatus.ready,
        branch: BranchStatus(
          isRepo: true,
          current: 'main',
          stashes: [replacement],
        ),
      ),
    );
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(same(focus)));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verifyNever(() => bloc.add(any()));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verify(() => bloc.add(const PopStash(root, replacement))).called(1);
  });

  testWidgets('actions are disabled while an op is in flight', (tester) async {
    final bloc = _MockGitSyncBloc();
    await tester.pumpWidget(
      host(
        const GitSyncState(
          status: GitSyncStatus.busy,
          branch: BranchStatus(
            isRepo: true,
            current: 'main',
            stashes: [selected],
          ),
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    final pop = tester.widget<TextButton>(
      find.byKey(const ValueKey('stash_pop_0')),
    );
    final drop = tester.widget<TextButton>(
      find.byKey(const ValueKey('stash_drop_0')),
    );
    expect(pop.onPressed, isNull);
    expect(drop.onPressed, isNull);

    // Tapping a disabled button dispatches nothing.
    await tester.tap(find.byKey(const ValueKey('stash_pop_0')));
    await tester.pumpAndSettle();
    verifyNever(() => bloc.add(any(that: isA<PopStash>())));
  });

  testWidgets('empty state tells the user there is nothing stashed', (
    tester,
  ) async {
    final bloc = _MockGitSyncBloc();
    await tester.pumpWidget(
      host(
        const GitSyncState(
          status: GitSyncStatus.ready,
          branch: BranchStatus(isRepo: true, current: 'main'),
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No stashes.'), findsOneWidget);
  });
}
