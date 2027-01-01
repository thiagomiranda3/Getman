// Keep the displayed search result tied to the workspace that supplied it.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _History extends Mock implements HistoryBloc;
class _Tabs extends Mock implements TabsBloc;
class _Collections extends Mock implements CollectionsBloc;

const ValueKey<String> _field = ValueKey('workspace_search');

Future<void> _waitForResults(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 250));
  // The VM runs workspace search in a real isolate.
  final row = find.text('Order');
  for (var i = 0; i < 100 && row.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(row, findsOneWidget);
}

void main() {
  setUpAll(() => registerFallbackValue(const AddTab()));
  for (final target in ['request', 'example', 'tags']) {
    for (final (change, painted) in [
      ('workspace', true),
      ('workspace', false),
      ('replacement', false),
    ]) {
      testWidgets('held $target through $change (painted=$painted)', (
        tester,
      ) async {
        final tabs = _Tabs();
        when(() => tabs.state).thenReturn(const TabsState());
        when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
        final history = _History();
        when(() => history.state).thenReturn(const HistoryState());
        when(() => history.stream).thenAnswer((_) => const Stream.empty());
        final collections = _Collections();
        final changes = StreamController<CollectionsState>.broadcast();
        addTearDown(changes.close);
        when(() => collections.stream).thenAnswer((_) => changes.stream);
        when(() => collections.isClosed).thenReturn(false);
        const config = HttpRequestConfigEntity(id: 'config');
        final initial = CollectionsState(
          collections: [
            CollectionNodeEntity(
              id: 'order',
              isFolder: false,
              name: 'Order',
              config: config,
              examples: [
                SavedExampleEntity(
                  id: 'example',
                  name: 'Created',
                  capturedAt: DateTime.utc(2026),
                  config: config,
                ),
              ],
            ),
          ],
        );
        when(() => collections.state).thenReturn(initial);
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<HistoryBloc>.value(value: history),
              BlocProvider<CollectionsBloc>.value(value: collections),
            ],
            child: MaterialApp(
              theme: resolveTheme('brutalist')(
                Brightness.light,
                isCompact: false,
              ),
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showLibrary(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(_field), 'ord');
        await _waitForResults(tester);
        final item = switch (target) {
          'tags' => find.byIcon(Icons.label_outline),
          'example' => find.text('Order / Created'),
          _ => find.text('Order'),
        };
        final press = await tester.startGesture(tester.getCenter(item));
        final next = change == 'workspace'
            ? initial.copyWith(workspaceOpening: Object())
            : initial.copyWith(
                collections: [
                  initial.collections.single.copyWith(
                    config: config.copyWith(url: 'https://new.invalid'),
                  ),
                ],
              );
        when(() => collections.state).thenReturn(next);
        if (painted) {
          changes.add(next);
          await tester.pump();
          await _waitForResults(tester);
        }
        await press.up();
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        const prompt = ValueKey('name_prompt_field');
        expect(find.byKey(prompt), findsNothing);
        expect(find.byKey(_field), findsOneWidget);

        if (!painted) {
          changes.add(next);
          await tester.pump();
          await _waitForResults(tester);
        }
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        if (target == 'tags') {
          expect(find.byKey(prompt), findsOneWidget);
        } else {
          final event =
              verify(() => tabs.add(captureAny())).captured.single as AddTab;
          expect(event.collectionNodeId, target == 'request' ? 'order' : null);
        }
      });
    }
  }
}
