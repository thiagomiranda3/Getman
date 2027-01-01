// Widget tests for QuickEnvSwitcher: lists No Environment + every env, marks +
// pre-highlights the active row, navigates with arrows, selects with Enter/tap,
// and dispatches UpdateActiveEnvironmentId on the held SettingsBloc.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/environments/presentation/widgets/quick_env_switcher.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:mocktail/mocktail.dart';

class MockSettingsBloc extends Mock implements SettingsBloc;
class _Environments extends Mock implements EnvironmentsBloc;

void main() {
  late MockSettingsBloc settings;

  final envs = [
    EnvironmentEntity(id: 'e1', name: 'Production'),
    EnvironmentEntity(id: 'e2', name: 'Staging'),
  ];

  setUpAll(() {
    registerFallbackValue(const UpdateActiveEnvironmentId(null));
  });

  setUp(() {
    settings = MockSettingsBloc();
    when(() => settings.add(any())).thenReturn(null);
  });

  Future<void> pump(
    WidgetTester tester, {
    required List<EnvironmentEntity> environments,
    required String? activeId,
  }) async {
    // Mount the switcher as a pushed route (mirroring showResponsiveDialog) so
    // its Navigator.maybePop() on select actually unmounts the widget — a
    // direct Scaffold-body pump leaves nothing to pop and the dismissal
    // assertions can't be observed.
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: QuickEnvSwitcher(
                        environments: environments,
                        activeId: activeId,
                        settingsBloc: settings,
                      ),
                    ),
                  ),
                ),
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

  group('Cmd/Ctrl+E', () {
    final many = List.generate(
      25,
      (i) => EnvironmentEntity(id: 'e${i + 1}', name: 'Env ${i + 1}'),
    );
    late EnvironmentsState snapshot;
    late StreamController<EnvironmentsState> changes;

    void replace(List<EnvironmentEntity> rows) {
      snapshot = EnvironmentsState(environments: rows);
      changes.add(snapshot);
    }

    Future<void> open(
      WidgetTester tester, {
      String? active = 'e25',
      List<EnvironmentEntity>? rows,
      Size size = const Size(1000, 700),
      double scale = 1,
      String theme = 'brutalist',
    }) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final source = _Environments();
      snapshot = EnvironmentsState(environments: rows ?? many);
      changes = StreamController<EnvironmentsState>.broadcast();
      addTearDown(changes.close);
      when(() => source.state).thenAnswer((_) => snapshot);
      when(() => source.stream).thenAnswer((_) => changes.stream);
      when(() => settings.state).thenReturn(
        SettingsState(settings: SettingsEntity(activeEnvironmentId: active)),
      );
      when(() => settings.stream).thenAnswer((_) => const Stream.empty());
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<EnvironmentsBloc>.value(value: source),
          ],
          child: MaterialApp(
            theme: resolveTheme(theme)(Brightness.light, isCompact: false),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => QuickEnvSwitcher.show(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    void visible(WidgetTester tester, String label) {
      final text = find.text(label);
      expect(text.hitTestable(), findsOneWidget);
      final area = tester.getRect(find.byType(ListView));
      final line = tester.getRect(text);
      expect(line.top, greaterThanOrEqualTo(area.top - 0.01));
      expect(line.bottom, lessThanOrEqualTo(area.bottom + 0.01));
    }

    void dispatched(String? id) {
      final event =
          verify(() => settings.add(captureAny())).captured.single
              as UpdateActiveEnvironmentId;
      expect(event.id, id);
    }

    for (final size in [const Size(1000, 600), const Size(340, 450)]) {
      testWidgets('starts at the active environment at $size, arrows follow', (
        tester,
      ) async {
        await open(tester, size: size, scale: 1.7);
        visible(tester, 'Env 25');
        for (var i = 24; i >= 1; i--) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          visible(tester, 'Env $i');
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        visible(tester, 'No Environment');
        for (var i = 1; i <= 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          visible(tester, 'Env $i');
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
        await tester.pumpAndSettle();
        dispatched('e12');
      });
    }

    testWidgets('one visible keyboard choice also has selection semantics', (
      tester,
    ) async {
      await open(tester, rows: envs, active: 'e1');
      expect(
        tester.getSemantics(find.text('Production')),
        isSemantics(isSelected: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester.getSemantics(find.text('Production')),
        isSemantics(isSelected: false, isChecked: true),
      );
      expect(
        tester.getSemantics(find.text('Staging')),
        isSemantics(
          isSelected: true,
          hasTapAction: true,
          isInMutuallyExclusiveGroup: true,
          isLiveRegion: true,
        ),
      );
      expect(find.byIcon(Icons.check), findsOneWidget);
      final tile = tester.widget<Material>(
        find.byKey(const ValueKey('quick_env_row_2')),
      );
      expect((tile.shape! as OutlinedBorder).side.width, greaterThan(0));
      tester.semantics.tap(find.semantics.byLabel('Production'));
      await tester.pumpAndSettle();
      dispatched('e1');
    });

    testWidgets(
      'Tab reaches Close, Enter closes without changing the active ID',
      (tester) async {
        await open(tester, rows: envs, active: 'e1');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(Focus.of(tester.element(find.text('CLOSE'))).hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(QuickEnvSwitcher), findsNothing);
        verifyNever(() => settings.add(any()));
      },
    );

    for (final size in [const Size(1080, 680), const Size(380, 620)]) {
      testWidgets('Escape leaves settings alone at $size', (tester) async {
        await open(tester, size: size);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        visible(tester, 'Env 24');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(QuickEnvSwitcher), findsNothing);
        verifyNever(() => settings.add(any()));
      });
    }

    testWidgets('Shift+Tab from Close resumes the highlighted choice', (
      tester,
    ) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(Focus.of(tester.element(find.text('CLOSE'))).hasFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      visible(tester, 'Env 24');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      dispatched('e24');
    });

    testWidgets('tapping a visible row bypasses keyboard reveal', (
      tester,
    ) async {
      await open(tester, active: 'e1');
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(find.text('Env 1').hitTestable(), findsNothing);
      visible(tester, 'Env 24');
      await tester.tap(find.text('Env 24'));
      await tester.pumpAndSettle();
      dispatched('e24');
    });

    testWidgets('manually hidden selection takes two distinct presses', (
      tester,
    ) async {
      await open(tester, active: 'e1');
      await tester.drag(find.byType(ListView), const Offset(0, -610));
      await tester.pumpAndSettle();
      expect(find.text('Env 1').hitTestable(), findsNothing);
      const key = LogicalKeyboardKey.enter;
      await tester.sendKeyDownEvent(key);
      await tester.pump();
      verifyNever(() => settings.add(any()));
      visible(tester, 'Env 1');
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      verifyNever(() => settings.add(any()));
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      dispatched('e1');
    });

    testWidgets('resize follows the same choice even across full screen', (
      tester,
    ) async {
      await open(tester, active: 'e6');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      tester.view.physicalSize = const Size(320, 316);
      await tester.pump();
      visible(tester, 'Env 7');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      visible(tester, 'Env 8');
      tester.view.physicalSize = const Size(900, 360);
      await tester.pump();
      visible(tester, 'Env 8');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      dispatched('e8');
    });

    testWidgets('Glass leaves the selection inside a short dialog', (
      tester,
    ) async {
      await open(tester, size: const Size(1000, 330), theme: 'glass');
      visible(tester, 'Env 25');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      visible(tester, 'Env 24');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      dispatched('e24');
    });

    testWidgets('a removed target cannot be applied before rebuilding', (
      tester,
    ) async {
      await open(tester, active: 'e1', rows: envs);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      replace([envs.first]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      verifyNever(() => settings.add(any()));
      expect(find.byType(QuickEnvSwitcher), findsOneWidget);
      expect(find.text('Staging'), findsNothing);
      await tester.tap(find.text('Production'));
      await tester.pumpAndSettle();
      dispatched('e1');
    });

    testWidgets('two activations before repaint cannot confirm a fallback', (
      tester,
    ) async {
      await open(tester, active: 'e1', rows: envs);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      replace([envs.first]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump();
      verifyNever(() => settings.add(any()));
      expect(find.text('Results updated').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      dispatched('e1');
    });

    testWidgets(
      'a reordered list and captured variables keep the reviewed ID',
      (tester) async {
        await open(tester, active: 'e1', rows: envs);
        final press = await tester.startGesture(
          tester.getCenter(find.text('Staging')),
        );
        replace([
          EnvironmentEntity(id: 'new', name: 'Development'),
          envs.first,
          envs.last.copyWith(variables: const {'note': 'edited'}),
        ]);
        await tester.pump();
        await press.up();
        await tester.pumpAndSettle();
        dispatched('e2');
      },
    );

    testWidgets('a second ID with the same label requires a fresh choice', (
      tester,
    ) async {
      await open(tester, active: 'e1', rows: envs);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      replace([envs.first, EnvironmentEntity(id: 'new', name: 'Staging')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      verifyNever(() => settings.add(any()));
      expect(find.text('Results updated').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Staging'));
      await tester.pumpAndSettle();
      dispatched('new');
    });

    testWidgets('a held click cannot apply a renamed or replacement row', (
      tester,
    ) async {
      await open(tester, active: 'e1', rows: envs);
      final press = await tester.startGesture(
        tester.getCenter(find.text('Staging')),
      );
      replace([envs.first, envs.last.copyWith(name: 'Test')]);
      await tester.pump();
      await press.up();
      await tester.pump();
      verifyNever(() => settings.add(any()));
      expect(find.text('Test').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Test'));
      await tester.pumpAndSettle();
      dispatched('e2');
    });
  });

  testWidgets('lists No Environment plus every environment', (tester) async {
    await pump(tester, environments: envs, activeId: 'e1');
    expect(find.text('No Environment'), findsOneWidget);
    expect(find.text('Production'), findsOneWidget);
    expect(find.text('Staging'), findsOneWidget);
    expect(find.text('SWITCH ENVIRONMENT'), findsOneWidget);
  });

  testWidgets('active row shows the check marker', (tester) async {
    await pump(tester, environments: envs, activeId: 'e2');
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('Enter on open selects the pre-highlighted active row', (
    tester,
  ) async {
    // Active is e2 (Staging) → it opens pre-highlighted, so a bare Enter
    // re-selects e2 and pops.
    await pump(tester, environments: envs, activeId: 'e2');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verify(
      () => settings.add(
        any(
          that: isA<UpdateActiveEnvironmentId>().having(
            (e) => e.id,
            'id',
            'e2',
          ),
        ),
      ),
    ).called(1);
    expect(find.byType(QuickEnvSwitcher), findsNothing);
  });

  testWidgets('ArrowUp from the active row reaches No Environment (null)', (
    tester,
  ) async {
    // Rows: [No Environment, Production(e1), Staging(e2)]. Active e1 opens at
    // index 1; one ArrowUp moves to No Environment; Enter dispatches null.
    await pump(tester, environments: envs, activeId: 'e1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verify(
      () => settings.add(
        any(
          that: isA<UpdateActiveEnvironmentId>().having(
            (e) => e.id,
            'id',
            null,
          ),
        ),
      ),
    ).called(1);
    expect(find.byType(QuickEnvSwitcher), findsNothing);
  });

  testWidgets('ArrowDown then Enter selects the next environment', (
    tester,
  ) async {
    // Active e1 opens at index 1 (Production); ArrowDown → index 2 (Staging,
    // e2); Enter dispatches e2.
    await pump(tester, environments: envs, activeId: 'e1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verify(
      () => settings.add(
        any(
          that: isA<UpdateActiveEnvironmentId>().having(
            (e) => e.id,
            'id',
            'e2',
          ),
        ),
      ),
    ).called(1);
  });

  testWidgets('tapping a row dispatches the same event as Enter on it', (
    tester,
  ) async {
    await pump(tester, environments: envs, activeId: null);
    await tester.tap(find.text('Staging'));
    await tester.pumpAndSettle();
    verify(
      () => settings.add(
        any(
          that: isA<UpdateActiveEnvironmentId>().having(
            (e) => e.id,
            'id',
            'e2',
          ),
        ),
      ),
    ).called(1);
    expect(find.byType(QuickEnvSwitcher), findsNothing);
  });

  testWidgets('no saved environments still renders just No Environment', (
    tester,
  ) async {
    await pump(tester, environments: const [], activeId: null);
    expect(find.text('No Environment'), findsOneWidget);
    expect(find.text('Production'), findsNothing);
    await tester.tap(find.text('No Environment'));
    await tester.pumpAndSettle();
    verify(
      () => settings.add(
        any(
          that: isA<UpdateActiveEnvironmentId>().having(
            (e) => e.id,
            'id',
            null,
          ),
        ),
      ),
    ).called(1);
  });

  testWidgets('stale active id falls back to No Environment highlight', (
    tester,
  ) async {
    // activeId points at a deleted env → no row matches → highlight falls back
    // to index 0 (No Environment). Enter dispatches null.
    await pump(tester, environments: envs, activeId: 'gone');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verify(
      () => settings.add(
        any(
          that: isA<UpdateActiveEnvironmentId>().having(
            (e) => e.id,
            'id',
            null,
          ),
        ),
      ),
    ).called(1);
  });
}
