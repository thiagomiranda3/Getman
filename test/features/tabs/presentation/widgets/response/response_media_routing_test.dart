import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/response_history.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

import '../../../../../support/saved_collections_bloc.dart';
import '../../../../../support/test_file_picker.dart';

const _csv = 'id,name\r\n1,Test';
const _csvUrl = 'https://example.test/a.csv';

// Exercise the same final-hop classification as a real send. Every request
// terminates at this fixture, including the optional redirect.
class _Download implements HttpClientAdapter {
  new(this.text, this.redirect, this.status, this.headers);
  final int status;
  final Map<String, List<String>> headers;
  final String text;
  final String? redirect;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (redirect != null && options.uri.path == '/a.csv') {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [redirect!],
        },
      );
    }
    return ResponseBody.fromString(text, status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

Future<HttpResponseEntity> _receive(
  WidgetTester tester, {
  String url = _csvUrl,
  String text = _csv,
  String method = 'GET',
  int status = 200,
  Map<String, List<String>> headers = const {
    'content-type': ['application/octet-stream'],
  },
  String? redirect,
  int maxResponseBytes = kMaxRenderableResponseBytes,
}) async {
  final dio = Dio(BaseOptions(validateStatus: (_) => true))
    ..httpClientAdapter = _Download(text, redirect, status, headers);
  addTearDown(dio.close);
  final service = NetworkService(dio: dio, maxResponseBytes: maxResponseBytes);
  return (await tester.runAsync(
    () => service.request(url: url, method: method),
  ))!;
}

List<Map<Object?, Object?>> _watchSaves(WidgetTester tester) {
  const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
  final calls = <Map<Object?, Object?>>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'save');
      calls.add(call.arguments as Map<Object?, Object?>);
      return null;
    });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}

// Lightweight fake blocs that only expose `state` — the widget reads state via
// context.read<...>() / BlocBuilder and never dispatches events here.
class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  void push(TabsState next) => emit(next);

  Future<void> showTab(WidgetTester tester, HttpRequestTabEntity tab) async {
    push(TabsState(tabs: [tab]));
    // Deliver the stream update before testing the first rendered frame.
    await tester.idle();
    await tester.pump();
  }

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new(super._state);
}

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}
}

