// Preview never displays raw file values and applies only confirmed choices.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/smart_paste.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/widgets/env_file_import.dart';
import 'package:getman/l10n/l10n.dart';

const _file = 'NEW=private-fixture';

class _Import {
  final file = Completer<String?>();
  final environment = ValueNotifier<EnvironmentEntity>(
    EnvironmentEntity(id: 'env', name: 'Dev'),
  );
  final enabled = ValueNotifier<bool>(true);
  final navigator = GlobalKey<NavigatorState>();
  final changes = <Map<String, String>>[];
  int picks = 0;

  Widget _editor(BuildContext context) {
    final editor = ResponsiveDialogScaffold(
      title: const Text('Environment'),
      content: ListenableBuilder(
        listenable: Listenable.merge([environment, enabled]),
        builder: (_, _) => EnvFileImportButton(
          environment: environment.value,
          enabled: enabled.value,
          onImport: changes.add,
          pick: () {
            picks++;
            return file.future;
          },
        ),
      ),
    );
    return ScaffoldMessenger(
      child: context.isDialogFullscreen ? editor : Scaffold(body: editor),
    );
  }

  Future<void> start(WidgetTester tester, {bool phone = false}) async {
    if (phone) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
    }
    addTearDown(environment.dispose);
    addTearDown(enabled.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showResponsiveDialog<void>(context, builder: _editor),
              child: const Text('Workspace'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Workspace'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.envFileImport).hitTestable());
    expect(picks, 1);
    await tester.pump();
  }

  Future<void> review(WidgetTester tester, {String text = _file}) async {
    file.complete(text);
    await tester.pumpAndSettle();
    expect(find.text(english.envFileHint).hitTestable(), findsOneWidget);
    expect(find.textContaining('private-fixture'), findsNothing);
  }

  void cover() {
    unawaited(
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (_) => const AlertDialog(title: Text('Other work')),
      ),
    );
  }
}

Future<void> _accept(WidgetTester tester) async {
  await tester.tap(find.text(english.importAction).hitTestable());
  await tester.pumpAndSettle();
}

VoidCallback _submit(WidgetTester tester) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(english.importAction).hitTestable(),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    )
    .onPressed!;

CheckboxListTile _key(WidgetTester tester, String key) =>
    tester.widget(find.widgetWithText(CheckboxListTile, key));

Map<String, RestrictedSecret> _restriction(String key) => {
  key: RestrictedSecret(
    value: 'private-fixture',
    destinations: const ['https://example.invalid'],
  ),
};

