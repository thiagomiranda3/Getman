// Exercise Clear with the real dialog stack and copy-on-write journal.
// Only the tab selection and the in-memory box are synthetic.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/tabs/data/repositories/request_journal_impl.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_time_machine.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _Box extends Fake implements Box<dynamic> {
  final rows = <dynamic, dynamic>{};
  int deletes = 0;
  bool failDelete = false;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => rows[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async => rows[key] = value;

  @override
  Future<void> delete(dynamic key) async {
    deletes++;
    if (failDelete) throw StateError('private path');
    rows.remove(key);
  }
}

class _Journal extends HiveRequestJournal {
  new(super.box);
  Completer<void>? delayNextRead;

  @override
  Future<RevisionSnapshot> revisionSnapshot(String id) async {
    final result = await super.revisionSnapshot(id);
    final gate = delayNextRead;
    delayNextRead = null;
    if (gate != null) await gate.future;
    return result;
  }
}

void main() {
  const first = HttpRequestConfigEntity(id: 'a', url: 'https://a.invalid');
  const other = HttpRequestConfigEntity(id: 'b', url: 'https://b.invalid');
  late _Box box;
  late _Journal journal;
  late HttpRequestConfigEntity? live;

  Future<void> open(
    WidgetTester tester, {
    String locale = 'en',
    int count = 1,
  }) async {
    box = _Box();
    journal = _Journal(box);
    for (var i = 1; i < count; i++) {
      await journal.checkpoint(first, name: 'Entry $i');
    }
    await journal.checkpoint(first, name: 'Original');
    live = first;
    final tabs = _Tabs();
    when(() => tabs.state).thenAnswer(
      (_) => TabsState(
        panels: [
          PanelEntity(
            id: 'panel',
            name: 'Panel',
            tabs: [
              if (live case final config?)
                HttpRequestTabEntity(tabId: 'tab', config: config),
            ],
            activeTabId: 'tab',
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(locale),
        theme: brutalistTheme(Brightness.light),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                showResponsiveDialog<void>(
                  context,
                  builder: (_) => RequestTimeMachine(
                    journal: journal,
                    bloc: tabs,
                    tabId: 'tab',
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Original').hitTestable(), findsOneWidget);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).hitTestable());
    await tester.pumpAndSettle();
  }

  testWidgets('an unseen checkpoint survives Clear and is shown for review', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'CLEAR');
    await journal.checkpoint(first, name: 'New checkpoint');
    await tap(tester, 'DELETE');
    expect(box.deletes, 0);
    expect((await journal.revisions('a')).length, 2);
    expect(find.text('New checkpoint').hitTestable(), findsOneWidget);
    expect(find.text('Original').hitTestable(), findsOneWidget);
    expect(find.text(english.versionsChanged).hitTestable(), findsOneWidget);

    // A second deliberate confirmation applies to the refreshed list.
    await tap(tester, 'CLEAR');
    await tap(tester, 'DELETE');
    expect(box.deletes, 1);
    expect(await journal.revisions('a'), isEmpty);
    expect(find.text(english.emptyVersions).hitTestable(), findsOneWidget);
    expect(find.text(english.versionsChanged), findsNothing);
  });

  testWidgets('a replacement request during confirmation keeps both lists', (
    tester,
  ) async {
    await open(tester);
    await journal.checkpoint(other, name: 'Replacement');
    await tap(tester, 'CLEAR');
    live = other;
    await tap(tester, 'DELETE');
    expect(box.deletes, 0);
    expect((await journal.revisions('a')).single.name, 'Original');
    expect((await journal.revisions('b')).single.name, 'Replacement');
    expect(find.text('Replacement').hitTestable(), findsOneWidget);
  });

  testWidgets('a replacement before Clear reloads without asking to delete', (
    tester,
  ) async {
    await open(tester);
    await journal.checkpoint(other, name: 'Second request');
    live = other;
    await tap(tester, 'CLEAR');
    expect(find.text(english.clearVersions), findsNothing);
    expect(find.text('Second request').hitTestable(), findsOneWidget);
    expect(find.text(english.versionsChanged).hitTestable(), findsOneWidget);
    expect(box.deletes, 0);
  });

  for (final language in ['pt', 'es']) {
    testWidgets(
      'external versions survive equal timestamps and names in $language',
      (tester) async {
        await open(tester, locale: language);
        final s = lookupAppLocalizations(Locale(language));
        await tap(tester, s.clear);
        final entry = box.rows.entries.single;
        final row = (entry.value as List).single as List;
        await box.put(entry.key, [
          [
            row[0],
            row[1],
            HttpRequestConfig.fromEntity(first.copyWith(body: 'external')),
          ],
        ]);
        await tap(tester, s.delete);
        expect(box.deletes, 0);
        expect((await journal.revisions('a')).single.config.body, 'external');
        expect(find.text(s.versionsChanged).hitTestable(), findsOneWidget);
      },
    );
  }

  testWidgets('Clear returns to the warning above a long replacement list', (
    tester,
  ) async {
    await open(tester, count: maxRequestRevisions);
    await tester.scrollUntilVisible(find.text('CLEAR'), 280);
    await tap(tester, 'CLEAR');
    await journal.checkpoint(first, name: 'Latest');
    await tap(tester, 'DELETE');
    expect(find.text(english.versionsChanged).hitTestable(), findsOneWidget);
    expect(find.text('Latest').hitTestable(), findsOneWidget);
    expect(box.deletes, 0);
  });

  testWidgets('Cancel stays silent and an unrelated draft edit permits Clear', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'CLEAR');
    await tap(tester, 'CANCEL');
    expect(find.text(english.versionsChanged), findsNothing);
    expect(box.deletes, 0);

    await tap(tester, 'CLEAR');
    live = first.copyWith(body: 'updated');
    await tap(tester, 'DELETE');
    expect(box.deletes, 1);
    expect(find.text(english.emptyVersions).hitTestable(), findsOneWidget);
    expect(live!.body, 'updated');
  });

  testWidgets('a closing route ignores a late confirmation', (tester) async {
    await open(tester);
    final owner = tester.element(find.byType(RequestTimeMachine));
    await tap(tester, 'CLEAR');
    final submit = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'DELETE'))
        .onPressed!;
    submit();
    Navigator.of(owner).pop();
    await tester.pumpAndSettle();
    expect(find.text('Open').hitTestable(), findsOneWidget);
    expect(box.deletes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing during a stale read leaves the next route alone', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'CLEAR');
    await journal.checkpoint(first, name: 'Latest');
    final gate = journal.delayNextRead = Completer<void>();
    await tap(tester, 'DELETE');
    expect(journal.delayNextRead, isNull);
    await tap(tester, 'CLOSE');
    gate.complete();
    await tester.pump();
    expect(find.text('Open').hitTestable(), findsOneWidget);
    expect(find.text(english.versionsChanged), findsNothing);
    expect(box.deletes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a replacement during reload cannot inherit the old list', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'CLEAR');
    await journal.checkpoint(first, name: 'Later');
    await journal.checkpoint(other, name: 'Second request');
    final gate = journal.delayNextRead = Completer<void>();
    await tap(tester, 'DELETE');
    live = other;
    gate.complete();
    // Let the read schedule its first frame before asking for that frame.
    await tester.idle();
    await tester.pump();
    expect(find.text('Second request').hitTestable(), findsOneWidget);
    expect(find.text('Later'), findsNothing);
    expect(find.text(english.versionsChanged).hitTestable(), findsOneWidget);
    expect(box.deletes, 0);
  });

  testWidgets('closing the tab during confirmation keeps its journal', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'CLEAR');
    live = null;
    await tap(tester, 'DELETE');
    expect(box.deletes, 0);
    expect(find.text('CLEAR'), findsNothing);
    expect(find.text(english.versionsChanged).hitTestable(), findsOneWidget);
    expect(find.text(english.journalError), findsNothing);
  });

  testWidgets('a failed delete exposes only the local journal error', (
    tester,
  ) async {
    await open(tester);
    box.failDelete = true;
    await tap(tester, 'CLEAR');
    await tap(tester, 'DELETE');
    expect(find.text(english.journalError).hitTestable(), findsOneWidget);
    expect(find.textContaining('private path'), findsNothing);
    expect(find.text(english.emptyVersions), findsNothing);
    expect((await journal.revisions('a')).single.name, 'Original');
  });
}
