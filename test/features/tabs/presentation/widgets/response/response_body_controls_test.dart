import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/compare_target_picker.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/response_diff_view.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_projection_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_failure_view.dart';

import '../../../../../support/saved_collections_bloc.dart';
import '../../../../../support/test_file_picker.dart';

// Lightweight fake blocs; the collections bloc records dispatched events so
// tests can assert on the SaveExampleToNode the dialog flow produced.
class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  void show(TabsState next) => emit(next);

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

class _RecordingCollectionsBloc extends SavedCollectionsBloc {
  new(super.state) {
    on<CollectionsEvent>((event, emit) {
      events.add(event);
      if (event is SaveExampleToNode) event.accepted?.complete(true);
    });
  }

  final List<CollectionsEvent> events = [];
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new(super._state);
}

class _FakeEnvironmentsBloc extends Bloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc {
  new() : super(const EnvironmentsState());

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}
}

const _tabId = 'tab-controls';

const _currentResponse = HttpResponseEntity(
  statusCode: 200,
  body: '{"a":1}',
  headers: {'content-type': 'application/json'},
  durationMs: 12,
);

HttpRequestTabEntity _tabWith({
  HttpResponseEntity? response,
  String? nodeId,
  List<ResponseHistoryEntry> responseHistory = const [],
}) => HttpRequestTabEntity(
  tabId: _tabId,
  config: const HttpRequestConfigEntity(
    id: 'cfg-controls',
    url: 'https://api.example.com/users',
  ),
  response: response,
  collectionNodeId: nodeId,
  responseHistory: responseHistory,
);

