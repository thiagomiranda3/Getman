// Full-DI boot harness for the REAL MainScreen widget — supersedes the
// "pumping the real MainScreen is not feasible" note in
// main_screen_actions_test.dart (which still covers the Action-callback
// logic in isolation). The recipe that makes it feasible:
//
//   1. Boot the real DI container in a fresh temporary directory on the VM
//      or the Chrome test runner's disposable IndexedDB origin on Web.
//      Use tester.runAsync so Hive IO completes outside the FakeAsync zone.
//   2. Pump the real `MyApp` from lib/main.dart (full repository/bloc provider
//      tree, go_router, root Shortcuts map), which routes to MainScreen.
//   3. NEVER `pumpAndSettle` — theme ambient tickers may animate forever.
//      All pumping is bounded: `_pumpBounded` alternates a real-event-loop
//      yield (`runAsync` + tiny delay, so Hive IO events land) with fixed
//      `pump` frames (so the fake zone's queued microtasks/bloc emissions
//      flush into the tree).
//
// Two boot-time landmines are defused the same way the E2E harness does:
// the startup update check is disabled on the freshly-seeded SettingsBloc
// (otherwise UpdateGate hits GitHub), and PackageInfo gets mock values
// (UpdateGate's unawaited PackageInfo.fromPlatform() would otherwise throw
// MissingPluginException into the test zone). A fresh profile boots the
// default CLASSIC theme, which is calm by design (identity scaffoldBackground,
// no ambient ticker), so bounded pumps leave no runaway animations behind.
//
// Shortcuts note: under `flutter test`, defaultTargetPlatform is android, so
// the root Shortcuts map is built with Ctrl (not Meta) as the primary
// modifier — keyboard tests below therefore send Ctrl chords.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:dio/dio.dart'
    show HttpClientAdapter, RequestOptions, ResponseBody;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/network/network_service.dart' show NetworkService;
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_backend.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/home/presentation/widgets/empty_tabs_placeholder.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/home/presentation/widgets/side_menu.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_workspace.dart';
import 'package:getman/features/scripting/domain/entities/script_output.dart';
import 'package:getman/features/scripting/domain/entities/script_request_patch.dart';
import 'package:getman/features/scripting/domain/logic/script_cancellation.dart';
import 'package:getman/features/scripting/domain/repositories/script_runtime_repository.dart';
import 'package:getman/features/scripting/domain/repositories/script_trust_repository.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/screens/request_view.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/main.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart' show Mock, verify, when;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:re_editor/re_editor.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import '../../../tabs/support/script_execution_harness.dart';

/// Desktop-sized test surface (mirrors integration_test's kE2eWindowSize):
/// inline side menu + full tab strip.
const Size _desktopSize = Size(1500, 950);

/// At or below the 900 px tablet threshold the shell switches to drawer
/// navigation (see lib/core/theme/responsive.dart, kTabletMax).
const Size _drawerSize = Size(860, 900);

/// Bounded stand-in for pumpAndSettle: each round first yields to the REAL
/// event loop (so Hive file-IO futures started by the blocs complete), then
/// pumps a fixed-duration frame (so the fake zone's queued microtasks and the
/// resulting rebuilds flush).
Future<void> _pumpBounded(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Awaits [future] while keeping BOTH event loops moving. A future whose
/// continuations were queued in the widget test's FakeAsync zone (e.g. a Hive
/// write issued by a bloc created inside pumpWidget) can only complete when
/// `pump` flushes that zone's microtasks — awaiting it inside
/// `tester.runAsync` deadlocks (runAsync blocks the test without pumping;
/// this is exactly how the first draft of this harness hung). So: start the
/// future in the test zone, then alternate real-event-loop yields (for the
/// underlying file IO) with pumps (for the fake-zone continuations) until it
/// resolves.
Future<T> _awaitWithPumps<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  // Side-listener only — errors are swallowed here because the caller
  // re-awaits [future] at the end, where a failure still surfaces.
  unawaited(
    future.then<void>((_) => done = true, onError: (Object _) => done = true),
  );
  var rounds = 0;
  while (!done && rounds < 400) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    rounds++;
  }
  if (!done) {
    fail('_awaitWithPumps: future did not resolve within $rounds rounds');
  }
  return await future;
}

// Hive on Web names IndexedDB databases after their boxes, ignoring paths.
// Never open or delete a pre-existing profile on this test origin.
const List<String> _bootBoxes = [
  HiveBoxes.settings,
  ...StorageBackend.boxNames,
];

/// Boot a fresh real app at [window] and register cleanup before opening Hive.
Future<void> _bootGetman(
  WidgetTester tester, {
  Size window = _desktopSize,
  bool waitBeforeMount = false,
  ScriptRuntime? runtime,
  ExecuteRequestUseCase? execute,
  HistoryRepository? history,
  List<String>? posts,
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final tempDir = kIsWeb
      ? null
      : (await tester.runAsync(
          () => Directory.systemTemp.createTemp('getman_main_screen_boot'),
        ))!;
  if (kIsWeb) {
    // A pending restore could populate otherwise-empty stores on startup.
    const beforeBoot = [..._bootBoxes, HiveBoxes.pendingRestore];
    expect(
      await tester.runAsync(() => Future.wait(beforeBoot.map(Hive.boxExists))),
      everyElement(isFalse),
      reason: 'Boot tests need a fresh browser profile.',
    );
  }
  addTearDown(() async {
    // Unmount first so every bloc/ticker/timer disposes with the tree, then
    // drain any in-flight fake-zone Hive writes before di.reset() calls
    // Hive.close() (which awaits them — see _awaitWithPumps).
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpBounded(tester, rounds: 4);
    await _awaitWithPumps(tester, di.reset());
    if (tempDir == null) {
      await tester.runAsync(
        () => Future.wait(_bootBoxes.map(Hive.deleteBoxFromDisk)),
      );
    } else if (tempDir.existsSync()) {
      await tester.runAsync(() => tempDir.delete(recursive: true));
    }
  });

  final settings = (await tester.runAsync(
    () => di.init(storageDirectoryOverride: tempDir?.path),
  ))!;

  // Mirror integration_test/support/app_harness.dart's
  // disableStartupUpdateCheck: a fresh profile defaults
  // checkForUpdatesOnStartup=true and UpdateGate would call GitHub.
  await tester.runAsync(() async {
    final settingsBloc = di.sl<SettingsBloc>();
    if (settingsBloc.state.settings.checkForUpdatesOnStartup) {
      settingsBloc.add(const UpdateCheckForUpdatesOnStartup(enabled: false));
      await settingsBloc.stream.firstWhere(
        (s) => !s.settings.checkForUpdatesOnStartup,
      );
    }
  });

  if (kIsWeb || runtime != null || execute != null || history != null) {
    di.sl.pushNewScope();
    if (kIsWeb) {
      final methods = posts ?? <String>[];
      final dio = NetworkService.buildDio()
        ..httpClientAdapter = _BrowserPostAdapter(methods);
      di.sl.registerSingleton(
        NetworkService(dio: dio),
        dispose: (_) => dio.close(force: true),
      );
      if (posts == null) {
        addTearDown(() => expect(methods, isEmpty));
      }
    }
    if (history != null) {
      di.sl.registerSingleton<HistoryRepository>(history);
    }
    if (runtime != null) {
      di.sl
        ..registerSingleton<ScriptRuntimeRepository>(runtime)
        ..registerSingleton<ScriptTrustRepository>(ScriptTrust());
    }
    if (execute != null) {
      di.sl.registerSingleton<ExecuteRequestUseCase>(execute);
    }
  }
  final app = MyApp.forStartup(initialSettings: settings);
  if (waitBeforeMount) {
    // Let storage beat the first shell frame, then check that mounting
    // consumes the loaded snapshot without scheduling another load.
    final bloc = di.sl<TabsBloc>();
    if (bloc.state.activeTab == null) {
      await _awaitWithPumps(
        tester,
        bloc.stream.firstWhere((state) => state.activeTab != null),
      );
    }
    final activeId = bloc.state.activeTab!.tabId;
    final loading = <bool>[];
    final subscription = bloc.stream.listen(
      (state) => loading.add(state.isLoading),
    );
    addTearDown(subscription.cancel);
    await tester.pumpWidget(app);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(_chipTabIds(tester), [activeId]);
    expect(
      find.byKey(const ValueKey('url_field')).hitTestable(),
      findsOneWidget,
    );
    expect(bloc.state.activeTab?.tabId, activeId);
    expect(loading, isNot(contains(true)));
  } else {
    await tester.pumpWidget(app);
  }
  await _pumpBounded(tester);
}

/// The tab ids currently shown in the strip, in strip order.
List<String> _chipTabIds(WidgetTester tester) => tester
    .widgetList<RequestTabChip>(find.byType(RequestTabChip))
    .map((chip) => chip.tabId)
    .toList();

/// Sends a Ctrl (+ optional Shift) chord — the primary modifier under
/// `flutter test` (defaultTargetPlatform == android → useMeta:false).
Future<void> _pressCtrl(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

// Browsers deliver Ctrl/Cmd+V through the DOM. The separate browser paste
// tests cover that event. Exercise the URL's explicit Paste action here so
// the asynchronous clipboard channel remains controlled by the test.
Future<void> _pasteUrl(WidgetTester tester) async {
  if (!kIsWeb) {
    await _pressCtrl(tester, LogicalKeyboardKey.keyV);
    return;
  }
  final focused = find.byWidgetPredicate(
    (w) =>
        w is TextField &&
        w.key == const ValueKey('url_field') &&
        w.focusNode!.hasPrimaryFocus,
  );
  Actions.invoke(
    tester.element(focused),
    const PasteTextIntent(SelectionChangedCause.toolbar),
  );
}

// Keep the normal send pipeline on the web. Only replace Dio's transport,
// since Chrome cannot bind the loopback fixture used on the VM.
class _BrowserPostAdapter implements HttpClientAdapter {
  new(this.methods);

  final List<String> methods;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    methods.add(options.method);
    await requestStream?.drain<void>();
    return ResponseBody.fromString('created', 201);
  }

  @override
  void close({bool force = false}) {}
}

Future<({String origin, List<String> methods})> _startLocalPost(
  WidgetTester tester,
) async {
  final methods = <String>[];
  if (kIsWeb) return (origin: 'https://example.invalid', methods: methods);
  final previous = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() {
    HttpOverrides.global = previous;
  });
  final server = (await tester.runAsync(() async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api.listen((req) async {
      methods.add(req.method);
      await req.drain<void>();
      req.response
        ..persistentConnection = false
        ..statusCode = 201
        ..write('created');
      await req.response.close();
    });
    return api;
  }))!;
  addTearDown(() => server.close(force: true));
  return (origin: 'http://127.0.0.1:${server.port}', methods: methods);
}

