import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/pull_request.dart';
import 'package:getman/features/collections/domain/pull_request_service.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_event.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_state.dart';
import 'package:getman/features/collections/presentation/widgets/pull_requests_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _MockPrBloc extends MockBloc<PullRequestsEvent, PullRequestsState>
    implements PullRequestsBloc;

class _MockGitBloc extends MockBloc<GitSyncEvent, GitSyncState>
    implements GitSyncBloc;

class _FakePrEvent extends Fake implements PullRequestsEvent;

class _PrService extends Fake implements PullRequestService {
  final creates = <CreatePullRequest>[];
  final pending = <Completer<PullRequestRef>>[];
  int lists = 0;
  bool failRefresh = false;
  Completer<void>? refresh;

  @override
  Future<GhAvailability> availability(String root) async =>
      GhAvailability.available;

  @override
  Future<List<PullRequestEntity>> list(String root) async {
    if (++lists > 1 && failRefresh) throw Exception('could not refresh');
    if (lists > 1) await refresh?.future;
    return const [];
  }

  @override
  Future<String?> defaultBase(String root) async => 'main';

  @override
  Future<PullRequestRef> create(
    String root, {
    required String base,
    required String title,
    required String body,
    required bool draft,
  }) {
    creates.add(
      CreatePullRequest(
        root,
        base: base,
        title: title,
        body: body,
        draft: draft,
      ),
    );
    final response = Completer<PullRequestRef>();
    pending.add(response);
    return response.future;
  }
}

CreatePullRequest _sentBy(_MockPrBloc bloc) {
  final request =
      verify(() => bloc.add(captureAny(that: isA<CreatePullRequest>())))
              .captured
              .single
          as CreatePullRequest;
  expect(request.canStart?.call(), isTrue);
  expect(request.completion, isNotNull);
  return CreatePullRequest(
    request.root,
    base: request.base,
    title: request.title,
    body: request.body,
    draft: request.draft,
  );
}

const _opened = PullRequestRef(number: 77, url: 'u/pull/77');
const _connected = GitSyncState(
  root: '/ws',
  connection: 1,
  branch: BranchStatus(isRepo: true, current: 'feature', branches: ['main']),
);

Finder _form(String name) => find.byKey(ValueKey('pr_form_$name'));

TextEditingController _field(WidgetTester tester, String name) =>
    tester.widget<TextField>(_form(name)).controller!;

Future<void> _transition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

const _pr = PullRequestEntity(
  number: 77,
  title: 'feat: y',
  state: PrState.open,
  url: 'https://github.com/o/r/pull/77',
  isDraft: false,
  checks: PrChecks.passing,
);