void main() {
  for (final phone in [false, true]) {
    testWidgets(
      'a late picker after closing the editor stays silent (phone: $phone)',
      (tester) async {
        final session = _Import();
        await session.start(tester, phone: phone);
        session.navigator.currentState!.pop();
        session.file.complete(_file);
        await tester.pump();
        expect(find.text(english.envFileHint), findsNothing);
        await tester.pumpAndSettle();
        expect(find.text('Workspace').hitTestable(), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(session.changes, isEmpty);
      },
    );
  }

  testWidgets('covering the picker owner prevents a new preview', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    session.cover();
    await tester.pumpAndSettle();
    session.file.complete(_file);
    await tester.pumpAndSettle();
    expect(find.text('Other work').hitTestable(), findsOneWidget);
    expect(find.text(english.envFileHint), findsNothing);
    expect(session.changes, isEmpty);
  });

  testWidgets('picker cancellation is silent and allows another attempt', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    session.file.complete(null);
    await tester.pumpAndSettle();
    expect(session.changes, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.text(english.envFileImport).hitTestable());
    await tester.pumpAndSettle();
    expect(session.picks, 2);
    expect(find.text(english.envFileHint), findsNothing);
  });

  for (final editor in ['current', 'covered', 'replaced']) {
    testWidgets('file errors stay with their editor ($editor)', (tester) async {
      final session = _Import();
      await session.start(tester);
      if (editor == 'covered') session.cover();
      if (editor == 'replaced') {
        session.environment.value = EnvironmentEntity(id: 'other', name: 'Dev');
      }
      session.file.completeError(const FormatException(_file));
      await tester.pumpAndSettle();
      expect(find.textContaining('private-fixture'), findsNothing);
      expect(
        find.text(english.envFileError),
        editor == 'current' ? findsOneWidget : findsNothing,
      );
      expect(session.changes, isEmpty);
    });
  }

  testWidgets('returning to the editor does not resume a hidden picker', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    session.cover();
    await tester.pumpAndSettle();
    session.navigator.currentState!.pop();
    await tester.pumpAndSettle();
    session.file.complete(_file);
    await tester.pumpAndSettle();
    expect(find.text(english.envFileHint), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text(english.envFileImport).hitTestable(), findsOneWidget);
  });

  testWidgets('a picker cannot target a different environment', (tester) async {
    final session = _Import();
    await session.start(tester);
    session.environment.value = EnvironmentEntity(id: 'other', name: 'Dev');
    session.file.complete(_file);
    await tester.pumpAndSettle();
    expect(find.text(english.envFileHint), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(session.changes, isEmpty);
  });

  testWidgets('review uses the latest conflicts and restrictions', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    session.environment.value = session.environment.value.copyWith(
      variables: {'EXISTING': 'captured'},
      restricted: _restriction('BLOCKED'),
    );
    await session.review(tester, text: '$_file\nEXISTING=old\nBLOCKED=old');
    expect(_key(tester, 'EXISTING').value, isFalse);
    expect(_key(tester, 'BLOCKED').onChanged, isNull);
    expect(_key(tester, 'NEW').value, isTrue);
    expect(find.textContaining('captured'), findsNothing);
  });

  testWidgets('a stale preview cannot request an overwrite confirmation', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    await session.review(tester);
    session.environment.value = session.environment.value.copyWith(
      variables: {'NEW': 'captured'},
    );
    await tester.pump();
    await _accept(tester);
    expect(find.text(english.envFileConfirm), findsNothing);
    expect(find.text(english.envFileChanged).hitTestable(), findsOneWidget);
    expect(session.changes, isEmpty);
  });

  testWidgets('a capture queued in the confirmation frame wins', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    await session.review(tester);
    await _accept(tester);
    expect(find.text(english.envFileConfirm).hitTestable(), findsOneWidget);
    session.environment.value = session.environment.value.copyWith(
      variables: {'NEW': 'captured'},
    );
    await _accept(tester);
    expect(session.changes, isEmpty);
    expect(find.text(english.envFileChanged).hitTestable(), findsOneWidget);
  });

  testWidgets('a restriction queued in the review frame stops confirmation', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester, phone: true);
    await session.review(tester);
    session.environment.value = session.environment.value.copyWith(
      restricted: _restriction('NEW'),
    );
    await _accept(tester);
    expect(find.text(english.envFileConfirm), findsNothing);
    expect(find.text(english.envFileChanged).hitTestable(), findsOneWidget);
    expect(find.textContaining('private-fixture'), findsNothing);
    expect(session.changes, isEmpty);
  });

  testWidgets('an explicit replacement is stale if the key was masked', (
    tester,
  ) async {
    final session = _Import();
    session.environment.value = session.environment.value.copyWith(
      variables: {'NEW': 'original'},
    );
    await session.start(tester);
    await session.review(tester);
    await tester.tap(find.text('NEW'));
    await tester.pump();
    await _accept(tester);
    session.environment.value = session.environment.value.copyWith(
      secretKeys: {'NEW'},
    );
    await tester.pump();
    await _accept(tester);
    expect(session.changes, isEmpty);
    expect(find.text(english.envFileChanged).hitTestable(), findsOneWidget);
  });

  for (final confirming in [false, true]) {
    testWidgets('a covered handoff stops import (confirming: $confirming)', (
      tester,
    ) async {
      final session = _Import();
      await session.start(tester);
      await session.review(tester);
      if (confirming) await _accept(tester);
      _submit(tester)();
      session.cover();
      await tester.pumpAndSettle();
      expect(find.text('Other work').hitTestable(), findsOneWidget);
      expect(find.text(english.envFileConfirm), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(session.changes, isEmpty);
    });
  }

  testWidgets('duplicate review and confirmation taps import just once', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    await session.review(tester);
    final review = _submit(tester);
    review();
    review();
    await tester.pumpAndSettle();
    expect(find.text(english.envFileConfirm).hitTestable(), findsOneWidget);
    final confirm = _submit(tester);
    confirm();
    confirm();
    await tester.pumpAndSettle();
    expect(find.text('Environment').hitTestable(), findsOneWidget);
    expect(session.changes, [
      {'NEW': 'private-fixture'},
    ]);
  });

  testWidgets('the accepted keys are frozen while unrelated edits can land', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester, phone: true);
    await session.review(tester, text: '$_file\nOTHER=ignored');
    await tester.tap(find.text('OTHER'));
    await tester.pump();
    final toggle = _key(tester, 'OTHER').onChanged!;
    _submit(tester)();
    toggle(true);
    await tester.pumpAndSettle();
    session.environment.value = session.environment.value.copyWith(
      variables: {'OTHER': 'captured'},
    );
    await _accept(tester);
    expect(session.changes, [
      {'NEW': 'private-fixture'},
    ]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a draft conflict prevents import even at final acceptance', (
    tester,
  ) async {
    final session = _Import();
    await session.start(tester);
    await session.review(tester);
    await _accept(tester);
    session.enabled.value = false;
    await _accept(tester);
    expect(session.changes, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    final button = find.descendant(
      of: find.byType(EnvFileImportButton),
      matching: find.bySubtype<TextButton>(),
    );
    expect(tester.widget<TextButton>(button).onPressed, isNull);
  });

  test('comments, quotes, duplicates, empty and literal substitutions', () {
    final parsed = SmartPaste.parseAssignments([
      '# ignored',
      'export A="value # quoted" # ignored',
      "B=' # '",
      'EMPTY=',
      'D=1',
      'D=2 # last',
      r'CMD=$(echo $HOME)',
      r'REF=${A}',
    ])!;
    expect(parsed.values, {
      'A': 'value # quoted',
      'B': ' # ',
      'EMPTY': '',
      'D': '2',
      'CMD': r'$(echo $HOME)',
      'REF': r'${A}',
    });
    expect(parsed.duplicates, {'D'});
    expect(SmartPaste.parseAssignments(['OK=1', 'BROKEN="value']), isNull);
    expect(SmartPaste.parseAssignments(['source env']), isNull);
    expect(SmartPaste.parseAssignments(['a=value'])!.values, {'a': 'value'});
  });

  testWidgets('review skips conflicts by default and rejects restricted keys', (
    tester,
  ) async {
    final current = EnvironmentEntity(
      name: 'QA',
      variables: const {'TOKEN': 'old'},
      secretKeys: const {'TOKEN'},
      restricted: {
        'PRIVATE': RestrictedSecret(
          value: 'old-secret',
          destinations: const ['https://example.org'],
        ),
      },
    );
    Map<String, String>? changes;
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: EnvFileImportButton(
            environment: current,
            onImport: (value) => changes = value,
            pick: () async =>
                'TOKEN=new-token\nTOKEN=chosen-token\n'
                'PRIVATE=hidden\nPLAIN=new-plain',
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).hitTestable().last);
      await tester.pumpAndSettle();
    }

    await tap('Import .env');
    expect(find.textContaining('chosen-token'), findsNothing);
    expect(find.textContaining('new-plain'), findsNothing);
    expect(find.textContaining('Keep existing'), findsOneWidget);
    expect(find.textContaining('Duplicate in file'), findsOneWidget);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'PRIVATE'),
          )
          .onChanged,
      isNull,
    );
    await tap('CANCEL');
    expect(changes, isNull);
    await tap('Import .env');
    await tap('TOKEN');
    await tap('PLAIN');
    await tap('IMPORT');
    await tap('CANCEL');
    expect(changes, isNull);
    await tap('Import .env');
    await tap('TOKEN');
    await tap('PLAIN');
    await tap('IMPORT');
    await tap('IMPORT');
    expect(changes, {'TOKEN': 'chosen-token'});
    expect(current.variables, {'TOKEN': 'old'});
  });
}
