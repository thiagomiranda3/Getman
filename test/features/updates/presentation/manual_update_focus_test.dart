// A desktop check outlives the Settings route that initiated it. Drive the
// real button and both gates, but never contact a publisher or installer.
@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/signed_update_session.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/signed_update_gate_io.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/features/updates/presentation/update_gate_io.dart';
import 'package:getman/features/updates/presentation/update_phase.dart';
import 'package:getman/features/updates/presentation/widgets/update_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

class _Save extends Mock implements SaveSettingsUseCase;

class _Publisher implements UpdateRepository, SignedUpdateSession {
  final checks = <String>[];
  Completer<ReleaseInfo?> pending = Completer<ReleaseInfo?>();
  int staged = 0;

  @override
  Future<ReleaseInfo?> fetchLatestRelease(UpdatePlatform platform) {
    checks.add('compatibility');
    return pending.future;
  }

  @override
  Future<ReleaseInfo?> check({required bool manual}) {
    checks.add('signed $manual');
    return pending.future;
  }

  @override
  Future<void> stage(
    ReleaseInfo expected,
    void Function(UpdateTransfer) progress,
  ) async {
    staged++;
  }

  @override
  Future<void> install(ReleaseInfo expected) async =>
      fail('Unexpected install');

  @override
  void cancel() {}

  @override
  Future<void> close() async {}
}

const _offer = ReleaseInfo(
  version: '2.0.0',
  changelog: 'Synthetic update',
  assetUrl: null,
);

