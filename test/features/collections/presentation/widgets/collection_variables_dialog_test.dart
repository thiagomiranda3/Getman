import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/collection_variables_dialog.dart';
import 'package:mocktail/mocktail.dart';

class MockCollectionsBloc extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _FakeCollectionsEvent extends Fake implements CollectionsEvent;

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeCollectionsEvent());
  });

  Future<MockCollectionsBloc> open(
    WidgetTester tester,
    CollectionNodeEntity node,
  ) async {
    final bloc = MockCollectionsBloc();
    when(() => bloc.state).thenReturn(CollectionsState());
    when(() => bloc.isClosed).thenReturn(false);
    when(() => bloc.add(any())).thenAnswer((call) {
      final event = call.positionalArguments.single;
      if (event is UpdateNodeVariables) event.accepted?.complete(true);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
        home: BlocProvider<CollectionsBloc>.value(
          value: bloc,
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () =>
                      CollectionVariablesDialog.show(context, node),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    return bloc;
  }

  Finder field(String role, int index) => find.descendant(
    of: find.byKey(ValueKey('collection_var_${role}_$index')),
    matching: find.byType(TextField),
  );

  const source = CollectionNodeEntity(
    id: 'p',
    name: 'Synthetic',
    variables: {'TOKEN': 'fixture', 'API': 'other'},
    secretKeys: {'TOKEN'},
  );

  testWidgets('the lock follows the value through an empty and trimmed name', (
    tester,
  ) async {
    final bloc = await open(tester, source);
    final key = field('key', 0);
    final value = field('val', 0);
    await tester.enterText(key, '');
    await tester.pump();
    expect(tester.widget<TextField>(value).obscureText, isTrue);
    await tester.enterText(key, '   NEW   ');
    await tester.pump();
    expect(tester.widget<TextField>(value).obscureText, isTrue);
    expect(tester.widget<TextField>(field('val', 1)).obscureText, isFalse);
    verifyNever(() => bloc.add(any()));
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();
    final event =
        verify(() => bloc.add(captureAny())).captured.single
            as UpdateNodeVariables;
    expect(event.variables, {'NEW': 'fixture', 'API': 'other'});
    expect(event.secretKeys, {'NEW'});
  });

  testWidgets(
    'a temporary name collision cannot reveal a locked row or move its flag',
    (tester) async {
      final bloc = await open(tester, source);
      final key = field('key', 0);
      await tester.enterText(key, ' API ');
      await tester.pump();
      expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
      await tester.enterText(key, 'NEW');
      await tester.pump();
      expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
      expect(tester.widget<TextField>(field('val', 1)).obscureText, isFalse);
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      final event =
          verify(() => bloc.add(captureAny())).captured.single
              as UpdateNodeVariables;
      expect(event.variables, {'NEW': 'fixture', 'API': 'other'});
      expect(event.secretKeys, {'NEW'});
    },
  );

  testWidgets(
    'renaming a revealed key hides its value again, cancel is local',
    (tester) async {
      final bloc = await open(tester, source);
      final value = field('val', 0);
      await tester.tap(find.byIcon(Icons.visibility));
      await tester.pump();
      expect(tester.widget<TextField>(value).obscureText, isFalse);
      await tester.enterText(field('key', 0), 'NEW');
      await tester.pump();
      expect(tester.widget<TextField>(value).obscureText, isTrue);
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      verifyNever(() => bloc.add(any()));
    },
  );

  testWidgets('SAVE dispatches UpdateNodeVariables for the node', (
    tester,
  ) async {
    const node = CollectionNodeEntity(
      id: 'f1',
      name: 'API',
      variables: {'base': 'x'},
    );

    final bloc = await open(tester, node);
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    final captured = verify(() => bloc.add(captureAny())).captured;
    final event = captured.whereType<UpdateNodeVariables>().single;
    expect(event.id, 'f1');
    expect(event.variables, {'base': 'x'});
  });
}