void main() {
  installTestFilePicker();
  const tabId = 'tab-routing';

  HttpRequestTabEntity tabWith({
    HttpResponseEntity? response,
    String url = 'https://api.example.com/photo.png',
  }) {
    return HttpRequestTabEntity(
      tabId: tabId,
      config: HttpRequestConfigEntity(id: 'cfg-routing', url: url),
      response: response,
    );
  }

  /// Like [pump], but takes a caller-owned [_FakeTabsBloc] so the test can
  /// push further states (e.g. simulate a re-send) after the initial pump.
  Future<_FakeTabsBloc> pumpBloc(
    WidgetTester tester, {
    required _FakeTabsBloc tabsBloc,
    Locale? locale,
  }) async {
    addTearDown(tabsBloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<CollectionsBloc>(
            create: (_) => SavedCollectionsBloc(CollectionsState()),
          ),
          BlocProvider<HistoryBloc>(
            create: (_) => _FakeHistoryBloc(const HistoryState()),
          ),
          BlocProvider<SettingsBloc>(
            create: (_) => _FakeSettingsBloc(
              const SettingsState(settings: SettingsEntity()),
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: resolveTheme(kBrutalistThemeId)(
            Brightness.light,
            isCompact: false,
          ),
          home: Scaffold(
            body: ResponseBodyView(
              tabId: tabId,
              responseController: controller,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tabsBloc;
  }

  Future<void> pump(
    WidgetTester tester, {
    required HttpRequestTabEntity tab,
  }) async {
    await pumpBloc(tester, tabsBloc: _FakeTabsBloc(TabsState(tabs: [tab])));
  }

  testWidgets('returning to CSV after editing the URL keeps Copy and both '
      'save names', (tester) async {
    final saves = _watchSaves(tester);
    final clips = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clips.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final first = recordResponse(
      tabWith(url: _csvUrl),
      await _receive(tester),
      2,
      saveLarge: true,
    );
    final bloc = await pumpBloc(
      tester,
      tabsBloc: _FakeTabsBloc(TabsState(tabs: [first])),
    );
    final csv = find.byKey(const ValueKey('media_preview_csv'));
    expect(csv, findsOneWidget);
    final edited = first.copyWith(
      config: first.config.copyWith(url: 'https://example.test/b.png'),
    );
    await bloc.showTab(tester, edited);
    expect(csv, findsOneWidget);

    final newer = recordResponse(
      edited,
      const HttpResponseEntity(
        statusCode: 200,
        durationMs: 1,
        headers: {'content-type': 'text/plain'},
        body: 'newer',
      ),
      2,
      saveLarge: true,
    );
    await bloc.showTab(tester, newer);
    expect(csv, findsNothing);
    final previous = newer.responseHistory.last;
    await bloc.showTab(
      tester,
      newer.copyWith(
        response: previous.response,
        viewedHistoryEntryId: previous.id,
      ),
    );
    expect(csv, findsOneWidget);
    await tester.tap(find.byTooltip('Copy response').hitTestable());
    await tester.pump();
    expect(clips, [_csv]);
    await tester.tap(find.byTooltip('Save response to file').hitTestable());
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('binary_save_button')));
    await tester.pump();
    expect(saves, hasLength(2));
    for (final call in saves) {
      expect(call['fileName'], 'response.csv');
      expect(call['allowedExtensions'], ['csv']);
      expect(call['bytes'], utf8.encode(_csv));
    }
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('the final redirect sets the preview and filename', (
    tester,
  ) async {
    final saves = _watchSaves(tester);
    final response = await _receive(
      tester,
      redirect: '/private/report.HTM?source=secret.png#fragment',
      text: '<p>final</p>',
    );
    await pump(
      tester,
      tab: tabWith(response: response, url: _csvUrl),
    );
    expect(find.byKey(const ValueKey('media_preview_html')), findsOneWidget);
    await tester.tap(find.byTooltip('Save response to file'));
    await tester.pump();
    expect(saves.single['fileName'], 'response.htm');
    expect(response.props.toString(), isNot(contains('secret')));
  });

  testWidgets(
    'fresh bytes with the same size and extension replace the payload',
    (tester) async {
      final saves = _watchSaves(tester);
      final first = tabWith(url: _csvUrl, response: await _receive(tester));
      final bloc = await pumpBloc(
        tester,
        tabsBloc: _FakeTabsBloc(TabsState(tabs: [first])),
      );
      const text = 'id,name\r\n2,Next';
      final response = await _receive(tester, text: text);
      expect(response.bodyBytes!.length, first.response!.bodyBytes!.length);
      await bloc.showTab(
        tester,
        tabWith(response: response, url: 'https://example.test/b.csv'),
      );
      await tester.tap(find.byTooltip('Save response to file'));
      await tester.pump();
      expect(saves.single['fileName'], 'response.csv');
      expect(saves.single['bytes'], utf8.encode(text));
    },
  );

  testWidgets(
    'the history size cap drops bytes without changing the preview kind',
    (tester) async {
      final tab = tabWith(url: _csvUrl);
      final first = recordResponse(
        tab,
        await _receive(tester),
        2,
        saveLarge: false,
      );
      final newer = recordResponse(
        first,
        const HttpResponseEntity(
          statusCode: 204,
          durationMs: 0,
          headers: {},
          body: '',
        ),
        2,
        saveLarge: false,
      );
      final previous = newer.responseHistory.last;
      expect(previous.response.bodyBytes, isNull);
      await pump(
        tester,
        tab: newer.copyWith(
          config: tab.config.copyWith(url: 'https://example.test/new'),
          response: previous.response,
          viewedHistoryEntryId: previous.id,
        ),
      );
      expect(
        find.byKey(const ValueKey('media_preview_placeholder')),
        findsOneWidget,
      );
      expect(find.text(english.bodyNotInHistory).hitTestable(), findsOneWidget);
    },
  );

  testWidgets('restoring an ambiguous media marker never copies it as text', (
    tester,
  ) async {
    final restored = HttpRequestTabModel.fromEntity(
      tabWith(
        response: await _receive(tester),
        url: 'https://example.test/new',
      ),
    ).toEntity();
    expect(restored.response!.bodyBytes, isNull);
    await pump(tester, tab: restored);
    expect(
      find.byKey(const ValueKey('media_preview_placeholder')),
      findsOneWidget,
    );
    expect(
      find.textContaining('application/octet-stream · 15 B').hitTestable(),
      findsOneWidget,
    );
    expect(find.textContaining('open the PREVIEW'), findsNothing);
    for (final icon in [Icons.copy_all_outlined, Icons.save_outlined]) {
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
            .onPressed,
        isNull,
      );
    }
    await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
    await tester.pump();
    expect(find.textContaining('open the PREVIEW'), findsNothing);
    expect(find.byKey(const ValueKey('binary_save_button')), findsNothing);
  });

  IconButton button(WidgetTester tester, IconData icon) =>
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

  void unavailable(WidgetTester tester, String reason) {
    for (final icon in [Icons.copy_all_outlined, Icons.save_outlined]) {
      final action = button(tester, icon);
      expect(action.onPressed, isNull);
      expect(action.tooltip, contains(reason));
    }
  }

  for (final (method, status) in [('HEAD', 200), ('GET', 204), ('GET', 304)]) {
    testWidgets('$method $status with media headers carries no body', (
      tester,
    ) async {
      final response = await _receive(
        tester,
        method: method,
        status: status,
        text: '',
        headers: const {
          'content-type': ['text/csv'],
          'content-length': ['6442450944'],
          'content-encoding': ['br'],
        },
      );
      final tab = tabWith(response: response);
      final bloc = await pumpBloc(
        tester,
        tabsBloc: _FakeTabsBloc(TabsState(tabs: [tab])),
      );
      expect(find.text(english.noContent), findsOneWidget);
      unavailable(tester, english.noContent);
      expect(formatResponseSize(response), '0 B');
      // The headers and empty status are real and can still be compared.
      expect(canSetBaseline(response), isTrue);
      await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
      await tester.pumpAndSettle();
      expect(find.text(english.noContent), findsOneWidget);
      expect(find.textContaining('not saved'), findsNothing);
      final restored = HttpRequestTabModel.fromEntity(tab).toEntity();
      await bloc.showTab(tester, restored);
      expect(find.text(english.noContent), findsOneWidget);
      expect(knownResponseSizeBytes(restored.response!), 0);
      expect(response.headers['content-length'], '6442450944');
    });
  }

  testWidgets('a missing CSV identifies the lost preview in both buttons', (
    tester,
  ) async {
    final stored = HttpRequestTabModel.fromEntity(
      tabWith(
        response: await _receive(
          tester,
          headers: const {
            'content-type': ['text/csv'],
          },
        ),
      ),
    ).toEntity();
    await pump(tester, tab: stored);
    unavailable(tester, 'not saved');
    expect(formatResponseSize(stored.response!), '—');
    expect(canSetBaseline(stored.response!), isFalse);
  });

  testWidgets('a stopped text download is never content', (tester) async {
    final r = await _receive(
      tester,
      maxResponseBytes: 4,
      headers: const {
        'content-type': ['text/plain'],
      },
    );
    final tab = tabWith(response: r);
    final bloc = await pumpBloc(
      tester,
      tabsBloc: _FakeTabsBloc(TabsState(tabs: [tab])),
    );
    unavailable(tester, 'too large to buffer');
    expect(formatResponseSize(r), '—');
    expect(canSetBaseline(r), isFalse);
    final restored = HttpRequestTabModel.fromEntity(tab).toEntity();
    await bloc.showTab(tester, restored);
    await tester.pumpAndSettle();
    unavailable(tester, 'too large to buffer');
    expect(formatResponseSize(restored.response!), '—');
    expect(canSetBaseline(restored.response!), isFalse);
  });

  for (final literal in [
    kHistoryBodyNotKeptPlaceholder,
    kResponseBodyTooLargePlaceholder,
  ]) {
    testWidgets(
      'live text equal to a saved marker can still be copied ($literal)',
      (tester) async {
        final saves = _watchSaves(tester);
        final live = await _receive(
          tester,
          text: literal,
          url: 'https://example.test/note',
        );
        final archived = HttpRequestTabModel.fromEntity(tabWith(response: live))
            .toEntity();
        final bloc = await pumpBloc(
          tester,
          tabsBloc: _FakeTabsBloc(TabsState(tabs: [archived])),
        );
        expect(button(tester, Icons.copy_all_outlined).onPressed, isNull);
        await bloc.showTab(tester, tabWith(response: live));
        await tester.pumpAndSettle();
        expect(button(tester, Icons.copy_all_outlined).onPressed, isNotNull);
        await tester.tap(find.byTooltip(english.saveResponseFile));
        await tester.pumpAndSettle();
        expect(saves.single['bytes'], utf8.encode(literal));
        expect(knownResponseSizeBytes(live), utf8.encode(literal).length);
        expect(canSetBaseline(live), isTrue);
        await bloc.showTab(tester, archived);
        await tester.pumpAndSettle();
        expect(button(tester, Icons.copy_all_outlined).onPressed, isNull);
      },
    );
  }

  for (final locale in [
    const Locale('en'),
    const Locale('pt'),
    const Locale('es'),
  ]) {
    testWidgets(
      'empty and stopped bodies explain disabled actions in $locale',
      (tester) async {
        final strings = lookupAppLocalizations(locale);
        final response = await _receive(
          tester,
          text: '',
          headers: const {
            'content-type': ['text/plain'],
          },
        );
        final tab = tabWith(response: response);
        final bloc = await pumpBloc(
          tester,
          tabsBloc: _FakeTabsBloc(TabsState(tabs: [tab])),
          locale: locale,
        );
        unavailable(tester, strings.noContent);
        final viewer = tester.widget<ResponseBodyView>(
          find.byType(ResponseBodyView),
        );
        expect(viewer.responseController.text, strings.noContent);
        await tester.tap(find.byKey(const ValueKey('response_more_actions')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('jsonpath_projection_button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('copy_bug_report_button')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        final overflow = await _receive(
          tester,
          maxResponseBytes: 4,
          headers: const {
            'content-type': ['text/plain'],
          },
        );
        await bloc.showTab(tester, tabWith(response: overflow));
        await tester.pumpAndSettle();
        expect(
          viewer.responseController.text,
          contains(strings.responseBufferLimit),
        );
        expect(viewer.responseController.text, contains('>4 B'));
        unavailable(tester, strings.responseBufferLimit);
        final unsupported = response.copyWithBody(
          '[content-encoding: br$encodingSuffix',
          bodyIssue: ResponseBodyIssue.unsupportedEncoding,
        );
        await bloc.showTab(tester, tabWith(response: unsupported));
        await tester.pumpAndSettle();
        expect(
          viewer.responseController.text,
          strings.responseUnsupportedEncoding,
        );
        unavailable(tester, strings.responseUnsupportedEncoding);
        await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
        await tester.pumpAndSettle();
        expect(
          viewer.responseController.text,
          strings.responseUnsupportedEncoding,
        );
        expect(canSetBaseline(unsupported), isFalse);
      },
    );
  }

  testWidgets('a menu opened on a different response cannot project a notice', (
    tester,
  ) async {
    final live = await _receive(
      tester,
      url: 'https://example.test/json',
      text: '{"id":23}',
    );
    final tab = tabWith(response: live);
    final bloc = await pumpBloc(
      tester,
      tabsBloc: _FakeTabsBloc(TabsState(tabs: [tab])),
    );
    await tester.tap(find.byKey(const ValueKey('response_more_actions')));
    await tester.pumpAndSettle();
    final projection = find.byKey(const ValueKey('jsonpath_projection_button'));
    expect(projection, findsOneWidget);
    await bloc.showTab(
      tester,
      tabWith(
        response: await _receive(
          tester,
          maxResponseBytes: 4,
          headers: const {
            'content-type': ['text/plain'],
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(projection);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    unavailable(tester, english.responseBufferLimit);
  });

  testWidgets('a CSV over the limit keeps its notice without saving it', (
    tester,
  ) async {
    final response = await _receive(tester, maxResponseBytes: 4);
    expect(response.bodyBytes, isNull);
    await pump(
      tester,
      tab: tabWith(response: response, url: 'https://example.test/edit'),
    );
    unavailable(tester, 'too large to buffer');
    expect(find.textContaining('not saved'), findsNothing);
    expect(
      find.textContaining('too large to buffer').hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('media_preview_placeholder')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.save_outlined),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('a text reply to an extensionless URL survives an edit to PNG', (
    tester,
  ) async {
    final response = await _receive(
      tester,
      url: 'https://example.test/body',
      text: 'actual body',
    );
    expect(response.bodyBytes, isNull);
    await pump(tester, tab: tabWith(response: response));
    expect(find.byKey(const ValueKey('body_toggle_RAW')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('media_preview_placeholder')),
      findsNothing,
    );
  });

  testWidgets('image response routes to image preview', (tester) async {
    // 1x1 transparent PNG.
    final png = Uint8List.fromList(<int>[
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x48,
      0x44,
      0x52,
      0x00,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x08,
      0x06,
      0x00,
      0x00,
      0x00,
      0x1F,
      0x15,
      0xC4,
      0x89,
      0x00,
      0x00,
      0x00,
      0x0A,
      0x49,
      0x44,
      0x41,
      0x54,
      0x78,
      0x9C,
      0x63,
      0x00,
      0x01,
      0x00,
      0x00,
      0x05,
      0x00,
      0x01,
      0x0D,
      0x0A,
      0x2D,
      0xB4,
      0x00,
      0x00,
      0x00,
      0x00,
      0x49,
      0x45,
      0x4E,
      0x44,
      0xAE,
      0x42,
      0x60,
      0x82,
    ]);
    await pump(
      tester,
      tab: tabWith(
        response: HttpResponseEntity(
          statusCode: 200,
          body: '',
          headers: const {'content-type': 'image/png'},
          durationMs: 5,
          bodyBytes: png,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('media_preview_image')), findsOneWidget);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('omitted media uses one notice in PREVIEW and RAW ($locale)', (
      tester,
    ) async {
      final marker = tabWith(
        response: const HttpResponseEntity(
          statusCode: 201,
          body: kHistoryBodyNotKeptPlaceholder,
          headers: {'content-type': 'image/png'},
          durationMs: 10,
        ),
      ).copyWith(viewedHistoryEntryId: 'stored');
      await pumpBloc(
        tester,
        tabsBloc: _FakeTabsBloc(TabsState(tabs: [marker])),
        locale: locale,
      );
      final text = lookupAppLocalizations(locale).bodyNotInHistory;
      expect(find.text(text).hitTestable(), findsOneWidget);
      expect(find.textContaining('re-send'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
      await tester.pump();
      expect(find.text(text).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('binary_save_button')), findsNothing);
    });
  }

  testWidgets('restored media with an empty body never invites a retry', (
    tester,
  ) async {
    // content-type video/mp4 but bodyBytes == null (restored tab).
    await pump(
      tester,
      tab: tabWith(
        response: const HttpResponseEntity(
          statusCode: 200,
          body: '',
          headers: {'content-type': 'video/mp4'},
          durationMs: 5,
          // bodyBytes deliberately omitted (null) — simulates a restored tab.
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('media_preview_placeholder')),
      findsOneWidget,
    );
    expect(find.textContaining('re-send'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
    await tester.pump();
    expect(find.textContaining('re-send'), findsNothing);
  });

  testWidgets('re-sent media response with identical byte length shows the NEW '
      'payload — regression guard (A5)', (tester) async {
    // Same length, different content, different Uint8List instances — each
    // send produces a fresh Uint8List even when the length happens to
    // match the previous response.
    final bytesA = Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]);
    final bytesB = Uint8List.fromList(const [8, 7, 6, 5, 4, 3, 2, 1]);

    final tabsBloc = await pumpBloc(
      tester,
      tabsBloc: _FakeTabsBloc(
        TabsState(
          tabs: [
            tabWith(
              response: HttpResponseEntity(
                statusCode: 200,
                body: '',
                headers: const {'content-type': 'image/png'},
                durationMs: 5,
                bodyBytes: bytesA,
              ),
            ),
          ],
        ),
      ),
    );

    final imageBefore = tester.widget<Image>(find.byType(Image));
    expect((imageBefore.image as MemoryImage).bytes, same(bytesA));

    // Re-send: identical length + body + content-type, but a FRESH bytes
    // instance — the old gate (comparing bodyBytes?.length) treats this as
    // "no change" and keeps showing the stale payload.
    tabsBloc.push(
      TabsState(
        tabs: [
          tabWith(
            response: HttpResponseEntity(
              statusCode: 200,
              body: '',
              headers: const {'content-type': 'image/png'},
              durationMs: 5,
              bodyBytes: bytesB,
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final imageAfter = tester.widget<Image>(find.byType(Image));
    expect(
      (imageAfter.image as MemoryImage).bytes,
      same(bytesB),
      reason:
          'a re-sent response with different bytes of the same length '
          'must replace the previous payload, not keep showing it',
    );
  });
}
