// Widget tests for the io UpdateGate: the two silent-failure bugs (C1/C2)
// where a failed check or a null-changelog release never surfaced anything
// to the user because `updat`'s own `.then`/`.catchError` machinery only
// acts on a non-null `getLatestVersion()` result / non-null changelog; plus
// the A6 watchdog-vs-paused-frames race (a download completing while the
// window is minimized must not be declared a timeout and abandoned).

import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/features/updates/presentation/update_gate_io.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

/// Simulates a real check whose fetch fails end-to-end (mirrors
/// `UpdateRepositoryImpl` swallowing a network/parse error and returning
/// null) — this is the case `_getLatestVersion` must turn into a thrown
/// error rather than a silent null.
class _FailingRepo implements UpdateRepository {
  int calls = 0;
  ReleaseInfo? result;
  Completer<ReleaseInfo?>? pending;

  @override
  Future<ReleaseInfo?> fetchLatestRelease(UpdatePlatform p) async {
    calls++;
    if (pending case final request?) return await request.future;
    return result;
  }
}

class _ReleaseRepo implements UpdateRepository {
  new(this.release);
  final ReleaseInfo release;

  @override
  Future<ReleaseInfo?> fetchLatestRelease(UpdatePlatform p) async => release;
}

class _MockSave extends Mock implements SaveSettingsUseCase;

class _MockTabs extends Mock implements TabsBloc;

