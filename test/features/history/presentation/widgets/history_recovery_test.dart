// Drive HistoryList through the real bloc so acknowledgements, worker
// failures and concurrent stream emissions happen in independent frames.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/widgets/history_list.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements HistoryRepository;

// Deliver the asynchronous watch and bloc events, then paint exactly once.
Future<void> _frame(WidgetTester tester) async {
  await tester.idle();
  await tester.pump();
}

void main() {
  const first = HttpRequestConfigEntity(id: 'a', url: 'https://a.example');
  const newer = HttpRequestConfigEntity(id: 'b', url: 'https://b.example');
  final clear = find.byKey(const ValueKey('history_clear_all'));
  final delete = find.byKey(const ValueKey('history_delete_a'));
  final retry = find.byKey(const ValueKey('history_retry'));
  final search = find.byKey(const ValueKey('history_search_field'));
  late _Repository repo;
  late StreamController<List<HttpRequestConfigEntity>> snapshots;
  late HistoryBloc bloc;
  late ValueNotifier<bool> mounted;

  void setupHistory() {
    repo = _Repository();
    snapshots = StreamController<List<HttpRequestConfigEntity>>.broadcast();
    when(repo.watchHistory).thenAnswer((_) => snapshots.stream);
    bloc = HistoryBloc(
      watchHistoryUseCase: WatchHistoryUseCase(repo),
      deleteHistoryEntryUseCase: DeleteHistoryEntryUseCase(repo),
      clearHistoryUseCase: ClearHistoryUseCase(repo),
      restoreHistoryEntriesUseCase: RestoreHistoryEntriesUseCase(repo),
    );
    mounted = ValueNotifier(true);
  }

  tearDown(() async {
    mounted.dispose();
    await bloc.close();
    await snapshots.close();
  });

  Future<void> boot(WidgetTester tester, {String language = 'en'}) async {
    setupHistory();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          kClassicThemeId,
          Brightness.light,
          isCompact: false,
        ),
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: ValueListenableBuilder(
              valueListenable: mounted,
              builder: (context, visible, _) => visible
                  ? const SizedBox(width: 200, child: HistoryList())
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await _frame(tester);
  }

  testWidgets('an unconfirmed first write replaces the misleading empty hint', (
    tester,
  ) async {
    await boot(tester, language: 'pt');
    bloc.add(const HistoryWriteFailed());
    await _frame(tester);
    snapshots.add(const []);
    await _frame(tester);
    const message =
        'Algumas requisições recentes podem não aparecer no histórico.';
    expect(find.text(message), findsOneWidget);
    expect(find.text('Nenhuma requisição no histórico'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(retry, findsNothing);
    expect(find.byTooltip('Dispensar aviso'), findsOneWidget);
    await tester.tap(find.byTooltip('Dispensar aviso'));
    await _frame(tester);
    expect(find.text(message), findsNothing);
    expect(find.text('Nenhuma requisição no histórico'), findsOneWidget);
    verifyNever(() => repo.clearHistory());
  });

  testWidgets('writes, watch failure and acknowledgement stay independent', (
    tester,
  ) async {
    await boot(tester);
    snapshots.add([newer, first]);
    await _frame(tester);
    await tester.enterText(search, 'a.example');
    await tester.pump(const Duration(milliseconds: 300));
    bloc
      ..add(const HistoryWriteFailed())
      ..add(const HistoryWriteFailed());
    await _frame(tester);
    expect(find.text(english.historyWriteUnconfirmed), findsOneWidget);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(find.text(newer.url), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(delete, findsOneWidget);
    snapshots.addError(StateError('sensitive storage diagnostic'));
    await _frame(tester);
    expect(find.text(english.historyWatchFailed), findsOneWidget);
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.text(english.historyWriteUnconfirmed), findsNothing);
    snapshots.add([newer, first]);
    await _frame(tester);
    expect(find.text(english.historyWriteUnconfirmed), findsOneWidget);
    mounted.value = false;
    await _frame(tester);
    mounted.value = true;
    await _frame(tester);
    expect(find.text(english.historyWriteUnconfirmed), findsOneWidget);
    await tester.tap(find.byTooltip(english.historyDismissNotice));
    await _frame(tester);
    expect(bloc.state.writeUnconfirmed, isFalse);
    expect(bloc.state.history, [newer, first]);
    verifyNever(() => repo.addToHistory(first, 100));
    verifyNever(() => repo.clearHistory());
  });

  testWidgets('failed initial load offers a localized retry in a narrow pane', (
    tester,
  ) async {
    await boot(tester, language: 'pt');
    snapshots.addError(StateError('private path'));
    await _frame(tester);
    expect(
      find.text('Não foi possível atualizar o histórico.'),
      findsOneWidget,
    );
    expect(find.text('Tentar novamente').hitTestable(), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(retry);
    await _frame(tester);
    expect(bloc.state.isLoading, isTrue);
    expect(snapshots.hasListener, isTrue);
    snapshots.add([first]);
    await _frame(tester);
    expect(bloc.state.history, [first]);
    expect(bloc.state.watchFailed, isFalse);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(retry, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a watch interruption keeps search and cached rows available', (
    tester,
  ) async {
    await boot(tester, language: 'es');
    snapshots.add([newer, first]);
    await _frame(tester);
    await tester.enterText(search, 'a.example');
    await tester.pump(const Duration(milliseconds: 300));
    snapshots.addError(StateError('private path'));
    await _frame(tester);
    expect(find.text('No se pudo actualizar el historial.'), findsOneWidget);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(find.text(newer.url), findsNothing);
    expect(tester.widget<TextButton>(clear).onPressed, isNull);
    expect(delete, findsNothing);
    snapshots.add([newer, first]);
    await _frame(tester);
    expect(retry, findsNothing);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(find.text(newer.url), findsNothing);
    expect(delete.hitTestable(), findsOneWidget);
  });

  testWidgets('failed delete brings the row back without a false Undo', (
    tester,
  ) async {
    await boot(tester);
    final pending = Completer<void>();
    when(() => repo.deleteHistoryEntry(first.id))
        .thenAnswer((_) => pending.future);
    snapshots.add([first]);
    await _frame(tester);
    await tester.tap(delete);
    await _frame(tester);
    expect(find.text(first.url), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    snapshots.add([newer, first]);
    await _frame(tester);
    expect(find.text(newer.url).hitTestable(), findsOneWidget);
    expect(find.text(first.url), findsNothing);
    pending.completeError(StateError('private path'));
    await _frame(tester);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(find.text(newer.url).hitTestable(), findsOneWidget);
    expect(find.text('Could not delete this entry.'), findsOneWidget);
    expect(find.text('History entry deleted'), findsNothing);
    expect(find.text('UNDO'), findsNothing);
    expect(find.textContaining('private'), findsNothing);
  });

  testWidgets('a delayed history removal cannot replace a newer Undo', (
    tester,
  ) async {
    await boot(tester);
    final pending = Completer<void>();
    when(() => repo.deleteHistoryEntry(first.id))
        .thenAnswer((_) => pending.future);
    snapshots.add([first]);
    await _frame(tester);
    await tester.tap(delete);
    await _frame(tester);

    var undone = 0;
    showAppSnackBar(
      tester.element(search),
      'Second deletion',
      actionLabel: english.undo,
      duration: const Duration(seconds: 5),
      onAction: () => undone++,
    );
    await tester.pumpAndSettle();
    pending.complete();
    await _frame(tester);
    expect(find.text('Second deletion').hitTestable(), findsOneWidget);
    await tester.tap(find.text(english.undo));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.byType(SnackBar), findsNothing);
    verifyNever(() => repo.restoreHistoryEntries([first]));
  });

  for (final lateFailure in [true, false]) {
    testWidgets('Retry and a newer Undo both act on the right removal '
        '(late failure: $lateFailure)', (tester) async {
      await boot(tester);
      final pending = Completer<void>();
      when(() => repo.deleteHistoryEntry(first.id)).thenAnswer((_) async {});
      when(() => repo.deleteHistoryEntry(newer.id)).thenAnswer((_) async {});
      when(() => repo.restoreHistoryEntries([first]))
          .thenAnswer((_) => pending.future);
      when(() => repo.restoreHistoryEntries([newer])).thenAnswer((_) async {});
      snapshots.add([newer, first]);
      await _frame(tester);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.undo));
      await tester.pumpAndSettle();

      void fail() => pending.completeError(StateError('private'));
      if (!lateFailure) {
        fail();
        await tester.pumpAndSettle();
        expect(
          find.text(english.persistenceRetry).hitTestable(),
          findsOneWidget,
        );
      }
      await tester.tap(find.byKey(const ValueKey('history_delete_b')));
      await tester.pumpAndSettle();
      if (lateFailure) {
        fail();
        await _frame(tester);
      }
      expect(find.text(english.undo).hitTestable(), findsOneWidget);
      await tester.tap(find.text(english.undo));
      await tester.pumpAndSettle();
      verify(() => repo.restoreHistoryEntries([newer])).called(1);
      expect(find.text(english.persistenceRetry).hitTestable(), findsOneWidget);
      when(() => repo.restoreHistoryEntries([first])).thenAnswer((_) async {});
      await tester.tap(find.text(english.persistenceRetry));
      await tester.pumpAndSettle();
      verify(() => repo.restoreHistoryEntries([first])).called(2);
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  testWidgets('confirm cannot clear an interrupted history watch', (
    tester,
  ) async {
    await boot(tester);
    snapshots.add([first]);
    await _frame(tester);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    snapshots.addError(StateError('private path'));
    await _frame(tester);
    await tester.tap(find.text('CLEAR'));
    await tester.pumpAndSettle();
    verifyNever(() => repo.clearHistory(ids: {first.id}));
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(retry.hitTestable(), findsOneWidget);
  });

  testWidgets('failed clear keeps the entries present at confirmation', (
    tester,
  ) async {
    await boot(tester);
    final pending = Completer<void>();
    when(() => repo.clearHistory(ids: {'a', 'b'}))
        .thenAnswer((_) => pending.future);
    snapshots.add([first]);
    await _frame(tester);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    snapshots.add([newer, first]);
    await _frame(tester);
    await tester.tap(find.text('CLEAR'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    pending.completeError(StateError('private path'));
    await _frame(tester);
    expect(find.text('Could not clear history.'), findsOneWidget);
    expect(find.text('History cleared'), findsNothing);
    expect(find.text('UNDO'), findsNothing);
    expect(find.text(first.url).hitTestable(), findsOneWidget);
    expect(find.text(newer.url).hitTestable(), findsOneWidget);
  });

  testWidgets(
    'undo survives leaving History and a failed restore is retryable',
    (tester) async {
      await boot(tester);
      final pending = Completer<void>();
      when(() => repo.deleteHistoryEntry(first.id))
          .thenAnswer((_) => pending.future);
      when(() => repo.restoreHistoryEntries([first]))
          .thenThrow(StateError('private path'));
      snapshots.add([first]);
      await _frame(tester);
      await tester.tap(delete);
      await _frame(tester);
      mounted.value = false;
      await _frame(tester);
      pending.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('UNDO'));
      // A failed action can show its own retry immediately, with just one
      // entrance animation. Do not wait for an already-consumed Undo.
      await _frame(tester);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(
        find.text('Could not restore history.').hitTestable(),
        findsOneWidget,
      );
      expect(find.textContaining('private'), findsNothing);
      snapshots.add([newer]);
      await _frame(tester);
      when(() => repo.restoreHistoryEntries([first])).thenAnswer((_) async {
        snapshots.add([newer, first]);
      });
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      mounted.value = true;
      await _frame(tester);
      expect(find.text(newer.url).hitTestable(), findsOneWidget);
      expect(find.text(first.url).hitTestable(), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      verify(() => repo.restoreHistoryEntries([first])).called(2);
    },
  );
}
