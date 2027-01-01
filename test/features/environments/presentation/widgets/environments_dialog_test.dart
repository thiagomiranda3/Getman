// Widget tests for EnvironmentsDialog:
// - environment list renders;
// - ADD button opens a name prompt and dispatches AddEnvironment carrying
//   a full EnvironmentEntity (not just a name);
// - deleting the active environment confirms via ConfirmDialog then clears
//   the selection. Undo respects later choices, including No environment;
// - deleting a non-active env does NOT touch the active id;
// - deleting any environment offers a real, TAPPABLE UNDO snackbar (while
//   the dialog stays open) that restores the full entity (incl. secretKeys)
//   and re-activates it when it was active -- these tap `find.text('UNDO')`
//   with a plain tester.tap (no warnIfMissed/retargeting), which is the
//   regression coverage for the dialog-barrier-swallows-the-tap defect;
// - closing the dialog with a snackbar still pending does not crash;
// - wide layout: tapping a tile selects it in the editor pane, and an
//   externally-deleted selection reconciles instead of dangling;
// - Postman import/export flows run against a file picker mocked at the
//   method-channel level (import feeds bytes back; export asserts the
//   suggested file name and treats the pick as cancelled);
// - narrow (fullscreen) layout: list page first, tap-to-detail, back-to-list
//   (toolbar arrow AND system back via PopScope), close from the list page.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/postman/postman_environment_mapper.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/repositories/environments_repository.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/widgets/environments_dialog.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class MockEnvironmentsRepository extends Mock implements EnvironmentsRepository;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

/// file_picker's default platform implementation talks over this channel;
/// mocking it lets the dialog's real import/export flows run end-to-end
/// without any implementation imports.
const _pickerChannel = MethodChannel('miguelruivo.flutter.plugins.filepicker');

/// Answers `pickFiles` (method name = FileType name, `custom` here) with
/// [importBytes] (or a cancellation when null) and `saveFile` (`save`) with a
/// cancellation, recording every save's suggested file name in [savedNames].
void _mockPicker(
  WidgetTester tester, {
  List<int>? importBytes,
  List<String?>? savedNames,
  Completer<void>? pickerReached,
}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    _pickerChannel,
    (call) async {
      if (call.method == 'save') {
        final args = call.arguments as Map<dynamic, dynamic>;
        savedNames?.add(args['fileName'] as String?);
        pickerReached?.complete();
        return null; // user cancels the destination dialog
      }
      if (importBytes == null) return null; // user cancelled the pick
      return <Map<dynamic, dynamic>>[
        {
          'name': 'picked.postman_environment.json',
          'path': null,
          'bytes': Uint8List.fromList(importBytes),
          'size': importBytes.length,
        },
      ];
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _pickerChannel,
      null,
    ),
  );
}