void _oneTimeInputCases() {
  for (final source in ['header', 'pre-request script', 'no prompt']) {
    testWidgets('focus moves during clean preflight, $source', (tester) async {
      final execute = _RecordSends();
      final needsInput = source != 'no prompt';
      final scripted = source == 'pre-request script';
      const header = {'X-Code': r'{{$prompt:OTP}}'};
      final runtime = ScriptRuntime()
        ..run = (_) async =>
            ScriptOutput(requestPatch: ScriptRequestPatch(headerSets: header));
      await _bootGetman(
        tester,
        runtime: scripted ? runtime : null,
        execute: needsInput ? null : execute,
      );
      final bloc = di.sl<TabsBloc>();
      final tab = bloc.state.activeTab!;
      bloc.add(
        UpdateTab(
          tab.copyWith(
            config: tab.config.copyWith(
              url: 'https://example.invalid/check',
              headers: source == 'header'
                  ? header
                  : const {'X-Id': r'{{$guid}}'},
              scripts: scripted
                  ? const RequestScripts(preRequest: '/* add input */')
                  : const RequestScripts(),
            ),
          ),
        ),
      );
      await tester.pump();
      final url = find.byKey(const ValueKey('url_field')).hitTestable();
      await tester.tap(url);
      await tester.pump();
      final filter = find.byKey(const ValueKey('collections_search_field'));
      final focus = tester
          .widget<EditableText>(
            find.descendant(of: filter, matching: find.byType(EditableText)),
          )
          .focusNode;
      final pending = showPreflight(
        tester.element(url),
        bloc.state.activeTab!,
        send: true,
      );
      focus.requestFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      expect(focus.hasPrimaryFocus, isTrue);
      await _awaitWithPumps(tester, pending);
      await _pumpBounded(tester);
      final prompt = find.byKey(const ValueKey('name_prompt_field'));
      if (prompt.evaluate().isNotEmpty) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpBounded(tester);
        fail('Input for a send took over the collection filter.');
      }
      expect(focus.hasPrimaryFocus, isTrue);
      if (scripted) expect(runtime.inputs, hasLength(1));
      if (needsInput) {
        expect(
          bloc.state.activeTab!.scriptExecutionResult?.inputInterrupted,
          isTrue,
        );
        expect(bloc.state.activeTab!.response, isNull);
      } else {
        expect(execute.sent, hasLength(1));
      }
    });
  }

  for (final action in ['palette', 'button', 'approval']) {
    testWidgets('one-time input after deliberate $action', (tester) async {
      await _bootGetman(tester);
      final bloc = di.sl<TabsBloc>();
      final tab = bloc.state.activeTab!;
      bloc.add(
        UpdateTab(
          tab.copyWith(
            config: tab.config.copyWith(
              url: 'https://example.invalid/check',
              headers: {
                'X-Code': r'{{$prompt:OTP}}',
                if (action == 'approval') 'X-Other': '{{missing}}',
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('url_field')).hitTestable());
      await tester.pump();
      if (action == 'palette') {
        await _pressCtrl(tester, LogicalKeyboardKey.keyK);
        await _pumpBounded(tester);
        await tester.enterText(
          find.byKey(const ValueKey('palette_search_field')),
          '>${english.sendRequest}',
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await tester.tap(
          find.byKey(const ValueKey('send')),
          kind: PointerDeviceKind.mouse,
        );
      }
      await _pumpBounded(tester);
      if (action == 'approval') {
        await tester.tap(find.text(english.workAnyway).hitTestable());
        await _pumpBounded(tester);
      }
      final input = find.byKey(const ValueKey('name_prompt_field'));
      expect(input.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpBounded(tester);
      expect(input, findsNothing);
      expect(bloc.state.activeTab!.isSending, isFalse);
      expect(bloc.state.activeTab!.response, isNull);
    });
  }

  for (final action in [
    'switch tab',
    'return to tab',
    'dismiss preview',
    'new edit',
    'different dialog',
    'complete',
  ]) {
    testWidgets('late one-time input: $action', (tester) async {
      final target = await _startLocalPost(tester);
      final gate = Completer<ScriptOutput>();
      final runtime = ScriptRuntime()..run = (_) => gate.future;
      await _bootGetman(tester, runtime: runtime, posts: target.methods);
      final bloc = di.sl<TabsBloc>();
      if (action == 'dismiss preview') {
        bloc.add(const AddTab());
        await _pumpBounded(tester);
      }
      final original = bloc.state.activeTab!;
      final config = original.config.copyWith(
        url: '${target.origin}/ask',
        method: 'POST',
        headers: const {
          'X-Code': r'{{$prompt:OTP}}',
          'X-Second': r'{{$prompt:SECOND}}',
        },
        scripts: const RequestScripts(preRequest: '/* hold */'),
      );
      bloc.add(UpdateTab(original.copyWith(config: config)));
      await _pumpBounded(tester);
      await tester.tap(find.byKey(const ValueKey('url_field')).hitTestable());
      await tester.pump();
      await _pressCtrl(tester, LogicalKeyboardKey.enter);
      await _pumpBounded(tester);
      expect(runtime.inputs, hasLength(1));
      expect(bloc.state.activeTab?.isSending, isTrue);
      final prompt = find.byKey(const ValueKey('name_prompt_field'));
      expect(prompt, findsNothing);
      switch (action) {
        case 'switch tab' || 'return to tab':
          await _pressCtrl(tester, LogicalKeyboardKey.keyN);
          await _pumpBounded(tester);
          await tester.enterText(
            find.byKey(const ValueKey('url_field')).hitTestable(),
            'next.invalid',
          );
          await tester.pump();
          if (action == 'return to tab') bloc.add(ActivateTab(original.tabId));
        case 'dismiss preview':
          final draft = bloc.state.activeDraft;
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          try {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            expect(find.textContaining('Quick switcher'), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } finally {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          }
          await _pumpBounded(tester);
          expect(bloc.state.activeDraft, draft);
          expect(find.textContaining('Quick switcher'), findsNothing);
        case 'new edit':
          await tester.enterText(
            find.byKey(const ValueKey('url_field')).hitTestable(),
            'next.invalid',
          );
        case 'different dialog':
          await _pressCtrl(tester, LogicalKeyboardKey.keyK);
        case 'complete':
          break;
      }
      await _pumpBounded(tester);
      final focus = FocusManager.instance.primaryFocus;
      gate.complete(ScriptOutput());
      await _pumpBounded(tester);
      if (action == 'complete') {
        for (final hint in ['OTP', 'SECOND']) {
          expect(prompt.hitTestable(), findsOneWidget);
          expect(
            tester.widget<TextField>(prompt.hitTestable()).decoration?.hintText,
            hint,
          );
          await tester.enterText(prompt.hitTestable(), 'test-input');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await _pumpBounded(tester);
        }
        expect(target.methods, ['POST']);
        expect(bloc.state.activeTab!.response?.statusCode, 201);
        return;
      }
      expect(prompt, findsNothing);
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(target.methods, isEmpty);
      final previous = bloc.state.findTab(original.tabId)!;
      expect(previous.isSending, isFalse);
      expect(previous.scriptExecutionResult?.cancelled, isTrue);
      expect(previous.response, isNull);
      expect(previous.responseHistory, isEmpty);
      if (action == 'different dialog') {
        expect(
          find.byKey(const ValueKey('palette_search_field')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpBounded(tester);
      }
      if (action == 'switch tab') {
        expect(bloc.state.activeTab?.config.url, 'next.invalid');
        bloc.add(ActivateTab(original.tabId));
        await _pumpBounded(tester);
      }
      expect(
        find.text('Request not sent. Send again to enter the required value.'),
        findsOneWidget,
      );
    });
  }
}

void _mockPackageInfo() {
  setUpAll(() {
    // UpdateGate fires an unawaited PackageInfo.fromPlatform() in initState;
    // without mock values the missing platform channel throws into the zone.
    PackageInfo.setMockInitialValues(
      appName: 'getman',
      packageName: 'com.getman.app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });
}

void main() {
  _mockPackageInfo();
  _keyboardRouteTests();
  group('MainScreen full boot', () {
    group('Palette ownership', () {
      testWidgets('a closed tab refreshes the list without losing the query', (
        tester,
      ) async {
        await _bootGetman(tester);
        final tabs = di.sl<TabsBloc>();
        final original = tabs.state.activeTab!;
        const address = 'https://example.test/uniqueclosingtab';
        tabs.add(
          const AddTab(
            config: HttpRequestConfigEntity(id: 'closing', url: address),
          ),
        );
        await _pumpBounded(tester);
        final closing = tabs.state.activeTab!;
        await _pressCtrl(tester, LogicalKeyboardKey.keyK);
        await _pumpBounded(tester);
        final field = find.byKey(const ValueKey('palette_search_field'));
        await tester.enterText(field, 'uniqueclosingtab');
        await _pumpBounded(tester);
        final choice = find.text(address).hitTestable();
        expect(choice, findsOneWidget);
        tabs.add(RemoveTab(closing.tabId));
        await _pumpBounded(tester);
        expect(tabs.state.findTab(closing.tabId), isNull);
        expect(choice, findsOneWidget);
        await tester.tap(choice);
        await _pumpBounded(tester);
        expect(find.text('Results updated'), findsOneWidget);
        expect(choice, findsNothing);
        expect(
          tester.widget<TextField>(field).controller!.text,
          'uniqueclosingtab',
        );
        expect(tabs.state.activeTab!.tabId, original.tabId);
      });

      for (final change in [
        'unchanged',
        'focus',
        'away and back',
        'draft',
        'pin',
        'split',
      ]) {
        testWidgets('$change before activation', (tester) async {
          final recorder = _RecordSends();
          await _bootGetman(tester, execute: recorder);
          final tabs = di.sl<TabsBloc>();
          final other = tabs.state.activeTab!;
          tabs
            ..add(
              UpdateTab(
                other.copyWith(
                  config: other.config.copyWith(
                    url: 'https://other.invalid',
                    method: 'POST',
                  ),
                ),
              ),
            )
            ..add(
              const AddTab(
                config: HttpRequestConfigEntity(
                  id: 'first',
                  url: 'https://first.invalid',
                  method: 'POST',
                ),
              ),
            );
          await _pumpBounded(tester);
          final target = tabs.state.activeTab!;
          expect(target.config.url, 'https://first.invalid');
          if (change == 'split') {
            tabs.add(SetSplitView(other.tabId));
            await _pumpBounded(tester);
          }
          await _pressCtrl(tester, LogicalKeyboardKey.keyK);
          await _pumpBounded(tester);
          final command = switch (change) {
            'pin' => 'Pin tab',
            'split' => 'Exit split view',
            _ => 'Send request',
          };
          await tester.enterText(
            find.byKey(const ValueKey('palette_search_field')),
            '>$command',
          );
          await _pumpBounded(tester);
          expect(find.text(command).hitTestable(), findsOneWidget);
          switch (change) {
            case 'focus' || 'away and back':
              tabs.add(ActivateTab(other.tabId));
              if (change == 'away and back') {
                tabs.add(ActivateTab(target.tabId));
              }
            case 'draft':
              tabs.add(
                UpdateTab(
                  target.copyWith(
                    config: target.config.copyWith(
                      url: 'https://revised.invalid',
                    ),
                  ),
                ),
              );
            case 'pin':
              tabs.add(ToggleTabPin(target.tabId));
            case 'split':
              tabs.add(const AddTab());
            default:
              break;
          }
          await _pumpBounded(tester);
          final before = tabs.state;
          await tester.tap(find.text(command).hitTestable());
          await _pumpBounded(tester);
          if (change == 'unchanged') {
            expect(recorder.sent.single.url, 'https://first.invalid');
          } else {
            expect(recorder.sent, isEmpty);
            expect(tabs.state.activeTab?.isPinned, before.activeTab?.isPinned);
            expect(tabs.state.splitLeftId, before.splitLeftId);
            expect(tabs.state.splitRightId, before.splitRightId);
          }
        });
      }
    });

    _oneTimeInputCases();
    Future<void> tool(WidgetTester tester, String name) async {
      await tester.tap(find.byTooltip('Request tools'));
      await _pumpBounded(tester);
      await tester.tap(find.text(name).hitTestable().first);
      await _pumpBounded(tester);
    }

    testWidgets(
      'universal search saves a live filter and restores from trash',
      (tester) async {
        await _bootGetman(tester);
        final collections = di.sl<CollectionsBloc>()
          ..add(
            const SaveRequestToCollection(
              'Invoices',
              HttpRequestConfigEntity(id: 'config', body: 'quarterly billing'),
              id: 'invoice',
            ),
          );
        await _pumpBounded(tester);
        await tester.tap(
          find.byTooltip('Universal search').hitTestable().first,
        );
        await _pumpBounded(tester);
        await tester.enterText(
          find.byKey(const ValueKey('workspace_search')),
          '"quarterly billing"',
        );
        await _pumpBounded(tester);
        await tester.tap(find.byTooltip('Tags').hitTestable().last);
        await _pumpBounded(tester);
        final prompt = find.byKey(const ValueKey('name_prompt_field'));
        await tester.enterText(prompt, 'Sales, Billing');
        await tester.pump();
        await tester.tap(find.text('SAVE').hitTestable().last);
        await _pumpBounded(tester);
        expect(collections.state.library.tags['invoice'], {'sales', 'billing'});
        await tester.tap(find.byTooltip('Save smart collection'));
        await _pumpBounded(tester);
        await tester.enterText(prompt, 'Quarterly');
        await tester.pump();
        await tester.tap(find.text('SAVE').hitTestable().last);
        await _pumpBounded(tester);
        expect(find.text('Quarterly'), findsOneWidget);
        expect(find.byTooltip('Tags'), findsOneWidget);
        collections.add(const DeleteNode('invoice'));
        await _pumpBounded(tester);
        expect(find.byTooltip('Tags'), findsNothing);
        await tester.tap(find.widgetWithText(ChoiceChip, 'Trash'));
        await _pumpBounded(tester);
        await tester.tap(find.byTooltip('Restore').hitTestable().last);
        await _pumpBounded(tester);
        expect(collections.state.collections.single.id, 'invoice');
        expect(collections.state.library.trash, isEmpty);
        await tester.tap(find.text('CLOSE').hitTestable().last);
        await _pumpBounded(tester);
      },
    );

    testWidgets(
      kIsWeb
          ? 'MCP sharing is unavailable in browser request tools'
          : 'MCP sharing starts disabled in diagnostics mode',
      (tester) async {
        await _bootGetman(tester);
        if (kIsWeb) {
          // A browser cannot host the inbound listener (architecture/mcp.md).
          await tester.tap(find.byTooltip('Request tools'));
          await _pumpBounded(tester);
          expect(find.text(english.workQuick).hitTestable(), findsOneWidget);
          expect(find.text(english.workMcpServer), findsNothing);
          final state = agentShellKey.currentContext!
              .read<AgentServerCubit>()
              .state;
          expect(state.supported, isFalse);
          expect(state.running, isFalse);
          return;
        }
        await tool(tester, 'MCP server');
        expect(find.text('Diagnostics only'), findsOneWidget);
        expect(find.text('Start session'), findsOneWidget);
        expect(find.text('Copy token'), findsNothing);
        await tester.tap(find.text('Start session'));
        await _pumpBounded(tester);
        expect(find.text('Copy token'), findsOneWidget);
        expect(find.text('tab-1'), findsOneWidget);
        await tester.tap(find.text('CLOSE').hitTestable().last);
        await _pumpBounded(tester);
        expect(find.text('MCP server · Diagnostics only'), findsOneWidget);
        await tester.tap(find.text('STOP').hitTestable().first);
        await _pumpBounded(tester);
        expect(find.text('MCP server · Diagnostics only'), findsNothing);
      },
    );

    // Needs two native loopback sockets, including the app's MCP server.
    testWidgets('MCP full access drives the real editor and HTTP pipeline', (
      tester,
    ) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() {
        HttpOverrides.global = previous;
      });
      final received = <String>[];
      final api = (await tester.runAsync(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((req) async {
          received.add(await utf8.decoder.bind(req).join());
          req.response
            ..persistentConnection = false
            ..statusCode = 201
            ..write('created');
          await req.response.close();
        });
        return server;
      }))!;
      addTearDown(() => api.close(force: true));
      await _bootGetman(tester);
      await tool(tester, 'MCP server');
      await tester.tap(find.text('Full access'));
      await _pumpBounded(tester);
      await tester.tap(find.text('Start session'));
      await _pumpBounded(tester);
      final server = agentShellKey.currentContext!.read<AgentServerCubit>();
      expect(server.state.running, isFalse);
      await tester.tap(find.text('Start session').hitTestable().last);
      await _pumpBounded(tester);
      expect(server.state.full, isTrue);
      final client = await _awaitWithPumps(
        tester,
        McpService().connect(
          server.state.url,
          headers: {'Authorization': 'Bearer ${server.connectionToken()}'},
        ),
      );
      addTearDown(client.close);
      Future<AgentJson> call(String name, [AgentJson args = const {}]) async {
        final reply = await _awaitWithPumps(
          tester,
          client.callTool('getman_$name', args),
        );
        expect(reply.isError, isFalse, reason: '$name ${reply.textBlocks}');
        return jsonDecode(reply.textBlocks.single) as AgentJson;
      }

      final tools = await _awaitWithPumps(tester, client.listTools());
      expect(tools.map((e) => e.name), contains('getman_workspace'));
      expect(
        (await _awaitWithPumps(
          tester,
          client.callTool('getman_screenshot', {}),
        )).isError,
        isTrue,
      );
      await tester.tap(find.text('CLOSE').hitTestable().last);
      await _pumpBounded(tester);
      final ui = await call('ui', {'action': 'list', 'query': 'Request tools'});
      expect(ui['controls'], isNotEmpty);
      await call('ui', {'action': 'tap', 'name': 'Request tools'});
      await _pumpBounded(tester);
      expect(find.text('Snippet library').hitTestable(), findsWidgets);
      await call('key', {'action': 'escape'});
      await _pumpBounded(tester);
      final folder = (await call('collection', {
        'action': 'create_folder',
        'name': 'Customers',
      }))['node'];
      final panel = (await call('panel', {
        'action': 'create',
        'name': 'Requests',
      }))['panel'];
      final env = (await call('environments', {
        'action': 'create',
        'name': 'Fixture',
        'variables': {'base': 'http://127.0.0.1:${api.port}'},
      }))['environment'];
      await call('environments', {'action': 'activate', 'environment': env});
      final tab = (await call('new_tab', {
        'url': '{{base}}/customers',
        'method': 'POST',
      }))['tab'];
      await call('edit_request', {'tab': tab, 'body': '{"id":42}'});
      final node = (await call('save_request', {
        'tab': tab,
        'parent': folder,
        'name': 'Create customer',
      }))['node'];
      await call('collection', {
        'action': 'rename',
        'node': node,
        'name': 'Create',
      });
      expect(
        (await call('list_collections', {'parent': folder}))['nodes'],
        hasLength(1),
      );
      expect((await call('workspace'))['activePanel'], panel);
      expect((await call('get_request', {'tab': tab}))['body'], '{"id":42}');
      await call('organize', {
        'action': 'tags',
        'node': folder,
        'tags': ['Clients'],
      });
      await call('organize', {
        'action': 'save_smart',
        'name': 'Writes',
        'query': 'tag:clients method:POST',
      });
      final matches = await call('search', {'name': 'Writes'});
      expect((matches['results']! as List).single, containsPair('node', node));
      final sent = await call('request_send', {'tab': tab});
      expect(sent['dispatched'], isTrue);
      await _pumpBounded(tester);
      for (
        var i = 0;
        i < 15 && di.sl<TabsBloc>().state.tabs.any((t) => t.isSending);
        i++
      ) {
        await _pumpBounded(tester, rounds: 2);
      }
      final result = await call('get_response', {'tab': tab, 'limit': 4});
      expect(received, ['{"id":42}'], reason: '$result');
      final response = result['response']! as AgentJson;
      expect(response['status'], 201);
      final event = await call('wait_for_event', {
        'tab': tab,
        'after': sent['cursor'],
        'event': 'response',
        'timeoutMs': 0,
      });
      expect(event['status'], 201);
      expect(response['body'], 'crea');
      expect(response['nextOffset'], 4);
      final copy = (await call('tab', {
        'action': 'duplicate',
        'tab': tab,
      }))['tab'];
      await call('tab', {'action': 'pin', 'tab': copy});
      await call('tab', {'action': 'split', 'tab': tab});
      expect((await call('workspace'))['splitRight'], tab);
      await call('exit_split');
      await call('tab', {'action': 'close', 'tab': tab});
      expect((await call('workspace'))['activeTab'], copy);
      await call('reopen_tab');
      final shot = await _awaitWithPumps(
        tester,
        client.callTool('getman_screenshot', {}),
      );
      expect(
        shot.rawBlocks.last['type'],
        'image',
        reason: '${shot.textBlocks}',
      );
      final position = tester.getCenter(find.byTooltip('Request tools'));
      await call('pointer', {
        'action': 'click',
        'x': position.dx,
        'y': position.dy,
      });
      await _pumpBounded(tester);
      expect(find.text('Snippet library').hitTestable(), findsWidgets);
      await call('key', {'action': 'escape'});
      await _pumpBounded(tester);
      expect(find.text('Snippet library').hitTestable(), findsNothing);
      final urlField = find.byKey(const ValueKey('url_field')).hitTestable();
      final urlPos = tester.getCenter(urlField.first);
      await call('pointer', {
        'action': 'click',
        'x': urlPos.dx,
        'y': urlPos.dy,
      });
      await call('type_text', {'text': '{{base}}/edited', 'replace': true});
      await _pumpBounded(tester);
      expect(
        (await call('get_request', {'tab': tab}))['url'],
        '{{base}}/edited',
      );
      final imported = await call('import_request', {
        'action': 'curl',
        'text': 'curl https://example.test/example',
      });
      final exported = await call('export', {
        'action': 'http',
        'tab': imported['tab'],
      });
      expect(exported['text'], contains('GET https://example.test/example'));
      final json = await call('export', {'action': 'postman', 'node': folder});
      expect(json['text'], contains('Create'));
      await call('collection', {'action': 'delete', 'node': folder});
      await _pumpBounded(tester);
      await tester.tap(find.text('DELETE').hitTestable().last);
      await _pumpBounded(tester);
      expect(
        (await call('organize', {'action': 'trash'}))['trash'],
        hasLength(1),
      );
      await call('organize', {'action': 'restore', 'node': folder});
      await _pumpBounded(tester);
      expect((await call('organize', {'action': 'trash'}))['trash'], isEmpty);
      expect(
        (await call('search', {'name': 'Writes'}))['results'],
        hasLength(1),
      );
      await _awaitWithPumps(tester, server.stop());
    }, skip: kIsWeb);

    testWidgets('opening a sibling keeps the background editor instance', (
      tester,
    ) async {
      await _bootGetman(tester);
      final first = find.byType(RequestView).first;
      final editor = tester.widget<RequestView>(first);
      tester.element(first).read<TabsBloc>().add(const AddTab());
      await tester.pump();
      await tester.pump();
      final old = find.byKey(editor.key!, skipOffstage: false);
      expect(tester.widget<RequestView>(old), same(editor));
      expect(
        tester.widget<RequestView>(find.byType(RequestView).first).tabId,
        isNot(editor.tabId),
      );
      await tester.pumpAndSettle();
    });
    testWidgets(
      'snippets skip the strip and group edits skip the editor stack',
      (tester) async {
        await _bootGetman(tester);
        final chip = find.byType(RequestTabChip).first;
        final context = tester.element(chip);
        final library = context.read<EditorLibraryCubit>();
        final before = tester.widget<RequestTabChip>(chip);
        final stack = tester.widget<TabContentStack>(
          find.byType(TabContentStack),
        );
        library.snippet('example', (kind: SnippetKind.body, text: '{}'));
        await tester.pump();
        await tester.pump();
        expect(tester.widget<RequestTabChip>(chip), same(before));
        library.group(before.tabId, 'Users', 0);
        await tester.pump();
        await tester.pump();
        expect(find.text('Users · 1'), findsOneWidget);
        expect(
          tester.widget<TabContentStack>(find.byType(TabContentStack)),
          same(stack),
        );
      },
    );
    testWidgets('snippet and variable dialogs edit the same request', (
      tester,
    ) async {
      await _bootGetman(tester);
      final bloc = di.sl<TabsBloc>();
      await tool(tester, 'Snippet library');
      await tester.tap(find.text('New snippet').hitTestable().last);
      await _pumpBounded(tester);
      final fields = find.byType(TextField).hitTestable();
      await tester.enterText(fields.first, 'Customer');
      await tester.enterText(fields.last, '{"user":"{{userId}}"}');
      await tester.tap(
        find.widgetWithText(FilledButton, 'SAVE').hitTestable().last,
      );
      await _pumpBounded(tester);
      await tester.tap(find.text('Customer').hitTestable().first);
      await _pumpBounded(tester);
      await tester.tap(find.text('Replace').hitTestable().first);
      await _pumpBounded(tester);
      await tester.tap(find.text('Replace').hitTestable().last);
      await _pumpBounded(tester);
      expect(bloc.state.tabs.single.config.body, contains('{{userId}}'));
      await tool(tester, 'Variable explorer');
      await tester.tap(find.text('userId').hitTestable().first);
      await _pumpBounded(tester);
      await tester.tap(find.text('RENAME').hitTestable().last);
      await _pumpBounded(tester);
      await tester.enterText(fields.last, 'customerId');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(TextButton, 'SAVE').hitTestable().last,
      );
      await _pumpBounded(tester);
      await tester.tap(
        find.widgetWithText(TextButton, 'RENAME').hitTestable().last,
      );
      await _pumpBounded(tester);
      expect(bloc.state.tabs.single.config.body, contains('{{customerId}}'));
    });

    testWidgets('pagination previews and merge can leave body unchanged', (
      tester,
    ) async {
      await _bootGetman(tester);
      final bloc = di.sl<TabsBloc>();
      final original = bloc.state.tabs.single;
      bloc.add(
        UpdateTab(
          original.copyWith(
            response: const HttpResponseEntity(
              statusCode: 200,
              durationMs: 42,
              body: '{"next":"?page=2"}',
              headers: {},
            ),
          ),
        ),
      );
      await _pumpBounded(tester);
      await tester.tap(
        find.byTooltip('Pagination navigator').hitTestable().last,
      );
      await _pumpBounded(tester, rounds: 16);
      await tester.tap(find.text('Next page').hitTestable().last);
      await _pumpBounded(tester);
      final scratch = bloc.state.tabs.last;
      expect(scratch.config.url, endsWith('?page=2'));
      expect(scratch.response, isNull);
      bloc.add(
        UpdateTab(
          scratch.copyWith(config: scratch.config.copyWith(body: 'discard')),
        ),
      );
      await _pumpBounded(tester);
      await tester.tap(find.byTooltip('Playground merge').hitTestable().last);
      await _pumpBounded(tester);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'BODY'));
      await tester.pump();
      await tester.tap(find.text('Apply to original').hitTestable().last);
      await _pumpBounded(tester);
      expect(bloc.state.tabs.single.config.url, endsWith('?page=2'));
      expect(bloc.state.tabs.single.config.body, original.config.body);
    });

    _sendAndSwitchTests();
    _requestToolsTests();

    group('Pending paste', _pendingPasteTests);

    testWidgets('Smart Paste cancel and apply keep headers out of the URL', (
      tester,
    ) async {
      await _bootGetman(tester);
      final tabs = di.sl<TabsBloc>();
      final field = find.byKey(const ValueKey('url_field'));
      await tester.enterText(field, 'https://orders.test/items');
      await _pumpBounded(tester);
      final before = tabs.state.tabs.single.config;
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData'
              ? {'text': 'X-Team: orders\nX-Trace: 123'}
              : null,
        );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      Future<void> paste() async {
        await tester.tap(field);
        await _pasteUrl(tester);
        await _pumpBounded(tester);
        expect(find.text('Smart Paste').hitTestable(), findsOneWidget);
      }

      await paste();
      await tester.tap(find.text('CANCEL').hitTestable());
      await _pumpBounded(tester);
      expect(tabs.state.tabs.single.config, before);
      await paste();
      await tester.tap(find.text('Apply').hitTestable());
      await _pumpBounded(tester);
      expect(tester.widget<TextField>(field).controller!.text, before.url);
      expect(
        tabs.state.tabs.single.config.headers,
        containsPair('X-Team', 'orders'),
      );
      expect(
        tabs.state.tabs.single.config.headers,
        containsPair('X-Trace', '123'),
      );
      expect(
        find.byKey(const ValueKey('header_key_0')).hitTestable(),
        findsOneWidget,
      );
      expect(tabs.state.tabs.single.response, isNull);
    });

    testWidgets('URL paste routes query pairs and preserves the original URL', (
      tester,
    ) async {
      await _bootGetman(tester);
      final field = find.byKey(const ValueKey('url_field'));
      await tester.enterText(field, 'localhost:8000/items?a=1');
      await _pumpBounded(tester);
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData'
              ? {'text': '?page=2&page=3'}
              : null,
        );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _pasteUrl(tester);
      await _pumpBounded(tester);
      expect(find.text('Smart Paste'), findsOneWidget);
      await tester.tap(find.text('Apply'));
      await _pumpBounded(tester);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'localhost:8000/items?a=1&page=2&page=3',
      );
    });

    testWidgets('recent values update the URL and clear with history', (
      tester,
    ) async {
      await _bootGetman(tester);
      final history = di.sl<HistoryRepository>();
      const request = HttpRequestConfigEntity(
        id: 'old',
        url: 'https://api.invalid/items?page=12',
      );
      await _awaitWithPumps(tester, history.addToHistory(request, 100));
      final field = find.byKey(const ValueKey('url_field'));
      await tester.enterText(
        field,
        'https://api.invalid/items?page=1&token=private',
      );
      await _pumpBounded(tester);
      final menu = find.byTooltip('Recent values').hitTestable();
      expect(menu, findsOneWidget);
      await tester.tap(menu);
      await _pumpBounded(tester);
      await tester.tap(find.text('12').hitTestable().first);
      await _pumpBounded(tester);
      expect(
        tester.widget<TextField>(field).controller!.text,
        contains('page=12'),
      );
      await _awaitWithPumps(tester, history.clearHistory());
      await _pumpBounded(tester);
      await tester.tap(menu);
      await _pumpBounded(tester);
      expect(find.text('No recent values'), findsOneWidget);
    });
    testWidgets(
      'workspace offers encrypted backups and requires password confirmation',
      (tester) async {
        await _bootGetman(tester);
        await tester.tap(find.byKey(const ValueKey('settings_button')));
        await _pumpBounded(tester);
        await tester.tap(find.text('WORKSPACE').hitTestable().first);
        await _pumpBounded(tester);
        await tester.ensureVisible(find.text('Create backup'));
        await _pumpBounded(tester);
        await tester.tap(find.text('Create backup').hitTestable().first);
        await _pumpBounded(tester);
        final confirm = find.widgetWithText(FilledButton, 'Create backup');
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        final fields = find.byType(TextField).hitTestable();
        await tester.enterText(fields.first, 'secret password');
        await tester.enterText(fields.last, 'other password');
        await tester.pump();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.enterText(fields.last, 'secret password');
        await tester.pump();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'palette pins and splits real editors, then exits without closing tabs',
      (tester) async {
        await _bootGetman(tester);
        await _pressCtrl(tester, LogicalKeyboardKey.keyN);
        await _pumpBounded(tester);
        final ids = _chipTabIds(tester);
        expect(ids, hasLength(2));
        Future<void> command(String name) async {
          await _pressCtrl(tester, LogicalKeyboardKey.keyK);
          await _pumpBounded(tester);
          await tester.enterText(
            find.byKey(const ValueKey('palette_search_field')),
            '>$name',
          );
          await _pumpBounded(tester);
          await tester.tap(find.text(name).hitTestable().first);
          await _pumpBounded(tester);
        }

        await command('Pin tab');
        expect(_chipTabIds(tester), ids.reversed.toList());
        await command('Split view');
        final handle = find.byKey(const ValueKey('tab_splitter'));
        final start = tester.getCenter(handle);
        final settings = di.sl<SettingsBloc>();
        final drag = await tester.startGesture(start);
        await drag.moveBy(const Offset(50, 0));
        await tester.pump();
        await drag.moveBy(const Offset(160, 0));
        await tester.pump();
        expect(tester.getCenter(handle).dx, greaterThan(start.dx));
        expect(settings.state.settings.tabSplitRatio, 0.5);
        await drag.up();
        await _pumpBounded(tester);
        expect(settings.state.settings.tabSplitRatio, greaterThan(0.5));
        expect(settings.state.settings.splitRatio, 0.5);
        await tester.tap(handle);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(handle);
        await _pumpBounded(tester);
        expect(settings.state.settings.tabSplitRatio, 0.5);
        expect(tester.getCenter(handle).dx, closeTo(start.dx, 0.5));
        expect(find.text('SEND').hitTestable(), findsNWidgets(2));
        await tester.tap(find.text('HEADERS').hitTestable().last);
        await _pumpBounded(tester);
        expect(
          find.byKey(const ValueKey('header_key_0')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('param_key_0')).hitTestable(),
          findsOneWidget,
        );
        tester.view.physicalSize = const Size(960, 900);
        await _pumpBounded(tester);
        expect(find.text('SEND').hitTestable(), findsNWidgets(2));
        await tester.tap(find.byTooltip('Exit split view'));
        await _pumpBounded(tester);
        expect(find.text('SEND').hitTestable(), findsOneWidget);
        if (kIsWeb) {
          // At this width the horizontal list can virtualize the adjacent
          // chip. Check the active target now and both chips when they fit.
          final state = di.sl<TabsBloc>().state;
          expect(state.tabs.map((t) => t.tabId), orderedEquals(ids.reversed));
          expect(
            find.byKey(ValueKey('tab_${state.activeTab!.tabId}')).hitTestable(),
            findsOneWidget,
          );
          tester.view.physicalSize = _desktopSize;
          await _pumpBounded(tester);
        }
        expect(_chipTabIds(tester), ids.reversed.toList());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('language changes live, persists and can follow the OS again', (
      tester,
    ) async {
      final platform = tester.binding.platformDispatcher;
      addTearDown(platform.clearLocalesTestValue);
      platform.localesTestValue = const [Locale('pt', 'BR')];
      await _bootGetman(tester);
      expect(find.text('ENVIAR').hitTestable(), findsOneWidget);
      expect(find.text('COLEÇÕES').hitTestable(), findsOneWidget);
      final ids = _chipTabIds(tester);
      final readSettings = di.sl<GetSettingsUseCase>();
      expect((await readSettings()).languageCode, isNull);

      await tester.tap(find.byKey(const ValueKey('settings_button')));
      await _pumpBounded(tester);
      expect(find.text('IDIOMA').hitTestable(), findsOneWidget);

      Future<void> choose(String name) async {
        await tester.tap(find.byKey(const ValueKey('language_dropdown')));
        await _pumpBounded(tester, rounds: 4);
        await tester.tap(find.text(name).hitTestable().last);
        await tester.pump();
        await _pumpBounded(tester, rounds: 4);
      }

      await choose('Español');
      expect(find.text('CONFIGURACIÓN').hitTestable(), findsOneWidget);
      expect((await readSettings()).languageCode, 'es');
      platform.localesTestValue = const [Locale('fr', 'CA')];
      await tester.pump();
      expect(find.text('CONFIGURACIÓN').hitTestable(), findsOneWidget);

      await choose('Idioma del sistema');
      expect(find.text('SETTINGS').hitTestable(), findsOneWidget);
      expect((await readSettings()).languageCode, isNull);
      await tester.tap(find.text('CLOSE').hitTestable());
      await _pumpBounded(tester);
      expect(find.text('SEND').hitTestable(), findsOneWidget);
      expect(_chipTabIds(tester), ids);
      platform.localesTestValue = const [Locale('es', 'MX')];
      await tester.pump();
      expect(find.text('COLECCIONES').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Spanish settings stay usable on a narrow screen', (
      tester,
    ) async {
      final platform = tester.binding.platformDispatcher;
      addTearDown(platform.clearLocalesTestValue);
      platform.localesTestValue = const [Locale('es', 'ES')];
      await _bootGetman(tester, window: const Size(360, 800));
      await tester.tap(find.byTooltip('ABRIR MENÚ'));
      await _pumpBounded(tester);
      await tester.tap(find.byKey(const ValueKey('settings_button')));
      await _pumpBounded(tester);
      expect(find.text('Idioma del sistema').hitTestable(), findsOneWidget);
    });

    testWidgets('the first shell frame reuses an already restored tab', (
      tester,
    ) async {
      await _bootGetman(tester, waitBeforeMount: true);
      expect(_chipTabIds(tester), hasLength(1));
    });

    testWidgets('boots the desktop shell with the seeded first-run tab', (
      tester,
    ) async {
      await _bootGetman(tester);

      // Tab strip is up with the "+" button and exactly the seeded tab.
      expect(find.byKey(const ValueKey('add_tab_button')), findsOneWidget);
      expect(find.byType(RequestTabChip), findsOneWidget);

      // The seeded tab's request editor rendered (URL bar present).
      expect(find.byKey(const ValueKey('url_field')), findsOneWidget);

      // Desktop split shell: side menu is inline, no drawer menu button.
      expect(find.byType(SideMenu), findsOneWidget);
      expect(find.byKey(const ValueKey('new_folder_button')), findsOneWidget);
      expect(find.byTooltip('OPEN MENU'), findsNothing);
    });

    testWidgets('the + button adds a pristine tab and its close button '
        'removes it without a confirm dialog', (tester) async {
      await _bootGetman(tester);
      final seededIds = _chipTabIds(tester);
      expect(seededIds, hasLength(1));

      await tester.tap(find.byKey(const ValueKey('add_tab_button')));
      await _pumpBounded(tester);
      final afterAdd = _chipTabIds(tester);
      expect(afterAdd, hasLength(2));

      // The chip close first awaits the confirmation callback, then plays a
      // size-collapse animation before dispatching RemoveTab — needs a full
      // bounded settle, not just a frame or two.
      final newId = afterAdd.firstWhere((id) => !seededIds.contains(id));
      await tester.tap(find.byKey(ValueKey('tab_close_$newId')));
      await _pumpBounded(tester, rounds: 12);

      // Pristine tab: closed instantly, no UNSAVED CHANGES confirmation.
      expect(find.text('UNSAVED CHANGES'), findsNothing);
      expect(_chipTabIds(tester), seededIds);
    });

    testWidgets('the untouched sample opens and closes without sending '
        'or asking to discard changes', (tester) async {
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      final sample = di.sl<TabsBloc>().state.tabs.single;
      expect(sample.config.method, 'GET');
      expect(sample.config.url, 'https://httpbin.org/get');
      expect(find.text('*'), findsNothing);
      expect(execute.sent, isEmpty);

      await tester.tap(find.byKey(ValueKey('tab_close_${sample.tabId}')));
      await _pumpBounded(tester, rounds: 12);
      expect(find.text('UNSAVED CHANGES'), findsNothing);
      expect(find.byType(EmptyTabsPlaceholder), findsOneWidget);
      expect(execute.sent, isEmpty);
    });

    testWidgets('undoing the sample URL edit removes its dirty star', (
      tester,
    ) async {
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      final field = find.byKey(const ValueKey('url_field'));
      await tester.showKeyboard(field);
      await tester.pump(const Duration(milliseconds: 600));
      tester.testTextInput.enterText('https://draft.invalid');
      await tester.pump();
      expect(find.text('*'), findsOneWidget);
      tester
          .state<UndoHistoryState<TextEditingValue>>(
            find.descendant(
              of: field,
              matching: find.byType(UndoHistory<TextEditingValue>),
            ),
          )
          .undo();
      await tester.pump();
      expect(
        di.sl<TabsBloc>().state.activeTab!.config.url,
        'https://httpbin.org/get',
      );
      expect(find.text('*'), findsNothing);
      expect(execute.sent, isEmpty);
    });

    testWidgets('the sample can still be explicitly saved without edits', (
      tester,
    ) async {
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      final tabs = di.sl<TabsBloc>();
      final config = tabs.state.activeTab!.config;
      final save = find.byKey(const ValueKey('save_request_button'));
      final name = find.byKey(const ValueKey('name_prompt_field'));
      await tester.tap(save);
      await _pumpBounded(tester);
      expect(name.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpBounded(tester);
      expect(tabs.state.activeTab!.collectionNodeId, isNull);
      expect(find.text('*'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('url_field')));
      await _pressCtrl(tester, LogicalKeyboardKey.keyS);
      await _pumpBounded(tester);
      await tester.enterText(name, 'Example');
      await tester.tap(find.text('SAVE').hitTestable());
      await _pumpBounded(tester);
      final linked = tabs.state.activeTab!;
      expect(linked.collectionNodeId, isNotNull);
      expect(
        di.sl<CollectionsBloc>().state.configById[linked.collectionNodeId],
        config,
      );
      expect(find.text('*'), findsNothing);
      expect(execute.sent, isEmpty);
    });

    testWidgets('Ctrl+W confirmation belongs to its original opening', (
      tester,
    ) async {
      await _bootGetman(tester);
      final tabs = di.sl<TabsBloc>();
      await tester.enterText(
        find.byKey(const ValueKey('url_field')),
        'https://review.invalid/',
      );
      await tester.pump();
      await _awaitWithPumps(tester, tabs.flushPendingSaves());
      final tab = tabs.state.activeTab!;
      final original = tabs.openRevision(tab);
      await _pressCtrl(tester, LogicalKeyboardKey.keyW);
      await _pumpBounded(tester);
      expect(find.text('UNSAVED CHANGES'), findsOneWidget);
      tabs.add(const LoadTabs());
      await _pumpBounded(tester);
      expect(tabs.state.activeTab!.tabId, tab.tabId);
      expect(tabs.state.activeTab!.config, tab.config);
      expect(tabs.openRevision(tabs.state.activeTab!), isNot(original));
      await tester.tap(find.text('CLOSE ANYWAY'));
      await _pumpBounded(tester);
      expect(_chipTabIds(tester), [tab.tabId]);
      expect(tabs.canReopenClosedTab, isFalse);
    });

    testWidgets('an edited sample asks for confirmation and '
        'CLOSE ANYWAY leads to the empty placeholder', (tester) async {
      await _bootGetman(tester);
      final seededId = _chipTabIds(tester).single;

      await tester.enterText(
        find.byKey(const ValueKey('url_field')),
        'https://edited.invalid/',
      );
      await tester.pump();
      expect(find.text('*'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('tab_close_$seededId')));
      await _pumpBounded(tester);
      expect(find.text('UNSAVED CHANGES'), findsOneWidget);

      // Dialog pop + chip collapse animation + RemoveTab persistence + the
      // AnimatedSwitcher fade to the placeholder — settle generously.
      await tester.tap(find.text('CLOSE ANYWAY'));
      await _pumpBounded(tester, rounds: 12);

      expect(find.byType(RequestTabChip), findsNothing);
      expect(find.byType(EmptyTabsPlaceholder), findsOneWidget);
      expect(find.text('No open tabs'), findsOneWidget);

      // The placeholder's NEW REQUEST button opens a fresh tab.
      await tester.tap(find.text('NEW REQUEST'));
      await _pumpBounded(tester);
      expect(find.byType(RequestTabChip), findsOneWidget);
      expect(find.byType(EmptyTabsPlaceholder), findsNothing);
    });

    _drawerTests();
    _windowTests();

    testWidgets('Ctrl+N opens a new tab and Ctrl+W closes it again '
        '(root Shortcuts → MainScreen Actions)', (tester) async {
      await _bootGetman(tester);
      expect(find.byType(RequestTabChip), findsOneWidget);

      await _pressCtrl(tester, LogicalKeyboardKey.keyN);
      await _pumpBounded(tester, rounds: 4);
      expect(find.byType(RequestTabChip), findsNWidgets(2));

      // The new tab is active and pristine — Ctrl+W closes it instantly.
      await _pressCtrl(tester, LogicalKeyboardKey.keyW);
      await _pumpBounded(tester);
      expect(find.text('UNSAVED CHANGES'), findsNothing);
      expect(find.byType(RequestTabChip), findsOneWidget);

      // With a closed tab on the stack, Ctrl+Shift+T reopens it (the other
      // branch of MainScreen's ReopenClosedTabIntent callback).
      await _pressCtrl(tester, LogicalKeyboardKey.keyT, shift: true);
      await _pumpBounded(tester);
      expect(find.byType(RequestTabChip), findsNWidgets(2));
      expect(find.text('Nothing to reopen'), findsNothing);
    });

    testWidgets('Ctrl+Shift+T with an empty reopen stack shows the '
        "'Nothing to reopen' snackbar", (tester) async {
      await _bootGetman(tester);

      await _pressCtrl(tester, LogicalKeyboardKey.keyT, shift: true);
      await _pumpBounded(tester, rounds: 2);
      expect(find.text('Nothing to reopen'), findsOneWidget);

      // No tab was reopened.
      expect(find.byType(RequestTabChip), findsOneWidget);

      // Let the snackbar expire so no Timer outlives the test. The dismiss
      // timer is only armed once the entrance animation completes ON A FRAME,
      // so a single long pump is not enough — pump a series of frames
      // covering entrance + 2s display + exit + removal rebuild.
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.text('Nothing to reopen'), findsNothing);
    });
  });
}

void _sendAndSwitchTests() {
  testWidgets('a held Send shortcut issues one fast POST per physical press', (
    tester,
  ) async {
    final (:origin, methods: received) = await _startLocalPost(tester);
    await _bootGetman(tester, posts: received);
    final bloc = di.sl<TabsBloc>();
    final current = bloc.state.activeTab!;
    bloc.add(
      UpdateTab(
        current.copyWith(
          config: current.config.copyWith(
            method: 'POST',
            url: '$origin/submit',
          ),
        ),
      ),
    );
    await _pumpBounded(tester);
    await tester.tap(find.byKey(const ValueKey('url_field')).hitTestable());
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    try {
      var count = 0;
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
        LogicalKeyboardKey.enter,
      ]) {
        final run = bloc.state.activeTab!.executionId;
        await tester.sendKeyDownEvent(key);
        try {
          await _awaitWithPumps(
            tester,
            bloc.stream.firstWhere((state) {
              final next = state.activeTab!;
              return next.executionId != run && !next.isSending;
            }),
          );
          expect(bloc.state.activeTab!.response?.statusCode, 201);
          count++;
          expect(received, List.filled(count, 'POST'));
          final completed = bloc.state.activeTab!.executionId;
          await tester.sendKeyRepeatEvent(key);
          await _pumpBounded(tester);
          expect(received, List.filled(count, 'POST'));
          expect(bloc.state.activeTab!.executionId, completed);
        } finally {
          await tester.sendKeyUpEvent(key);
        }
      }
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
  });

  testWidgets('Quick switcher owns the keyboard until Ctrl is released', (
    tester,
  ) async {
    await _bootGetman(tester);
    final bloc = di.sl<TabsBloc>();
    final first = bloc.state.activeTab!.tabId;
    await _pressCtrl(tester, LogicalKeyboardKey.keyN);
    await _pumpBounded(tester);
    final last = bloc.state.activeTab!.tabId;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    try {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await _pumpBounded(tester);
      expect(find.textContaining('Quick switcher'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await _pumpBounded(tester);
      expect(bloc.state.tabs.map((t) => t.tabId), [first, last]);
      expect(bloc.state.activeTab!.tabId, last);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.textContaining('Quick switcher'), findsNothing);
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await _pumpBounded(tester);
    expect(bloc.state.activeTab!.tabId, last);
    await _pressCtrl(tester, LogicalKeyboardKey.keyW);
    await _pumpBounded(tester);
    expect(bloc.state.tabs.single.tabId, first);
  });

  testWidgets(
    'holding Ctrl+Tab cycles and reversing the preview still commits once',
    (tester) async {
      await _bootGetman(tester);
      final bloc = di.sl<TabsBloc>();
      await _pressCtrl(tester, LogicalKeyboardKey.keyN);
      await _pumpBounded(tester);
      await _pressCtrl(tester, LogicalKeyboardKey.keyN);
      await _pumpBounded(tester);
      final recent = bloc.recentTabs;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.textContaining('3/3'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(find.textContaining('2/3'), findsOneWidget);
      expect(bloc.state.activeTab!.tabId, recent.first.tabId);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _pumpBounded(tester);
      expect(bloc.state.activeTab!.tabId, recent[1].tabId);
      expect(find.textContaining('Quick switcher'), findsNothing);
    },
  );

  testWidgets('request tools, Zen mode and Ctrl+Tab work across tabs', (
    tester,
  ) async {
    await _bootGetman(tester);
    final bloc = di.sl<TabsBloc>();
    final first = bloc.state.tabs.single.tabId;
    await _pressCtrl(tester, LogicalKeyboardKey.keyN);
    await _pumpBounded(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _pumpBounded(tester);
    expect(find.textContaining('Quick switcher'), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _pumpBounded(tester);
    expect(bloc.state.activePanel?.activeTabId, first);
    await tester.tap(find.byTooltip('Request tools'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Zen mode').hitTestable().last);
    await _pumpBounded(tester);
    expect(find.byType(SideMenu), findsNothing);
    await tester.tap(find.text('Exit Zen mode'));
    await _pumpBounded(tester);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(bloc.state.activePanel?.activeTabId, first);
  });

  testWidgets('group chip folds inactive members without closing them', (
    tester,
  ) async {
    await _bootGetman(tester);
    await tester.tap(find.byTooltip('Request tools'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Tab groups').hitTestable().first);
    await _pumpBounded(tester);
    await tester.tap(find.text('New group').hitTestable().last);
    await _pumpBounded(tester);
    await tester.enterText(find.byType(TextField).hitTestable().last, 'API');
    await tester.pump();
    await tester.tap(
      find.widgetWithText(TextButton, 'SAVE').hitTestable().last,
    );
    await _pumpBounded(tester);
    expect(find.text('API · 1'), findsOneWidget);
    await _pressCtrl(tester, LogicalKeyboardKey.keyN);
    await _pumpBounded(tester);
    expect(_chipTabIds(tester), hasLength(2));
    await tester.tap(find.text('API · 1'));
    await _pumpBounded(tester);
    expect(di.sl<TabsBloc>().state.tabs, hasLength(2));
    expect(_chipTabIds(tester), hasLength(1));
    await tester.tap(find.text('API · 1'));
    await _pumpBounded(tester);
    expect(_chipTabIds(tester), hasLength(2));
  });

  testWidgets('preflight reports unresolved values and cancels safely', (
    tester,
  ) async {
    await _bootGetman(tester);
    await tester.enterText(
      find.byKey(const ValueKey('url_field')),
      'https://site.test/{{unresolved}}',
    );
    await _pumpBounded(tester);
    await tester.tap(find.text('SEND').hitTestable().first);
    await _pumpBounded(tester);
    expect(find.text('Unresolved variables'), findsOneWidget);
    await tester.tap(find.text('CANCEL').hitTestable().last);
    await _pumpBounded(tester);
    expect(di.sl<TabsBloc>().state.tabs.single.response, isNull);
  });
}

void _requestToolsTests() {
  testWidgets('selection opens toolbox with decoded text', (tester) async {
    await _bootGetman(tester);
    final field = find.byKey(const ValueKey('url_field'));
    await tester.enterText(field, 'SGVsbG8=');
    final editable = tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    editable.widget.controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 8,
    );
    await tester.pump();
    if (kIsWeb) {
      // Chrome owns the URL's context menu. EditableText.showToolbar()
      // leaves it alone. Exercise the Flutter action registered on the real
      // field without changing that browser setting or reading its clipboard.
      expect(BrowserContextMenu.enabled, isTrue);
      expect(editable.showToolbar(), isFalse);
      final menu = tester.widget<TextField>(field).contextMenuBuilder!(
        editable.context,
        editable,
      ) as AdaptiveTextSelectionToolbar;
      menu.buttonItems!
          .singleWhere((item) => item.label == english.developerToolbox)
          .onPressed!();
    } else {
      expect(editable.showToolbar(), isTrue);
      await _pumpBounded(tester);
      await tester.tap(find.text('Developer Toolbox').hitTestable().last);
    }
    await _pumpBounded(tester);
    expect(find.text('Hello'), findsOneWidget);
  });

  testWidgets('playground applies changes and time machine restores', (
    tester,
  ) async {
    await _bootGetman(tester);
    final bloc = di.sl<TabsBloc>();
    final field = find.byKey(const ValueKey('url_field')).hitTestable();
    await tester.enterText(field, 'https://old.test');
    await _pumpBounded(tester);
    final original = bloc.state.tabs.single;
    Future<void> command(String name) async {
      await _pressCtrl(tester, LogicalKeyboardKey.keyK);
      await _pumpBounded(tester);
      await tester.enterText(
        find.byKey(const ValueKey('palette_search_field')),
        '>$name',
      );
      await _pumpBounded(tester);
      await tester.tap(find.text(name).hitTestable().first);
      await _pumpBounded(tester);
    }

    Future<void> confirm(String name) async {
      await tester.tap(find.byTooltip(name).hitTestable().first);
      await _pumpBounded(tester);
      await tester.tap(
        find.widgetWithText(TextButton, name).hitTestable().last,
      );
      await _pumpBounded(tester);
    }

    await command('Request Playground');
    expect(bloc.state.tabs.last.playground?.tabId, original.tabId);
    expect(bloc.state.tabs.last.config.id, isNot(original.config.id));
    await tester.enterText(field, 'https://new.test');
    await _pumpBounded(tester);
    expect(bloc.state.tabs.first.config.url, 'https://old.test');
    await confirm('Apply to original');
    expect(bloc.state.tabs.single.config.url, 'https://new.test');
    final versions = await _awaitWithPumps(
      tester,
      di.sl<RequestJournal>().revisions(original.config.id),
    );
    expect(versions.first.config, original.config);
    await command('Request Time Machine');
    await confirm('Restore version');
    expect(bloc.state.tabs.single.config, original.config);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'https://old.test',
    );
  });

  testWidgets('saving a Playground copy promotes it to a separate tab', (
    tester,
  ) async {
    await _bootGetman(tester);
    final bloc = di.sl<TabsBloc>();
    final original = bloc.state.tabs.single;
    bloc.add(StartPlayground(original.tabId));
    await _pumpBounded(tester);
    final scratch = bloc.state.tabs.last;
    final repository = di.sl<TabsRepository>();
    final before = await _awaitWithPumps(tester, repository.getPanels());
    expect(before.single.tabs.single.tabId, original.tabId);
    await tester.tap(find.byTooltip('Save as new'));
    await _pumpBounded(tester);
    await tester.enterText(find.byType(TextField).hitTestable().last, 'A copy');
    await tester.tap(
      find.widgetWithText(TextButton, 'SAVE').hitTestable().last,
    );
    await _pumpBounded(tester);
    // Promotion writes the tab first and queues the panel only after the
    // worker acknowledges it. A read between those two writes still sees
    // the original layout. Wait for the on-disk panel, not a frame count.
    var after = await _awaitWithPumps(tester, repository.getPanels());
    for (var i = 0; i < 50 && after.single.tabs.length == 1; i++) {
      await _pumpBounded(tester, rounds: 1);
      after = await _awaitWithPumps(tester, repository.getPanels());
    }
    expect(after.single.tabs, hasLength(2));
    expect(after.single.tabs.last.tabId, scratch.tabId);
    expect(after.single.tabs.last.collectionName, 'A copy');
    expect(bloc.state.tabs.last.playground, isNull);
    expect(bloc.state.tabs.first, original);
  });

  testWidgets('inspect a send and set its response as a baseline', (
    tester,
  ) async {
    await _bootGetman(tester);
    final bloc = di.sl<TabsBloc>();
    final trace = RequestInspection();
    trace.hops.add((
      method: 'GET',
      url: 'https://api.dev',
      body: '',
      status: 200,
      headers: {'Cookie': 'secret'},
      previewOnly: false,
    ));
    const response = HttpResponseEntity(
      statusCode: 200,
      headers: {},
      durationMs: 100,
      body: 'ok',
    );
    final tab = bloc.state.tabs.single.copyWith(
      inspection: trace,
      response: response,
    );
    bloc.add(UpdateTab(tab));
    await _pumpBounded(tester);
    await tester.tap(find.byTooltip('Request Inspector').hitTestable().first);
    await _pumpBounded(tester);
    expect(find.text('Cookie: ***'), findsOneWidget);
    await tester.tap(find.text('CLOSE').hitTestable().last);
    await _pumpBounded(tester);
    await tester.tap(
      find.byKey(const ValueKey('response_baseline')).hitTestable().first,
    );
    await _pumpBounded(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Set as baseline').hitTestable().last);
      await _pumpBounded(tester);
    }
    final saved = await _awaitWithPumps(
      tester,
      di.sl<RequestJournal>().baseline(tab.config.id),
    );
    expect(saved?.body, 'ok');
    bloc.add(UpdateTab(tab.copyWith(response: response.copyWithBody('new'))));
    await _pumpBounded(tester, rounds: 16);
    expect(find.byTooltip('Changes detected'), findsOneWidget);
  });

  testWidgets('toolbox opens from sidebar and palette with fresh input', (
    tester,
  ) async {
    await _bootGetman(tester);
    final button = find.byKey(const ValueKey('developer_toolbox_button'));
    await tester.tap(button);
    await _pumpBounded(tester);
    final input = find.byKey(const ValueKey('toolbox_input'));
    expect(input.hitTestable(), findsOneWidget);
    await tester.enterText(input, 'invalid.jwt');
    await _pumpBounded(tester);
    expect(find.text('Invalid input for this conversion.'), findsOneWidget);
    await tester.tap(find.text('CLOSE').hitTestable().last);
    await _pumpBounded(tester);
    await _pressCtrl(tester, LogicalKeyboardKey.keyK);
    await _pumpBounded(tester);
    await tester.enterText(
      find.byKey(const ValueKey('palette_search_field')),
      '>base64',
    );
    await _pumpBounded(tester);
    await tester.tap(find.text('Base64').hitTestable().first);
    await _pumpBounded(tester);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.enterText(input, 'Getman');
    await _pumpBounded(tester);
    expect(find.text('R2V0bWFu'), findsOneWidget);
    await tester.tap(find.byTooltip('Use result as input'));
    await _pumpBounded(tester);
    expect(tester.widget<TextField>(input).controller!.text, 'R2V0bWFu');
    expect(find.text('Getman'), findsOneWidget);
  });
}

class _RecordSends extends Fake implements ExecuteRequestUseCase {
  final sent = <HttpRequestConfigEntity>[];

  @override
  Future<ExecuteRequestResult> call({
    required String executionId,
    required String tabId,
    required HttpRequestConfigEntity config,
    required ScriptVariableSnapshot variables,
    required ScriptCancellation cancellation,
    NetworkCancelHandle? cancelHandle,
    PromptInput? prompt,
    bool recordHistory = true,
    void Function(ScriptExecutionPhase phase)? onPhase,
    void Function(ExecuteRequestResult result)? onProgress,
  }) async {
    sent.add(config);
    return const ExecuteRequestResult(
      response: HttpResponseEntity(
        statusCode: 200,
        body: 'ok',
        headers: {},
        durationMs: 1,
      ),
    );
  }
}

// Hold explicit reads and, for Cut, the write. Forward non-clipboard messages.
List<Completer<String>> _holdClipboard(
  WidgetTester tester, {
  Future<void>? write,
}) {
  final reads = <Completer<String>>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  const platform = SystemChannels.platform;
  final codec = platform.codec;
  messenger.setMockMessageHandler(platform.name, (message) async {
    if (message != null) {
      final call = codec.decodeMethodCall(message);
      switch (call.method) {
        case 'Clipboard.getData':
          final read = Completer<String>();
          reads.add(read);
          try {
            return codec.encodeSuccessEnvelope({'text': await read.future});
          } on PlatformException catch (error) {
            return codec.encodeErrorEnvelope(
              code: error.code,
              message: error.message,
            );
          }
        case 'Clipboard.hasStrings':
          return codec.encodeSuccessEnvelope({'value': true});
        case 'Clipboard.setData':
          if (write != null) await write;
          return codec.encodeSuccessEnvelope(null);
      }
    }
    return await messenger.delegate.send(platform.name, message);
  });
  addTearDown(() => messenger.setMockMessageHandler(platform.name, null));
  return reads;
}

// re_editor caches the platform when the first code editor is mounted.
// Each entry point runs the real boot checks on just one platform.
void checkCodeClipboard(TargetPlatform platform) {
  _mockPackageInfo();
  final desktop = platform == TargetPlatform.linux;
  const draft = HttpRequestConfigEntity(
    id: 'codeClipboard',
    url: 'https://example.test/doc',
    method: 'POST',
    body: '{"before":1}',
  );

  Future<CodeLineEditingController> openEditor(
    WidgetTester tester,
    _RecordSends execute, {
    String field = 'body',
  }) async {
    await _bootGetman(tester, execute: execute);
    final script = field == 'pre' || field == 'post';
    final graph = field == 'variables' || field == 'query';
    di.sl<TabsBloc>().add(
      AddTab(
        config: graph
            ? draft.copyWith(
                bodyType: BodyType.graphql,
                body: 'query { before }',
                graphqlVariables: '{"before":1}',
              )
            : draft,
      ),
    );
    await _pumpBounded(tester);
    final section = script ? 'SCRIPTS' : 'BODY';
    await tester.tap(find.byKey(ValueKey('reqtab_tab_$section')));
    await _pumpBounded(tester);
    if (field == 'post') {
      await tester.tap(find.text('POST-RESPONSE').hitTestable());
      await _pumpBounded(tester);
    }
    final inputs = find.byType(CodeEditor).hitTestable();
    final input = field == 'variables' ? inputs.last : inputs.first;
    await tester.tap(input, kind: PointerDeviceKind.mouse);
    await tester.pump();
    final editor = tester.widget<CodeEditor>(input).controller!..selectAll();
    await tester.pump();
    return editor;
  }

  for (final cut in [true, false]) {
    testWidgets('a tap on Send waits for ${cut ? "Cut" : "Paste"}', (
      tester,
    ) async {
      final write = Completer<void>();
      final reads = _holdClipboard(tester, write: write.future);
      final execute = _RecordSends();
      final editor = await openEditor(tester, execute);
      final id = di.sl<TabsBloc>().state.activeTab!.tabId;
      final button = find.byKey(const ValueKey('send'));
      final workspace = EditorWorkspace(tester.element(button));
      // Mobile uses these controller actions from the selection menu.
      if (cut) {
        editor.cut();
      } else {
        editor.paste();
      }
      expect(workspace.hasPendingEdit(id), isTrue);
      expect(editor.text, draft.body);
      await tester.tap(button);
      await tester.pump();
      expect(execute.sent, isEmpty);
      expect(
        find.text(cut ? english.cutPending : english.pastePending),
        findsOneWidget,
      );
      if (cut) {
        write.complete();
      } else {
        reads.single.complete('{"after":2}');
      }
      await _pumpBounded(tester);
      expect(workspace.hasPendingEdit(id), isFalse);
      expect(execute.sent, isEmpty);
      final expected = cut ? '' : '{"after":2}';
      expect(editor.text, expected);
      editor.selectAll();
      final editorFocus = FocusManager.instance.primaryFocus!;
      expect(
        editorFocus.context!.findAncestorWidgetOfExactType<CodeEditor>(),
        isNotNull,
      );
      await tester.tap(button);
      await _pumpBounded(tester);
      expect(execute.sent.single.body, expected);
      if (!desktop) {
        expect(editorFocus.hasPrimaryFocus, isFalse);
        expect(editor.selection.isCollapsed, isTrue);
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  if (!desktop) return;

  for (final field in ['body', 'query', 'variables', 'pre', 'post']) {
    testWidgets('$field waits for paste before a fresh explicit Send', (
      tester,
    ) async {
      final reads = _holdClipboard(tester);
      final execute = _RecordSends();
      final editor = await openEditor(tester, execute, field: field);
      final tab = di.sl<TabsBloc>().state.activeTab!;
      final replacement = switch (field) {
        'pre' || 'post' => '// edited',
        'query' => 'query { after }',
        _ => '{"after":2}',
      };
      String value(HttpRequestConfigEntity config) => switch (field) {
        'pre' => config.scripts.preRequest,
        'post' => config.scripts.postResponse,
        'variables' => config.graphqlVariables,
        _ => config.body,
      };

      expect(editor.text, value(tab.config));
      await _pressCtrl(tester, LogicalKeyboardKey.keyV);
      expect(reads, hasLength(1));
      await _pressCtrl(tester, LogicalKeyboardKey.enter);
      await tester.pump();
      expect(execute.sent, isEmpty);
      expect(find.text(english.pastePending), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('send')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(execute.sent, isEmpty);
      reads.single.complete(replacement);
      await _pumpBounded(tester);
      expect(execute.sent, isEmpty);
      expect(editor.text, replacement);
      expect(value(di.sl<TabsBloc>().state.activeTab!.config), replacement);
      await tester.tap(find.byKey(const ValueKey('send')));
      await _pumpBounded(tester);
      expect(value(execute.sent.single), replacement);
      editor.undo();
      await _pumpBounded(tester);
      expect(editor.text, value(tab.config));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('a Send held through a refused paste cannot use the old draft', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    final execute = _RecordSends();
    final editor = await openEditor(tester, execute);
    final button = find.byKey(const ValueKey('send'));
    editor.paste();
    final press = await tester.startGesture(tester.getCenter(button));
    reads.single.completeError(PlatformException(code: 'denied'));
    await tester.pump();
    expect(find.text(english.pasteFailed), findsOneWidget);
    await press.up();
    await _pumpBounded(tester);
    expect(execute.sent, isEmpty);
    expect(editor.text, draft.body);
    await tester.tap(button);
    await _pumpBounded(tester);
    expect(execute.sent.single.body, draft.body);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a pending body edit never follows the next tab or the return', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    final execute = _RecordSends();
    final editor = await openEditor(tester, execute);
    final tabs = di.sl<TabsBloc>();
    final first = tabs.state.activeTab!;
    await _pressCtrl(tester, LogicalKeyboardKey.keyV);
    expect(reads, hasLength(1));
    tabs.add(
      const AddTab(
        config: HttpRequestConfigEntity(
          id: 'another',
          url: 'https://example.test/another',
        ),
      ),
    );
    await _pumpBounded(tester);
    await tester.tap(find.byKey(const ValueKey('send')));
    await _pumpBounded(tester);
    expect(execute.sent.single.id, 'another');
    tabs.add(ActivateTab(first.tabId));
    await _pumpBounded(tester);
    reads.single.complete('{"late":3}');
    await _pumpBounded(tester);
    expect(editor.text, draft.body);
    expect(tabs.state.activeTab!.config, first.config);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}

void _pendingPasteTests() {
  for (final paste in [true, false]) {
    testWidgets('Ctrl+Tab retires a late ${paste ? "paste" : "review"}', (
      tester,
    ) async {
      final reads = _holdClipboard(tester);
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      final tabs = di.sl<TabsBloc>();
      final url = find.byKey(const ValueKey('url_field')).hitTestable();
      await tester.enterText(url, '');
      await tester.pump();
      final first = tabs.state.activeTab!;
      tabs.add(const AddTab());
      await _pumpBounded(tester);
      final second = tabs.state.activeTab!;
      await tester.tap(url);
      await tester.pump();
      final context = tester.element(url);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      try {
        if (paste) {
          unawaited(smartPaste(context, second.tabId));
        } else {
          // An empty URL produces a warning in the next microtask.
          dispatchPreflight(context, second.tabId);
        }
        Actions.invoke(context, const NextTabIntent());
        await tester.pump();
        expect(isSmartPastePending(tabs, second.tabId), isFalse);
        if (paste) reads.single.complete('X-Test: draft');
        await _pumpBounded(tester, rounds: 4);
        expect(find.textContaining('Quick switcher'), findsOneWidget);
        expect(find.text(english.smartPaste), findsNothing);
        expect(find.text(english.workAnyway), findsNothing);
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await _pumpBounded(tester);
      expect(tabs.state.activeTab!.tabId, first.tabId);
      expect(find.text(english.smartPaste), findsNothing);
      expect(find.text(english.workAnyway), findsNothing);
      expect(tabs.state.findTab(first.tabId)!.config, first.config);
      expect(tabs.state.findTab(second.tabId)!.config, second.config);
      expect(execute.sent, isEmpty);
      // A new gesture in the selected editor can still ask for permission.
      final editor = tester.element(url);
      if (paste) {
        unawaited(smartPaste(editor, first.tabId));
        await tester.pump();
        expect(reads, hasLength(2));
        reads.last.complete('X-Test: new');
      } else {
        dispatchPreflight(editor, first.tabId);
      }
      await _pumpBounded(tester);
      expect(
        find
            .text(paste ? english.smartPaste : english.workAnyway)
            .hitTestable(),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpBounded(tester);
      expect(tabs.state.activeTab!.config, first.config);
      expect(execute.sent, isEmpty);
    });
  }

  const curl =
      'curl -X POST https://example.test/curl '
      "-H 'Content-Type: text/plain' -d data";
  Finder url() => find.byKey(const ValueKey('url_field')).hitTestable();
  Future<void> paste(WidgetTester tester) async {
    await _pasteUrl(tester);
    await tester.pump();
  }

  for (final (kind, text, restore) in [
    ('header', 'X-Team: orders', false),
    ('cURL', curl, false),
    ('text', 'purchases', false),
    ('header after returning to the URL', 'X-Team: orders', true),
  ]) {
    testWidgets('editing the collection filter retires a pending $kind paste', (
      tester,
    ) async {
      final reads = _holdClipboard(tester);
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      final tabs = di.sl<TabsBloc>();
      await tester.enterText(url(), 'https://example.test/orders');
      final field = tester.widget<TextField>(url());
      final address = field.controller!
        ..selection = const TextSelection(baseOffset: 21, extentOffset: 27);
      await tester.pump();
      final original = tabs.state.activeTab!;
      final before = address.value;
      await paste(tester);
      expect(isSmartPastePending(tabs, original.tabId), isTrue);
      final filter = find.byKey(const ValueKey('collections_search_field'));
      await tester.tap(filter, kind: PointerDeviceKind.mouse);
      await tester.enterText(filter, 'billing');
      final input = tester.widget<EditableText>(
        find.descendant(of: filter, matching: find.byType(EditableText)),
      );
      input.controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 5,
      );
      await tester.pump();
      expect(input.focusNode.hasPrimaryFocus, isTrue);
      final query = input.controller.value;
      if (restore) {
        field.focusNode!.requestFocus();
        await tester.pump();
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
      }
      expect(address.value, before);
      expect(isSmartPastePending(tabs, original.tabId), isFalse);
      reads.single.complete(text);
      await tester.pump();
      expect(find.text(english.smartPaste), findsNothing);
      await _pumpBounded(tester, rounds: 3);
      expect(find.text(english.smartPaste), findsNothing);
      expect(input.focusNode.hasPrimaryFocus, !restore);
      expect(field.focusNode!.hasPrimaryFocus, restore);
      expect(input.controller.value, query);
      expect(address.value, before);
      expect(tabs.state.activeTab!.config, original.config);
      expect(tabs.state.activeTab!.requestRevision, original.requestRevision);
      expect(execute.sent, isEmpty);
      if (restore) {
        await paste(tester);
        expect(reads, hasLength(2));
        reads.last.complete('fresh');
        await tester.pump();
        expect(address.text, 'https://example.test/fresh');
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('a body caret retires a pending URL paste without editing', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester, execute: _RecordSends());
    final tabs = di.sl<TabsBloc>()
      ..add(
        const AddTab(
          config: HttpRequestConfigEntity(
            id: 'paste',
            url: 'https://example.test/orders',
            body: '{}',
          ),
        ),
      );
    await _pumpBounded(tester);
    await tester.tap(find.byKey(const ValueKey('reqtab_tab_BODY')));
    await _pumpBounded(tester);
    final original = tabs.state.activeTab!;
    await tester.tap(url());
    await tester.pump();
    await paste(tester);
    expect(isSmartPastePending(tabs, original.tabId), isTrue);
    final editor = find.byType(CodeEditor).hitTestable().first;
    await tester.tap(editor, kind: PointerDeviceKind.mouse);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus!;
    expect(
      focus.context!.findAncestorWidgetOfExactType<CodeEditor>(),
      isNotNull,
    );
    final caret = tester.widget<CodeEditor>(editor).controller!.selection;
    reads.single.complete('X-Team: orders');
    await _pumpBounded(tester, rounds: 3);
    expect(find.text(english.smartPaste), findsNothing);
    expect(focus.hasPrimaryFocus, isTrue);
    expect(tester.widget<CodeEditor>(editor).controller!.selection, caret);
    expect(tabs.state.activeTab!.config, original.config);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('dismissing a preview never revives the previous paste', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester, execute: _RecordSends());
    final tabs = di.sl<TabsBloc>()..add(const AddTab());
    await _pumpBounded(tester);
    final tab = tabs.state.activeTab!;
    await tester.tap(url());
    await tester.pump();
    await paste(tester);
    expect(isSmartPastePending(tabs, tab.tabId), isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    try {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.textContaining('Quick switcher'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await _pumpBounded(tester);
    expect(find.textContaining('Quick switcher'), findsNothing);
    expect(tabs.state.activeTab!.tabId, tab.tabId);
    expect(isSmartPastePending(tabs, tab.tabId), isFalse);
    reads.single.complete('https://example.invalid/stale');
    await _pumpBounded(tester);
    expect(tabs.state.activeTab!.config, tab.config);
    expect(find.text('https://example.invalid/stale'), findsNothing);
  });

  for (final trigger in ['Enter', 'Ctrl+Enter', 'Send']) {
    testWidgets('$trigger waits for paste and only a fresh action sends', (
      tester,
    ) async {
      final reads = _holdClipboard(tester);
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      await tester.enterText(url(), 'https://example.test/old');
      await tester.pump();
      await paste(tester);
      switch (trigger) {
        case 'Enter':
          await tester.testTextInput.receiveAction(TextInputAction.done);
        case 'Ctrl+Enter':
          await _pressCtrl(tester, LogicalKeyboardKey.enter);
        case 'Send':
          await tester.tap(
            find.byKey(const ValueKey('send')),
            kind: PointerDeviceKind.mouse,
          );
      }
      await tester.pump();
      expect(execute.sent, isEmpty);
      expect(
        find.text('Nothing sent. Wait for the paste to finish.'),
        findsOneWidget,
      );
      reads.single.complete(curl);
      await _pumpBounded(tester);
      expect(execute.sent, isEmpty);
      expect(
        di.sl<TabsBloc>().state.activeTab!.config.url,
        'https://example.test/curl',
      );
      await tester.tap(find.byKey(const ValueKey('send')));
      await tester.pump();
      expect(execute.sent.single.url, 'https://example.test/curl');
      expect(execute.sent.single.body, 'data');
      // Let re_editor finish its initial cursor blink before unmounting.
      await tester.pump(const Duration(milliseconds: 150));
    });
  }

  testWidgets(
    'a failed paste releases Send without exposing platform details',
    (tester) async {
      final reads = _holdClipboard(tester);
      final execute = _RecordSends();
      await _bootGetman(tester, execute: execute);
      await tester.enterText(url(), 'https://example.test/draft');
      await tester.pump();
      await paste(tester);
      reads.single.completeError(
        PlatformException(code: 'read', message: 'private detail'),
      );
      await tester.pump();
      expect(find.text('Could not paste from the clipboard'), findsOneWidget);
      expect(find.textContaining('private detail'), findsNothing);
      await _pressCtrl(tester, LogicalKeyboardKey.enter);
      await tester.pump();
      expect(execute.sent.single.url, 'https://example.test/draft');
    },
  );

  testWidgets('typing during paste releases Send for the newer edit', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    final execute = _RecordSends();
    await _bootGetman(tester, execute: execute);
    await tester.enterText(url(), 'https://example.test/old');
    await tester.pump();
    await paste(tester);
    await tester.enterText(url(), 'https://example.test/new');
    await tester.pump();
    await _pressCtrl(tester, LogicalKeyboardKey.enter);
    await tester.pump();
    expect(execute.sent.single.url, 'https://example.test/new');
    reads.single.complete(curl);
    await tester.pump();
    expect(
      di.sl<TabsBloc>().state.activeTab!.config.url,
      execute.sent.single.url,
    );
  });

  testWidgets('a second plain paste finishes independently from a slow read', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    final execute = _RecordSends();
    await _bootGetman(tester, execute: execute);
    await tester.enterText(url(), 'https://example.test/old');
    await tester.pump();
    await _pressCtrl(tester, LogicalKeyboardKey.keyL);
    await tester.pump();
    await paste(tester);
    await paste(tester);
    reads.last.complete('https://example.test/updated');
    await tester.pump();
    await _pressCtrl(tester, LogicalKeyboardKey.enter);
    await tester.pump();
    expect(execute.sent.single.url, 'https://example.test/updated');
    reads.first.complete(curl);
    await tester.pump();
    expect(
      di.sl<TabsBloc>().state.activeTab!.config.url,
      execute.sent.single.url,
    );
  });

  testWidgets('switching away and back releases Send before the read ends', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    final execute = _RecordSends();
    await _bootGetman(tester, execute: execute);
    final tabs = di.sl<TabsBloc>();
    final id = tabs.state.activeTab!.tabId;
    await tester.enterText(url(), 'https://example.test/old');
    await tester.pump();
    await paste(tester);
    tabs.add(const AddTab());
    await tester.pump();
    tabs.add(ActivateTab(id));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pump();
    expect(execute.sent.single.url, 'https://example.test/old');
    reads.single.complete(curl);
    await tester.pump();
    expect(tabs.state.activeTab!.config.url, execute.sent.single.url);
  });

  testWidgets('a delayed cURL must not overwrite the next edit', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    await tester.enterText(url(), 'https://example.test');
    await tester.pump();
    await paste(tester);
    await tester.enterText(url(), 'https://example.test/draft');
    await tester.pump();
    final edited = tabs.state.activeTab!.config;
    reads.single.complete(curl);
    await tester.pump();
    expect(tabs.state.activeTab!.config, edited);
    expect(tester.widget<TextField>(url()).controller!.text, edited.url);
    expect(find.text('Smart Paste'), findsNothing);
  });

  testWidgets('a newer paste owns the selection even if it finishes first', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    await tester.enterText(url(), 'https://old.test/path');
    await tester.pump();
    final controller = tester.widget<TextField>(url()).controller!
      ..selection = const TextSelection(baseOffset: 8, extentOffset: 11);
    await paste(tester);
    await paste(tester);
    expect(reads, hasLength(2));
    reads.last.complete('new');
    await tester.pump();
    expect(controller.text, 'https://new.test/path');
    expect(controller.selection, const TextSelection.collapsed(offset: 11));
    reads.first.complete(curl);
    await tester.pump();
    expect(di.sl<TabsBloc>().state.activeTab!.config.url, controller.text);
    expect(controller.text, 'https://new.test/path');
  });

  for (final back in [false, true]) {
    testWidgets('switching tabs cancels delayed JSON, return=$back', (
      tester,
    ) async {
      final reads = _holdClipboard(tester);
      await _bootGetman(tester);
      final tabs = di.sl<TabsBloc>();
      final original = tabs.state.activeTab!;
      await tester.tap(url());
      await paste(tester);
      tabs.add(const AddTab());
      await tester.pump();
      if (back) {
        tabs.add(ActivateTab(original.tabId));
        await tester.pump();
      }
      await tester.tap(url());
      await tester.pump();
      final focus = tester.widget<TextField>(url()).focusNode!;
      expect(focus.hasFocus, isTrue);
      reads.single.complete('{"id":42}');
      await _pumpBounded(tester, rounds: 3);
      expect(find.text('Smart Paste'), findsNothing);
      expect(focus.hasFocus, isTrue);
      expect(tabs.state.findTab(original.tabId)!.config, original.config);
    });
  }

  testWidgets('palette asks before cURL and rejects a draft changed '
      'while the question is open', (tester) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    final original = tabs.state.activeTab!;
    await _pressCtrl(tester, LogicalKeyboardKey.keyK);
    await _pumpBounded(tester);
    await tester.enterText(
      find.byKey(const ValueKey('palette_search_field')),
      '>Smart Paste',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pumpBounded(tester);
    reads.single.complete(curl);
    await _pumpBounded(tester);
    expect(find.text('Smart Paste').hitTestable(), findsOneWidget);
    expect(tabs.state.activeTab, original);
    tabs.add(EditTabText(original.tabId, TabTextField.body, 'newer'));
    await tester.pump();
    await tester.tap(find.text('Apply').hitTestable());
    await _pumpBounded(tester);
    expect(
      tabs.state.activeTab!.config,
      original.config.copyWith(body: 'newer'),
    );
  });

  testWidgets('URL cURL remains direct and does not send a request', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    final original = tabs.state.activeTab!;
    await tester.tap(url());
    await paste(tester);
    reads.single.complete(curl);
    await tester.pump();
    final tab = tabs.state.activeTab!;
    expect(tab.config.id, original.config.id);
    expect(tab.config.method, 'POST');
    expect(tab.config.url, 'https://example.test/curl');
    expect(tab.config.body, 'data');
    expect(tab.requestRevision, original.requestRevision + 1);
    expect(tab.executionId, isNull);
    expect(find.text('Smart Paste'), findsNothing);
  });

  testWidgets('Apply cannot overwrite a same-turn edit queued in the bloc', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    final before = tabs.state.activeTab!;
    await tester.tap(url());
    await paste(tester);
    reads.single.complete('X-Team: orders');
    await _pumpBounded(tester);
    final apply = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Apply').hitTestable(),
    );
    tabs.add(EditTabText(before.tabId, TabTextField.body, 'newer'));
    apply.onPressed!();
    await _pumpBounded(tester);
    expect(tabs.state.activeTab!.config, before.config.copyWith(body: 'newer'));
    expect(
      find.byKey(const ValueKey('param_key_0')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('headers appear in the targeted right split only', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    final right = tabs.state.activeTab!.tabId;
    tabs.add(const AddTab());
    await tester.pump();
    final left = tabs.state.activeTab!.tabId;
    tabs.add(SetSplitView(right));
    await _pumpBounded(tester);
    Finder inside(String tab, String key) => find
        .descendant(
          of: find.byKey(ValueKey('view_$tab')),
          matching: find.byKey(ValueKey(key)),
        )
        .hitTestable();
    await tester.tap(inside(right, 'url_field'));
    await tester.pump();
    expect(tabs.state.activeTab!.tabId, right);
    await paste(tester);
    reads.single.complete('X-Team: orders');
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply').hitTestable());
    await _pumpBounded(tester);
    expect(tabs.state.findTab(right)!.config.headers['X-Team'], 'orders');
    expect(tabs.state.findTab(left)!.config.headers['X-Team'], isNull);
    expect(inside(right, 'header_key_0'), findsOneWidget);
    expect(inside(left, 'param_key_0'), findsOneWidget);
  });

  testWidgets('JSON commits one formatted edit and Undo restores the draft', (
    tester,
  ) async {
    final reads = _holdClipboard(tester);
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    final id = tabs.state.activeTab!.tabId;
    tabs.add(EditTabText(id, TabTextField.body, 'draft'));
    await tester.pump();
    final revision = tabs.state.activeTab!.requestRevision;
    await tester.tap(url());
    await paste(tester);
    reads.single.complete('{"id":42}');
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply').hitTestable());
    await _pumpBounded(tester);
    final body = tabs.state.activeTab!.config.body;
    expect(body, contains('"id": 42'));
    expect(tabs.state.activeTab!.requestRevision, revision + 1);
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor).first);
    editor.controller!.undo();
    await tester.pump();
    expect(tabs.state.activeTab!.config.body, 'draft');
    editor.controller!.redo();
    await tester.pump();
    expect(tabs.state.activeTab!.config.body, body);
  });
}

void _drawerTests() {
  _drawerHistoryTests();
  _menuSessionTests();
  testWidgets('below the tablet breakpoint the shell switches to drawer '
      'navigation', (tester) async {
    await _bootGetman(tester, window: _drawerSize);

    // Drawer shell: menu button in the strip, side menu NOT inline.
    final menuButton = find.byTooltip('OPEN MENU');
    expect(menuButton, findsOneWidget);
    expect(find.byType(SideMenu), findsNothing);

    await tester.tap(menuButton);
    await _pumpBounded(tester, rounds: 4);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(find.byKey(const ValueKey('new_folder_button')), findsOneWidget);
  });

  testWidgets(
    'the palette stays accessible from history and closes the drawer',
    (tester) async {
      await _bootGetman(tester, window: _drawerSize);
      await tester.tap(find.byTooltip('OPEN MENU'));
      await _pumpBounded(tester);
      await tester.tap(find.byKey(const ValueKey('menutab_tab_HISTORY')));
      await _pumpBounded(tester);
      expect(
        find.byKey(const ValueKey('settings_button')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('sidebar_palette')));
      await _pumpBounded(tester);
      expect(find.byType(SideMenu), findsNothing);
      expect(
        find.byKey(const ValueKey('palette_search_field')).hitTestable(),
        findsOneWidget,
      );
    },
  );
}

class _DrawerHistory extends Mock implements HistoryRepository {
  final rows = StreamController<List<HttpRequestConfigEntity>>.broadcast();

  @override
  Stream<List<HttpRequestConfigEntity>> watchHistory() => rows.stream;

  Future<void> close() => rows.close();
}

Future<_DrawerHistory> _openDrawerHistory(WidgetTester tester) async {
  final history = _DrawerHistory();
  addTearDown(history.close);
  await _bootGetman(tester, window: const Size(390, 780), history: history);
  await tester.tap(find.byTooltip('OPEN MENU'));
  await _pumpBounded(tester);
  await tester.tap(find.byKey(const ValueKey('menutab_tab_HISTORY')));
  await _pumpBounded(tester);
  expect(history.rows.hasListener, isTrue);
  return history;
}

// Route, drawer, modal barriers and the messenger must all be real: a
// standalone HistoryList cannot tell whether the action accepts a tap.
void _drawerHistoryTests() {
  const first = HttpRequestConfigEntity(id: 'a', url: 'https://a.example');
  const second = HttpRequestConfigEntity(id: 'b', url: 'https://b.example');
  final delete = find.byKey(const ValueKey('history_delete_a'));
  final clear = find.byKey(const ValueKey('history_clear_all'));
  final menu = find.byTooltip('OPEN MENU');
  final undo = find.text('UNDO');
  final retry = find.text('Retry');

  Future<_DrawerHistory> setup(WidgetTester tester) async {
    final history = await _openDrawerHistory(tester);
    history.rows.add([first, second]);
    await tester.idle();
    await tester.pump();
    expect(clear.hitTestable(), findsOneWidget);
    expect(delete.hitTestable(), findsOneWidget);
    return history;
  }

  Future<void> transition(WidgetTester tester) async {
    await tester.idle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
  }

  testWidgets('drawer history undo and retry accept taps above the keyboard', (
    tester,
  ) async {
    final history = await setup(tester);
    when(() => history.deleteHistoryEntry(first.id)).thenAnswer((_) async {});
    when(() => history.restoreHistoryEntries([first]))
        .thenThrow(StateError('private details'));
    await tester.enterText(
      find.byKey(const ValueKey('history_search_field')),
      'example',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await transition(tester);
    await tester.tap(delete);
    await transition(tester);
    expect(find.byType(SideMenu), findsOneWidget);
    expect(undo.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(undo).dy, lessThan(780 - 260));
    expect(tester.getBottomLeft(find.byType(SideMenu)).dy, 780 - 260);
    await tester.tap(undo);
    await transition(tester);
    expect(
      find.text('Could not restore history.').hitTestable(),
      findsOneWidget,
    );
    expect(find.textContaining('private'), findsNothing);
    expect(retry.hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(320, 600);
    await tester.pump();
    expect(tester.getBottomLeft(retry).dy, lessThan(600 - 260));
    when(() => history.restoreHistoryEntries([first])).thenAnswer((_) async {
      history.rows.add([first, second]);
    });
    await tester.tap(retry.hitTestable());
    await transition(tester);
    expect(delete.hitTestable(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    verify(() => history.restoreHistoryEntries([first])).called(2);
  });

  testWidgets('drawer history undo stays under dialogs and survives closing', (
    tester,
  ) async {
    final history = await setup(tester);
    when(() => history.deleteHistoryEntry(first.id)).thenAnswer((_) async {});
    when(() => history.restoreHistoryEntries([first])).thenAnswer((_) async {
      history.rows.add([first, second]);
    });
    await tester.tap(delete);
    await transition(tester);
    expect(undo.hitTestable(), findsOneWidget);
    await tester.tap(clear);
    await _pumpBounded(tester);
    expect(find.text('Clear all history?'), findsOneWidget);
    expect(undo.hitTestable(), findsNothing);
    final tabs = di.sl<TabsBloc>();
    final open = tabs.state.tabs.length;
    final cancel = find.text('CANCEL').hitTestable();
    Focus.of(tester.element(cancel)).requestFocus();
    await tester.pump();
    await _pressCtrl(tester, LogicalKeyboardKey.keyN);
    await tester.pump();
    expect(tabs.state.tabs, hasLength(open));
    expect(cancel, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pumpBounded(tester);
    expect(find.text('Clear all history?'), findsNothing);
    expect(undo, findsOneWidget);
    expect(undo.hitTestable(), findsOneWidget);
    await tester.tapAt(const Offset(380, 200));
    await transition(tester);
    expect(find.byType(SideMenu), findsNothing);
    expect(undo.hitTestable(), findsOneWidget);
    await tester.tap(undo);
    await transition(tester);
    verify(() => history.restoreHistoryEntries([first])).called(1);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('drawer history reports clear and delayed delete failures', (
    tester,
  ) async {
    final history = await setup(tester);
    when(() => history.clearHistory(ids: {'a', 'b'}))
        .thenThrow(StateError('private details'));
    await tester.tap(clear);
    await _pumpBounded(tester);
    await tester.tap(find.text('CLEAR').hitTestable());
    await _pumpBounded(tester);
    expect(find.text('Clear all history?'), findsNothing);
    expect(find.text('Could not clear history.').hitTestable(), findsOneWidget);
    expect(undo, findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await transition(tester);

    final pending = Completer<void>();
    when(() => history.deleteHistoryEntry(first.id))
        .thenAnswer((_) => pending.future);
    await tester.tap(delete);
    await transition(tester);
    await tester.tapAt(const Offset(380, 200));
    await transition(tester);
    expect(find.byType(SideMenu), findsNothing);
    pending.completeError(StateError('private details'));
    await transition(tester);
    expect(
      find.text('Could not delete this entry.').hitTestable(),
      findsOneWidget,
    );
    expect(find.textContaining('private'), findsNothing);
    expect(undo, findsNothing);
  });

  testWidgets('drawer history clear completes after close with just one undo', (
    tester,
  ) async {
    final history = await setup(tester);
    final pending = Completer<void>();
    when(() => history.clearHistory(ids: {'a', 'b'}))
        .thenAnswer((_) => pending.future);
    when(() => history.restoreHistoryEntries([first, second]))
        .thenAnswer((_) async {});
    await tester.tap(clear);
    await _pumpBounded(tester);
    await tester.tap(find.text('CLEAR').hitTestable());
    await _pumpBounded(tester);
    await tester.tapAt(const Offset(380, 200));
    await transition(tester);
    expect(find.byType(SideMenu), findsNothing);
    expect(undo, findsNothing);
    pending.complete();
    await transition(tester);
    expect(find.text('History cleared').hitTestable(), findsOneWidget);
    expect(undo.hitTestable(), findsOneWidget);
    await tester.tap(menu);
    await transition(tester);
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.tap(undo.hitTestable());
    await transition(tester);
    verify(() => history.restoreHistoryEntries([first, second])).called(1);
    expect(find.byType(SnackBar), findsNothing);
  });
}

void _menuSessionTests() {
  final menu = find.byTooltip('OPEN MENU');
  final history = find.byKey(const ValueKey('history_search_field'));
  final collections = find.byKey(const ValueKey('collections_search_field'));
  final historyTab = find.byKey(const ValueKey('menutab_tab_HISTORY'));
  final collectionsTab = find.byKey(const ValueKey('menutab_tab_COLLECTIONS'));
  const phone = Size(390, 780);
  const selection = TextSelection(baseOffset: 5, extentOffset: 2);

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder.hitTestable());
    await _pumpBounded(tester);
  }

  TextEditingController input(WidgetTester tester, Finder field) =>
      tester.widget<TextField>(field).controller!;

  void checkSearch(WidgetTester tester, Finder field, String query) {
    expect(field.hitTestable(), findsOneWidget);
    final text = input(tester, field);
    expect(text.text, query);
    expect(text.selection, selection);
    expect(text.value.composing, TextRange.empty);
    final editor = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editor.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  }

  Finder inMenu(String text) =>
      find.descendant(of: find.byType(SideMenu), matching: find.text(text));

  testWidgets('menu session keeps history search and position after opening', (
    tester,
  ) async {
    final repo = await _openDrawerHistory(tester);
    String url(int i) => 'https://example.com/orders/$i';
    repo.rows.add([
      const HttpRequestConfigEntity(
        id: 'unrelated',
        url: 'https://other.example',
      ),
      for (var i = 0; i < 70; i++)
        HttpRequestConfigEntity(
          id: 'order-$i',
          url: url(i),
          statusCode: 201,
          sentAt: DateTime(2026, 1, 1, 10, 50).subtract(Duration(minutes: i)),
        ),
    ]);
    await tester.idle();
    await tester.pump();
    const query = '  GET  ordErs 201 ';
    await tester.enterText(history, query);
    input(tester, history).selection = selection;
    await tester.pump(const Duration(milliseconds: 320));
    expect(inMenu('https://other.example'), findsNothing);

    ScrollPosition position(int index) => Scrollable.of(
      tester.element(inMenu(url(index))),
      axis: Axis.vertical,
    ).position;
    position(0).jumpTo(420.5);
    await tester.pump();
    await tap(tester, inMenu(url(10)));
    expect(di.sl<TabsBloc>().state.activeTab!.viewedHistoryEntryId, 'order-10');
    expect(find.byType(SideMenu, skipOffstage: false), findsNothing);
    await tap(tester, menu);
    checkSearch(tester, history, query);
    expect(position(10).pixels, 420.5);
    expect(inMenu(url(10)).hitTestable(), findsOneWidget);
    tester.view.physicalSize = _desktopSize;
    await tester.pump();
    checkSearch(tester, history, query);
    expect(position(10).pixels, 420.5);
    expect(inMenu(url(10)).hitTestable(), findsOneWidget);
    await tap(tester, collectionsTab);
    await tap(tester, historyTab);
    checkSearch(tester, history, query);
    expect(position(10).pixels, 420.5);
    tester.view.physicalSize = phone;
    await tester.pump();
    await tester.tapAt(const Offset(380, 200));
    await _pumpBounded(tester);
    expect(find.byType(SideMenu, skipOffstage: false), findsNothing);
    repo.rows.add([
      HttpRequestConfigEntity(id: 'recent', url: url(71), statusCode: 201),
    ]);
    await tester.idle();
    await tap(tester, menu);
    checkSearch(tester, history, query);
    expect(position(71).pixels, 0);
    expect(inMenu(url(71)).hitTestable(), findsOneWidget);
  });

  List<CollectionNodeEntity> library() => [
    const CollectionNodeEntity(
      id: 'manual',
      name: 'A manual',
      children: [
        CollectionNodeEntity(
          id: 'manual-child',
          name: 'Keep open',
          isFolder: false,
          config: HttpRequestConfigEntity(id: 'keep'),
        ),
      ],
    ),
    CollectionNodeEntity(
      id: 'folder',
      name: 'B folder',
      children: [
        for (var i = 10; i < 85; i++)
          CollectionNodeEntity(
            id: 'item-$i',
            name: 'Item $i',
            isFolder: false,
            config: HttpRequestConfigEntity(
              id: 'config-$i',
              url: 'https://example.com/items/$i',
            ),
          ),
      ],
    ),
  ];

  ScrollController treeScroll(WidgetTester tester) => tester
      .widget<TreeView<dynamic>>(
        find.byWidgetPredicate((widget) => widget is TreeView<dynamic>),
      )
      .verticalDetails
      .controller!;

  testWidgets('menu session remembers tree position and manual expansion', (
    tester,
  ) async {
    await _bootGetman(tester, window: phone);
    final nodes = library();
    di.sl<CollectionsBloc>().add(ReplaceCollections(nodes));
    await tap(tester, menu);
    await tap(tester, inMenu('A manual'));
    expect(inMenu('Keep open').hitTestable(), findsOneWidget);
    const query = '  iTem ';
    await tester.enterText(collections, query);
    input(tester, collections).selection = selection;
    await tester.pump(const Duration(milliseconds: 320));
    expect(inMenu('Keep open'), findsNothing);
    double height(int i) =>
        tester.getSize(find.byKey(ValueKey('item-$i'))).height;
    treeScroll(tester).jumpTo(12.25 * height(10));
    await tester.pump();
    await tap(tester, inMenu('Item 26'));
    expect(di.sl<TabsBloc>().state.activeTab!.collectionNodeId, 'item-26');
    expect(find.byType(SideMenu, skipOffstage: false), findsNothing);
    await tap(tester, menu);
    checkSearch(tester, collections, query);
    expect(treeScroll(tester).offset, closeTo(12.25 * height(26), 0.01));

    // Reading elsewhere takes precedence over revealing the same tab again.
    treeScroll(tester).jumpTo(41.5 * height(26));
    await tester.pump();
    tester.view.physicalSize = _desktopSize;
    await tester.pump();
    checkSearch(tester, collections, query);
    expect(treeScroll(tester).offset, closeTo(41.5 * height(54), 0.01));
    tester.view.physicalSize = phone;
    await tester.pump();
    // The scaffold restores a drawer that was open before the resize.
    checkSearch(tester, collections, query);
    expect(treeScroll(tester).offset, closeTo(41.5 * height(54), 0.01));
    // Crossing the phone breakpoint can also change the row height while
    // this very same tree stays mounted inside the drawer.
    final original = treeScroll(tester);
    tester.view.physicalSize = _drawerSize;
    await tester.pump();
    expect(treeScroll(tester), same(original));
    expect(original.offset, closeTo(41.5 * height(54), 0.01));
    tester.view.physicalSize = phone;
    await tester.pump();
    expect(original.offset, closeTo(41.5 * height(54), 0.01));
    await tester.tap(find.byTooltip('Clear text').hitTestable());
    await tester.pump();
    expect(inMenu('Keep open').hitTestable(), findsOneWidget);
    expect(inMenu('Item 10'), findsNothing);

    // A different linked tab while hidden must still reveal its path.
    await tester.tapAt(const Offset(380, 200));
    await _pumpBounded(tester);
    final last = nodes.last.children.last;
    di.sl<TabsBloc>().add(
      AddTab(config: last.config, collectionNodeId: last.id),
    );
    await _pumpBounded(tester);
    await tap(tester, menu);
    expect(inMenu(last.name).hitTestable(), findsOneWidget);

    // A stale deep offset must be bounded before the short tree paints.
    await tester.tapAt(const Offset(380, 200));
    await _pumpBounded(tester);
    di.sl<CollectionsBloc>().add(ReplaceCollections([nodes.first]));
    await tester.idle();
    await tap(tester, menu);
    expect(treeScroll(tester).offset, 0);
    expect(inMenu('Keep open').hitTestable(), findsOneWidget);
  });

  testWidgets('menu session restores pending filters against live data', (
    tester,
  ) async {
    await _bootGetman(tester);
    final bloc = di.sl<CollectionsBloc>()..add(ReplaceCollections(library()));
    await tester.idle();
    await tester.pump();
    const query = '  update ';
    await tester.enterText(collections, query);
    input(tester, collections).value = const TextEditingValue(
      text: query,
      selection: selection,
      composing: TextRange(start: 2, end: 8),
    );
    tester.view.physicalSize = phone;
    await tester.pump(); // Before the search debounce expires.
    expect(find.byType(SideMenu, skipOffstage: false), findsNothing);
    bloc.add(const AddFolder('Updated', id: 'added'));
    await tester.idle();
    await tester.tap(menu.hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 24));
    expect(inMenu('Updated'), findsOneWidget);
    expect(inMenu('A manual'), findsNothing);
    await _pumpBounded(tester);
    checkSearch(tester, collections, query);
    expect(inMenu('Updated').hitTestable(), findsOneWidget);
    expect(inMenu('A manual'), findsNothing);
  });
}

void _windowTests() {
  testWidgets('evicted request restores URL selection, body caret and scroll', (
    tester,
  ) async {
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>()
      ..add(
        AddTab(
          config: HttpRequestConfigEntity(
            id: 'long',
            url: 'https://example.test/long',
            body: List.generate(300, (i) => 'line $i').join('\n'),
          ),
        ),
      );
    await _pumpBounded(tester);
    final tab = tabs.state.activeTab!;
    await tester.tap(find.byKey(const ValueKey('reqtab_tab_BODY')));
    await _pumpBounded(tester);
    final url = find.byKey(const ValueKey('url_field'));
    const address = TextSelection(baseOffset: 8, extentOffset: 15);
    tester.widget<TextField>(url).controller!.selection = address;
    CodeEditor editor() =>
        tester.widget<CodeEditor>(find.byType(CodeEditor).first);
    final original = editor().controller!;
    const caret = CodeLineSelection(
      baseIndex: 25,
      baseOffset: 5,
      extentIndex: 26,
      extentOffset: 3,
    );
    original.selection = caret;
    await tester.pump();
    final vertical = find.descendant(
      of: find.byType(CodeEditor).first,
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    ScrollPosition position() =>
        tester.state<ScrollableState>(vertical.first).position;
    position().jumpTo(320);
    await tester.pump();
    final top = position().pixels;
    expect(top, greaterThan(0));
    for (var index = 0; index < kMaxLiveTabViews; index++) {
      tabs.add(const AddTab());
      await tester.pump();
      await tester.pump();
    }
    expect(
      find.byKey(ValueKey('view_${tab.tabId}'), skipOffstage: false),
      findsNothing,
    );
    tabs.add(ActivateTab(tab.tabId));
    await tester.pump();
    await tester.pump();
    expect(editor().controller, isNot(same(original)));
    expect(editor().controller!.selection, caret);
    expect(tester.widget<TextField>(url).controller!.selection, address);
    expect(position().pixels, closeTo(top, 1));
    await _pumpBounded(tester);
    expect(position().pixels, closeTo(top, 1));

    // A panel change disposes this view after its panel has stopped
    // being the active projection. Record the latest positions there too.
    final panel = tabs.state.activePanelId;
    const changed = TextSelection(baseOffset: 18, extentOffset: 8);
    const otherLine = CodeLineSelection.collapsed(index: 19, offset: 2);
    tester.widget<TextField>(url).controller!.selection = changed;
    editor().controller!.selection = otherLine;
    await tester.pump();
    tabs.add(const AddPanel());
    await _pumpBounded(tester);
    expect(url, findsNothing);
    tabs.add(SetActivePanel(panel));
    await _pumpBounded(tester);
    expect(tester.widget<TextField>(url).controller!.selection, changed);
    expect(editor().controller!.selection, otherLine);
    expect(position().pixels, closeTo(top, 1));

    // Evict again, this time changing the request before revisiting it.
    final ids = tabs.state.tabs
        .map((t) => t.tabId)
        .where((id) => id != tab.tabId);
    for (final id in ids) {
      tabs.add(ActivateTab(id));
      await tester.pump();
      await tester.pump();
    }
    final shorter = tab.config.copyWith(url: 'x', body: '{}');
    tabs.add(UpdateTab(tab.copyWith(config: shorter)));
    await tester.pump();
    tabs.add(ActivateTab(tab.tabId));
    await tester.pump();
    await tester.pump();
    expect(editor().controller!.text, '{}');
    expect(editor().controller!.selection.extentIndex, 0);
    expect(tester.widget<TextField>(url).controller!.selection.end, 1);
    expect(position().pixels, 0);
  });

  const forward = TextSelection(baseOffset: 1, extentOffset: 3);
  const reverse = TextSelection(baseOffset: 3, extentOffset: 1);
  const caret = TextSelection.collapsed(offset: 3);
  for (final (section, cell, selection, sibling) in [
    ('PARAMS', 'param_key_0', forward, false),
    ('PARAMS', 'param_val_0', reverse, true),
    ('HEADERS', 'header_key_0', caret, true),
    ('HEADERS', 'header_val_0', forward, false),
    ('AUTH', 'auth_field_USERNAME', reverse, false),
    ('BODY', 'name_', forward, false),
    ('BODY', 'val_', caret, true),
  ]) {
    testWidgets('request cell $cell keeps its selection on return', (
      tester,
    ) async {
      await _bootGetman(tester);
      final tabs = di.sl<TabsBloc>();
      final tab = tabs.state.activeTab!;
      tabs.add(
        UpdateTab(
          tab.copyWith(
            config: tab.config.copyWith(
              url: 'https://example.test?sample=sample',
              headers: const {'sample': 'sample'},
              auth: const {'type': 'basic', 'username': 'sample'},
              bodyType: BodyType.urlencoded,
              formFields: const [
                MultipartFieldEntity(name: 'sample', value: 'sample'),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('reqtab_tab_$section')));
      await _pumpBounded(tester, rounds: 5);
      final field = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> && key.value.startsWith(cell);
      }).first;
      final editable = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      final input = tester.widget<EditableText>(editable.hitTestable());
      input.focusNode.requestFocus();
      await tester.pump();
      expect(input.controller.text, 'sample');
      expect(
        input.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 6),
      );
      input.controller.selection = selection;
      await tester.pump();
      await _pressCtrl(
        tester,
        sibling ? LogicalKeyboardKey.keyN : LogicalKeyboardKey.keyK,
      );
      await _pumpBounded(tester, rounds: 4);
      expect(input.focusNode.hasFocus, isFalse);
      if (sibling) {
        await _pressCtrl(tester, LogicalKeyboardKey.digit1);
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await _pumpBounded(tester, rounds: 4);
      expect(input.focusNode.hasFocus, isTrue);
      expect(input.controller.selection, selection);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      if (kIsWeb) {
        // Backspace in the browser comes back as a platform editing update.
        // Use the selection actually exported after the tab or dialog switch.
        expect(tester.testTextInput.hasAnyClients, isTrue);
        final value = TextEditingValue.fromJSON(
          tester.testTextInput.editingState!,
        );
        expect(value.text, 'sample');
        expect(value.selection, selection);
        final range = value.selection;
        tester.testTextInput.updateEditingValue(
          value.replaced(
            range.isCollapsed
                ? TextRange(start: range.start - 1, end: range.end)
                : range,
            '',
          ),
        );
      }
      await tester.pump();
      final edited = selection.isCollapsed ? 'saple' : 'sple';
      expect(input.controller.text, edited);
      await _pressCtrl(tester, LogicalKeyboardKey.keyA);
      if (kIsWeb) {
        // Ctrl+A is also owned by the browser. Resolve Select All through
        // the focused input's Actions instead of assigning its selection.
        Actions.invoke(
          FocusManager.instance.primaryFocus!.context!,
          const SelectAllTextIntent(SelectionChangedCause.keyboard),
        );
      }
      await tester.pump();
      expect(
        input.controller.selection,
        TextSelection(baseOffset: 0, extentOffset: edited.length),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  for (final target in [
    'palette',
    'settings_button',
    'open_tabs_button',
    'panel_selector_button',
    'sibling',
  ]) {
    testWidgets('return from $target preserves URL focus and selection', (
      tester,
    ) async {
      await _bootGetman(tester);
      final url = find.byKey(const ValueKey('url_field'));
      await tester.enterText(url, 'https://example.test/items');
      await _pumpBounded(tester);
      final input = tester.widget<EditableText>(
        find.descendant(of: url, matching: find.byType(EditableText)),
      );
      const selection = TextSelection(baseOffset: 8, extentOffset: 15);
      input.controller.selection = selection;
      await tester.pump();
      expect(input.focusNode.hasFocus, isTrue);
      switch (target) {
        case 'sibling':
          await _pressCtrl(tester, LogicalKeyboardKey.keyN);
        case 'palette':
          await _pressCtrl(tester, LogicalKeyboardKey.keyK);
        default:
          await tester.tap(
            find.byKey(ValueKey(target)),
            kind: PointerDeviceKind.mouse,
          );
      }
      await _pumpBounded(tester);
      expect(input.focusNode.hasFocus, isFalse);
      if (target == 'sibling') {
        await _pressCtrl(tester, LogicalKeyboardKey.digit1);
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await _pumpBounded(tester);
      expect(url.hitTestable(), findsOneWidget);
      expect(input.focusNode.hasFocus, isTrue);
      expect(input.controller.selection, selection);
      await _pressCtrl(tester, LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(
        input.controller.selection,
        TextSelection(
          baseOffset: 0,
          extentOffset: input.controller.text.length,
        ),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  for (final phone in [false, true]) {
    testWidgets('appearance preserves a local parameter draft (phone=$phone)', (
      tester,
    ) async {
      await _bootGetman(
        tester,
        window: phone ? const Size(420, 820) : _desktopSize,
      );
      final value = find.byKey(const ValueKey('param_val_0'));
      await tester.enterText(value, 'unfinished');
      const selection = TextSelection(baseOffset: 8, extentOffset: 3);
      final editable = find.descendant(
        of: value,
        matching: find.byType(EditableText),
      );
      final input = tester.widget<EditableText>(editable);
      input.controller.selection = selection;
      await tester.pump();

      for (final id in [
        kMatrixThemeId,
        kGlassThemeId,
        kAxiomThemeId,
        kClassicThemeId,
      ]) {
        di.sl<SettingsBloc>().add(UpdateThemeId(id));
        await _pumpBounded(tester, rounds: 5);
        expect(di.sl<SettingsBloc>().state.settings.themeId, id);
        final updated = tester.widget<EditableText>(editable);
        expect(updated.controller.text, 'unfinished', reason: id);
        expect(updated.controller, same(input.controller), reason: id);
        expect(updated.controller.selection, selection, reason: id);
        expect(updated.focusNode.hasFocus, isTrue, reason: id);
      }
    });
  }

  testWidgets('appearance preserves the JSON tree and its search selection', (
    tester,
  ) async {
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>();
    final tab = tabs.state.activeTab!;
    tabs.add(
      UpdateTab(
        tab.copyWith(
          response: const HttpResponseEntity(
            statusCode: 200,
            headers: {'content-type': 'application/json'},
            durationMs: 21,
            body: '{"account":{"extra":{"name":"kept"}}}',
          ),
        ),
      ),
    );
    await _pumpBounded(tester);
    await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
    await _pumpBounded(tester, rounds: 3);
    final filter = find.byKey(const ValueKey('tree_filter_field'));
    await tester.enterText(filter, 'nam');
    const selection = TextSelection(baseOffset: 0, extentOffset: 2);
    final input = tester.widget<TextField>(filter);
    input.controller!.selection = selection;
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('settings_button')),
      kind: PointerDeviceKind.mouse,
    );
    await _pumpBounded(tester);
    expect(input.focusNode!.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpBounded(tester);
    expect(input.focusNode!.hasFocus, isTrue);
    expect(input.controller!.selection, selection);
    for (final id in [
      kMatrixThemeId,
      kGlassThemeId,
      kAurisThemeId,
      kClassicThemeId,
    ]) {
      di.sl<SettingsBloc>().add(UpdateThemeId(id));
      await _pumpBounded(tester, rounds: 5);
      expect(di.sl<SettingsBloc>().state.settings.themeId, id);
      expect(filter.hitTestable(), findsOneWidget, reason: id);
      final updated = tester.widget<TextField>(filter);
      expect(updated.controller, same(input.controller), reason: id);
      expect(updated.controller!.text, 'nam', reason: id);
      expect(updated.controller!.selection, selection, reason: id);
      expect(updated.focusNode!.hasFocus, isTrue, reason: id);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('sidebar search survives changes of navigation surface', (
    tester,
  ) async {
    await _bootGetman(tester);
    await tester.tap(find.byKey(const ValueKey('menutab_tab_HISTORY')));
    await _pumpBounded(tester);
    final search = find.byKey(const ValueKey('history_search_field'));
    await tester.enterText(search, 'items');
    await _pumpBounded(tester);
    final controller = tester.widget<TextField>(search).controller!;
    const selection = TextSelection(baseOffset: 4, extentOffset: 2);
    controller.selection = selection;
    await tester.pump();
    await _pressCtrl(tester, LogicalKeyboardKey.keyK);
    await _pumpBounded(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpBounded(tester);
    expect(controller.selection, selection);
    for (final id in [kAxiomThemeId, kClassicThemeId]) {
      di.sl<SettingsBloc>().add(UpdateThemeId(id));
      await _pumpBounded(tester);
      expect(di.sl<SettingsBloc>().state.settings.themeId, id);
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, 'items');
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('sidebar changes preserve the editor and open tab search', (
    tester,
  ) async {
    await _bootGetman(tester);
    final url = find.byKey(const ValueKey('url_field'));
    final editor = tester.element(url);
    await tester.tap(find.byKey(const ValueKey('open_tabs_button')));
    await _pumpBounded(tester);
    final search = find.byKey(const ValueKey('open_tabs_search_field'));
    await tester.enterText(search, 'orders');
    await tester.pump();
    for (final size in [_drawerSize, _desktopSize]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(search.hitTestable(), findsOneWidget);
      expect(find.text('orders'), findsOneWidget);
      expect(tester.element(url), same(editor));
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpBounded(tester);
    expect(search, findsNothing);
    expect(url.hitTestable(), findsOneWidget);
  });

  testWidgets('wheel and trackpad each scroll the strip exactly once', (
    tester,
  ) async {
    await _bootGetman(tester, window: const Size(900, 650));
    final bloc = di.sl<TabsBloc>();
    for (var i = 0; i < 9; i++) {
      bloc.add(const AddTab());
    }
    await _pumpBounded(tester);
    bloc.add(ActivateTab(bloc.state.tabs.first.tabId));
    await _pumpBounded(tester);
    final tab = find.byType(RequestTabChip).hitTestable().first;
    final scroll = Scrollable.of(tester.element(tab)).position;
    expect(scroll.pixels, 0);
    final position = tester.getCenter(tab);
    Future<void> wheel(Offset delta) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(position: position, scrollDelta: delta),
      );
      await tester.pump();
    }

    await wheel(const Offset(33, 0));
    expect(scroll.pixels, 33);
    await wheel(const Offset(0, 17));
    expect(scroll.pixels, 50);
    await wheel(const Offset(-5, 7));
    expect(scroll.pixels, 45);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await wheel(const Offset(0, -15));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(scroll.pixels, 30);
    await wheel(const Offset(-999, 0));
    expect(scroll.pixels, 0);
  });

  testWidgets('Escape during a tab drag keeps the order and URL selection', (
    tester,
  ) async {
    await _bootGetman(tester);
    final tabs = di.sl<TabsBloc>()..add(const AddTab());
    await _pumpBounded(tester);
    final ids = _chipTabIds(tester);
    final field = find.byKey(const ValueKey('url_field'));
    await tester.enterText(field, 'https://getman.test/selected');
    final input = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    const selection = TextSelection(baseOffset: 8, extentOffset: 14);
    input.controller.selection = selection;
    await tester.pump();
    final chips = find.byType(RequestTabChip).hitTestable();
    final start = tester.getCenter(chips.first);
    final end = tester.getCenter(chips.last);
    final drag = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(32, 0));
    await tester.pump();
    await drag.moveTo(end + const Offset(16, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await drag.up();
    await _pumpBounded(tester);
    expect(_chipTabIds(tester), ids);
    expect(tabs.state.activeTab!.tabId, ids.last);
    expect(input.focusNode.hasFocus, isTrue);
    expect(input.controller.selection, selection);
    expect(input.controller.text, 'https://getman.test/selected');
  });

  testWidgets('sidebar drag accumulates rapid input and Escape restores it', (
    tester,
  ) async {
    await _bootGetman(tester);
    final field = find.byKey(const ValueKey('url_field'));
    await tester.enterText(field, 'https://getman.test/unsaved');
    final input = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    const selection = TextSelection(baseOffset: 8, extentOffset: 14);
    input.controller.selection = selection;
    await tester.pump();
    final settings = di.sl<SettingsBloc>();
    final original = settings.state.settings.sideMenuWidth;
    final handle = find.byType(Splitter).first;
    final start = tester.getCenter(handle);
    final drag = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(10, 0));
    }
    await tester.pump();
    expect(tester.getCenter(handle).dx, closeTo(start.dx + 60, 1));
    expect(settings.state.settings.sideMenuWidth, original);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(tester.getCenter(handle), start);
    await drag.moveBy(const Offset(24, 0));
    await drag.up();
    await tester.pump();
    expect(tester.getCenter(handle), start);
    expect(settings.state.settings.sideMenuWidth, original);
    expect(input.focusNode.hasFocus, isTrue);
    expect(input.controller.selection, selection);
    expect(input.controller.text, 'https://getman.test/unsaved');
  });

  testWidgets('opening a wide tab reveals its title and close action', (
    tester,
  ) async {
    await _bootGetman(tester, window: const Size(800, 650));
    final bloc = di.sl<TabsBloc>()..add(const AddPanel(name: 'Orders'));
    await _pumpBounded(tester);
    for (final path in ['catalog', 'products', 'summary', 'items']) {
      bloc.add(
        AddTab(
          config: HttpRequestConfigEntity(
            id: path,
            url: 'https://example.org/orders/$path',
          ),
        ),
      );
      await _pumpBounded(tester, rounds: 4);
    }
    final target = bloc.state.tabs[1].tabId;
    bloc.add(ActivateTab(bloc.state.tabs.first.tabId));
    await _pumpBounded(tester);
    bloc.add(ActivateTab(target));
    await _pumpBounded(tester);
    final button = find.byKey(ValueKey('tab_close_$target'));
    expect(button.hitTestable(), findsOneWidget);
    expect(find.byKey(ValueKey('tab_$target')).hitTestable(), findsOneWidget);
  });
}

// The full app has two different request shells. Walk the real Focus tree
// in each one, including a wrapped body selector and nested script tabs.
void _keyboardRouteTests() {
  testWidgets('phone tabs keep keyboard order after scrolling past PARAMS', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher
      ..textScaleFactorTestValue = 1.3;
    addTearDown(platform.clearTextScaleFactorTestValue);
    await _bootGetman(tester, window: const Size(390, 680));
    Finder section(String label) => find.widgetWithText(Tab, label);
    final params = section('PARAMS');
    final bar = find.ancestor(of: params, matching: find.byType(TabBar));
    final controller = tester.widget<TabBar>(bar).controller!;
    final scroll = tester.widget<TabBar>(bar).scrollController!;
    await tester.drag(bar, const Offset(-480, 0));
    await _pumpBounded(tester);
    expect(params.hitTestable(), findsNothing);
    final offset = scroll.offset;

    // A manual scroll should survive normal URL editing. Only navigating
    // into the strip should reveal its first tab.
    final url = find.byKey(const ValueKey('url_field'));
    const draft = 'https://example.invalid/edited';
    await tester.enterText(url, draft);
    await _pumpBounded(tester);
    final field = tester.widget<TextField>(url);
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    expect(scroll.offset, offset);
    expect(controller.index, 0);

    Future<void> move({bool back = false}) async {
      if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      } finally {
        if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      await tester.pump();
    }

    Future<void> tabTo(String label, {bool back = false}) async {
      await move(back: back);
      final target = section(label);
      expect(
        Focus.of(tester.element(target)).hasPrimaryFocus,
        isTrue,
        reason: 'Expected tab $label',
      );
      expect(target.hitTestable(), findsOneWidget);
      final bounds = tester.getRect(bar);
      expect(tester.getRect(target).left, greaterThanOrEqualTo(bounds.left));
      expect(tester.getRect(target).right, lessThanOrEqualTo(bounds.right));
      expect(controller.index, 0);
    }

    const labels = ['PARAMS', 'AUTH', 'HEADERS', 'BODY', 'SCRIPTS', 'RESPONSE'];
    for (final label in labels) {
      await tabTo(label);
    }
    expect(params.hitTestable(), findsNothing);
    for (final label in labels.reversed.skip(1)) {
      await tabTo(label, back: true);
    }
    await move(back: true);
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    expect(field.controller!.text, draft);
  });

  for (final size in [const Size(1060, 610), const Size(390, 680)]) {
    testWidgets('keyboard path through body and scripts at $size', (
      tester,
    ) async {
      final execute = _RecordSends();
      await _bootGetman(tester, window: size, execute: execute);
      final tabs = di.sl<TabsBloc>();
      final original = tabs.state.activeTab!;
      final compact = size.width < 500;
      const f6 = LogicalKeyboardKey.f6;

      Future<void> move({
        LogicalKeyboardKey key = LogicalKeyboardKey.tab,
        bool back = false,
      }) async {
        const shift = LogicalKeyboardKey.shiftLeft;
        if (back) await tester.sendKeyDownEvent(shift);
        await tester.sendKeyEvent(key);
        if (back) await tester.sendKeyUpEvent(shift);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
      }

      Finder section(String name) => find.widgetWithText(Tab, name);
      bool hasFocus(Finder child) =>
          Focus.of(tester.element(child)).hasPrimaryFocus;
      bool inEditor() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<CodeEditor>() !=
          null;

      Future<void> sections({String? select}) async {
        // The shortcut map is initialized once per process, even as
        // desktop variants change the target platform for later widgets.
        final binding =
            appShortcuts.entries
                    .singleWhere((entry) => entry.value is FocusUrlIntent)
                    .key
                as SingleActivator;
        final mod = binding.meta
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(mod);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.sendKeyUpEvent(mod);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final url = find.byKey(const ValueKey('url_field'));
        final field = tester.widget<TextField>(url);
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
        final first = section('PARAMS');
        for (var i = 0; i < 12 && !hasFocus(first); i++) {
          await move();
        }
        for (final label in [
          'PARAMS',
          'AUTH',
          'HEADERS',
          'BODY',
          'SCRIPTS',
          if (compact) 'RESPONSE',
        ]) {
          if (label != 'PARAMS') await move();
          final item = section(label);
          expect(hasFocus(item), isTrue, reason: 'Expected tab $label');
          expect(
            item.hitTestable(),
            findsOneWidget,
            reason: 'Hidden tab $label',
          );
          if (label == select) {
            await move(key: LogicalKeyboardKey.enter);
            await _pumpBounded(tester);
            return;
          }
        }
      }

      await sections(select: 'BODY');
      await sections();
      for (final id in [
        'NONE',
        'RAW',
        'FORM',
        'MULTIPART',
        'BINARY',
        'GRAPHQL',
      ]) {
        await move();
        final choice = find.byKey(ValueKey('bodytype_$id'));
        expect(choice.hitTestable(), findsOneWidget);
        final label = find.descendant(of: choice, matching: find.byType(Text));
        expect(hasFocus(label), isTrue, reason: 'Expected $id');
      }
      await move();
      expect(inEditor(), isTrue);
      final editor = tester.widget<CodeEditor>(
        find.byType(CodeEditor).hitTestable(),
      );
      final selection = editor.controller!.selection;
      await move(key: f6);
      expect(inEditor(), isFalse);
      await move(back: true);
      expect(inEditor(), isTrue);
      await move(key: f6, back: true);
      expect(hasFocus(find.text('GRAPHQL').hitTestable()), isTrue);
      expect(editor.controller!.selection, selection);

      await sections(select: 'SCRIPTS');
      await sections();
      for (final name in ['PRE-REQUEST', 'POST-RESPONSE']) {
        await move();
        expect(hasFocus(section(name)), isTrue, reason: 'Expected $name');
      }
      for (var i = 0; i < 8 && !inEditor(); i++) {
        await move();
      }
      expect(inEditor(), isTrue);
      await move(key: f6, back: true);
      expect(hasFocus(find.text('HELP').hitTestable()), isTrue);
      await move();
      expect(inEditor(), isTrue);
      await move(key: f6);
      expect(inEditor(), isFalse);
      expect(tabs.state.activeTab!.config, original.config);
      expect(tabs.state.activeTab!.tabId, original.tabId);
      expect(execute.sent, isEmpty);
    }, variant: TargetPlatformVariant.desktop());
  }
}
