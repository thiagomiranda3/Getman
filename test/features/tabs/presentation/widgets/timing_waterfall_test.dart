// Timing control reports actual elapsed phases, including redirects.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/timing_waterfall.dart';

void main() {
  testWidgets('shows elapsed intervals for the displayed response', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData('classic', Brightness.light, isCompact: false),
        home: const Scaffold(
          body: TimingWaterfall(
            response: HttpResponseEntity(
              statusCode: 200,
              body: 'ok',
              headers: {},
              durationMs: 10,
              timingUs: [1000, 8000, 10000],
            ),
            child: Text('10 ms'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('10 ms'));
    await tester.pumpAndSettle();
    expect(find.text('Redirect 1'), findsOneWidget);
    expect(find.text('7.00 ms'), findsOneWidget);
    expect(find.text('2.00 ms'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
