// Preview never displays raw file values and applies only confirmed choices.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/smart_paste.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/widgets/env_file_import.dart';

void main() {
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
