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
}