/// Shrinks the surface below the 700 px phone breakpoint so the dialog takes
/// its narrow (fullscreen two-page) path.
void _useNarrowSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(500, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

EnvironmentsBloc _makeEnvsBloc(
  MockEnvironmentsRepository repo,
  List<EnvironmentEntity> initial,
) {
  when(() => repo.deleteEnvironment(any())).thenAnswer(
    (call) async =>
        initial.firstWhere((row) => row.id == call.positionalArguments.single),
  );
  return EnvironmentsBloc(
    getEnvironmentsUseCase: GetEnvironmentsUseCase(repo),
    saveEnvironmentsUseCase: SaveEnvironmentsUseCase(repo),
    putEnvironmentUseCase: PutEnvironmentUseCase(repo),
    deleteEnvironmentUseCase: DeleteEnvironmentUseCase(repo),
    initialEnvironments: initial,
  );
}

SettingsBloc _makeSettingsBloc(
  MockSaveSettingsUseCase uc, {
  String? activeEnvId,
}) {
  return SettingsBloc(
    saveSettingsUseCase: uc,
    initialSettings: SettingsEntity(activeEnvironmentId: activeEnvId),
  );
}

/// Pumps a scaffold with a button that opens EnvironmentsDialog.show().
/// After tapping the button, the dialog is on screen.
Future<void> _pumpAndOpen(
  WidgetTester tester, {
  required EnvironmentsBloc envsBloc,
  required SettingsBloc settingsBloc,
  String language = 'en',
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: envsBloc),
            BlocProvider.value(value: settingsBloc),
          ],
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => EnvironmentsDialog.show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  installTestFilePicker();
  late MockEnvironmentsRepository repo;
  late MockSaveSettingsUseCase settingsUc;

  final env1 = EnvironmentEntity(id: 'e1', name: 'Production');
  final env2 = EnvironmentEntity(id: 'e2', name: 'Staging');

  setUpAll(() {
    registerFallbackValue(EnvironmentEntity(id: 'fallback', name: 'fallback'));
    registerFallbackValue(<EnvironmentEntity>[]);
    registerFallbackValue(const SettingsEntity());
  });

  setUp(() {
    repo = MockEnvironmentsRepository();
    when(() => repo.putEnvironment(any())).thenAnswer((_) async {});
    when(() => repo.updateEnvironment(any(), previous: any(named: 'previous')))
        .thenAnswer((_) async {});
    when(
      () => repo.updateEnvironment(
        any(),
        previous: any(named: 'previous'),
        retrying: any(named: 'retrying'),
        recoverAddition: true,
      ),
    ).thenAnswer((_) async {});
    when(() => repo.saveEnvironments(any())).thenAnswer((_) async {});
    when(() => repo.importEnvironments(any())).thenAnswer((_) async {});

    settingsUc = MockSaveSettingsUseCase();
    when(() => settingsUc(any())).thenAnswer((_) async {});
  });

  for (final narrow in [false, true]) {
    testWidgets(
      'failed environment edit keeps focus and offers retry, narrow=$narrow',
      (tester) async {
        if (narrow) _useNarrowSurface(tester);
        final envs = _makeEnvsBloc(repo, [env1]);
        final settings = _makeSettingsBloc(settingsUc);
        addTearDown(envs.close);
        addTearDown(settings.close);
        await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
        if (narrow) {
          await tester.tap(find.text('Production'));
          await tester.pumpAndSettle();
        }
        when(
          () => repo.updateEnvironment(any(), previous: any(named: 'previous')),
        ).thenThrow(const PersistenceFailure('/private/variable'));
        final name = find.byKey(const ValueKey('env_name_field'));
        final field = find.descendant(
          of: name,
          matching: find.byType(EditableText),
        );
        await tester.enterText(name, 'Production 2');
        final controller = tester.widget<EditableText>(field).controller;
        await tester.pump();
        await tester.pump();
        expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
        expect(controller.text, 'Production 2');
        expect(
          find.text(english.persistenceEnvironments).hitTestable(),
          findsOneWidget,
        );
        expect(find.textContaining('/private/variable'), findsNothing);
        when(
          () => repo.updateEnvironment(
            any(),
            previous: any(named: 'previous'),
            retrying: any(named: 'retrying'),
          ),
        ).thenAnswer((_) async {});
        await tester.tap(find.text(english.persistenceRetry));
        await tester.pumpAndSettle();
        expect(envs.state.saveFailed, isFalse);
        expect(find.text(english.persistenceRetry), findsNothing);
        expect(tester.widget<EditableText>(field).controller, same(controller));
        expect(controller.text, 'Production 2');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('renders environment names in the list', (tester) async {
    final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
    final settingsBloc = _makeSettingsBloc(settingsUc);
    addTearDown(envsBloc.close);
    addTearDown(settingsBloc.close);

    await _pumpAndOpen(tester, envsBloc: envsBloc, settingsBloc: settingsBloc);

    // The wide layout auto-selects the first env, so 'Production' appears in
    // both the list tile AND the editor pane's name field.
    expect(find.text('Production'), findsWidgets);
    expect(find.text('Staging'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty state shows no-environments placeholder', (tester) async {
    final envsBloc = _makeEnvsBloc(repo, const []);
    final settingsBloc = _makeSettingsBloc(settingsUc);
    addTearDown(envsBloc.close);
    addTearDown(settingsBloc.close);

    await _pumpAndOpen(tester, envsBloc: envsBloc, settingsBloc: settingsBloc);

    expect(find.textContaining('No environments'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ADD button opens name prompt and dispatches AddEnvironment with an entity',
    (tester) async {
      final envsBloc = _makeEnvsBloc(repo, const []);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      // Tap the + button to open the name prompt.
      await tester.tap(find.byKey(const ValueKey('new_environment_button')));
      await tester.pumpAndSettle();

      // The name prompt dialog should be visible.
      expect(find.text('NEW ENVIRONMENT'), findsOneWidget);

      // Type a name and confirm.
      await tester.enterText(find.byType(TextField).last, 'My API');
      await tester.pumpAndSettle();
      await tester.tap(find.text('CREATE'));
      await tester.pumpAndSettle();

      // Wait for persistence.
      await untilCalled(() => repo.putEnvironment(any()));

      // The new env must be in the bloc state — confirming AddEnvironment
      // carries a full entity (the id was generated in the widget before the
      // event was dispatched, so the bloc state knows it immediately).
      final added = envsBloc.state.environments;
      expect(added, hasLength(1));
      expect(added.first.name, 'My API');
      // id must be a real non-empty string (not blank / placeholder).
      expect(added.first.id, isNotEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('deleting the active env confirms via ConfirmDialog then '
      'clears activeEnvironmentId', (tester) async {
    final envsBloc = _makeEnvsBloc(repo, [env1]);
    // env1 is active.
    final settingsBloc = _makeSettingsBloc(settingsUc, activeEnvId: 'e1');
    addTearDown(envsBloc.close);
    addTearDown(settingsBloc.close);

    await _pumpAndOpen(tester, envsBloc: envsBloc, settingsBloc: settingsBloc);

    // Tap the delete icon for the single (active) environment.
    await tester.tap(find.byTooltip('Delete environment'));
    await tester.pumpAndSettle();

    // ConfirmDialog should be visible.
    expect(find.text('Delete environment?'), findsOneWidget);

    // Confirm the deletion.
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();

    // DeleteEnvironment fired.
    await untilCalled(() => repo.deleteEnvironment(any()));

    // The active env id must have been cleared.
    await untilCalled(() => settingsUc(any()));
    expect(settingsBloc.state.settings.activeEnvironmentId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'deleting a non-active env does NOT touch the active environment id',
    (tester) async {
      final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
      // env1 is active; we delete env2 (non-active).
      final settingsBloc = _makeSettingsBloc(settingsUc, activeEnvId: 'e1');
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      // Find the delete icon for Staging (env2, which is NOT active).
      // The wide layout auto-selects the first env (env1), so env2 is the
      // second tile. Use byTooltip with index 1 (second delete icon).
      final deleteIcons = find.byTooltip('Delete environment');
      expect(deleteIcons, findsNWidgets(2));
      await tester.tap(deleteIcons.at(1)); // env2's delete
      await tester.pumpAndSettle();

      await tester.tap(find.text('DELETE'));
      await tester.pumpAndSettle();

      await untilCalled(() => repo.deleteEnvironment(any()));

      // env1 remains active — settings bloc MUST NOT have been asked to change.
      expect(settingsBloc.state.settings.activeEnvironmentId, 'e1');
      expect(tester.takeException(), isNull);
    },
  );

  for (final narrow in [false, true]) {
    testWidgets('Undo restores the latest variables and masks at confirmation, '
        'narrow=$narrow', (tester) async {
      if (narrow) _useNarrowSurface(tester);
      final before = env1.copyWith(
        variables: {'remove': 'old', 'token': 'old'},
        secretKeys: {'remove'},
      );
      final updated = before.copyWith(
        name: 'Updated',
        variables: {'token': 'fresh', 'host': 'changed'},
        secretKeys: {'token'},
        restricted: {
          'limited': RestrictedSecret(
            value: 'private',
            destinations: const ['https://example.org'],
          ),
        },
      );
      final envs = _makeEnvsBloc(repo, [before, env2]);
      final settings = _makeSettingsBloc(settingsUc, activeEnvId: before.id);
      addTearDown(envs.close);
      addTearDown(settings.close);
      await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
      await tester.tap(find.byTooltip('Delete environment').first);
      await tester.pumpAndSettle();

      // A capture and rename reorder the list behind the modal.
      when(() => repo.deleteEnvironment(before.id))
          .thenAnswer((_) async => updated);
      envs.add(EnvironmentsChanged([env2, updated]));
      await tester.pump();
      await tester.tap(find.text('DELETE'));
      await tester.pump();
      expect(envs.state.environments, [env2]);
      expect(settings.state.settings.activeEnvironmentId, isNull);
      await tester.pumpAndSettle();
      expect(find.text('Deleted "Updated"'), findsOneWidget);
      await tester.tap(find.text('UNDO').hitTestable());
      await tester.pump();
      expect(envs.state.environments, [env2, updated]);
      expect(settings.state.settings.activeEnvironmentId, before.id);
      await tester.pumpAndSettle();
      verify(() => repo.deleteEnvironment(before.id)).called(1);
      verifyNever(() => repo.deleteEnvironment(env2.id));
      expect(envs.state.saveFailed, isFalse);
    });
  }

  testWidgets('confirming a vanished environment leaves its replacement '
      'and the active selection alone', (tester) async {
    final envs = _makeEnvsBloc(repo, [env1]);
    final settings = _makeSettingsBloc(settingsUc, activeEnvId: env1.id);
    addTearDown(envs.close);
    addTearDown(settings.close);
    await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
    await tester.tap(find.byTooltip('Delete environment'));
    await tester.pumpAndSettle();
    final replacement = env2.copyWith(name: env1.name);
    envs.add(EnvironmentsChanged([replacement]));
    await tester.pump();

    await tester.tap(find.text('DELETE'));
    await tester.pump();
    expect(envs.state.environments, [replacement]);
    expect(settings.state.settings.activeEnvironmentId, env1.id);
    await tester.pumpAndSettle();
    expect(find.text('UNDO'), findsNothing);
    verifyNever(() => repo.deleteEnvironment(any()));
    verifyNever(() => settingsUc(any()));
  });

  testWidgets('Undo never overwrites a replacement or another active choice', (
    tester,
  ) async {
    final envs = _makeEnvsBloc(repo, [env1, env2]);
    final settings = _makeSettingsBloc(settingsUc, activeEnvId: env1.id);
    addTearDown(envs.close);
    addTearDown(settings.close);
    await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
    await tester.tap(find.byTooltip('Delete environment').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();
    final replacement = env1.copyWith(name: 'Updated', variables: {'new': 'v'});
    envs.add(EnvironmentsChanged([env2, replacement]));
    settings.add(UpdateActiveEnvironmentId(env2.id));
    await tester.pump();

    await tester.tap(find.text('UNDO').hitTestable());
    await tester.pump();
    expect(envs.state.environments, [env2, replacement]);
    expect(settings.state.settings.activeEnvironmentId, env2.id);
    await tester.pumpAndSettle();
    verifyNever(() => repo.putEnvironment(any()));
  });

  testWidgets('Undo tapped before deletion completes restores the captured '
      'version without replacing a newer active choice', (tester) async {
    final envs = _makeEnvsBloc(repo, [env1, env2]);
    final settings = _makeSettingsBloc(settingsUc, activeEnvId: env1.id);
    addTearDown(envs.close);
    addTearDown(settings.close);
    final reply = Completer<EnvironmentEntity?>();
    when(() => repo.deleteEnvironment(env1.id)).thenAnswer((_) => reply.future);
    await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
    await tester.tap(find.byTooltip('Delete environment').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UNDO').hitTestable());
    await tester.pump();
    expect(envs.state.environments, [env2]);

    settings.add(UpdateActiveEnvironmentId(env2.id));
    await tester.pump();
    final captured = env1.copyWith(
      variables: {'token': 'fresh'},
      secretKeys: {'token'},
    );
    reply.complete(captured);
    await tester.pump();
    expect(envs.state.environments, [captured, env2]);
    expect(settings.state.settings.activeEnvironmentId, env2.id);
    await tester.pumpAndSettle();
    expect(envs.state.saveFailed, isFalse);
  });

  for (final pending in [true, false]) {
    testWidgets('Undo keeps a later switch to B then No environment, '
        'deletion pending=$pending', (tester) async {
      final envs = _makeEnvsBloc(repo, [env1, env2]);
      final settings = _makeSettingsBloc(settingsUc, activeEnvId: env1.id);
      addTearDown(envs.close);
      addTearDown(settings.close);
      final reply = Completer<EnvironmentEntity?>();
      when(() => repo.deleteEnvironment(env1.id))
          .thenAnswer((_) => reply.future);
      await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
      await tester.tap(find.byTooltip('Delete environment').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('DELETE'));
      await tester.pumpAndSettle();
      if (pending) {
        await tester.tap(find.text('UNDO').hitTestable());
      } else {
        reply.complete(env1);
      }
      await tester.pump();
      expect(envs.state.environments, [env2]);
      expect(settings.state.settings.activeEnvironmentId, isNull);

      settings.add(UpdateActiveEnvironmentId(env2.id));
      await tester.pump();
      expect(settings.state.settings.activeEnvironmentId, env2.id);
      settings.add(const UpdateActiveEnvironmentId(null));
      await tester.pump();
      expect(settings.state.settings.activeEnvironmentId, isNull);

      if (pending) {
        reply.complete(env1);
      } else {
        await tester.tap(find.text('UNDO').hitTestable());
      }
      await tester.pump();
      expect(envs.state.environments, [env1, env2]);
      expect(settings.state.settings.activeEnvironmentId, isNull);
      await tester.pumpAndSettle();
      final writes = verify(() => settingsUc(captureAny())).captured
          .cast<SettingsEntity>();
      expect(writes.map((s) => s.activeEnvironmentId), [null, env2.id, null]);
    });
  }

  for (final chooseNone in [true, false]) {
    testWidgets(
      chooseNone
          ? 'Undo respects No environment even when already selected'
          : 'Undo reactivates the environment after a history limit change',
      (tester) async {
        final envs = _makeEnvsBloc(repo, [env1]);
        final settings = _makeSettingsBloc(settingsUc, activeEnvId: env1.id);
        addTearDown(envs.close);
        addTearDown(settings.close);
        await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
        await tester.tap(find.byTooltip('Delete environment'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('DELETE'));
        await tester.pumpAndSettle();
        expect(settings.state.settings.activeEnvironmentId, isNull);
        settings.add(const UpdateHistoryLimit(42));
        await tester.pump();
        if (chooseNone) settings.add(const UpdateActiveEnvironmentId(null));
        await tester.tap(find.text('UNDO').hitTestable());
        await tester.pump();
        expect(envs.state.environments, [env1]);
        expect(settings.state.settings.historyLimit, 42);
        expect(
          settings.state.settings.activeEnvironmentId,
          chooseNone ? null : env1.id,
        );
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('deleting an environment offers UNDO which restores the full '
      'entity', (tester) async {
    final secretEnv = EnvironmentEntity(
      id: 'e3',
      name: 'Prod-Secrets',
      variables: const {'token': 'shh', 'host': 'api.dev'},
      secretKeys: const {'token'},
    );
    final envsBloc = _makeEnvsBloc(repo, [secretEnv]);
    final settingsBloc = _makeSettingsBloc(settingsUc);
    addTearDown(envsBloc.close);
    addTearDown(settingsBloc.close);

    await _pumpAndOpen(tester, envsBloc: envsBloc, settingsBloc: settingsBloc);

    // Delete (confirm stays for environments — A1).
    await tester.tap(find.byTooltip('Delete environment'));
    await tester.pumpAndSettle();
    expect(find.text('Delete environment?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
    await tester.pumpAndSettle();

    // Environment is deleted; UNDO snackbar appears with an action to
    // restore the entity. The dialog stays open (modal) throughout — the
    // snackbar must be hosted so this tap actually lands (regression for the
    // dialog-barrier-swallows-the-tap defect).
    expect(envsBloc.state.environments, isEmpty);
    expect(find.text('UNDO'), findsOneWidget);

    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();

    expect(envsBloc.state.environments.single, secretEnv);
    expect(envsBloc.state.environments.single.secretKeys, {'token'});
  });

  testWidgets('UNDO after deleting the ACTIVE environment restores the '
      'active id too', (tester) async {
    final envsBloc = _makeEnvsBloc(repo, [env1]);
    final settingsBloc = _makeSettingsBloc(settingsUc, activeEnvId: 'e1');
    addTearDown(envsBloc.close);
    addTearDown(settingsBloc.close);

    await _pumpAndOpen(tester, envsBloc: envsBloc, settingsBloc: settingsBloc);

    // Tap delete and confirm.
    await tester.tap(find.byTooltip('Delete environment'));
    await tester.pumpAndSettle();
    expect(find.text('Delete environment?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
    await tester.pumpAndSettle();

    // Active environment id is cleared after deletion.
    expect(settingsBloc.state.settings.activeEnvironmentId, isNull);
    expect(envsBloc.state.environments, isEmpty);

    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();

    expect(envsBloc.state.environments.single.id, 'e1');
    expect(settingsBloc.state.settings.activeEnvironmentId, 'e1');
  });

  testWidgets(
    'delete shows the UNDO snackbar hosted INSIDE the still-open dialog '
    '(not behind its modal barrier)',
    (tester) async {
      final envsBloc = _makeEnvsBloc(repo, [env1]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.byTooltip('Delete environment'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
      await tester.pumpAndSettle();

      // The dialog is still open (its title/CLOSE action are present) AND
      // the snackbar is visible — both must be true simultaneously for the
      // snackbar to be reachable at all.
      expect(find.text('ENVIRONMENTS'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'CLOSE'), findsOneWidget);
      expect(find.text('UNDO'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  testWidgets(
    'closing the dialog right after a delete does not crash while the UNDO '
    'snackbar is still pending',
    (tester) async {
      final envsBloc = _makeEnvsBloc(repo, [env1]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.byTooltip('Delete environment'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
      await tester.pumpAndSettle();

      expect(find.text('UNDO'), findsOneWidget);

      // Close the dialog (its own ScaffoldMessenger + pending snackbar
      // timer get disposed with it) well before the 5s snackbar duration
      // elapses.
      await tester.tap(find.widgetWithText(TextButton, 'CLOSE'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );

  _listPositionTests(() => repo, () => settingsUc);
  _layoutTests(() => repo, () => settingsUc);

  group('wide layout selection', () {
    testWidgets('tapping a list tile shows it in the editor pane', (
      tester,
    ) async {
      final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      // Auto-selected first env → editor shows Production.
      final nameField = find.byKey(const ValueKey('env_name_field'));
      expect(
        tester.widget<TextField>(nameField).controller!.text,
        'Production',
      );

      await tester.tap(find.text('Staging'));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(nameField).controller!.text, 'Staging');
    });

    testWidgets(
      'an externally-deleted selection reconciles to the first remaining env',
      (tester) async {
        final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
        final settingsBloc = _makeSettingsBloc(settingsUc);
        addTearDown(envsBloc.close);
        addTearDown(settingsBloc.close);

        await _pumpAndOpen(
          tester,
          envsBloc: envsBloc,
          settingsBloc: settingsBloc,
        );

        await tester.tap(find.text('Staging'));
        await tester.pumpAndSettle();
        final nameField = find.byKey(const ValueKey('env_name_field'));
        expect(tester.widget<TextField>(nameField).controller!.text, 'Staging');

        // Delete the selected env from outside the dialog (as the bloc's
        // other listeners could). The bloc was created inside this test's
        // FakeAsync zone, so plain pumps flush the emission through to the
        // dialog's BlocBuilder — do NOT wrap this in runAsync (awaiting the
        // fake-zone stream there deadlocks).
        envsBloc.add(const DeleteEnvironment('e2'));
        await tester.pumpAndSettle();
        expect(envsBloc.state.environments.map((e) => e.id), ['e1']);

        // Selection fell back to the first remaining environment.
        expect(
          tester.widget<TextField>(nameField).controller!.text,
          'Production',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Postman import/export', () {
    testWidgets('one picker and one batch until the original write finishes', (
      tester,
    ) async {
      final envs = _makeEnvsBloc(repo, [env1]);
      final settings = _makeSettingsBloc(settingsUc);
      addTearDown(envs.close);
      addTearDown(settings.close);
      final picker = Completer<Object?>();
      final write = Completer<void>();
      var picks = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _pickerChannel,
        (_) {
          picks++;
          return picker.future;
        },
      );
      when(() => repo.importEnvironments(any()))
          .thenAnswer((_) => write.future);
      await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
      final button = find.widgetWithIcon(IconButton, Icons.file_upload);
      final activate = tester.widget<IconButton>(button).onPressed!;
      activate();
      activate();
      await tester.pump();
      final blockedDuringPick =
          tester.widget<IconButton>(button).onPressed == null;
      picker.complete([
        {
          'name': 'dev.json',
          'bytes': utf8.encode(PostmanEnvironmentMapper.toJson(env2)),
        },
      ]);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('env_name_field'));
      final picked = tester.widget<TextField>(field).controller!.text;
      final blockedDuringWrite =
          tester.widget<IconButton>(button).onPressed == null;
      final early = find.byType(SnackBar).evaluate().isNotEmpty;
      activate();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Production').first);
      await tester.pumpAndSettle();
      write.complete();
      await tester.pumpAndSettle();
      expect(picks, 1);
      expect(blockedDuringPick, isTrue);
      expect(blockedDuringWrite, isTrue);
      expect(early, isFalse);
      expect(picked, 'Staging');
      expect(tester.widget<TextField>(field).controller!.text, 'Production');
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      expect(envs.state.environments, hasLength(2));
      expect(find.text('Imported 1 environment(s).'), findsOneWidget);
      verify(() => repo.importEnvironments(any())).called(1);
    });

    for (final narrow in [true, false]) {
      testWidgets(
        'retry saves only the accepted environments (narrow=$narrow)',
        (tester) async {
          if (narrow) _useNarrowSurface(tester);
          final envs = _makeEnvsBloc(repo, [env1]);
          final settings = _makeSettingsBloc(settingsUc);
          addTearDown(envs.close);
          addTearDown(settings.close);
          when(() => repo.importEnvironments(any()))
              .thenThrow(const PersistenceFailure('synthetic-private-storage'));
          const input =
              '{"name":"Staging","values":[{"key":"token",'
              '"type":"secret","value":"synthetic-private-value"}]}';
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            _pickerChannel,
            (_) async => [
              {'name': 'dev.json', 'bytes': utf8.encode(input)},
              {
                'name': 'bad.json',
                'bytes': utf8.encode('synthetic-private-source'),
              },
            ],
          );
          await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
          await tester.tap(find.byTooltip('IMPORT FROM POSTMAN'));
          await tester.pumpAndSettle();
          expect(envs.state.saveFailed, isTrue);
          final before = envs.state.environments;
          expect(before, hasLength(2));
          final added = before.firstWhere((e) => e.id != 'e1');
          expect(added.variables['token'], 'synthetic-private-value');
          expect(added.secretKeys, contains('token'));
          expect(find.byType(SnackBar), findsOneWidget);
          expect(find.textContaining('bad.json'), findsOneWidget);
          expect(find.textContaining('Imported 1 environment'), findsNothing);
          expect(
            find.textContaining(english.importPendingSave),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.textContaining('private'),
            ),
            findsNothing,
          );
          final retry = find.text(english.persistenceRetry).hitTestable();
          expect(retry, findsOneWidget);
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(envs.state.saveFailed, isFalse);
          expect(envs.state.environments, before);
          verify(() => repo.importEnvironments(any())).called(1);
          verify(
            () => repo.updateEnvironment(
              added,
              previous: added,
              retrying: added,
              recoverAddition: true,
            ),
          ).called(1);
        },
      );
    }

    testWidgets('an edited import never points at a resolved Retry', (
      tester,
    ) async {
      final envs = _makeEnvsBloc(repo, [env1]);
      final settings = _makeSettingsBloc(settingsUc);
      addTearDown(envs.close);
      addTearDown(settings.close);
      final write = Completer<void>();
      when(() => repo.importEnvironments(any()))
          .thenAnswer((_) => write.future);
      _mockPicker(
        tester,
        importBytes: utf8.encode(PostmanEnvironmentMapper.toJson(env2)),
      );
      await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
      await tester.tap(find.byTooltip('IMPORT FROM POSTMAN'));
      await tester.pumpAndSettle();
      final name = find.byKey(const ValueKey('env_name_field'));
      await tester.enterText(name, 'Edited locally');
      await tester.pumpAndSettle();
      write.completeError(const PersistenceFailure('delayed write'));
      await tester.pumpAndSettle();
      expect(envs.state.saveFailed, isFalse);
      expect(tester.widget<TextField>(name).controller!.text, 'Edited locally');
      expect(find.text(english.persistenceRetry), findsNothing);
      expect(find.textContaining(english.importPendingSave), findsNothing);
      expect(find.textContaining('Imported 1 environment'), findsNothing);
      verify(() => repo.importEnvironments(any())).called(1);
    });

    testWidgets('closing the dialog supersedes its picker', (tester) async {
      final envs = _makeEnvsBloc(repo, [env1]);
      final settings = _makeSettingsBloc(settingsUc);
      addTearDown(envs.close);
      addTearDown(settings.close);
      final picker = Completer<Object?>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _pickerChannel,
        (_) => picker.future,
      );
      await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
      await tester.tap(find.byTooltip('IMPORT FROM POSTMAN'));
      await tester.pump();
      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();
      picker.complete([
        {
          'name': 'dev.json',
          'bytes': utf8.encode(PostmanEnvironmentMapper.toJson(env2)),
        },
      ]);
      await tester.pumpAndSettle();
      expect(envs.state.environments, [env1]);
      expect(find.byType(SnackBar), findsNothing);
      verifyNever(() => repo.importEnvironments(any()));
    });

    testWidgets(
      'import picks a Postman file, adds and selects the environment, and '
      'reports the count in a snackbar',
      (tester) async {
        final envsBloc = _makeEnvsBloc(repo, const []);
        final settingsBloc = _makeSettingsBloc(settingsUc);
        addTearDown(envsBloc.close);
        addTearDown(settingsBloc.close);

        final imported = EnvironmentEntity(
          id: 'src',
          name: 'Imported Env',
          variables: const {'base': 'https://api.dev'},
        );
        _mockPicker(
          tester,
          importBytes: utf8.encode(PostmanEnvironmentMapper.toJson(imported)),
        );

        await _pumpAndOpen(
          tester,
          envsBloc: envsBloc,
          settingsBloc: settingsBloc,
        );

        await tester.tap(find.byTooltip('IMPORT FROM POSTMAN'));
        await tester.pumpAndSettle();

        final envs = envsBloc.state.environments;
        expect(envs, hasLength(1));
        expect(envs.single.name, 'Imported Env');
        expect(envs.single.variables, {'base': 'https://api.dev'});
        // Imports always get a fresh id so they never collide.
        expect(envs.single.id, isNot('src'));
        // The imported environment becomes the selection in the editor pane.
        final nameField = find.byKey(const ValueKey('env_name_field'));
        expect(
          tester.widget<TextField>(nameField).controller!.text,
          'Imported Env',
        );
        expect(find.text('Imported 1 environment(s).'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a cancelled import changes nothing', (tester) async {
      final envsBloc = _makeEnvsBloc(repo, [env1]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      _mockPicker(tester); // pickFiles answers null → cancelled
      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.byTooltip('IMPORT FROM POSTMAN'));
      await tester.pumpAndSettle();

      expect(envsBloc.state.environments, [env1]);
      expect(find.textContaining('Imported'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('per-environment export suggests a slugged Postman file name', (
      tester,
    ) async {
      final envsBloc = _makeEnvsBloc(repo, [env1]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      final savedNames = <String?>[];
      final pickerReached = Completer<void>();
      _mockPicker(tester, savedNames: savedNames, pickerReached: pickerReached);
      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.byTooltip('Export environment'));
      // Alternate real worker I/O with the fake-clock widget callbacks.
      for (var i = 0; i < 1000 && !pickerReached.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(pickerReached.isCompleted, isTrue);
      await tester.pumpAndSettle();

      expect(savedNames, ['production.postman_environment.json']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EXPORT ALL suggests the multi-environment Postman file name', (
      tester,
    ) async {
      final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      final savedNames = <String?>[];
      final pickerReached = Completer<void>();
      _mockPicker(tester, savedNames: savedNames, pickerReached: pickerReached);
      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.byTooltip('EXPORT ALL ENVIRONMENTS'));
      // Alternate real worker I/O with the fake-clock widget callbacks.
      for (var i = 0; i < 1000 && !pickerReached.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(pickerReached.isCompleted, isTrue);
      await tester.pumpAndSettle();

      expect(savedNames, ['environments.postman_environments.json']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EXPORT ALL is disabled when there are no environments', (
      tester,
    ) async {
      final envsBloc = _makeEnvsBloc(repo, const []);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      final button = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('EXPORT ALL ENVIRONMENTS'),
          matching: find.byType(IconButton),
        ),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('narrow (fullscreen) layout', () {
    testWidgets('opens on the list page without auto-selecting a detail', (
      tester,
    ) async {
      _useNarrowSurface(tester);
      final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      expect(find.text('ENVIRONMENTS'), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(find.text('Production'), findsOneWidget);
      expect(find.byKey(const ValueKey('env_name_field')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping an env opens its detail page; toolbar back returns '
        'to the list', (tester) async {
      _useNarrowSurface(tester);
      final envsBloc = _makeEnvsBloc(repo, [env1, env2]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.text('Staging'));
      await tester.pumpAndSettle();

      expect(find.text('STAGING'), findsOneWidget); // uppercased page title
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      final nameField = find.byKey(const ValueKey('env_name_field'));
      expect(tester.widget<TextField>(nameField).controller!.text, 'Staging');

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(find.text('ENVIRONMENTS'), findsOneWidget);
      expect(find.byKey(const ValueKey('env_name_field')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('system back on the detail page pops to the list, not out of '
        'the dialog', (tester) async {
      _useNarrowSurface(tester);
      final envsBloc = _makeEnvsBloc(repo, [env1]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.text('Production'));
      await tester.pumpAndSettle();
      expect(find.text('PRODUCTION'), findsOneWidget);

      // System back → PopScope(canPop: false) intercepts and shows the list.
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      await navigator.maybePop();
      await tester.pumpAndSettle();

      expect(find.text('ENVIRONMENTS'), findsOneWidget);
      expect(find.text('Production'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the close button dismisses the dialog from the list page', (
      tester,
    ) async {
      _useNarrowSurface(tester);
      final envsBloc = _makeEnvsBloc(repo, [env1]);
      final settingsBloc = _makeSettingsBloc(settingsUc);
      addTearDown(envsBloc.close);
      addTearDown(settingsBloc.close);

      await _pumpAndOpen(
        tester,
        envsBloc: envsBloc,
        settingsBloc: settingsBloc,
      );

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.text('ENVIRONMENTS'), findsNothing);
      expect(find.text('open'), findsOneWidget); // back on the base page
      expect(tester.takeException(), isNull);
    });
  });
}

void _listPositionTests(
  MockEnvironmentsRepository Function() repo,
  MockSaveSettingsUseCase Function() settingsUc,
) {
  const phone = Size(390, 820);
  const wide = Size(1150, 820);
  final field = find.byKey(const ValueKey('env_name_field'));
  final list = find.byType(ListView).first;
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  Finder row(String name) =>
      find.descendant(of: list, matching: find.text(name));

  Future<EnvironmentsBloc> open(
    WidgetTester tester, {
    bool desktop = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = desktop ? wide : phone;
    addTearDown(tester.view.reset);
    final envs = _makeEnvsBloc(repo(), [
      for (var i = 1; i <= 50; i++)
        EnvironmentEntity(
          id: 'e$i',
          name: 'Env ${i.toString().padLeft(2, '0')}',
        ),
    ]);
    final settings = _makeSettingsBloc(settingsUc(), activeEnvId: 'e8');
    addTearDown(envs.close);
    addTearDown(settings.close);
    await _pumpAndOpen(tester, envsBloc: envs, settingsBloc: settings);
    final target = row('Env 35');
    await tester.scrollUntilVisible(target, 320, scrollable: scrollable);
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.25);
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    return envs;
  }

  Future<void> edit(WidgetTester tester) async {
    await tester.tap(row('Env 35'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Env 35 edited');
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
  }

  for (final action in ['arrow', 'Escape', 'system']) {
    testWidgets('environment list returns to the edited row via $action', (
      tester,
    ) async {
      final bloc = await open(tester);
      final before = tester.getTopLeft(row('Env 35'));
      await edit(tester);
      expect(bloc.state.environments[34].name, 'Env 35 edited');
      switch (action) {
        case 'arrow':
          await tester.tap(find.byIcon(Icons.arrow_back));
        case 'Escape':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        case 'system':
          await tester.binding.handlePopRoute();
      }
      await tester.pump();
      final edited = row('Env 35 edited');
      expect(edited.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(edited), before);
      expect(field, findsNothing);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(edited), before);
      expect(tester.testTextInput.isVisible, isFalse);
    });
  }

  testWidgets(
    'a new environment list opens independently of a previous dialog',
    (tester) async {
      await open(tester);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(row('Env 01').hitTestable(), findsOneWidget);
      expect(row('Env 35').hitTestable(), findsNothing);
    },
  );

  for (final intent in ['passive', 'focus', 'edit', 'choose', 'same', 'tap']) {
    testWidgets('environment list and automatic wide preview ($intent)', (
      tester,
    ) async {
      await open(tester);
      final before = tester.getTopLeft(row('Env 35'));
      tester.view.physicalSize = wide;
      await tester.pumpAndSettle();
      final name = tester.widget<TextField>(field);
      expect(name.controller!.text, 'Env 01');
      expect(row('Env 35').hitTestable(), findsOneWidget);
      switch (intent) {
        case 'focus':
          name.focusNode!.requestFocus();
        case 'edit':
          await tester.enterText(field, 'Env 01 edited');
        case 'choose':
          await tester.tap(row('Env 35'));
        case 'same':
          await tester.scrollUntilVisible(
            row('Env 01'),
            -320,
            scrollable: scrollable,
          );
          await tester.tap(row('Env 01'));
        case 'tap':
          await tester.tap(find.text(english.variables).hitTestable());
      }
      await tester.pumpAndSettle();
      tester.view.physicalSize = phone;
      await tester.pump();
      if (intent == 'passive') {
        expect(field, findsNothing);
        expect(row('Env 35').hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(row('Env 35')), before);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
      } else {
        expect(field.hitTestable(), findsOneWidget);
        final shown = tester.widget<TextField>(field);
        expect(shown.controller!.text, switch (intent) {
          'choose' => 'Env 35',
          'edit' => 'Env 01 edited',
          _ => 'Env 01',
        });
        if (intent == 'focus') expect(shown.focusNode!.hasPrimaryFocus, isTrue);
      }
    });
  }

  testWidgets('environment list survives switching between pane and page', (
    tester,
  ) async {
    await open(tester);
    final before = tester.getTopLeft(row('Env 35'));
    await edit(tester);
    final controller = tester.widget<TextField>(field).controller!;
    const selected = TextSelection(baseOffset: 5, extentOffset: 1);
    controller.selection = selected;
    for (final size in [wide, phone]) {
      tester.view.physicalSize = size;
      await tester.pump();
      if (size == wide) {
        expect(row('Env 35 edited').hitTestable(), findsOneWidget);
      }
      final name = tester.widget<TextField>(field);
      expect(name.controller, same(controller));
      expect(name.controller!.selection, selected);
      expect(name.focusNode!.hasPrimaryFocus, isTrue);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    expect(tester.getTopLeft(row('Env 35 edited')), before);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets(
    'environment list keeps nearby entries when the selection vanishes',
    (tester) async {
      final bloc = await open(tester);
      final before = tester.getTopLeft(row('Env 35'));
      await edit(tester);
      bloc.add(const DeleteEnvironment('e35'));
      await tester.idle();
      await tester.pump();
      expect(row('Env 36').hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(row('Env 36')), before);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(row('Env 36'));
      await tester.pumpAndSettle();
      bloc.add(EnvironmentsChanged(bloc.state.environments.take(2).toList()));
      await tester.idle();
      await tester.pump();
      expect(field, findsNothing);
      expect(row('Env 01').hitTestable(), findsOneWidget);
      expect(row('Env 02').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop environment list keeps its scroll and name selection on a capture',
    (tester) async {
      final bloc = await open(tester, desktop: true);
      final before = tester.getTopLeft(row('Env 35'));
      await edit(tester);
      final controller = tester.widget<TextField>(field).controller!;
      final editing = controller.value.copyWith(
        selection: const TextSelection(baseOffset: 5, extentOffset: 1),
        composing: const TextRange(start: 1, end: 5),
      );
      controller.value = editing;
      bloc.add(
        EnvironmentsChanged([
          for (final env in bloc.state.environments)
            if (env.id == 'e35')
              env.copyWith(variables: {'answer': 'ok'})
            else
              env,
        ]),
      );
      await tester.pumpAndSettle();
      expect(bloc.state.environments[34].variables, {'answer': 'ok'});
      expect(tester.getTopLeft(row('Env 35 edited')), before);
      expect(tester.widget<TextField>(field).controller, same(controller));
      expect(controller.value, editing);
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
      );
    },
  );
}

void _layoutTests(
  MockEnvironmentsRepository Function() repo,
  MockSaveSettingsUseCase Function() settingsUc,
) {
  Future<EnvironmentsBloc> open(
    WidgetTester tester, {
    String lang = 'en',
    double scale = 1,
    bool another = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    final envs = _makeEnvsBloc(repo(), [
      EnvironmentEntity(
        id: 'env',
        name: 'Sample',
        variables: const {'TOKEN': 'synthetic', 'HOST': 'other'},
        secretKeys: const {'TOKEN'},
      ),
      if (another) EnvironmentEntity(id: 'next', name: 'Second'),
    ]);
    final settings = _makeSettingsBloc(settingsUc());
    addTearDown(envs.close);
    addTearDown(settings.close);
    await _pumpAndOpen(
      tester,
      envsBloc: envs,
      settingsBloc: settings,
      language: lang,
      scale: scale,
    );
    return envs;
  }

  Finder field(String role, int index) => find
      .descendant(
        of: find.byKey(ValueKey('env_var_${role}_$index')),
        matching: find.byType(TextField),
      )
      .hitTestable();

  testWidgets('changing environments protects only unfinished variables', (
    tester,
  ) async {
    final bloc = await open(tester, another: true);
    final original = bloc.state.environments.first;
    await tester.enterText(field('key', 0), ' HOST ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample').first);
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsNothing);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsNothing);
    expect(
      tester.widget<TextField>(field('key', 0)).controller!.text,
      ' HOST ',
    );
    expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.discard));
    await tester.pumpAndSettle();
    expect(bloc.state.environments.first, original);
    expect(tester.widget<TextField>(field('key', 0)).controller!.text, isEmpty);
    await tester.tap(find.text('Sample'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('key', 0)).controller!.text, 'TOKEN');
    await tester.tap(find.text(english.close));
    await tester.pumpAndSettle();
    expect(find.byType(EnvironmentsDialog), findsNothing);
  });

  testWidgets('resolving a collision never erases a rejected rename', (
    tester,
  ) async {
    final bloc = await open(tester);
    final before = bloc.state.environments.single;
    await tester.enterText(field('key', 0), 'HOST');
    await tester.pumpAndSettle();
    final captured = before.copyWith(
      variables: {...before.variables, 'HOST': 'captured'},
    );
    bloc.add(EnvironmentsChanged([captured]));
    await tester.pumpAndSettle();
    await tester.enterText(field('key', 1), 'OTHER');
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single, captured);
    expect(find.text(english.variableNameConflict), findsOneWidget);
    expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
    await tester.enterText(field('key', 0), 'SESSION');
    await tester.pumpAndSettle();
    final resolved = bloc.state.environments.single;
    expect(resolved.variables, {
      'SESSION': 'synthetic',
      'OTHER': 'other',
      'HOST': 'captured',
    });
    expect(resolved.secretKeys, {'SESSION'});
  });

  testWidgets('discard cannot switch to a vanished environment', (
    tester,
  ) async {
    final bloc = await open(tester, another: true);
    final original = bloc.state.environments.first;
    await tester.enterText(field('key', 0), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    final live = original.copyWith(
      variables: {...original.variables, 'HOST': 'captured'},
    );
    bloc.add(EnvironmentsChanged([live]));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.discard));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('key', 0)).controller!.text, isEmpty);
    await tester.tap(find.text(english.close));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.keepEditing));
    await tester.pumpAndSettle();
    await tester.enterText(field('key', 0), 'REPLACED');
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single.variables, {
      'REPLACED': 'synthetic',
      'HOST': 'captured',
    });
  });

  for (final narrow in [false, true]) {
    testWidgets('Backspace keeps the key until explicit delete ($narrow)', (
      tester,
    ) async {
      final bloc = await open(tester);
      final before = bloc.state.environments.single;
      if (narrow) {
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
      }
      final key = field('key', 0);
      await tester.showKeyboard(key);
      final controller = tester.widget<TextField>(key).controller!;
      controller.selection = TextSelection(
        baseOffset: controller.text.length,
        extentOffset: 0,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      if (kIsWeb) {
        // The browser owns text deletion. A synthetic key event does not
        // generate the corresponding input event in a widget test.
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(selection: TextSelection.collapsed(offset: 0)),
        );
      }
      await tester.pumpAndSettle();
      expect(controller.text, isEmpty);
      expect(bloc.state.environments.single, before);
      expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
      final delete = find
          .descendant(
            of: find.byType(ReorderableListView),
            matching: find.byIcon(Icons.delete_outline),
          )
          .first;
      Focus.of(tester.element(delete)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(bloc.state.environments.single.variables.keys, ['HOST']);
      expect(find.text(english.undo).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text(english.keepEditing), findsNothing);
      expect(
        find.byType(EnvironmentsDialog),
        narrow ? findsOneWidget : findsNothing,
      );
      if (narrow) expect(find.byIcon(Icons.close), findsOneWidget);
    });
  }

  testWidgets('Escape and Close keep a new value-first row recoverable', (
    tester,
  ) async {
    final bloc = await open(tester);
    await tester.enterText(field('val', 2), 'first');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('val', 2)).controller!.text, 'first');
    await tester.tap(find.text(english.close));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.keepEditing));
    await tester.pumpAndSettle();
    await tester.enterText(field('key', 2), 'added');
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single.variables['added'], 'first');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EnvironmentsDialog), findsNothing);
  });

  testWidgets('Escape leaves IME composition and the unfinished row alone', (
    tester,
  ) async {
    await open(tester);
    final key = field('key', 0);
    await tester.showKeyboard(key);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'HOST',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 4),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsNothing);
    expect(
      tester.widget<TextField>(key).controller!.value.composing,
      const TextRange(start: 0, end: 4),
    );
    await tester.enterText(key, 'HOST');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsOneWidget);
    await tester.tap(find.text(english.discard));
    await tester.pumpAndSettle();
    expect(find.byType(EnvironmentsDialog), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('an abandoned add row can be left without a warning', (
    tester,
  ) async {
    final bloc = await open(tester);
    final before = bloc.state.environments.single;
    await tester.enterText(field('key', 2), '  ');
    await tester.pumpAndSettle();
    expect(find.text(english.variableNameConflict), findsNothing);
    await tester.enterText(field('val', 2), 'pending');
    await tester.pumpAndSettle();
    expect(find.text(english.variableNameConflict), findsOneWidget);
    await tester.enterText(field('val', 2), '');
    await tester.pumpAndSettle();
    expect(find.text(english.variableNameConflict), findsNothing);
    await tester.tap(find.text(english.close));
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single, before);
    expect(find.byType(EnvironmentsDialog), findsNothing);
  });

  for (final create in [true, false]) {
    testWidgets('adding an environment preserves unfinished edits ($create)', (
      tester,
    ) async {
      final bloc = await open(tester);
      final original = bloc.state.environments.single;
      await tester.enterText(field('key', 0), '');
      await tester.pumpAndSettle();
      if (create) {
        await tester.tap(find.byKey(const ValueKey('new_environment_button')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Added');
        await tester.pumpAndSettle();
        await tester.tap(find.text(english.create));
      } else {
        _mockPicker(
          tester,
          importBytes: utf8.encode(
            PostmanEnvironmentMapper.toJson(EnvironmentEntity(name: 'Added')),
          ),
        );
        await tester.tap(find.byTooltip(english.importPostman));
      }
      await tester.pumpAndSettle();
      expect(bloc.state.environments, contains(original));
      expect(bloc.state.environments, hasLength(2));
      expect(
        tester.widget<TextField>(field('key', 0)).controller!.text,
        isEmpty,
      );
      expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
      expect(find.text(english.keepEditing), findsNothing);
      await tester.tap(find.text('Added'));
      await tester.pumpAndSettle();
      expect(find.text(english.keepEditing), findsOneWidget);
    });
  }

  testWidgets('phone Back and toolbar protect the same unnamed rename', (
    tester,
  ) async {
    final bloc = await open(tester);
    final original = bloc.state.environments.single;
    await tester.enterText(field('key', 0), '');
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(english.keepEditing), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('key', 0)).controller!.text, isEmpty);
    expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.discard));
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single, original);
    expect(find.byIcon(Icons.close), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EnvironmentsDialog), findsNothing);
  });

  testWidgets(
    'environment resize preserves an unfinished masked rename and selection',
    (tester) async {
      final bloc = await open(tester);
      final key = field('key', 0);
      await tester.enterText(key, ' HOST ');
      await tester.pump();
      final controller = tester.widget<TextField>(key).controller!;
      const selected = TextSelection(baseOffset: 4, extentOffset: 2);
      controller.selection = selected;
      for (final size in [const Size(390, 844), const Size(1200, 900)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final input = tester.widget<TextField>(key);
        expect(input.controller, same(controller));
        expect(input.controller!.text, ' HOST ');
        expect(input.controller!.selection, selected);
        expect(input.focusNode!.hasPrimaryFocus, isTrue);
        expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
        expect(find.text(english.variableNameConflict), findsWidgets);
      }
      await tester.enterText(key, 'NEW');
      await tester.pumpAndSettle();
      expect(bloc.state.environments.single.variables, {
        'NEW': 'synthetic',
        'HOST': 'other',
      });
      expect(bloc.state.environments.single.secretKeys, {'NEW'});
    },
  );

  testWidgets('environment resize leaves a pending masked Undo reachable', (
    tester,
  ) async {
    final bloc = await open(tester);
    final row = find.ancestor(
      of: field('key', 0),
      matching: find.byType(ReorderableListView),
    );
    await tester.tap(
      find
          .descendant(of: row, matching: find.byIcon(Icons.delete_outline))
          .first,
    );
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single.variables.keys, ['HOST']);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.undo).hitTestable());
    await tester.pumpAndSettle();
    expect(bloc.state.environments.single.variables.keys, ['TOKEN', 'HOST']);
    expect(bloc.state.environments.single.secretKeys, {'TOKEN'});
    expect(tester.widget<TextField>(field('val', 0)).obscureText, isTrue);
  });

  for (final lang in ['pt', 'es', 'en']) {
    testWidgets(
      'environment resize keeps names editable with large text in $lang',
      (tester) async {
        await open(tester, lang: lang, scale: 1.5);
        for (final size in [
          const Size(320, 480),
          const Size(704, 550),
          const Size(820, 500),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          final labels = lookupAppLocalizations(Locale(lang));
          final action = find.text(labels.envFileImport);
          expect(action.hitTestable(), findsOneWidget);
          final name = find.byKey(const ValueKey('env_name_field'));
          final shield = find.byKey(const ValueKey('secret_destinations'));
          expect(shield.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(action).right,
            lessThanOrEqualTo(tester.getRect(name).right),
          );
          expect(
            tester.getRect(shield).right,
            lessThanOrEqualTo(tester.getRect(action).left),
          );
          final key = field('key', 0);
          expect(key, findsOneWidget);
          expect(tester.getSize(key).width, greaterThan(50));
          await tester.enterText(key, 'HOST');
          await tester.pumpAndSettle();
          expect(
            find.text(
              lookupAppLocalizations(Locale(lang)).variableNameConflict,
            ),
            findsWidgets,
          );
          expect(tester.takeException(), isNull);
          final editable = find.descendant(
            of: find.byKey(const ValueKey('env_var_key_0')),
            matching: find.byType(EditableText),
          );
          expect(
            editable.hitTestable(),
            findsOneWidget,
            reason: '$size input ${tester.getRect(editable)}',
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text(labels.keepEditing).hitTestable(), findsOneWidget);
          expect(find.text(labels.discard).hitTestable(), findsOneWidget);
          await tester.tap(find.text(labels.keepEditing));
          await tester.pumpAndSettle();
          await tester.enterText(editable, 'TOKEN');
          await tester.pumpAndSettle();
        }
      },
    );
  }
}
