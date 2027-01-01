// Widget tests for EnvironmentEditor: editing the name field dispatches
// UpdateEnvironment; adding a variable round-trips through KeyValueListEditor;
// marking a key secret adds it to secretKeys.

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/utils/postman/postman_environment_mapper.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/repositories/environments_repository.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/widgets/environment_editor.dart';
import 'package:mocktail/mocktail.dart';

class MockEnvironmentsRepository extends Mock implements EnvironmentsRepository;

EnvironmentsBloc _makeBloc(
  MockEnvironmentsRepository repo,
  List<EnvironmentEntity> initial,
) {
  return EnvironmentsBloc(
    getEnvironmentsUseCase: GetEnvironmentsUseCase(repo),
    saveEnvironmentsUseCase: SaveEnvironmentsUseCase(repo),
    putEnvironmentUseCase: PutEnvironmentUseCase(repo),
    deleteEnvironmentUseCase: DeleteEnvironmentUseCase(repo),
    initialEnvironments: initial,
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required EnvironmentsBloc bloc,
  required EnvironmentEntity environment,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: BlocProvider.value(
          value: bloc,
          child: EnvironmentEditor(environment: environment),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late MockEnvironmentsRepository repo;

  setUpAll(() {
    registerFallbackValue(EnvironmentEntity(id: 'fallback', name: 'fallback'));
    registerFallbackValue(<EnvironmentEntity>[]);
  });

  setUp(() {
    repo = MockEnvironmentsRepository();
    when(() => repo.putEnvironment(any())).thenAnswer((_) async {});
    when(() => repo.updateEnvironment(any(), previous: any(named: 'previous')))
        .thenAnswer((_) async {});
    when(() => repo.deleteEnvironment(any())).thenAnswer((_) async => null);
    when(() => repo.saveEnvironments(any())).thenAnswer((_) async {});
  });

  testWidgets('renders env name in the name field', (tester) async {
    final env = EnvironmentEntity(id: 'e1', name: 'Production');
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);

    await _pump(tester, bloc: bloc, environment: env);

    expect(find.widgetWithText(TextField, 'Production'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing the name field dispatches UpdateEnvironment', (
    tester,
  ) async {
    final env = EnvironmentEntity(id: 'e1', name: 'Production');
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);

    await _pump(tester, bloc: bloc, environment: env);

    final nameField = find.byKey(const ValueKey('env_name_field'));
    expect(nameField, findsOneWidget);

    await tester.enterText(nameField, 'Staging');
    await tester.pump(const Duration(milliseconds: 50));

    // putEnvironment should have been called (UpdateEnvironment persists).
    await untilCalled(
      () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
    );

    // The environment in the bloc's state should now have name='Staging'.
    expect(bloc.state.environments.first.name, 'Staging');
    expect(tester.takeException(), isNull);
  });

  testWidgets('clearing the name field does not dispatch an empty-name '
      'UpdateEnvironment', (tester) async {
    final env = EnvironmentEntity(id: 'e1', name: 'Production');
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);

    await _pump(tester, bloc: bloc, environment: env);

    final nameField = find.byKey(const ValueKey('env_name_field'));
    await tester.enterText(nameField, '');
    await tester.pump(const Duration(milliseconds: 50));

    verifyNever(() => repo.putEnvironment(any()));
    expect(bloc.state.environments.first.name, 'Production');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'losing focus with an empty name field restores the last persisted name',
    (tester) async {
      final env = EnvironmentEntity(id: 'e1', name: 'Production');
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);

      await _pump(tester, bloc: bloc, environment: env);

      final nameField = find.byKey(const ValueKey('env_name_field'));
      await tester.enterText(nameField, '');
      await tester.pump(const Duration(milliseconds: 50));

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Production'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('typing into the trailing empty row adds a variable and '
      'dispatches UpdateEnvironment', (tester) async {
    final env = EnvironmentEntity(id: 'e1', name: 'Dev');
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);

    await _pump(tester, bloc: bloc, environment: env);

    // The editor starts with one empty trailing row (the add-row affordance):
    // key at index 0 (fieldPrefix='env_var' so key = 'env_var_key_0').
    final keyField = find.byKey(const ValueKey('env_var_key_0'));
    expect(keyField, findsOneWidget);

    await tester.enterText(keyField, 'BASE_URL');
    await tester.pump(const Duration(milliseconds: 50));

    // Typing a non-empty key into the trailing row causes a new trailing row
    // to appear. Now set the value.
    final valField = find.byKey(const ValueKey('env_var_val_0'));
    expect(valField, findsOneWidget);
    await tester.enterText(valField, 'https://api.dev');
    await tester.pump(const Duration(milliseconds: 50));

    await untilCalled(
      () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
    );

    expect(
      bloc.state.environments.first.variables,
      containsPair('BASE_URL', 'https://api.dev'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'secret lock toggle adds key to secretKeys in UpdateEnvironment',
    (tester) async {
      final env = EnvironmentEntity(
        id: 'e1',
        name: 'Dev',
        variables: const {'API_KEY': 'secret-val'},
      );
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);

      await _pump(tester, bloc: bloc, environment: env);

      // Only the named row should advertise a lock action.
      final lock = find.byTooltip('Mark secret');
      expect(lock, findsOneWidget);

      await tester.tap(lock);
      await tester.pump(const Duration(milliseconds: 50));

      await untilCalled(
        () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
      );

      expect(bloc.state.environments.first.secretKeys, contains('API_KEY'));
      expect(tester.takeException(), isNull);
    },
  );

  group('renaming a secret variable', () {
    const secret = 'private-sample-84';
    Finder field(String role, int index) => find
        .descendant(
          of: find.byKey(ValueKey('env_var_${role}_$index')),
          matching: find.byType(TextField),
        )
        .hitTestable();

    void expectMasked(WidgetTester tester, int index) {
      final value = field('val', index);
      final input = tester.widget<TextField>(value);
      expect(input.controller!.text, secret);
      expect(input.obscureText, isTrue);
      final editable = find.descendant(
        of: value,
        matching: find.byType(EditableText),
      );
      expect(tester.getSemantics(editable).value, isNot(contains(secret)));
    }

    Future<EnvironmentsBloc> openEditor(
      WidgetTester tester, {
      bool secretLast = false,
    }) async {
      final env = EnvironmentEntity(
        name: 'Dev',
        variables: secretLast
            ? const {'HOST': 'example.invalid', 'TOKEN': secret}
            : const {'TOKEN': secret, 'HOST': 'example.invalid'},
        secretKeys: const {'TOKEN'},
      );
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);
      await _pump(tester, bloc: bloc, environment: env);
      expectMasked(tester, secretLast ? 1 : 0);
      return bloc;
    }

    Future<void> editNamesBeforeFrame(
      WidgetTester tester,
      List<String> names,
    ) async {
      final key = field('key', 0);
      await tester.showKeyboard(key);
      final input = tester.widget<TextField>(key);
      for (final name in names) {
        input.controller!.text = name;
        input.onChanged!(name);
      }
      await tester.pump();
    }

    // Inspect every write. A second event to restore a lost lock would
    // leave a public value in the first snapshot, even if the UI recovered.
    List<EnvironmentEntity> protectedWrites(EnvironmentsBloc bloc) {
      final writes = verify(
        () => repo.updateEnvironment(
          captureAny(),
          previous: any(named: 'previous'),
        ),
      ).captured.cast<EnvironmentEntity>();
      for (final update in writes) {
        for (final entry in update.variables.entries) {
          if (entry.value == secret) {
            expect(update.secretKeys, contains(entry.key));
          }
        }
        expect(
          PostmanEnvironmentMapper.toJson(update),
          isNot(contains(secret)),
        );
      }
      expect(bloc.state.environments.single, writes.last);
      return writes;
    }

    testWidgets('Undo restores the masked row and preserves a sibling edit', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      await tester.tap(find.byIcon(Icons.visibility));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect(bloc.state.environments.single.variables.keys, ['HOST']);
      final bar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect((bar.content as Text).data, isNot(contains(secret)));
      expect((bar.content as Text).data, isNot(contains('TOKEN')));
      await tester.enterText(field('val', 0), 'after');
      await tester.pump();
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      expectMasked(tester, 0);
      final latest = protectedWrites(bloc).last;
      expect(latest.variables.keys, ['TOKEN', 'HOST']);
      expect(latest.variables['HOST'], 'after');
      expect(latest.secretKeys, {'TOKEN'});
    });

    testWidgets('Undo keeps a newly created variable with the same name', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.enterText(field('key', 1), ' TOKEN ');
      await tester.pump();
      await tester.enterText(field('val', 1), 'replacement');
      await tester.pump();
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      final latest = protectedWrites(bloc).last;
      expect(latest.variables['TOKEN'], 'replacement');
      expect(latest.secretKeys, isEmpty);
      expect(field('key', 3), findsNothing);
    });

    testWidgets('changing environment makes a stale Undo harmless', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      await _pump(
        tester,
        bloc: bloc,
        environment: EnvironmentEntity(
          name: 'Other',
          variables: const {'HOST': 'other'},
        ),
      );
      expect(find.text('UNDO'), findsNothing);
      undo.onPressed();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('key', 0)).controller!.text,
        'HOST',
      );
      expect(tester.widget<TextField>(field('key', 1)).controller!.text, '');
      expect(protectedWrites(bloc), hasLength(1));
    });

    for (final newerAction in [false, true]) {
      testWidgets('retiring local Undo keeps a newer notice ($newerAction)', (
        tester,
      ) async {
        final bloc = await openEditor(tester);
        await tester.tap(find.byIcon(Icons.delete_outline).first);
        await tester.pumpAndSettle();
        showAppSnackBar(
          tester.element(field('key', 0)),
          'A newer notice',
          actionLabel: newerAction ? 'NEW ACTION' : null,
          onAction: newerAction ? () {} : null,
        );
        await _pump(
          tester,
          bloc: bloc,
          environment: EnvironmentEntity(
            name: 'Other',
            variables: const {'HOST': 'other'},
          ),
        );
        expect(find.text('UNDO'), findsNothing);
        expect(find.text('A newer notice'), findsOneWidget);
        if (newerAction) expect(find.text('NEW ACTION'), findsOneWidget);
      });
    }

    testWidgets('a partial name keeps its delete action without a lock', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final initial = bloc.state.environments.single;
      final delete = find.byIcon(Icons.delete_outline);
      expect(delete, findsNWidgets(2));
      await tester.enterText(field('key', 2), ' ');
      await tester.pump();
      expect(delete, findsNWidgets(3));
      expect(find.byTooltip('Mark secret'), findsOneWidget);
      await tester.tap(delete.last);
      await tester.pump();
      expect(delete, findsNWidgets(2));
      expect(bloc.state.environments.single, initial);
      expectMasked(tester, 0);
    });

    testWidgets('colliding names never replace a value during autosave', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final original = bloc.state.environments.single;
      await tester.enterText(field('key', 1), ' TOKEN ');
      await tester.pump();
      await tester.enterText(field('val', 1), 'still editing');
      await tester.pump();
      expect(bloc.state.environments.single, original);
      verifyNever(
        () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
      );
      expect(find.textContaining('unique name'), findsWidgets);
      expect(find.byType(SnackBar), findsNothing);
      expectMasked(tester, 0);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.content_copy).first,
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(field('key', 1), ' host ');
      await tester.pumpAndSettle();
      expect(find.textContaining('unique name'), findsNothing);
      final latest = protectedWrites(bloc).single;
      expect(latest.variables, {'TOKEN': secret, 'host': 'still editing'});
      expect(latest.secretKeys, {'TOKEN'});
    });

    testWidgets('deleting the conflicting row and undoing keeps both drafts', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final original = bloc.state.environments.single;
      await tester.enterText(field('key', 1), ' TOKEN ');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.delete_outline).at(1));
      await tester.pumpAndSettle();
      expect(find.textContaining('unique name'), findsNothing);
      expect(bloc.state.environments.single.variables, {'TOKEN': secret});
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      expect(find.textContaining('unique name'), findsWidgets);
      expect(bloc.state.environments.single.variables, {'TOKEN': secret});
      await tester.enterText(field('key', 1), 'HOST');
      await tester.pump();
      expect(protectedWrites(bloc).last, original);
      expectMasked(tester, 0);
    });

    for (final changed in [false, true]) {
      testWidgets(
        'a concurrent capture preserves an unfinished rename ($changed)',
        (tester) async {
          final bloc = await openEditor(tester);
          final before = bloc.state.environments.single;
          await tester.enterText(field('key', 0), ' HOST ');
          await tester.pump();
          final captured = before.copyWith(
            variables: {
              ...before.variables,
              if (changed) 'HOST': 'fresher',
              'captured': 'later',
            },
            secretKeys: {'TOKEN', 'captured'},
          );
          bloc.add(EnvironmentsChanged([captured]));
          await tester.pump();
          await _pump(tester, bloc: bloc, environment: captured);
          expect(
            tester.widget<TextField>(field('key', 0)).controller!.text,
            ' HOST ',
          );
          expectMasked(tester, 0);
          expect(find.textContaining('unique name'), findsWidgets);
          await tester.enterText(field('key', 0), 'NEW');
          await tester.pumpAndSettle();
          final update = protectedWrites(bloc).single;
          expect(update.variables, {
            'NEW': secret,
            'HOST': changed ? 'fresher' : 'example.invalid',
            'captured': 'later',
          });
          expect(update.secretKeys, {'NEW', 'captured'});
          expect(find.textContaining('unique name'), findsNothing);
          expect(tester.widget<TextField>(field('val', 2)).obscureText, isTrue);
        },
      );
    }

    testWidgets('a name captured during a collision is not overwritten', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final before = bloc.state.environments.single;
      await tester.enterText(field('key', 1), 'TOKEN');
      await tester.pump();
      final captured = before.copyWith(
        variables: {...before.variables, 'NEW': 'latest'},
        secretKeys: {'TOKEN', 'NEW'},
      );
      bloc.add(EnvironmentsChanged([captured]));
      await tester.pump();
      await _pump(tester, bloc: bloc, environment: captured);
      await tester.enterText(field('key', 1), 'NEW');
      await tester.pumpAndSettle();
      expect(bloc.state.environments.single.variables['NEW'], 'latest');
      expect(bloc.state.environments.single.secretKeys.contains('NEW'), isTrue);
      expect(
        bloc.state.environments.single.variables['HOST'],
        'example.invalid',
      );
      expect(find.textContaining('unique name'), findsWidgets);
      await tester.enterText(field('key', 1), 'other');
      await tester.pumpAndSettle();
      expect(protectedWrites(bloc).single.variables, {
        'TOKEN': secret,
        'other': 'example.invalid',
        'NEW': 'latest',
      });
      expectMasked(tester, 0);
    });

    testWidgets('moves the flag and value in a single update', (tester) async {
      final bloc = await openEditor(tester);
      await tester.enterText(field('key', 0), '  ACCESS_TOKEN  ');
      await tester.pump();

      final updated = protectedWrites(bloc).single;
      expect(updated.variables, {
        'ACCESS_TOKEN': secret,
        'HOST': 'example.invalid',
      });
      expect(updated.secretKeys, {'ACCESS_TOKEN'});
      expectMasked(tester, 0);
      final exported = PostmanEnvironmentMapper.toJson(updated);
      final imported = PostmanEnvironmentMapper.fromJson(exported).single;
      expect(imported.variables, {
        'ACCESS_TOKEN': '',
        'HOST': 'example.invalid',
      });
      expect(imported.secretKeys, {'ACCESS_TOKEN'});
    });

    testWidgets('keeps the unnamed value masked until it gets a new name', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final key = field('key', 0);
      for (final name in ['', '   ']) {
        await tester.enterText(key, name);
        await tester.pump();
        expectMasked(tester, 0);
        final current = bloc.state.environments.single;
        expect(current.variables['TOKEN'], secret);
        expect(current.secretKeys, {'TOKEN'});
        expect(find.textContaining('unique name'), findsOneWidget);
      }
      await tester.enterText(key, 'SESSION');
      await tester.pump();
      expectMasked(tester, 0);
      final updated = protectedWrites(bloc).last;
      expect(updated.variables['SESSION'], secret);
      expect(updated.secretKeys, {'SESSION'});
    });

    testWidgets('keeps all edits before the next frame protected', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final original = bloc.state.environments.single;
      final bases = <EnvironmentEntity>[];
      when(
        () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
      ).thenAnswer((invocation) async {
        bases.add(invocation.namedArguments[#previous]! as EnvironmentEntity);
      });
      await editNamesBeforeFrame(tester, ['', 'A', 'AB', 'ABC']);
      final writes = protectedWrites(bloc);
      expect(writes, hasLength(3));
      expect(bases, [original, writes[0], writes[1]]);
      final updated = writes.last;
      expect(updated.variables['ABC'], secret);
      expect(updated.secretKeys, {'ABC'});
      expectMasked(tester, 0);
    });

    testWidgets('clearing then retyping a name never publishes deletion', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final original = bloc.state.environments.single;
      await editNamesBeforeFrame(tester, ['', 'TOKEN']);
      expect(bloc.state.environments.single, original);
      verifyNever(
        () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
      );
      expectMasked(tester, 0);
    });

    testWidgets('an empty name protects sibling edits until correction', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final before = bloc.state.environments.single;
      await tester.enterText(field('key', 0), '');
      await tester.pump();
      await tester.enterText(field('val', 1), 'edit');
      await tester.pump();
      expect(bloc.state.environments.single, before);
      final captured = before.copyWith(
        variables: {...before.variables, 'other': 'later'},
      );
      bloc.add(EnvironmentsChanged([captured]));
      await tester.pump();
      await _pump(tester, bloc: bloc, environment: captured);
      expectMasked(tester, 0);
      expect(
        tester.widget<TextField>(field('val', 1)).controller!.text,
        'edit',
      );
      await tester.enterText(field('key', 0), 'NEW');
      await tester.pumpAndSettle();
      final updated = protectedWrites(bloc).single;
      expect(updated.variables, {
        'NEW': secret,
        'HOST': 'edit',
        'other': 'later',
      });
      expect(updated.secretKeys, {'NEW'});
    });

    testWidgets('a capture delivered before a rename frame still wins', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final before = bloc.state.environments.single;
      await tester.enterText(field('key', 0), '');
      await tester.pump();
      final captured = before.copyWith(
        variables: {...before.variables, 'TOKEN': 'later'},
      );
      bloc.add(EnvironmentsChanged([captured]));
      await tester.idle();
      expect(bloc.state.environments.single, captured);
      final key = tester.widget<TextField>(field('key', 0));
      key.controller!.text = 'NEW';
      key.onChanged!('NEW');
      await tester.pumpAndSettle();
      final after = protectedWrites(bloc).single;
      expect(after.variables, {
        'NEW': secret,
        'HOST': 'example.invalid',
        'TOKEN': 'later',
      });
      expect(after.secretKeys, {'NEW', 'TOKEN'});
    });

    testWidgets('a newly taken name still blocks a pre-frame correction', (
      tester,
    ) async {
      final bloc = await openEditor(tester);
      final before = bloc.state.environments.single;
      await tester.enterText(field('key', 0), '');
      await tester.pump();
      final captured = before.copyWith(
        variables: {...before.variables, 'NEW': 'later'},
        secretKeys: {'TOKEN', 'NEW'},
      );
      bloc.add(EnvironmentsChanged([captured]));
      await tester.idle();
      final key = tester.widget<TextField>(field('key', 0));
      key.controller!.text = 'NEW';
      key.onChanged!('NEW');
      await tester.pumpAndSettle();
      expect(bloc.state.environments.single, captured);
      expect(find.textContaining('unique name'), findsOneWidget);
      expectMasked(tester, 0);
      await _pump(tester, bloc: bloc, environment: captured);
      await tester.enterText(field('key', 0), 'UNIQUE');
      await tester.pumpAndSettle();
      final after = protectedWrites(bloc).single;
      expect(after.variables, {
        'UNIQUE': secret,
        'HOST': 'example.invalid',
        'NEW': 'later',
      });
      expect(after.secretKeys, {'UNIQUE', 'NEW'});
    });

    for (final empty in [false, true]) {
      testWidgets('delete and Undo keep the unnamed draft masked ($empty)', (
        tester,
      ) async {
        final bloc = await openEditor(tester);
        await tester.enterText(field('key', 0), '');
        await tester.pumpAndSettle();
        if (empty) {
          await tester.enterText(field('val', 0), '');
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byIcon(Icons.delete_outline).first);
        await tester.pumpAndSettle();
        expect(bloc.state.environments.single.variables.keys, ['HOST']);
        expect(find.textContaining('unique name'), findsNothing);
        await tester.tap(find.text('UNDO'));
        await tester.pumpAndSettle();
        final value = tester.widget<TextField>(field('val', 0));
        expect(value.obscureText, isTrue);
        expect(value.controller!.text, empty ? '' : secret);
        expect(find.textContaining('unique name'), findsOneWidget);
        await tester.enterText(field('key', 0), 'NEW');
        await tester.pumpAndSettle();
        final writes = protectedWrites(bloc);
        expect(writes, hasLength(2));
        expect(writes.last.variables.keys, ['NEW', 'HOST']);
        expect(writes.last.secretKeys, {'NEW'});
      });
    }

    for (final index in [0, 1]) {
      testWidgets(
        'keeps row $index masked through a temporary name collision',
        (tester) async {
          // Exercise both orders: the encoded map only contains the last
          // value, but the masked row is still editable even if shadowed.
          final bloc = await openEditor(tester, secretLast: index == 1);
          final key = field('key', index);
          await tester.enterText(key, ' HOST ');
          await tester.pump();
          expectMasked(tester, index);
          await tester.enterText(key, 'HOST_TOKEN');
          await tester.pump();
          expectMasked(tester, index);
          final updated = protectedWrites(bloc).last;
          expect(updated.variables['HOST_TOKEN'], secret);
          expect(updated.secretKeys, {'HOST_TOKEN'});
          expect(
            tester.widget<TextField>(field('val', 1 - index)).obscureText,
            isFalse,
          );
        },
      );
    }
  });

  testWidgets(
    'removing a variable prunes its key from secretKeys in UpdateEnvironment',
    (tester) async {
      // Start with 'TOKEN' pre-flagged as secret.
      final env = EnvironmentEntity(
        id: 'e1',
        name: 'Dev',
        variables: const {'TOKEN': 'abc'},
        secretKeys: const {'TOKEN'},
      );
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);

      await _pump(tester, bloc: bloc, environment: env);

      // Delete the 'TOKEN' row.
      final deleteBtn = find.byIcon(Icons.delete_outline).first;
      expect(deleteBtn, findsOneWidget);

      await tester.tap(deleteBtn);
      await tester.pump(const Duration(milliseconds: 50));

      await untilCalled(
        () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
      );

      // After deletion secretKeys must NOT contain 'TOKEN' anymore.
      expect(
        bloc.state.environments.first.secretKeys,
        isNot(contains('TOKEN')),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('drag-reorder persists the new variable order (B2)', (
    tester,
  ) async {
    final env = EnvironmentEntity(
      id: 'e1',
      name: 'Dev',
      variables: const {'A': '1', 'B': '2'},
    );
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);

    await _pump(tester, bloc: bloc, environment: env);

    final row0 = tester.getCenter(find.byKey(const ValueKey('env_var_key_0')));
    final row1 = tester.getCenter(find.byKey(const ValueKey('env_var_key_1')));
    final dy = row1.dy - row0.dy + 8;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_indicator).first),
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(Offset(0, dy / 2));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(Offset(0, dy / 2));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await tester.pumpAndSettle();

    await untilCalled(
      () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
    );

    expect(
      bloc.state.environments.first.variables.keys.toList(),
      ['B', 'A'],
      reason:
          'requires order-significant EnvironmentEntity equality '
          '(Task 2B.2) or the reordered state emission is suppressed',
    );

    // Rendered-order assertion (carried from the headers-tab regression,
    // commit c66c211): content-only equality is not enough proof — this
    // catches the case where canonical order is already right but an
    // order-insensitive equals/buildWhen somewhere upstream suppressed the
    // re-render, leaving stale row controllers on screen.
    String keyTextAt(int index) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(ValueKey('env_var_key_$index')),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;
    expect(
      [keyTextAt(0), keyTextAt(1)],
      ['B', 'A'],
      reason: 'rendered row order must track canonical order',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    "duplicate adds '<key>-copy' below with the same value and inherits "
    'the secret flag (B2)',
    (tester) async {
      final env = EnvironmentEntity(
        id: 'e1',
        name: 'Dev',
        variables: const {'TOKEN': 'abc', 'HOST': 'x.dev'},
        secretKeys: const {'TOKEN'},
      );
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);

      await _pump(tester, bloc: bloc, environment: env);

      // TOKEN row is index 0 — its duplicate button is the first one.
      await tester.tap(find.byIcon(Icons.content_copy).first);
      await tester.pump(const Duration(milliseconds: 50));

      await untilCalled(
        () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
      );

      final updated = bloc.state.environments.first;
      expect(updated.variables.keys.toList(), ['TOKEN', 'TOKEN-copy', 'HOST']);
      expect(updated.variables['TOKEN-copy'], 'abc');
      expect(
        updated.secretKeys,
        containsAll(<String>{'TOKEN', 'TOKEN-copy'}),
        reason: 'a copy of a secret variable must not render unmasked',
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('external changes preserve a local variable awaiting its echo', (
    tester,
  ) async {
    final env = EnvironmentEntity(
      id: 'e1',
      name: 'Production',
      variables: const {'local': 'old'},
    );
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);
    await _pump(tester, bloc: bloc, environment: env);
    await tester.enterText(
      find.byKey(const ValueKey('env_var_val_0')),
      'draft',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: EnvironmentEditor(
              environment: env.copyWith(
                variables: {'local': 'old', 'script': 'new'},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.widgetWithText(TextField, 'draft'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'new'), findsOneWidget);
  });

  testWidgets(
    'a local masked edit stays masked if a script removes the old key',
    (tester) async {
      final env = EnvironmentEntity(
        id: 'e1',
        name: 'Sample',
        variables: const {'access': 'before'},
        secretKeys: const {'access'},
      );
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);
      await _pump(tester, bloc: bloc, environment: env);
      await tester.enterText(
        find.byKey(const ValueKey('env_var_val_0')),
        'edited',
      );
      await _pump(
        tester,
        bloc: bloc,
        environment: env.copyWith(
          variables: {'script': 'captured'},
          secretKeys: {},
        ),
      );
      final input = tester
          .widgetList<TextField>(find.byType(TextField))
          .singleWhere((f) => f.controller?.text == 'edited');
      expect(input.obscureText, isTrue);
      expect(find.widgetWithText(TextField, 'captured'), findsOneWidget);
    },
  );

  testWidgets('external rename refreshes a clean name field', (tester) async {
    final env = EnvironmentEntity(id: 'e1', name: 'Production');
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);
    await _pump(tester, bloc: bloc, environment: env);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: EnvironmentEditor(
              environment: env.copyWith(name: 'Renamed'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.widgetWithText(TextField, 'Renamed'), findsOneWidget);
  });

  testWidgets('external patch preserves a local reorder awaiting its echo', (
    tester,
  ) async {
    final env = EnvironmentEntity(
      id: 'e1',
      name: 'Production',
      variables: const {'a': '1', 'b': '2'},
    );
    final bloc = _makeBloc(repo, [env]);
    addTearDown(bloc.close);
    await _pump(tester, bloc: bloc, environment: env);
    tester
        .widget<KeyValueListEditor<Map<String, String>>>(
          find.byType(KeyValueListEditor<Map<String, String>>),
        )
        .onReorder!(0, 1);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: EnvironmentEditor(
              environment: env.copyWith(
                variables: {'a': '1', 'b': '2', 'script': 'new'},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    String keyAt(int index) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(ValueKey('env_var_key_$index')),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;
    expect([keyAt(0), keyAt(1), keyAt(2)], ['b', 'a', 'script']);
  });

  for (final siblings in const [
    <String, String>{},
    {'other': 'kept'},
  ]) {
    testWidgets('binding a masked variable keeps siblings $siblings', (
      tester,
    ) async {
      final env = EnvironmentEntity(
        name: 'dev',
        variables: {'TOKEN': 'test-private-value', ...siblings},
        secretKeys: const {'TOKEN'},
      );
      final bloc = _makeBloc(repo, [env]);
      addTearDown(bloc.close);
      await _pump(tester, bloc: bloc, environment: env);
      await tester.tap(find.byKey(const ValueKey('secret_destinations')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('secret_origins'));
      await tester.enterText(field, 'https://*.test');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      await tester.enterText(field, 'https://api.example.test');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      final updated = bloc.state.environments.single;
      expect(updated.variables, siblings);
      if (siblings.isNotEmpty) {
        final value = find.descendant(
          of: find.byKey(const ValueKey('env_var_val_0')),
          matching: find.byType(EditableText),
        );
        expect(tester.getSemantics(value).value, 'kept');
      }
      expect(updated.restricted['TOKEN']?.destinations, {
        'https://api.example.test',
      });
      expect(updated.previewVariables['TOKEN'], '***');
    });
  }
}