void main() {
  const root = '/ws';

  setUpAll(() => registerFallbackValue(_FakePrEvent()));

  _MockGitBloc defaultGit() {
    final git = _MockGitBloc();
    when(() => git.state).thenReturn(const GitSyncState());
    return git;
  }

  Widget host(
    PullRequestsBloc prBloc, {
    _MockGitBloc? gitBloc,
    Locale? locale,
    String path = root,
  }) {
    // Use the caller's pre-stubbed git bloc as-is (stubbing here would clobber
    // the branches a test set up); synthesize a default only when none given.
    final git = gitBloc ?? defaultGit();
    when(() => git.isClosed).thenReturn(false);
    if (prBloc is _MockPrBloc) when(() => prBloc.isClosed).thenReturn(false);
    return MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<PullRequestsBloc>.value(value: prBloc),
            BlocProvider<GitSyncBloc>.value(value: git),
          ],
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => PullRequestsDialog.show(context, root: path),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  group('Create PR draft', () {
    late _PrService service;
    late PullRequestsBloc bloc;
    late _MockGitBloc git;

    void draftTest(String description, WidgetTesterCallback body) {
      testWidgets(description, (tester) async {
        service = _PrService();
        bloc = PullRequestsBloc(service: service);
        git = _MockGitBloc();
        when(() => git.state).thenReturn(_connected);
        addTearDown(bloc.close);
        try {
          await body(tester);
        } finally {
          await tester.pump();
          if (service.refresh case final refresh?) {
            if (!refresh.isCompleted) refresh.complete();
          }
          for (final pending in service.pending) {
            if (!pending.isCompleted) pending.complete(_opened);
          }
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      });
    }

    Future<void> openForm(WidgetTester tester, {Locale? locale}) async {
      await tester.pumpWidget(host(bloc, gitBloc: git, locale: locale));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pr_create')));
      await tester.pumpAndSettle();
      expect(_field(tester, 'base').text, 'main');
    }

    draftTest('failure retains all fields and selection for a single retry', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('base'), ' next ');
      await tester.enterText(_form('title'), ' Ajuste ');
      await tester.tap(_form('draft'));
      const body = 'Um texto\n  保留 nomes  ';
      await tester.enterText(_form('body'), body);
      const selection = TextSelection(baseOffset: body.length, extentOffset: 3);
      _field(tester, 'body').selection = selection;
      await tester.pumpAndSettle();

      final submit = tester.widget<FilledButton>(_form('submit')).onPressed!;
      await tester.tap(_form('submit'));
      submit();
      await _transition(tester);
      expect(_form('submit'), findsOneWidget);
      expect(tester.widget<FilledButton>(_form('submit')).onPressed, isNull);
      expect(tester.widget<TextField>(_form('body')).readOnly, isTrue);
      expect(tester.widget<SwitchListTile>(_form('draft')).onChanged, isNull);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'CANCEL'))
            .onPressed,
        isNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.binding.handlePopRoute();
      await tester.tapAt(const Offset(8, 8));
      await _transition(tester);
      expect(find.text('DISCARD'), findsNothing);
      expect(_form('submit'), findsOneWidget);
      expect(service.creates, [
        const CreatePullRequest(
          root,
          base: 'next',
          title: 'Ajuste',
          body: body,
          draft: true,
        ),
      ]);

      service.pending.single.completeError(Exception('base unavailable'));
      await tester.pumpAndSettle();
      expect(find.textContaining('base unavailable'), findsOneWidget);
      expect(find.byKey(const ValueKey('pr_error_dialog')), findsNothing);
      expect(_field(tester, 'base').text, ' next ');
      expect(_field(tester, 'title').text, ' Ajuste ');
      expect(_field(tester, 'body').text, body);
      expect(_field(tester, 'body').selection, selection);
      expect(tester.widget<SwitchListTile>(_form('draft')).value, isTrue);
      verifyNever(() => git.add(const LoadBranchStatus(root)));

      service.failRefresh = true;
      await tester.enterText(_form('base'), 'stable');
      await tester.pumpAndSettle();
      await tester.tap(_form('submit'));
      await _transition(tester);
      expect(find.textContaining('base unavailable'), findsNothing);
      expect(service.creates, hasLength(2));
      expect(
        service.creates.last,
        const CreatePullRequest(
          root,
          base: 'stable',
          title: 'Ajuste',
          body: body,
          draft: true,
        ),
      );
      service.pending.last.complete(_opened);
      await tester.pumpAndSettle();
      expect(_form('title'), findsNothing);
      expect(find.text('DISCARD'), findsNothing);
      expect(find.textContaining('could not refresh'), findsNothing);
      expect(find.text('PR #77 opened.'), findsOneWidget);
      verify(() => git.add(const LoadBranchStatus(root))).called(1);
    });

    draftTest('implicit exit confirms changes, cancel is explicit', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('body'), 'preserve this text');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('KEEP EDITING'), findsOneWidget);
      await tester.tap(find.text('KEEP EDITING'));
      await tester.pumpAndSettle();
      expect(_field(tester, 'body').text, 'preserve this text');
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.text('DISCARD'), findsOneWidget);
      await tester.tap(find.text('KEEP EDITING'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(find.text('DISCARD'), findsNothing);
      expect(_form('body'), findsNothing);
      expect(find.byKey(const ValueKey('pr_create')), findsOneWidget);
      expect(service.creates, isEmpty);
    });

    draftTest('phone back guards the draft checkbox alone', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 750);
      addTearDown(tester.view.reset);
      await openForm(tester);
      await tester.tap(_form('draft'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('KEEP EDITING'));
      await tester.pumpAndSettle();
      expect(_form('title'), findsOneWidget);
      await tester.tap(find.byTooltip('BACK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DISCARD'));
      await tester.pumpAndSettle();
      expect(_form('title'), findsNothing);
      expect(find.byKey(const ValueKey('pr_create')), findsOneWidget);
      expect(service.creates, isEmpty);
    });

    draftTest('returning to the initial form leaves without a prompt', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('base'), 'stable');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('KEEP EDITING'));
      await tester.pumpAndSettle();
      await tester.enterText(_form('base'), 'main');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('DISCARD'), findsNothing);
      expect(_form('base'), findsNothing);
      expect(find.byKey(const ValueKey('pr_create')), findsOneWidget);
    });

    draftTest(
      'late success after reconnect cannot close or submit the form again',
      (tester) async {
        await openForm(tester);
        await tester.enterText(_form('title'), 'submitted');
        await tester.pumpAndSettle();
        await tester.tap(_form('submit'));
        await _transition(tester);
        when(() => git.state).thenReturn(
          const GitSyncState(
            root: root,
            connection: 3,
            branch: BranchStatus(isRepo: true, current: 'feature'),
          ),
        );
        service.pending.single.complete(_opened);
        await tester.pumpAndSettle();
        expect(_field(tester, 'title').text, 'submitted');
        expect(find.text('PR #77 opened.'), findsOneWidget);
        expect(tester.widget<FilledButton>(_form('submit')).onPressed, isNull);
        expect(service.creates, hasLength(1));
        verifyNever(() => git.add(const LoadBranchStatus(root)));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('DISCARD'), findsNothing);
        expect(_form('title'), findsNothing);
      },
    );

    draftTest('an older operation cannot replace a newly opened repository', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('title'), 'previous');
      await tester.pumpAndSettle();
      await tester.tap(_form('submit'));
      await _transition(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      const other = '/other';
      when(() => git.state).thenReturn(
        const GitSyncState(
          root: other,
          connection: 2,
          branch: BranchStatus(isRepo: true, current: 'new'),
        ),
      );
      await tester.pumpWidget(host(bloc, gitBloc: git, path: other));
      await tester.tap(find.text('open'));
      await _transition(tester);
      service.pending.single.complete(_opened);
      await tester.pumpAndSettle();
      expect(bloc.state.root, other);
      expect(bloc.state.lastCreated, isNull);
      expect(find.text('PR #77 opened.'), findsNothing);
      verifyNever(() => git.add(const LoadBranchStatus(root)));
      await tester.tap(find.byKey(const ValueKey('pr_create')));
      await tester.pumpAndSettle();
      expect(_field(tester, 'title').text, isEmpty);
    });

    draftTest('covered success waits for the form before closing once', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('title'), 'submit once');
      await tester.pumpAndSettle();
      await tester.tap(_form('submit'));
      await _transition(tester);
      unawaited(
        showDialog<void>(
          context: tester.element(_form('title')),
          builder: (context) => AlertDialog(
            content: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('cover'),
            ),
          ),
        ),
      );
      await _transition(tester);
      service.pending.single.complete(_opened);
      await tester.pumpAndSettle();
      expect(find.text('cover'), findsOneWidget);
      expect(find.text('PR #77 opened.'), findsNothing);
      await tester.tap(find.text('cover'));
      await tester.pumpAndSettle();
      expect(_form('title'), findsNothing);
      expect(find.byKey(const ValueKey('pr_create')), findsOneWidget);
      expect(find.text('PR #77 opened.'), findsOneWidget);
      expect(find.text('DISCARD'), findsNothing);
      verify(() => git.add(const LoadBranchStatus(root))).called(1);
    });

    draftTest(
      'a different creation cannot close a draft or report its error there',
      (tester) async {
        await openForm(tester);
        await tester.enterText(_form('title'), 'mine');
        await tester.pumpAndSettle();
        const foreign = CreatePullRequest(
          root,
          base: 'stable',
          title: 'another',
          body: '',
          draft: false,
        );
        bloc.add(foreign);
        await _transition(tester);
        service.pending.single.completeError(Exception('other attempt'));
        await tester.pumpAndSettle();
        expect(find.textContaining('other attempt'), findsNothing);
        expect(_field(tester, 'title').text, 'mine');
        bloc.add(foreign);
        await _transition(tester);
        service.pending.last.complete(_opened);
        await tester.pumpAndSettle();
        expect(_field(tester, 'title').text, 'mine');
        expect(find.text('PR #77 opened.'), findsNothing);
        verifyNever(() => git.add(const LoadBranchStatus(root)));
      },
    );

    draftTest(
      'creation is acknowledged even while the list refresh is pending',
      (tester) async {
        await openForm(tester);
        await tester.enterText(_form('title'), 'new PR');
        await tester.pumpAndSettle();
        await tester.tap(_form('submit'));
        await _transition(tester);
        final refresh = service.refresh = Completer<void>();
        service.pending.single.complete(_opened);
        await _transition(tester);
        await _transition(tester);
        expect(service.lists, 2);
        expect(_form('submit'), findsNothing);
        expect(find.text('PR #77 opened.'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('pr_create')))
              .onPressed,
          isNull,
        );
        refresh.complete();
        await tester.pumpAndSettle();
        verify(() => git.add(const LoadBranchStatus(root))).called(1);
      },
    );

    draftTest('one more edit in the input frame cancels the stale press', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('title'), 'first');
      await tester.pumpAndSettle();
      tester.widget<FilledButton>(_form('submit')).onPressed!();
      _field(tester, 'title').text = 'keep this instead';
      await _transition(tester);
      expect(service.creates, isEmpty);
      expect(_field(tester, 'title').text, 'keep this instead');
      expect(find.textContaining('draft changed'), findsOneWidget);
      expect(tester.widget<FilledButton>(_form('submit')).onPressed, isNotNull);
    });

    for (final language in ['pt', 'es']) {
      draftTest(
        '$language keeps the failed selection after resizing above a keyboard',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(1100, 740);
          addTearDown(tester.view.reset);
          await openForm(tester, locale: Locale(language));
          await tester.enterText(_form('title'), 'Título');
          await tester.enterText(_form('body'), 'texto livre');
          const selection = TextSelection(baseOffset: 2, extentOffset: 7);
          _field(tester, 'body').selection = selection;
          await tester.pumpAndSettle();
          await tester.tap(_form('submit'));
          await _transition(tester);
          tester.view
            ..physicalSize = const Size(350, 590)
            ..viewInsets = const FakeViewPadding(bottom: 270);
          await _transition(tester);
          expect(
            find.text(language == 'pt' ? 'CRIANDO…' : 'CREANDO…'),
            findsOneWidget,
          );
          expect(
            find
                .byTooltip(language == 'pt' ? 'VOLTAR' : 'VOLVER')
                .hitTestable(),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await _transition(tester);
          final cause = 'failure ${'details ' * 100}';
          service.pending.single.completeError(Exception(cause));
          await tester.pumpAndSettle();
          expect(find.textContaining('failure details'), findsOneWidget);
          expect(_field(tester, 'body').selection, selection);
          expect(_form('submit').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          tester.view
            ..physicalSize = const Size(1100, 740)
            ..resetViewInsets();
          await tester.pumpAndSettle();
          expect(_field(tester, 'body').selection, selection);
          expect(_field(tester, 'title').text, 'Título');
        },
      );
    }

    draftTest('a branch switch before the next frame blocks creation', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(_form('title'), 'do not send');
      await tester.pumpAndSettle();
      when(() => git.state).thenReturn(
        _connected.copyWith(
          branch: const BranchStatus(isRepo: true, current: 'another'),
        ),
      );
      await tester.tap(_form('submit'));
      await _transition(tester);
      expect(service.creates, isEmpty);
      expect(_field(tester, 'title').text, 'do not send');
    });
  });

  testWidgets('notInstalled shows the install prompt', (tester) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state).thenReturn(
      const PullRequestsState(
        status: PrStatus.ready,
        availability: GhAvailability.notInstalled,
      ),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.textContaining('gh'), findsWidgets);
    expect(find.text('INSTALL GH'), findsOneWidget);
  });

  testWidgets('notAuthenticated shows the gh auth hint', (tester) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state).thenReturn(
      const PullRequestsState(
        status: PrStatus.ready,
        availability: GhAvailability.notAuthenticated,
      ),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('gh auth login'), findsOneWidget);
  });

  testWidgets('a ready list renders a PR row and the create button', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state).thenReturn(
      const PullRequestsState(
        status: PrStatus.ready,
        prs: [
          PullRequestEntity(
            number: 42,
            title: 'feat: thing',
            state: PrState.open,
            url: 'https://github.com/o/r/pull/42',
            isDraft: false,
            checks: PrChecks.passing,
          ),
        ],
      ),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.textContaining('42'), findsWidgets);
    expect(find.text('feat: thing'), findsOneWidget);
    expect(find.text('CREATE PULL REQUEST…'), findsOneWidget);
  });

  testWidgets('empty ready list shows the empty message', (tester) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state)
        .thenReturn(const PullRequestsState(status: PrStatus.ready));
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('No open pull requests.'), findsOneWidget);
  });

  testWidgets('opening the dialog dispatches LoadPullRequests', (tester) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state)
        .thenReturn(const PullRequestsState(status: PrStatus.ready));
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    verify(() => bloc.add(const LoadPullRequests(root))).called(1);
  });

  testWidgets('the create form dispatches CreatePullRequest', (tester) async {
    final bloc = _MockPrBloc();
    final git = _MockGitBloc();
    when(() => git.state).thenReturn(
      const GitSyncState(
        branch: BranchStatus(
          isRepo: true,
          current: 'feat/x',
          branches: ['feat/x', 'main'],
        ),
      ),
    );
    when(() => bloc.state)
        .thenReturn(const PullRequestsState(status: PrStatus.ready));
    await tester.pumpWidget(host(bloc, gitBloc: git));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('CREATE PULL REQUEST…'));
    await tester.pumpAndSettle();

    // Base is prefilled from the known branches ('main'); enter a title so the
    // submit enables.
    await tester.enterText(
      find.byKey(const ValueKey('pr_form_title')),
      'my pr',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pr_form_submit')));
    await tester.pumpAndSettle();

    expect(
      _sentBy(bloc),
      const CreatePullRequest(
        root,
        base: 'main',
        title: 'my pr',
        body: '',
        draft: false,
      ),
    );
  });

  testWidgets('the create form prefers state.defaultBase over the heuristic', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    final git = _MockGitBloc();
    // Branches contain 'main' — the heuristic would pick it — but the repo's
    // real default base is 'develop', which must win.
    when(() => git.state).thenReturn(
      const GitSyncState(
        branch: BranchStatus(isRepo: true, current: 'x', branches: ['main']),
      ),
    );
    when(() => bloc.state).thenReturn(
      const PullRequestsState(status: PrStatus.ready, defaultBase: 'develop'),
    );
    await tester.pumpWidget(host(bloc, gitBloc: git));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CREATE PULL REQUEST…'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('pr_form_title')), 't');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pr_form_submit')));
    await tester.pumpAndSettle();

    expect(
      _sentBy(bloc),
      const CreatePullRequest(
        root,
        base: 'develop',
        title: 't',
        body: '',
        draft: false,
      ),
    );
  });

  testWidgets('the draft toggle sends draft:true with the body', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    final git = _MockGitBloc();
    when(() => git.state).thenReturn(
      const GitSyncState(
        branch: BranchStatus(isRepo: true, current: 'x', branches: ['main']),
      ),
    );
    when(() => bloc.state)
        .thenReturn(const PullRequestsState(status: PrStatus.ready));
    await tester.pumpWidget(host(bloc, gitBloc: git));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CREATE PULL REQUEST…'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('pr_form_title')), 't');
    await tester.enterText(find.byKey(const ValueKey('pr_form_body')), 'desc');
    await tester.tap(find.byKey(const ValueKey('pr_form_draft')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pr_form_submit')));
    await tester.pumpAndSettle();

    expect(
      _sentBy(bloc),
      const CreatePullRequest(
        root,
        base: 'main',
        title: 't',
        body: 'desc',
        draft: true,
      ),
    );
  });

  testWidgets('a created PR nudges the chip once — not again on refresh', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    final git = _MockGitBloc();
    when(() => git.state).thenReturn(const GitSyncState());
    // Emit into a controller AFTER the dialog subscribes, so no state is lost.
    final controller = StreamController<PullRequestsState>();
    whenListen(
      bloc,
      controller.stream,
      initialState: const PullRequestsState(status: PrStatus.ready),
    );
    await tester.pumpWidget(host(bloc, gitBloc: git));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // First: the create resolves (lastCreated set). Then: a plain refresh with
    // the SAME lastCreated (list now carries the PR). The nudge must fire once.
    controller.add(
      const PullRequestsState(
        status: PrStatus.ready,
        lastCreated: PullRequestRef(number: 77, url: 'u/pull/77'),
      ),
    );
    await tester.pump();
    controller.add(
      const PullRequestsState(
        status: PrStatus.ready,
        prs: [_pr],
        lastCreated: PullRequestRef(number: 77, url: 'u/pull/77'),
      ),
    );
    await tester.pump();

    verify(() => git.add(const LoadBranchStatus(root))).called(1);
    await controller.close();
  });

  testWidgets('an error state shows the GIT ERROR dialog', (tester) async {
    final bloc = _MockPrBloc();
    final controller = StreamController<PullRequestsState>();
    whenListen(
      bloc,
      controller.stream,
      initialState: const PullRequestsState(status: PrStatus.ready),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    controller.add(
      const PullRequestsState(status: PrStatus.error, errorMessage: 'boom'),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pr_error_dialog')), findsOneWidget);
    expect(find.text('boom'), findsOneWidget);
    await controller.close();
  });

  testWidgets('a busy state disables the actions and shows a spinner', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state)
        .thenReturn(const PullRequestsState(status: PrStatus.creating));
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    // A spinner animates forever — pump past the dialog-open transition only,
    // never pumpAndSettle (it would time out on the CircularProgressIndicator).
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final refresh = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('pr_refresh')),
    );
    final create = tester.widget<FilledButton>(
      find.byKey(const ValueKey('pr_create')),
    );
    expect(refresh.onPressed, isNull);
    expect(create.onPressed, isNull);
  });

  testWidgets('a draft PR shows the DRAFT tag and per-status check glyphs', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state).thenReturn(
      const PullRequestsState(
        status: PrStatus.ready,
        prs: [
          PullRequestEntity(
            number: 1,
            title: 'draft one',
            state: PrState.open,
            url: 'u/1',
            isDraft: true,
            checks: PrChecks.failing,
          ),
          PullRequestEntity(
            number: 2,
            title: 'pending one',
            state: PrState.open,
            url: 'u/2',
            isDraft: false,
            checks: PrChecks.pending,
          ),
          PullRequestEntity(
            number: 3,
            title: 'no checks',
            state: PrState.open,
            url: 'u/3',
            isDraft: false,
            checks: PrChecks.none,
          ),
        ],
      ),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('DRAFT'), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsOneWidget); // failing
    expect(find.byIcon(Icons.schedule), findsOneWidget); // pending
    expect(find.byIcon(Icons.remove), findsOneWidget); // none
  });

  testWidgets('REFRESH re-dispatches LoadPullRequests', (tester) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state)
        .thenReturn(const PullRequestsState(status: PrStatus.ready));
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('pr_refresh')));
    // Once from initState, once from the button.
    verify(() => bloc.add(const LoadPullRequests(root))).called(2);
  });

  testWidgets('the auth prompt REFRESH re-checks gh availability', (
    tester,
  ) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state).thenReturn(
      const PullRequestsState(
        status: PrStatus.ready,
        availability: GhAvailability.notAuthenticated,
      ),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('REFRESH'));
    verify(() => bloc.add(const LoadPullRequests(root))).called(2);
  });

  testWidgets(
    'tapping a PR row that cannot open the browser shows a snackbar',
    (tester) async {
      // The mocked url_launcher channel reports "not launched", so openUrl
      // resolves to false and the row surfaces its snackbar — the failure
      // branch.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (_) async => false,
      );
      final bloc = _MockPrBloc();
      when(
        () => bloc.state,
      ).thenReturn(const PullRequestsState(status: PrStatus.ready, prs: [_pr]));
      await tester.pumpWidget(host(bloc));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('pr_row_77')));
      await tester.pumpAndSettle();

      expect(find.text('Could not open the PR url.'), findsOneWidget);
    },
  );

  testWidgets('INSTALL GH survives a missing browser handler', (tester) async {
    final bloc = _MockPrBloc();
    when(() => bloc.state).thenReturn(
      const PullRequestsState(
        status: PrStatus.ready,
        availability: GhAvailability.notInstalled,
      ),
    );
    await tester.pumpWidget(host(bloc));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('pr_install_gh')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