Future<_RecordingCollectionsBloc> _pump(
  WidgetTester tester, {
  required HttpRequestTabEntity tab,
  String? copyableText,
  HistoryState history = const HistoryState(),
  CollectionsState? collections,
}) async {
  final collectionsBloc = _RecordingCollectionsBloc(
    collections ?? CollectionsState(),
  );
  addTearDown(collectionsBloc.close);
  final tabs = _FakeTabsBloc(TabsState(tabs: [tab]));
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>(create: (_) => tabs),
        BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
        BlocProvider<EnvironmentsBloc>(create: (_) => _FakeEnvironmentsBloc()),
        BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc(history)),
        BlocProvider<SettingsBloc>(
          create: (_) => _FakeSettingsBloc(
            const SettingsState(settings: SettingsEntity()),
          ),
        ),
      ],
      child: MaterialApp(
        theme: resolveTheme(kClassicThemeId)(
          Brightness.light,
          isCompact: false,
        ),
        home: Scaffold(
          body: BlocSelector<TabsBloc, TabsState, bool>(
            selector: (state) => state.activeTab?.tabId == _tabId,
            builder: (_, visible) => Offstage(
              offstage: !visible,
              child: TickerMode(
                enabled: visible,
                child: ResponseBodyControls(
                  tabId: _tabId,
                  getCopyableText: () =>
                      copyableText ??
                      tabs.state.tabs.byId(_tabId)?.response?.body ??
                      '',
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return collectionsBloc;
}

/// Mocks the file_picker method channel; returns the recorded `save` calls.
/// The handler answers null (user cancelled) so no real file I/O happens.
List<MethodCall> _mockFilePicker(WidgetTester tester) {
  const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    calls.add(call);
    return null;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );
  return calls;
}

List<String> _mockClipboard(WidgetTester tester) {
  final clips = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        clips.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return clips;
}

_FakeTabsBloc _tabs(WidgetTester tester) =>
    tester.element(find.byType(ResponseBodyControls)).read<TabsBloc>()
        as _FakeTabsBloc;

// Wait for the actual isolate and its fake-clock continuations.
Future<void> _finishDiff(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  installTestFilePicker();
  for (final marker in [
    kResponseBodyTooLargePlaceholder,
    kHistoryBodyNotKeptPlaceholder,
  ]) {
    testWidgets(
      'metadata-only response leaves clipboard and picker untouched ($marker)',
      (tester) async {
        final clips = _mockClipboard(tester);
        final files = _mockFilePicker(tester);
        await _pump(
          tester,
          tab: _tabWith(response: _currentResponse.copyWithBody(marker))
              .copyWith(viewedHistoryEntryId: 'capture'),
          history: const HistoryState(
            history: [
              HttpRequestConfigEntity(
                id: 'other',
                url: 'https://api.example.com/users',
                statusCode: 200,
                responseBody: 'stored',
              ),
            ],
          ),
          copyableText: 'localized notice',
        );
        await tester.tap(find.byIcon(Icons.copy_all_outlined));
        await tester.pump();
        await tester.tap(find.byIcon(Icons.save_outlined));
        await tester.pumpAndSettle();
        expect(clips, isEmpty);
        expect(files, isEmpty);
        final more = find.byKey(const ValueKey('response_more_actions'));
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('compare_response_button')),
          findsNothing,
        );
      },
    );
  }

  group('held response actions', () {
    final tab = _tabWith(response: _currentResponse);
    final next = _currentResponse.copyWithBody('{"b":2}');

    for (final save in [false, true]) {
      final button = find.byTooltip(
        save ? 'Save response to file' : 'Copy response',
      );
      for (final painted in [false, true]) {
        testWidgets(
          'retire a held ${save ? 'save' : 'copy'}, painted=$painted',
          (tester) async {
            final clips = _mockClipboard(tester);
            final files = _mockFilePicker(tester);
            await _pump(tester, tab: tab);
            final tabs = _tabs(tester);
            final press = await tester.startGesture(tester.getCenter(button));
            await tester.pump();
            tabs.show(
              tabs.state.copyWith(tabs: [tab.copyWith(response: next)]),
            );
            if (painted) {
              await tester.idle();
              await tester.pump();
            }
            await press.up();
            await tester.pumpAndSettle();
            expect(clips, isEmpty);
            expect(files, isEmpty);

            await tester.tap(button);
            await tester.pumpAndSettle();
            if (save) {
              expect(
                (files.single.arguments as Map)['bytes'],
                utf8.encode(next.body),
              );
            } else {
              expect(clips, [next.body]);
            }
            await tester.pump(const Duration(seconds: 3));
          },
        );
      }
    }

    testWidgets('a held button survives a rebuild of the same response', (
      tester,
    ) async {
      final clips = _mockClipboard(tester);
      await _pump(tester, tab: tab);
      final button = find.byTooltip('Copy response');
      final press = await tester.startGesture(tester.getCenter(button));
      tester.element(find.byType(ResponseBodyControls)).markNeedsBuild();
      await tester.pump();
      await press.up();
      await tester.pump();
      expect(clips, [_currentResponse.body]);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('open response menu', () {
    final more = find.byKey(const ValueKey('response_more_actions'));
    final project = find.byKey(const ValueKey('jsonpath_projection_button'));
    final tab = _tabWith(
      response: _currentResponse,
      nodeId: 'node-1',
      responseHistory: const [
        ResponseHistoryEntry(
          id: 'now',
          response: _currentResponse,
          capturedAt: 2,
        ),
        ResponseHistoryEntry(
          id: 'old',
          response: _currentResponse,
          capturedAt: 1,
        ),
      ],
    );

    Future<_FakeTabsBloc> open(WidgetTester tester) async {
      await _pump(tester, tab: tab);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(project.hitTestable(), findsOneWidget);
      return _tabs(tester);
    }

    for (final action in [
      'copy_bug_report_button',
      'compare_response_button',
      'jsonpath_projection_button',
      'save_as_example_button',
    ]) {
      testWidgets('$action expires when a new complete response paints', (
        tester,
      ) async {
        final clips = _mockClipboard(tester);
        final tabs = await open(tester);
        final next = _currentResponse.copyWithBody('{"b":2}');
        tabs.show(tabs.state.copyWith(tabs: [tab.copyWith(response: next)]));
        await tester.idle();
        await tester.pump();
        expect(
          tester.widget<CopyFeedback>(find.byType(CopyFeedback)).source,
          same(next),
        );
        await tester.tap(find.byKey(ValueKey(action)).hitTestable());
        await tester.pumpAndSettle();
        expect(clips, isEmpty);
        expect(find.byType(CompareTargetPicker), findsNothing);
        expect(find.byType(JsonProjectionDialog), findsNothing);
        expect(find.byKey(const ValueKey('name_prompt_field')), findsNothing);

        // The replacement has its own actions immediately.
        await tester.tap(more);
        await tester.pumpAndSettle();
        await tester.tap(project);
        await tester.pumpAndSettle();
        final dialog = find.byType(JsonProjectionDialog);
        expect(tester.widget<JsonProjectionDialog>(dialog).body, next.body);
      });
    }

    testWidgets('a new response retires the menu before the next frame', (
      tester,
    ) async {
      final tabs = await open(tester);
      final next = _currentResponse.copyWithBody('{"b":2}');
      tabs.show(tabs.state.copyWith(tabs: [tab.copyWith(response: next)]));
      expect(
        tester.widget<CopyFeedback>(find.byType(CopyFeedback)).source,
        same(_currentResponse),
      );
      await tester.tap(project);
      await tester.pumpAndSettle();
      expect(find.byType(JsonProjectionDialog), findsNothing);
    });

    for (final painted in [false, true]) {
      testWidgets('same payload, different timeline entry, painted=$painted', (
        tester,
      ) async {
        final tabs = await open(tester);
        tabs.show(
          tabs.state.copyWith(
            tabs: [tab.copyWith(viewedHistoryEntryId: 'old')],
          ),
        );
        if (painted) {
          await tester.idle();
          await tester.pump();
        }
        await tester.tap(project);
        await tester.pumpAndSettle();
        expect(find.byType(JsonProjectionDialog), findsNothing);
      });
    }

    testWidgets('a diff finishing after switching requests stays closed', (
      tester,
    ) async {
      final tabs = await open(tester);
      await tester.tap(find.byKey(const ValueKey('compare_response_button')));
      await tester.pumpAndSettle();
      // Pick synchronously, then switch at the first async turn. Awaiting a
      // full tap would let web compute finish before we leave the tab.
      final option = find.ancestor(
        of: find.text('HISTORY: #2'),
        matching: find.byType(InkWell),
      );
      tester.widget<InkWell>(option.first).onTap!();
      await Future<void>.value();
      // The old tab is still mounted, as in the live editor stack.
      tabs.show(
        tabs.state.copyWith(
          tabs: [
            tab,
            const HttpRequestTabEntity(
              tabId: 'other',
              config: HttpRequestConfigEntity(id: 'other'),
            ),
          ],
          activeIndex: 1,
        ),
      );
      await tester.idle();
      await tester.pump();
      expect(more.hitTestable(), findsNothing);
      await _finishDiff(tester);
      expect(find.byType(CompareTargetPicker), findsNothing);
      expect(find.byType(ResponseDiffView), findsNothing);
      tabs.show(tabs.state.copyWith(activeIndex: 0));
      await tester.idle();
      await tester.pump();
      expect(more.hitTestable(), findsOneWidget);
    });

    testWidgets('a phone picker can return to the same response', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 900);
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('compare_response_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HISTORY: #2').hitTestable());
      await _finishDiff(tester);
      expect(find.byType(ResponseDiffView).hitTestable(), findsOneWidget);
    });

    testWidgets('an unrelated edit keeps the same menu usable', (tester) async {
      final tabs = await open(tester);
      tabs.show(tabs.state.copyWith(tabs: [tab.copyWith(requestRevision: 1)]));
      await tester.pump();
      await tester.tap(project);
      await tester.pumpAndSettle();
      expect(find.byType(JsonProjectionDialog), findsOneWidget);
    });
  });

  group('save as example', () {
    testWidgets('hidden when the tab is not linked to a collection node', (
      tester,
    ) async {
      await _pump(tester, tab: _tabWith(response: _currentResponse));
      await tester.tap(find.byKey(const ValueKey('response_more_actions')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('save_as_example_button')),
        findsNothing,
      );
    });

    testWidgets('prompts with a "status · time" default and dispatches '
        'SaveExampleToNode on confirm', (tester) async {
      final collections = await _pump(
        tester,
        tab: _tabWith(response: _currentResponse, nodeId: 'node-1'),
      );

      await tester.tap(find.byKey(const ValueKey('response_more_actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save_as_example_button')));
      await tester.pumpAndSettle();

      expect(find.text('SAVE AS EXAMPLE'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('name_prompt_field')),
      );
      expect(
        field.controller!.text,
        matches(RegExp(r'^200 · \d{2}:\d{2}$')),
        reason: 'default name is "<status> · <hh:mm>"',
      );

      await tester.enterText(
        find.byKey(const ValueKey('name_prompt_field')),
        'Golden run',
      );
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();

      final event = collections.events.single as SaveExampleToNode;
      expect(event.nodeId, 'node-1');
      expect(event.example.name, 'Golden run');
      expect(event.example.config.statusCode, 200);
      expect(event.example.config.responseBody, '{"a":1}');
      expect(event.example.config.responseHeaders, {
        'content-type': 'application/json',
      });
      expect(find.text('Saved example "Golden run"'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('compare', () {
    testWidgets('skip the displayed history snapshot and omitted bodies', (
      tester,
    ) async {
      await _pump(
        tester,
        tab: _tabWith(response: _currentResponse)
            .copyWith(viewedHistoryEntryId: 'current'),
        history: const HistoryState(
          history: [
            HttpRequestConfigEntity(
              id: 'current',
              url: 'https://api.example.com/users',
              statusCode: 200,
              responseBody: 'shown',
            ),
            HttpRequestConfigEntity(
              id: 'omitted',
              url: 'https://api.example.com/users',
              statusCode: 200,
              responseBody: kHistoryBodyNotKeptPlaceholder,
            ),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('response_more_actions')));
      await tester.pumpAndSettle();
      final option = tester.widget<PopupMenuItem<Object>>(
        find.byKey(const ValueKey('compare_response_button')),
      );
      expect(option.enabled, isFalse);
    });

    testWidgets(
      'picking a history target opens the diff view with both labels',
      (tester) async {
        await _pump(
          tester,
          tab: _tabWith(response: _currentResponse),
          history: const HistoryState(
            history: [
              HttpRequestConfigEntity(
                id: 'h1',
                url: 'https://api.example.com/users',
                statusCode: 200,
                responseBody: '{"a":2}',
                responseHeaders: {},
                durationMs: 9,
              ),
            ],
          ),
        );

        await tester.tap(find.byKey(const ValueKey('response_more_actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('compare_response_button')));
        await tester.pumpAndSettle();
        expect(find.text('COMPARE WITH'), findsOneWidget);

        await tester.tap(find.text('GET https://api.example.com/users'));
        await _finishDiff(tester);

        expect(find.text('This response'), findsOneWidget);
        expect(
          find.text('GET https://api.example.com/users'),
          findsOneWidget,
          reason: 'the picked target labels the right side of the diff',
        );
      },
    );

    for (final selected in [null, 'older']) {
      testWidgets('equal responses are comparable when viewing $selected', (
        tester,
      ) async {
        final tab = _tabWith(
          response: _currentResponse,
          responseHistory: const [
            ResponseHistoryEntry(
              id: 'newer',
              response: _currentResponse,
              capturedAt: 1700000300000,
            ),
            ResponseHistoryEntry(
              id: 'older',
              response: _currentResponse,
              capturedAt: 1700000100000,
            ),
          ],
        ).copyWith(viewedHistoryEntryId: selected);
        await _pump(tester, tab: tab);
        await tester.tap(find.byKey(const ValueKey('response_more_actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('compare_response_button')));
        await tester.pumpAndSettle();
        final picker = tester.widget<CompareTargetPicker>(
          find.byType(CompareTargetPicker),
        );
        expect(picker.timeline.single.id, selected == null ? 'older' : 'newer');
        expect(
          picker.timeline.single.label,
          selected == null ? 'HISTORY: #2' : 'Latest',
        );
        await tester.tap(find.text('CANCEL'));
        await tester.pumpAndSettle();
      });
    }

    testWidgets(
      'lists saved examples and earlier timeline responses, excluding the '
      'currently-shown one and placeholder bodies; CANCEL closes cleanly',
      (tester) async {
        const exampleConfig = HttpRequestConfigEntity(
          id: 'cfg-ex',
          url: 'https://api.example.com/users',
          statusCode: 200,
          responseBody: '{"e":1}',
          responseHeaders: {},
          durationMs: 3,
        );
        final tab = _tabWith(
          response: _currentResponse,
          nodeId: 'node-1',
          responseHistory: const [
            // Head mirrors the current response — must be excluded.
            ResponseHistoryEntry(
              id: 'rh-0',
              response: _currentResponse,
              capturedAt: 1700000300000,
            ),
            ResponseHistoryEntry(
              id: 'rh-1',
              response: HttpResponseEntity(
                statusCode: 201,
                body: '{"old":1}',
                headers: {},
                durationMs: 7,
              ),
              capturedAt: 1700000200000,
            ),
            // Metadata-only placeholder — must be excluded too.
            ResponseHistoryEntry(
              id: 'rh-2',
              response: HttpResponseEntity(
                statusCode: 202,
                body: kResponseBodyTooLargePlaceholder,
                headers: {},
                durationMs: 8,
              ),
              capturedAt: 1700000100000,
            ),
          ],
        );
        await _pump(
          tester,
          tab: tab,
          collections: CollectionsState(
            collections: [
              CollectionNodeEntity(
                id: 'node-1',
                name: 'Users',
                isFolder: false,
                config: const HttpRequestConfigEntity(id: 'node-1'),
                examples: [
                  SavedExampleEntity(
                    id: 'ex-1',
                    name: 'Golden',
                    capturedAt: DateTime(2026, 7, 26, 10, 30),
                    config: exampleConfig,
                  ),
                  SavedExampleEntity(
                    id: 'ex-2',
                    name: 'Legacy omitted body',
                    capturedAt: DateTime(2026, 7, 26, 10, 31),
                    config: exampleConfig.copyWith(
                      responseBody: kHistoryBodyNotKeptPlaceholder,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        await tester.tap(find.byKey(const ValueKey('response_more_actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('compare_response_button')));
        await tester.pumpAndSettle();

        expect(find.text('SAVED EXAMPLES'), findsOneWidget);
        expect(find.text('Golden'), findsOneWidget);
        expect(find.text('Legacy omitted body'), findsNothing);
        expect(find.text('PREVIOUS RESPONSES (this tab)'), findsOneWidget);
        expect(find.text('HISTORY: #2'), findsOneWidget);
        expect(
          find.text('Latest'),
          findsNothing,
          reason: 'the currently-displayed response is not a target',
        );
        expect(
          find.text('HISTORY: #3'),
          findsNothing,
          reason: 'placeholder bodies are not comparable',
        );

        await tester.tap(find.text('CANCEL'));
        await tester.pumpAndSettle();
        expect(find.text('COMPARE WITH'), findsNothing);
        expect(find.text('This response'), findsNothing);
      },
    );
  });

  group('save to file', () {
    testWidgets('a local diagnostic saves only safe plain text', (
      tester,
    ) async {
      final calls = _mockFilePicker(tester);
      const failed = HttpResponseEntity(
        statusCode: 0,
        body: 'Could not read file: /private/upload.bin',
        headers: {},
        durationMs: 0,
      );
      final tab = _tabWith(response: failed);
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveTheme(kClassicThemeId)(
            Brightness.light,
            isCompact: false,
          ),
          home: Scaffold(
            body: BlocProvider<TabsBloc>(
              create: (_) => _FakeTabsBloc(TabsState(tabs: [tab])),
              child: const ResponseFailureView(
                tabId: _tabId,
                type: NetworkFailureType.fileRead,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.save_outlined));
      await tester.pumpAndSettle();
      final args = calls.single.arguments as Map<Object?, Object?>;
      expect(args['fileName'], 'diagnostic.txt');
      final text = utf8.decode(args['bytes']! as List<int>);
      expect(text, contains('Could not read the file'));
      expect(text, contains('UPLOAD_FILE_UNREADABLE'));
      expect(text, isNot(contains('/private')));
    });

    testWidgets(
      'passes the copyable text as response.json with json/txt extensions',
      (tester) async {
        final calls = _mockFilePicker(tester);
        await _pump(
          tester,
          tab: _tabWith(response: _currentResponse),
          copyableText: '{"pretty": true}',
        );

        await tester.tap(find.byTooltip('Save response to file'));
        await tester.pumpAndSettle();

        final call = calls.single;
        expect(call.method, 'save');
        final args = call.arguments as Map;
        expect(args['fileName'], 'response.json');
        expect(args['allowedExtensions'], ['json', 'txt']);
        expect(args['bytes'], utf8.encode('{"pretty": true}'));
        // Browsers cannot confirm whether a download was kept. On desktop
        // the same absent URI means the user cancelled the picker.
        if (kIsWeb) {
          expect(find.text('Download requested'), findsOneWidget);
        } else {
          expect(find.byType(SnackBar), findsNothing);
        }
      },
    );

    testWidgets('empty body: save and copy are silent no-ops', (tester) async {
      final calls = _mockFilePicker(tester);
      final clips = _mockClipboard(tester);
      await _pump(
        tester,
        tab: _tabWith(response: _currentResponse),
        copyableText: '',
      );

      await tester.tap(find.byTooltip('Save response to file'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);

      await tester.tap(find.byTooltip('Copy response'));
      await tester.pumpAndSettle();
      expect(clips, isEmpty);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
