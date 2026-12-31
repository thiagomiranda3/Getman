// App-level consent and storage barriers with a controlled publisher session.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/signed_update_session.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/signed_update_gate_io.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _Save extends Mock implements SaveSettingsUseCase;
class _Legacy extends Mock implements UpdateRepository;

class _Session implements SignedUpdateSession {
  final calls = <String>[];
  late final staged = Completer<void>();
  bool fail = false;
  bool requiredNow = false;
  @override
  Future<ReleaseInfo?> check({required bool manual}) async {
    calls.add('check $manual');
    if (fail) throw const FormatException('invalid signature');
    return ReleaseInfo(
      version: '2.0.0',
      changelog: 'Signed changes',
      assetUrl: null,
      mandatory: requiredNow,
    );
  }

  @override
  Future<void> stage(
    ReleaseInfo expected,
    void Function(UpdateTransfer) progress,
  ) {
    calls.add('stage');
    progress((
      assembled: 1024,
      total: 2048,
      transferred: 512,
      bytesPerSecond: 256,
      verified: false,
    ));
    return staged.future;
  }

  @override
  Future<void> install(ReleaseInfo expected) async => calls.add('install');
  @override
  void cancel() => calls.add('cancel');
  @override
  Future<void> close() async => calls.add('close');
}

void main() {
  late _Session session;
  late UpdateController controller;
  late _Legacy legacy;
  late SettingsBloc settings;
  final button = find.byKey(const ValueKey('update_now_button'));
  setUp(() {
    session = _Session();
    legacy = _Legacy();
    controller = UpdateController(legacy);
  });
  tearDown(() async {
    await settings.close();
    controller.dispose();
    verifyNever(() => legacy.fetchLatestRelease(UpdatePlatform.windows));
    verifyNever(() => legacy.fetchLatestRelease(UpdatePlatform.linux));
  });

  Future<void> start(
    WidgetTester tester, {
    bool failSave = false,
    bool auto = true,
    String? skipped,
  }) async {
    settings = SettingsBloc(
      saveSettingsUseCase: _Save(),
      initialSettings: SettingsEntity(
        checkForUpdatesOnStartup: auto,
        skippedUpdateVersion: skipped,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: ChangeNotifierProvider<UpdateController>.value(
          value: controller,
          child: BlocProvider.value(
            value: settings,
            child: Scaffold(
              body: SignedUpdateGate(
                current: '1.0.0',
                open: (_) async => session,
                flush: (_) async {
                  session.calls.add('save');
                  if (failSave) throw StateError('busy');
                },
                quit: () => session.calls.add('quit'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> approve(WidgetTester tester) async {
    expect(find.text('Signed changes'), findsOneWidget);
    await tester.tap(button.hitTestable());
    await tester.pumpAndSettle();
    expect(session.calls, ['check false']);
    await tester.tap(find.text('DOWNLOAD AND CLOSE').hitTestable());
    await tester.pump();
    expect(find.text('DOWNLOADING UPDATE…'), findsOneWidget);
    expect(find.text('50% · 1.0 KiB / 2.0 KiB'), findsOneWidget);
    expect(find.text('256 B/s'), findsOneWidget);
    expect(find.text('About 4 s left'), findsOneWidget);
    expect(find.textContaining('saved on this download'), findsNothing);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      0.5,
    );
  }

  testWidgets(
    'a manual check honors fresh consent after startup was disabled',
    (tester) async {
      await start(tester, auto: false, skipped: '2.0.0');
      expect(session.calls, isEmpty);
      controller
        ..checkNow()
        ..checkNow();
      await tester.pumpAndSettle();
      expect(session.calls, ['check true']);
      await tester.tap(find.byKey(const ValueKey('update_later_button')));
      await tester.pumpAndSettle();
      expect(session.calls, ['check true']);
    },
  );
  testWidgets('an optional startup update waits for explicit review', (
    tester,
  ) async {
    await start(tester);
    expect(session.calls, ['check false']);
    expect(button, findsNothing);
    expect(controller.backgroundVersion, '2.0.0');
    expect(controller.startUpdate, isNull);
    expect(find.byType(SnackBar), findsNothing);
    controller.checkNow();
    expect(controller.backgroundVersion, isNull);
    await tester.pumpAndSettle();
    expect(session.calls, ['check false', 'check true']);
    expect(button.hitTestable(), findsOneWidget);
  });

  testWidgets('skipped optional offers stay hidden at startup', (tester) async {
    await start(tester, skipped: '2.0.0');
    expect(controller.backgroundVersion, isNull);
    expect(button, findsNothing);
    expect(session.calls, ['check false']);
  });
  testWidgets('save must succeed before installer handoff and quit', (
    tester,
  ) async {
    session.requiredNow = true;
    await start(tester, skipped: '2.0.0');
    expect(find.byKey(const ValueKey('update_skip_button')), findsNothing);
    await approve(tester);
    await controller.startUpdate?.call();
    expect(session.calls, ['check false', 'stage']);
    session.staged.complete();
    await tester.pumpAndSettle();
    expect(session.calls, ['check false', 'stage', 'save', 'install', 'quit']);
  });
  testWidgets(
    'a save error leaves the editor usable and prevents installation',
    (tester) async {
      session.requiredNow = true;
      await start(tester, failSave: true);
      await approve(tester);
      session.staged.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('DOWNLOADING UPDATE…'), findsNothing);
      expect(session.calls, ['check false', 'stage', 'save']);
      expect(find.textContaining('could not save your work'), findsOneWidget);
      expect(find.textContaining('busy'), findsNothing);
      controller.checkNow();
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
    },
  );
  testWidgets(
    'an invalid signed feed retries once without an unsigned fallback',
    (tester) async {
      session.fail = true;
      await start(tester);
      await tester.pump(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 6));
      expect(session.calls, ['check false', 'check false']);
      expect(button, findsNothing);
      controller.checkNow();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('could not verify this update'),
        findsOneWidget,
      );
      expect(find.textContaining('invalid signature'), findsNothing);
    },
  );
  testWidgets(
    'disposal cancels an outstanding stage and ignores late success',
    (tester) async {
      session.requiredNow = true;
      await start(tester);
      await approve(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      session.staged.complete();
      await tester.pump();
      expect(session.calls, ['check false', 'stage', 'cancel', 'close']);
      expect(controller.triggerCheck, isNull);
    },
  );
}
