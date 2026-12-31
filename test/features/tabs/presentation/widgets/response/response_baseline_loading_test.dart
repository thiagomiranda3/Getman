// The status can paint before the journal read completes. A click on the
// flag must open one cancellable dialog even on the first response frame.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_tools.dart';
import 'package:mocktail/mocktail.dart';

class _Journal extends Mock implements RequestJournal;

void main() {
  const tab = HttpRequestTabEntity(
    tabId: 't',
    config: HttpRequestConfigEntity(id: 'r'),
    response: HttpResponseEntity(
      statusCode: 200,
      body: 'result',
      headers: {},
      durationMs: 2,
    ),
  );
  late Completer<HttpResponseEntity?> pending;
  late _Journal journal;
  final flag = find.byKey(const ValueKey('response_baseline'));

  Future<void> open(WidgetTester tester) async {
    pending = Completer<HttpResponseEntity?>();
    journal = _Journal();
    when(() => journal.baseline('r')).thenAnswer((_) => pending.future);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: RepositoryProvider<RequestJournal>.value(
            value: journal,
            child: const ResponseTools(tab: tab),
          ),
        ),
      ),
    );
    await tester.tap(flag);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('CLOSE').hitTestable(), findsOneWidget);
    expect(find.text('Set as baseline'), findsNothing);
  }

  testWidgets('a first-frame click waits for the reference in place', (
    tester,
  ) async {
    await open(tester);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Set as baseline').hitTestable(), findsOneWidget);
    verify(() => journal.baseline('r')).called(1);
  });

  testWidgets('closing the loading dialog never reopens it', (tester) async {
    await open(tester);
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Set as baseline'), findsNothing);
    expect(flag.hitTestable(), findsOneWidget);
  });

  testWidgets('read failure cannot offer to overwrite an unseen baseline', (
    tester,
  ) async {
    await open(tester);
    pending.completeError(StateError('private path'));
    await tester.pumpAndSettle();
    expect(find.text('Could not access local versions.'), findsOneWidget);
    expect(find.textContaining('private path'), findsNothing);
    expect(find.text('Set as baseline'), findsNothing);
    expect(find.text('CLOSE').hitTestable(), findsOneWidget);
  });
}