void main() {
  final check = find.byKey(const ValueKey('check_updates_button'));
  final update = find.byType(UpdateDialog);
  final open = find.text('Open settings');
  final editor = find.byKey(const ValueKey('draft'));
  late _Publisher publisher;
  late UpdateController controller;
  late SettingsBloc settings;

  setUpAll(() {
    registerFallbackValue(const SettingsEntity());
    PackageInfo.setMockInitialValues(
      appName: 'getman',
      packageName: 'example.getman',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.ensureVisible(check);
    await tester.pump();
    expect(check.hitTestable(), findsOneWidget);
  }

  Future<void> checkNow(WidgetTester tester) async {
    await tester.tap(check);
    await tester.pump();
    expect(controller.manualInFlight, isTrue);
    expect(publisher.checks, isNotEmpty);
  }

  Future<void> begin(
    WidgetTester tester, {
    required bool signed,
    bool startup = false,
    bool sparkle = false,
  }) async {
    publisher = _Publisher();
    controller = UpdateController(publisher)..setCurrentVersion('1.0.0');
    final save = _Save();
    when(() => save(any())).thenAnswer((_) async {});
    settings = SettingsBloc(
      saveSettingsUseCase: save,
      initialSettings: SettingsEntity(
        checkForUpdatesOnStartup: startup,
        skippedUpdateVersion: _offer.version,
      ),
    );
    addTearDown(settings.close);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<UpdateController>.value(
        value: controller,
        child: BlocProvider.value(
          value: settings,
          child: MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: Column(
                children: [
                  if (signed)
                    SignedUpdateGate(
                      current: '1.0.0',
                      open: (_) async => publisher,
                      flush: (_) async => fail('Unexpected save'),
                      quit: () => fail('Unexpected quit'),
                    )
                  else
                    UpdateGate(
                      debugUseSparkle: sparkle,
                      debugQuit: () => fail('Unexpected quit'),
                    ),
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => SettingsDialog.show(context),
                      child: const Text('Open settings'),
                    ),
                  ),
                  const TextField(key: ValueKey('draft')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openSettings(tester);
    if (sparkle) return;
    await checkNow(tester);
    expect(publisher.checks, [
      if (signed) 'signed ${!startup}' else 'compatibility',
    ]);
  }

  Future<void> backToWork(WidgetTester tester) async {
    await tester.tap(find.text(english.close));
    await tester.pumpAndSettle();
    await tester.enterText(editor, 'keep typing');
    await tester.pump();
  }

  Future<void> complete(WidgetTester tester, ReleaseInfo? offer) async {
    publisher.pending.complete(offer);
    await tester.idle();
    // updat reports a terminal status at the end of the next build,
    // signed checks resolve directly. Inspect the first resulting route.
    await tester.pump();
    await tester.pump();
    expect(controller.manualInFlight, isFalse);
    expect(publisher.staged, 0);
  }

  void expectQuietOffer() {
    expect(update, findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(controller.phase, UpdatePhase.available);
    expect(controller.backgroundVersion, _offer.version);
    expect(settings.state.settings.skippedUpdateVersion, _offer.version);
  }

  Future<void> failCheck(WidgetTester tester, {required bool signed}) async {
    if (signed) {
      publisher.pending.completeError(const FormatException('private detail'));
    } else {
      publisher.pending.complete(null);
    }
    await tester.pumpAndSettle();
    expect(controller.manualInFlight, isFalse);
    expect(controller.phase, UpdatePhase.error);
    expect(controller.backgroundVersion, isNull);
    expect(find.textContaining('private detail'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(update, findsNothing);
  }

  for (final signed in [false, true]) {
    group(signed ? 'signed' : 'compatibility', () {
      testWidgets(
        'returning to a draft makes a delayed optional offer passive',
        (tester) async {
          await begin(tester, signed: signed);
          await backToWork(tester);
          final input = tester.widget<EditableText>(find.byType(EditableText));
          final draft = input.controller.value;
          await complete(tester, _offer);
          expectQuietOffer();
          expect(input.focusNode.hasFocus, isTrue);
          expect(input.controller.value, draft);
          expect(editor.hitTestable(), findsOneWidget);

          await openSettings(tester);
          expect(
            find.text(english.versionAvailable('1.0.0', '2.0.0')),
            findsOneWidget,
          );
          publisher.pending = Completer<ReleaseInfo?>();
          await checkNow(tester);
          expect(controller.backgroundVersion, isNull);
          expect(publisher.checks, hasLength(2));
          await complete(tester, _offer);
          expect(update, findsOneWidget);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('update_later_button')));
          await tester.pumpAndSettle();
          expect(check.hitTestable(), findsOneWidget);
          expect(publisher.staged, 0);
        },
      );

      testWidgets(
        'a shared startup result cannot interrupt a covering dialog',
        (tester) async {
          await begin(tester, signed: signed, startup: true);
          unawaited(
            showDialog<void>(
              context: tester.element(check),
              builder: (_) => const AlertDialog(content: Text('Review draft')),
            ),
          );
          await tester.pumpAndSettle();
          await complete(tester, _offer);
          expectQuietOffer();
          expect(find.text('Review draft').hitTestable(), findsOneWidget);
          expect(publisher.checks, hasLength(1));
        },
      );

      testWidgets(
        'switching Settings tabs revokes the old prompt immediately',
        (tester) async {
          await begin(tester, signed: signed);
          await tester.tap(
            find.byKey(const ValueKey('settingstab_tab_APPEARANCE')),
          );
          await complete(tester, _offer);
          expectQuietOffer();
          await tester.pumpAndSettle();
        },
      );

      testWidgets('only an explicit new check can reclaim a late offer', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        await backToWork(tester);
        await openSettings(tester);
        await complete(tester, _offer);
        expectQuietOffer();
      });

      testWidgets('uncovering Settings cannot reinstate a previous prompt', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        unawaited(
          showDialog<void>(
            context: tester.element(check),
            builder: (_) => const AlertDialog(content: Text('Review draft')),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.text('Review draft'))).pop();
        await tester.pumpAndSettle();
        expect(check.hitTestable(), findsOneWidget);
        await complete(tester, _offer);
        expectQuietOffer();
      });

      testWidgets('returning to General cannot reinstate a previous prompt', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        for (final tab in ['APPEARANCE', 'GENERAL']) {
          await tester.tap(find.byKey(ValueKey('settingstab_tab_$tab')));
          await tester.pumpAndSettle();
        }
        await complete(tester, _offer);
        expectQuietOffer();
      });

      testWidgets('a new explicit check can use a pending result once', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        await backToWork(tester);
        await openSettings(tester);
        await checkNow(tester);
        await complete(tester, _offer);
        expect(publisher.checks, hasLength(1));
        expect(controller.backgroundVersion, isNull);
        expect(update, findsOneWidget);
      });

      testWidgets('a late offer cannot take focus from a new settings edit', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        final field = find.byKey(const ValueKey('history_limit_field'));
        await tester.ensureVisible(field);
        await tester.enterText(field, '23');
        await tester.pump();
        final input = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        final edit = input.controller.value;
        await complete(tester, _offer);
        expectQuietOffer();
        expect(input.focusNode.hasFocus, isTrue);
        expect(input.controller.value, edit);
      });

      testWidgets(
        'a failed active check is visible in Settings and retriable',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(392, 720));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await begin(tester, signed: signed);
          await failCheck(tester, signed: signed);
          final label = signed
              ? english.updateNotVerified
              : english.checkFailed;
          expect(find.text(label).hitTestable(), findsOneWidget);
          expect(find.text('Getman 1.0.0').hitTestable(), findsOneWidget);
          publisher.pending = Completer<ReleaseInfo?>();
          await tester.ensureVisible(check);
          await checkNow(tester);
          expect(find.text(label), findsNothing);
          await complete(tester, _offer);
          expect(update, findsOneWidget);
          expect(publisher.checks, hasLength(2));
        },
      );

      testWidgets('an abandoned failed check stays quiet without retry', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        await backToWork(tester);
        await failCheck(tester, signed: signed);
        await tester.pump(const Duration(minutes: 6));
        expect(publisher.checks, hasLength(1));
        expect(editor.hitTestable(), findsOneWidget);
      });

      testWidgets('a disposed gate releases the pending manual request', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        await tester.pumpWidget(const SizedBox.shrink());
        publisher.pending.complete(_offer);
        await tester.pump();
        expect(controller.manualInFlight, isFalse);
        expect(controller.triggerCheck, isNull);
        expect(controller.startUpdate, isNull);
        expect(controller.dismiss, isNull);
        expect(controller.cachedRelease, isNull);
        expect(publisher.staged, 0);
      });

      testWidgets('a late up-to-date notice stays out of the workspace', (
        tester,
      ) async {
        await begin(tester, signed: signed);
        await backToWork(tester);
        await complete(
          tester,
          signed
              ? null
              : const ReleaseInfo(
                  version: '1.0.0',
                  changelog: null,
                  assetUrl: null,
                ),
        );
        expect(controller.phase, UpdatePhase.upToDate);
        expect(controller.backgroundVersion, isNull);
        expect(find.byType(SnackBar), findsNothing);
        expect(update, findsNothing);
      });

      testWidgets(
        'active settings shows an up-to-date message above the barrier',
        (tester) async {
          await begin(tester, signed: signed);
          await complete(
            tester,
            signed
                ? null
                : const ReleaseInfo(
                    version: '1.0.0',
                    changelog: null,
                    assetUrl: null,
                  ),
          );
          expect(find.text(english.upToDate).hitTestable(), findsOneWidget);
          expect(find.text('Getman 1.0.0').hitTestable(), findsOneWidget);
          expect(update, findsNothing);
        },
      );
    });
  }

  group('Sparkle handoff', () {
    const channel = MethodChannel('flutter_update_kit/macos');
    late Completer<void> opened;
    late List<String> calls;
    Future<void> start(WidgetTester tester, {bool startup = false}) async {
      opened = Completer<void>();
      calls = [];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'start') await opened.future;
          return null;
        });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        channel.setMethodCallHandler(null);
      });
      await begin(tester, signed: false, startup: startup, sparkle: true);
    }

    testWidgets(
      'leaving Settings before native startup keeps the draft in front',
      (tester) async {
        await start(tester);
        await tester.tap(check);
        await tester.pump();
        expect(calls, ['start']);
        await backToWork(tester);
        opened.complete();
        await tester.pumpAndSettle();
        expect(calls, ['start']);
        expect(controller.manualInFlight, isFalse);
        expect(publisher.checks, isEmpty);
        expect(find.text('keep typing'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        await openSettings(tester);
        await tester.tap(check);
        await tester.pumpAndSettle();
        expect(calls.where((call) => call == 'check'), hasLength(1));
        expect(controller.manualInFlight, isFalse);
      },
    );

    testWidgets('only one pending manual check reaches the native driver', (
      tester,
    ) async {
      await start(tester);
      for (var i = 0; i < 3; i++) {
        await tester.tap(check);
        await tester.pump();
      }
      opened.complete();
      await tester.pumpAndSettle();
      expect(calls.where((call) => call == 'check'), hasLength(1));
      expect(calls, isNot(contains('background')));
      expect(controller.manualInFlight, isFalse);
      expect(publisher.checks, isEmpty);
    });

    testWidgets('the enabled background check remains independent', (
      tester,
    ) async {
      await start(tester, startup: true);
      await tester.tap(check);
      await tester.pump();
      await backToWork(tester);
      opened.complete();
      await tester.pumpAndSettle();
      expect(calls, contains('background'));
      expect(calls, isNot(contains('check')));
      expect(controller.manualInFlight, isFalse);
      expect(publisher.checks, isEmpty);
    });
  });

  testWidgets('leaving the app also withdraws an optional prompt', (
    tester,
  ) async {
    await begin(tester, signed: true);
    final binding = tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    try {
      await complete(tester, _offer);
    } finally {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pumpAndSettle();
    expectQuietOffer();
  });

  testWidgets('resuming before the next frame cannot reinstate the prompt', (
    tester,
  ) async {
    await begin(tester, signed: false);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await complete(tester, _offer);
    expectQuietOffer();
  });

  testWidgets('a required signed offer still asks for explicit consent', (
    tester,
  ) async {
    await begin(tester, signed: true);
    await backToWork(tester);
    await complete(
      tester,
      const ReleaseInfo(
        version: '2.0.0',
        assetUrl: null,
        changelog: null,
        mandatory: true,
      ),
    );
    expect(update, findsOneWidget);
    expect(controller.backgroundVersion, isNull);
    expect(find.byKey(const ValueKey('update_skip_button')), findsNothing);
    expect(publisher.staged, 0);
  });
}
