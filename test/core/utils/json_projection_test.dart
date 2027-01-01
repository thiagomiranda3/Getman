// Filter projections use list semantics and leave scalar extraction intact.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_projection_dialog.dart';

const _body = '{"orders":[{"id":4},{},{"id":null}],"meta":{"*":1}}';
void main() {
  test(
    'wildcards preserve nulls and object order, while missing keys skip',
    () {
      JsonProjection? project(String path) =>
          JsonPath.project((body: _body, path: path));
      expect(jsonDecode(project(r'$.orders[*].id')!.output), [4, null]);
      expect(project('orders[*].missing')!.count, 0);
      expect(project('orders[2].id')!.output, '[null]');
      expect(project('meta.*')!.output, '[1]');
      expect(project('meta["*"]')!.output, '[1]');
      expect(project('orders['), isNull);
      expect(JsonPath.isValid(r'$.orders[*].id'), isFalse);
    },
  );
  test('caps at complete matches and returns copyable JSON', () {
    final body = jsonEncode(List<int>.filled(1200, 5));
    final result = JsonPath.project((body: body, path: r'$[*]'))!;
    expect(result.limited, isTrue);
    expect(jsonDecode(result.output), hasLength(1000));
  });
  test('the exact encoded budget includes escapes and separators', () {
    const limit = 128 * 1024;
    // Two quotes for the string, two brackets for the array, and each
    // newline uses two units once encoded. A rocket also takes two units.
    final full = '\n' * ((limit - 6) ~/ 2) + '🚀';
    JsonProjection project(Object? value, String path) =>
        JsonPath.project((body: jsonEncode(value), path: path))!;

    final exact = project(full, r'$');
    expect(exact.output.length, limit);
    expect(jsonDecode(exact.output), [full]);
    expect(exact.limited, isFalse);

    final over = project('${full}a', r'$');
    expect(over, (output: '[]', count: 0, limited: true));
    final nested = project([
      {'key': 'hello'},
      {'value': full},
      5,
    ], r'$[*]');
    expect(nested, (output: '[{"key":"hello"}]', count: 1, limited: true));

    final pair = [0, 's' * (limit - 7)];
    final two = project(pair, r'$[*]');
    expect(two.output.length, limit);
    expect(jsonDecode(two.output), pair);
    expect(two.limited, isFalse);
    expect(project([...pair, null], r'$[*]').limited, isTrue);
  });

  test('a large root leaves the same snapshot usable for small queries', () {
    final doc = JsonProjectionDocument(
      jsonEncode({
        'rows': List.filled(20000, {'key': '⚙️', 'note': '"\n\t'}),
      }),
    );
    expect(doc.project(r'$'), (output: '[]', count: 0, limited: true));
    expect(doc.project(r'$.rows[100].note')?.output, jsonEncode(['"\n\t']));
    expect(doc.project(r'$.rows[0].key')?.output, '["⚙️"]');
  });

  testWidgets('projection invalidates copies on edit', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: const Scaffold(body: JsonProjectionDialog(body: _body)),
      ),
    );
    await tester.enterText(find.byType(TextField), r'$.orders[*].id');
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    expect(find.text('[4,\nnull]'), findsOneWidget);
    expect(find.text('COPY').hitTestable(), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'orders[0].x');
    await tester.pump();
    expect(find.text('COPY'), findsNothing);
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    expect(find.text('No matches'), findsOneWidget);
  });

  test('samples later rows, quotes keys and preserves the next segment', () {
    final body = jsonEncode({
      'orders': [
        {'id': 4},
        {'item.id': 5, 'two words': 1},
        ...List.filled(31, {'id': 0}),
        {'late': 6},
      ],
    });
    const prefix = r'$.orders[*].';
    final choices = JsonPath.suggest((
      body: body,
      path: prefix,
      caret: prefix.length,
    ));
    expect(choices.map((e) => e.key), ['id', 'item.id', 'two words']);
    expect(choices[1].path, r'$.orders[*]["item.id"]');
    expect(
      JsonPath.project((body: body, path: choices[1].path))!.output,
      '[5]',
    );
    final edit = JsonPath.suggest((
      body: body,
      path: '${prefix}twOld.more',
      caret: prefix.length + 2,
    )).single;
    expect(edit.path, r'$.orders[*]["two words"].more');
    expect(edit.path.substring(edit.offset), '.more');
  });

  testWidgets('edits discard stale choices, tapping inserts a quoted key', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: const Scaffold(
          body: JsonProjectionDialog(body: '{"orders":[{},{"item.id":1}]}'),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, r'$.orders[*].');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('item.id'), findsOneWidget);
    await tester.enterText(field, r'$.orders[0].');
    await tester.pump();
    expect(find.text('item.id'), findsNothing);
    await tester.enterText(field, r'$.orders[*].it');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('item.id'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field).controller!.text,
      r'$.orders[*]["item.id"]',
    );
  });
}