void main() {
  test('macOS updates target the architecture of the running app', () {
    expect(macosUpdatePlatform(Abi.macosArm64), UpdatePlatform.macosArm64);
    expect(macosUpdatePlatform(Abi.macosArm64e), UpdatePlatform.macosArm64);
    expect(macosUpdatePlatform(Abi.macosX64), UpdatePlatform.macosX64);
  });

  setUpAll(() {
    registerFallbackValue(const SettingsEntity());
    PackageInfo.setMockInitialValues(
      appName: 'getman',
      packageName: 'com.getman.app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  SettingsBloc buildSettingsBloc({bool checkForUpdatesOnStartup = true}) {
    final save = _MockSave();
    when(() => save(any())).thenAnswer((_) async {});
    return SettingsBloc(
      saveSettingsUseCase: save,
      initialSettings: SettingsEntity(
        checkForUpdatesOnStartup: checkForUpdatesOnStartup,
      ),
    );
  }

  Widget harness({
    required UpdateController controller,
    required SettingsBloc bloc,
  }) {
    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: ChangeNotifierProvider<UpdateController>.value(
        value: controller,
        child: BlocProvider.value(
          value: bloc,
          child: const Scaffold(body: UpdateGate()),
        ),
      ),
    );
  }

  group('silent startup retry', () {
    late _FailingRepo repo;
    late SettingsBloc settings;
    late UpdateController controller;
    const delay = Duration(minutes: 5);

    setUp(() {
      repo = _FailingRepo();
      settings = buildSettingsBloc();
      controller = UpdateController(repo);
    });

    tearDown(() async {
      controller.dispose();
      await settings.close();
    });

    Future<void> start(WidgetTester tester) async {
      await tester.pumpWidget(harness(controller: controller, bloc: settings));
      await tester.pumpAndSettle();
      expect(repo.calls, 1);
      expect(find.byType(SnackBar), findsNothing);
    }

    testWidgets('recovers once and waits for an explicit check', (
      tester,
    ) async {
      await start(tester);
      repo.result = const ReleaseInfo(
        version: '1.13.1',
        changelog: 'Notes',
        assetUrl: null,
      );
      await tester.pump(const Duration(minutes: 4));
      expect(repo.calls, 1);
      await tester.pump(const Duration(minutes: 1));
      expect(repo.calls, 2);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update_now_button')), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(controller.backgroundVersion, '1.13.1');
      controller.checkNow();
      expect(controller.backgroundVersion, isNull);
      await tester.pumpAndSettle();
      expect(repo.calls, 3);
      expect(find.byKey(const ValueKey('update_now_button')), findsOneWidget);
    });

    testWidgets('persistent failure stays silent and bounded', (tester) async {
      await start(tester);
      await tester.pump(delay);
      await tester.pumpAndSettle();
      await tester.pump(delay);
      expect(repo.calls, 2);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('honors disabling startup checks during the wait', (
      tester,
    ) async {
      await start(tester);
      settings.add(const UpdateCheckForUpdatesOnStartup(enabled: false));
      await tester.pump();
      await tester.pump(delay);
      expect(repo.calls, 1);
    });

    testWidgets('manual check replaces a pending retry', (tester) async {
      await start(tester);
      repo.result = const ReleaseInfo(
        version: '1.0.0',
        changelog: null,
        assetUrl: null,
      );
      controller.checkNow();
      await tester.pumpAndSettle();
      expect(find.text("You're on the latest version."), findsOneWidget);
      await tester.pump(delay);
      expect(repo.calls, 2);
    });

    testWidgets('manual check shares an ongoing startup check', (tester) async {
      final pending = repo.pending = Completer<ReleaseInfo?>();
      await start(tester);
      controller
        ..checkNow()
        ..checkNow();
      expect(repo.calls, 1);
      pending.complete(
        const ReleaseInfo(version: '1.13.1', changelog: null, assetUrl: null),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update_now_button')), findsOneWidget);
      expect(controller.manualInFlight, isFalse);
    });

    testWidgets('disposing the gate cancels the timer', (tester) async {
      await start(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(delay);
      expect(repo.calls, 1);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'C1: a failed manual check surfaces the error snackbar and resets '
    'manualInFlight',
    (tester) async {
      final controller = UpdateController(_FailingRepo());
      // Startup auto-check disabled: `updat` only re-invokes its status
      // callback when the terminal status *differs* from the last one it
      // saw. With a fake repo that fails/resolves with no real I/O delay, an
      // auto-check that also lands on `error` would leave the widget with no
      // observable transition for the manual check to fire against — so we
      // isolate the manual path here (the one the "CHECK FOR UPDATES" button
      // actually drives) instead of relying on the startup check to run.
      final bloc = buildSettingsBloc(checkForUpdatesOnStartup: false);

      await tester.pumpWidget(harness(controller: controller, bloc: bloc));
      await tester.pumpAndSettle();

      controller.checkNow();
      await tester.pumpAndSettle();

      expect(find.text("Couldn't check for updates."), findsOneWidget);
      expect(controller.manualInFlight, isFalse);
    },
  );

  testWidgets(
    'C2: a manual check with a null changelog still prompts the update '
    'dialog',
    (tester) async {
      final controller = UpdateController(
        _ReleaseRepo(
          const ReleaseInfo(
            version: '99.0.0',
            changelog: null,
            assetUrl: 'https://example.com/getman.dmg',
          ),
        ),
      );
      final bloc = buildSettingsBloc();
      await tester.pumpWidget(harness(controller: controller, bloc: bloc));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update_now_button')), findsNothing);
      controller.checkNow();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update_now_button')), findsOneWidget);
    },
  );

  testWidgets(
    'regression guard: a manual check on the latest version still shows '
    'the up-to-date snackbar',
    (tester) async {
      final controller = UpdateController(
        _ReleaseRepo(
          const ReleaseInfo(version: '1.0.0', changelog: null, assetUrl: null),
        ),
      );
      // See the C1 comment above for why the startup auto-check is disabled
      // here too — this test isolates the manual "CHECK FOR UPDATES" path.
      final bloc = buildSettingsBloc(checkForUpdatesOnStartup: false);

      await tester.pumpWidget(harness(controller: controller, bloc: bloc));
      await tester.pumpAndSettle();

      controller.checkNow();
      await tester.pumpAndSettle();

      expect(find.text("You're on the latest version."), findsOneWidget);
      expect(controller.manualInFlight, isFalse);
    },
  );

  group('browser update handoff', () {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    const assetUrl = 'https://example.com/getman.dmg';
    late _MockTabs tabs;
    late UpdateController controller;
    late SettingsBloc settings;
    late List<String> calls;

    setUp(() {
      calls = [];
      tabs = _MockTabs();
      when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
      when(() => tabs.flushPendingSaves())
          .thenAnswer((_) async => calls.add('flush'));
      settings = buildSettingsBloc();
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      controller.dispose();
      await settings.close();
    });

    Future<void> mount(
      WidgetTester tester,
      Future<bool> Function() launch, {
      String? url = assetUrl,
    }) async {
      controller = UpdateController(
        _ReleaseRepo(
          ReleaseInfo(version: '99.0.0', changelog: null, assetUrl: url),
        ),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'launch');
        final args = call.arguments as Map;
        expect(
          args['url'],
          url ?? 'https://github.com/thiagomiranda3/Getman/releases/latest',
        );
        expect(args['useSafariVC'], isFalse);
        expect(args['useWebView'], isFalse);
        calls.add('launch');
        return await launch();
      });
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: ChangeNotifierProvider<UpdateController>.value(
            value: controller,
            child: MaterialApp(
              theme: brutalistTheme(Brightness.light),
              home: Scaffold(
                body: UpdateGate(
                  debugInstallsInApp: false,
                  flush: (context) =>
                      context.read<TabsBloc>().flushPendingSaves(),
                  debugQuit: () => calls.add('quit'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.checkNow();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('update_now_button')));
      await tester.pump();
    }

    testWidgets('waits for browser acceptance and tab saves before quitting', (
      tester,
    ) async {
      final launched = Completer<bool>();
      final saved = Completer<void>();
      when(() => tabs.flushPendingSaves()).thenAnswer((_) {
        calls.add('flush');
        return saved.future;
      });
      await mount(tester, () => launched.future);
      expect(calls, ['launch']);
      launched.complete(true);
      await tester.pump();
      expect(calls, ['launch', 'flush']);
      saved.complete();
      await tester.pump();
      expect(calls, ['launch', 'flush', 'quit']);
      await tester.pumpAndSettle();
    });

    for (final throws in [false, true]) {
      testWidgets('failed browser launch (throws: $throws) keeps tabs usable '
          'and allows retry', (tester) async {
        var attempts = 0;
        await mount(tester, () async {
          if (++attempts > 1) return true;
          if (throws) throw PlatformException(code: 'launch_failed');
          return false;
        });
        expect(calls, ['launch']);
        expect(
          find.textContaining("Couldn't open your browser"),
          findsOneWidget,
        );
        await controller.startUpdate!();
        expect(calls, ['launch', 'launch', 'flush', 'quit']);
        await tester.pumpAndSettle();
      });
    }

    testWidgets(
      'a failed save leaves the editor usable after browser handoff',
      (tester) async {
        when(() => tabs.flushPendingSaves()).thenAnswer((_) async {
          calls.add('flush');
          throw StateError('private path');
        });
        await mount(tester, () async => true);
        await tester.pumpAndSettle();
        expect(calls, ['launch', 'flush']);
        expect(find.textContaining('could not save your work'), findsOneWidget);
        expect(find.textContaining('private path'), findsNothing);
        when(() => tabs.flushPendingSaves())
            .thenAnswer((_) async => calls.add('flush'));
        await controller.startUpdate!();
        expect(calls, ['launch', 'flush', 'launch', 'flush', 'quit']);
      },
    );

    testWidgets('disposing the gate during save cannot quit a new session', (
      tester,
    ) async {
      final saved = Completer<void>();
      when(() => tabs.flushPendingSaves()).thenAnswer((_) => saved.future);
      await mount(tester, () async => true);
      await tester.pumpWidget(const SizedBox.shrink());
      saved.complete();
      await tester.pump();
      expect(calls, ['launch']);
    });

    testWidgets('opening the release page without an asset keeps app open', (
      tester,
    ) async {
      // A release page is not a download handoff; see auto-update architecture.
      await mount(tester, () async => true, url: null);
      expect(calls, ['launch']);
      await tester.pumpAndSettle();
    });

    testWidgets('duplicate update commands open one download and quit once', (
      tester,
    ) async {
      final launched = Completer<bool>();
      await mount(tester, () => launched.future);
      unawaited(controller.startUpdate!());
      await tester.pump();
      expect(calls, ['launch']);
      launched.complete(true);
      await tester.pump();
      expect(calls, ['launch', 'flush', 'quit']);
      await controller.startUpdate!();
      expect(calls, ['launch', 'flush', 'quit']);
      await tester.pumpAndSettle();
    });

    testWidgets('disposed gate ignores a late browser handoff', (tester) async {
      final launched = Completer<bool>();
      await mount(tester, () => launched.future);
      await tester.pumpWidget(const SizedBox.shrink());
      launched.complete(true);
      await tester.pump();
      expect(calls, ['launch']);
    });
  });

  group('finishInAppUpdate', () {
    test('saves the workspace before launching an installer', () async {
      final calls = <String>[];
      final result = await finishInAppUpdate(
        launchInstaller: () async => calls.add('launch'),
        flushWorkspace: () async => calls.add('flush'),
        quit: () => calls.add('quit'),
      );
      expect(result, UpdateFinishResult.quitting);
      expect(calls, ['flush', 'launch', 'quit']);
    });

    test('an abandoned save cannot launch the installer', () async {
      final calls = <String>[];
      final result = await finishInAppUpdate(
        launchInstaller: () async => calls.add('launch'),
        flushWorkspace: () async => calls.add('flush'),
        quit: () => calls.add('quit'),
        isCurrent: () => false,
      );
      expect(result, UpdateFinishResult.disposed);
      expect(calls, ['flush']);
    });

    test('a failed launch keeps the app alive after saving', () async {
      final calls = <String>[];
      final result = await finishInAppUpdate(
        launchInstaller: () async => throw Exception('no such file'),
        flushWorkspace: () async => calls.add('flush'),
        quit: () => calls.add('quit'),
      );
      expect(result, UpdateFinishResult.launchFailed);
      expect(calls, ['flush']);
    });

    test('a failed save prevents launch and quit', () async {
      var quitCalled = false;
      var launched = false;
      final result = await finishInAppUpdate(
        launchInstaller: () async => launched = true,
        flushWorkspace: () async => throw Exception('hive is gone'),
        quit: () => quitCalled = true,
      );
      expect(launched, isFalse);
      expect(quitCalled, isFalse);
      expect(result, UpdateFinishResult.saveFailed);
    });
  });

  testWidgets(
    'in-app flow: confirm shows the blocking dialog; a failed download pops '
    'it, shows the error snackbar, and never quits',
    (tester) async {
      final controller = UpdateController(
        _ReleaseRepo(
          const ReleaseInfo(
            version: '99.0.0',
            changelog: null,
            assetUrl: 'https://example.com/getman-99.0.0.exe',
          ),
        ),
      );
      final bloc = buildSettingsBloc();
      var quitCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: ChangeNotifierProvider<UpdateController>.value(
            value: controller,
            child: BlocProvider.value(
              value: bloc,
              child: Scaffold(
                body: UpdateGate(
                  debugInstallsInApp: true,
                  debugQuit: () => quitCalled = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.checkNow();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('update_now_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DOWNLOAD AND CLOSE'));
      await tester.pump();

      // The blocking dialog is up while updat downloads.
      expect(find.text('DOWNLOADING UPDATE…'), findsOneWidget);

      // flutter_test's HttpClient 400s every request, so the download fails:
      // dialog popped, snackbar shown, app still alive.
      await tester.pumpAndSettle();
      expect(find.text('DOWNLOADING UPDATE…'), findsNothing);
      expect(find.text("Couldn't download the update."), findsOneWidget);
      expect(quitCalled, isFalse);
    },
  );

  group('A6: download-stall watchdog vs paused frames', () {
    const assetUrl = 'https://example.com/getman-99.0.0.exe';

    /// Installs the dart:io fakes that let updat's real in-process download
    /// succeed (or hang) under FakeAsync: an [HttpOverrides] serving the
    /// release asset without the network, and an [IOOverrides] whose fake
    /// installer [File] completes `writeAsBytes` without real disk I/O
    /// (real file futures never resolve inside the test's fake async zone).
    _InstallerIOOverrides installOverrides({required bool hangDownload}) {
      final previousHttp = HttpOverrides.current;
      HttpOverrides.global = _AssetHttpOverrides(
        assetUrl: assetUrl,
        hang: hangDownload,
      );
      final ioOverrides = _InstallerIOOverrides();
      IOOverrides.global = ioOverrides;
      addTearDown(() {
        HttpOverrides.global = previousHttp;
        IOOverrides.global = null;
      });
      return ioOverrides;
    }

    Future<void> startInAppDownload(
      WidgetTester tester, {
      required UpdateController controller,
      required SettingsBloc bloc,
      required void Function(File installer) onLaunch,
      required void Function() onQuit,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: ChangeNotifierProvider<UpdateController>.value(
            value: controller,
            child: BlocProvider.value(
              value: bloc,
              child: Scaffold(
                body: UpdateGate(
                  debugInstallsInApp: true,
                  debugInstallerLauncher: (installer) async =>
                      onLaunch(installer),
                  flush: (_) async {},
                  debugQuit: onQuit,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.checkNow();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('update_now_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DOWNLOAD AND CLOSE'));
      await tester.pump();
      expect(find.text('DOWNLOADING UPDATE…'), findsOneWidget);
    }

    testWidgets(
      'a download that completes while no frames are pumped (minimized '
      'window) cancels the watchdog instead of being declared a timeout',
      (tester) async {
        // updat reports readyToInstall only from its build(), while the
        // 10-minute stall watchdog is a frame-independent wall-clock Timer.
        // Simulate the window being minimized mid-download (frames paused on
        // GTK) with `binding.delayed`, which elapses the fake clock WITHOUT
        // pumping frames. The completion must survive crossing the watchdog
        // deadline frameless, and the finish sequence must run once frames
        // resume.
        final ioOverrides = installOverrides(hangDownload: false);
        final controller = UpdateController(
          _ReleaseRepo(
            const ReleaseInfo(
              version: '99.0.0',
              changelog: null,
              assetUrl: assetUrl,
            ),
          ),
        );
        final launchedPaths = <String>[];
        var quitCalled = false;

        await startInAppDownload(
          tester,
          controller: controller,
          bloc: buildSettingsBloc(),
          onLaunch: (installer) => launchedPaths.add(installer.path),
          onQuit: () => quitCalled = true,
        );

        // Window "minimizes" here: no frames from now until restore. 4 s of
        // clock lets _downloadLocationFor's 3 s getDownloadsDirectory
        // timeout fire and the mocked download complete — the installer is
        // fully written BEFORE the watchdog deadline.
        await tester.binding.delayed(const Duration(seconds: 4));
        expect(ioOverrides.installer?.written, isNotNull);

        // Cross the 10-minute watchdog deadline, still frameless.
        await tester.binding.delayed(const Duration(minutes: 11));

        // "Restore" the window: the first frame delivers the parked
        // readyToInstall. First-frame assert — no timeout, no error.
        await tester.pump();
        expect(find.text('The update download timed out.'), findsNothing);
        expect(find.text("Couldn't download the update."), findsNothing);

        // Drain the finish sequence (save workspace → launch installer → quit).
        // No pumpAndSettle past this point: on success the app "quits" with
        // the download dialog (indeterminate spinner) still up.
        await tester.pump();
        await tester.pump();
        expect(launchedPaths, hasLength(1));
        expect(launchedPaths.single, contains('getman-99.0.0.exe'));
        expect(quitCalled, isTrue);
      },
    );

    testWidgets(
      'a genuinely stalled download still times out (the deferred verdict '
      'needs one frame, not a completion)',
      (tester) async {
        // Guards the original stall protection now that the watchdog's
        // verdict is deferred by a frame: a download whose http.get never
        // resolves must still pop the dialog and surface the timeout.
        installOverrides(hangDownload: true);
        final controller = UpdateController(
          _ReleaseRepo(
            const ReleaseInfo(
              version: '99.0.0',
              changelog: null,
              assetUrl: assetUrl,
            ),
          ),
        );
        final launchedPaths = <String>[];
        var quitCalled = false;

        await startInAppDownload(
          tester,
          controller: controller,
          bloc: buildSettingsBloc(),
          onLaunch: (installer) => launchedPaths.add(installer.path),
          onQuit: () => quitCalled = true,
        );

        // Let the download start (3 s directory-lookup timeout) and hang,
        // then cross the watchdog deadline with frames running normally.
        // Settling is safe once the pop is issued: the dialog's exit
        // animation completes and unmounts the indeterminate spinner.
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(minutes: 11));
        await tester.pumpAndSettle();

        expect(find.text('The update download timed out.'), findsOneWidget);
        expect(find.text('DOWNLOADING UPDATE…'), findsNothing);
        expect(launchedPaths, isEmpty);
        expect(quitCalled, isFalse);
      },
    );
  });
}

/// Serves the release asset from memory so updat's real downloader (a plain
/// `package:http` GET over `dart:io`'s [HttpClient]) succeeds — or hangs
/// forever when [hang] is true — inside the widget test's fake async zone.
/// Every other URL gets a 400, mirroring flutter_test's default mock client.
class _AssetHttpOverrides extends HttpOverrides {
  new({required this.assetUrl, required this.hang});

  final String assetUrl;
  final bool hang;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient(assetUrl: assetUrl, hang: hang);
}

class _FakeHttpClient extends Fake implements HttpClient {
  new({required this.assetUrl, required this.hang});

  final String assetUrl;
  final bool hang;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final isAsset = url.toString() == assetUrl;
    return _FakeHttpClientRequest(
      statusCode: isAsset ? 200 : 400,
      hang: hang && isAsset,
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
  new({required this.statusCode, required this.hang});

  final int statusCode;
  final bool hang;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  int contentLength = -1;

  @override
  bool persistentConnection = true;

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<HttpClientResponse> close() => hang
      ? Completer<HttpClientResponse>().future
      : Future.syncValue(_FakeHttpClientResponse(statusCode: statusCode));
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  new({required this.statusCode});

  static const _bytes = <int>[0x47, 0x4d, 0x4e]; // arbitrary payload

  @override
  final int statusCode;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_bytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeHttpHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {}
}

/// Routes only the installer path to an in-memory [File] (real file futures
/// never resolve under FakeAsync); everything else stays real dart:io.
final class _InstallerIOOverrides extends IOOverrides {
  _FakeInstallerFile? installer;

  @override
  File createFile(String path) {
    if (path.contains('getman-99.0.0')) {
      return installer ??= _FakeInstallerFile(path);
    }
    return super.createFile(path);
  }
}

class _FakeInstallerFile extends Fake implements File {
  new(this.path);

  @override
  final String path;

  List<int>? written;

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    written = bytes;
    return this;
  }
}
