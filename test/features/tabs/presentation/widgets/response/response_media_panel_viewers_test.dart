import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/binary_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/csv_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/response_media_panel.dart';
import 'package:getman/l10n/l10n.dart';

import '../../../../../support/saved_collections_bloc.dart';
import '../../../../../support/test_file_picker.dart';

class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  int _run = 0;

  // Equal-length replies from distinct runs still get fresh execution ids.
  void replace(String contentType, Uint8List bytes) => emit(
    TabsState(
      tabs: [
        _tabWith(
          contentType: contentType,
          bytes: bytes,
        ).copyWith(executionId: 'run-${++_run}'),
      ],
    ),
  );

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

const _tabId = 'tab-media-viewers';

HttpRequestTabEntity _tabWith({
  required String contentType,
  required Uint8List? bytes,
}) {
  return HttpRequestTabEntity(
    tabId: _tabId,
    config: const HttpRequestConfigEntity(
      id: 'cfg-media-viewers',
      url: 'https://api.example.com/resource',
    ),
    response: HttpResponseEntity(
      statusCode: 200,
      body: '$contentType · ${bytes?.length ?? 0} B',
      headers: {'content-type': contentType},
      durationMs: 10,
      bodyBytes: bytes,
    ),
  );
}

/// Pumps the panel WITHOUT pumpAndSettle — the pdf/video/audio preview
/// viewers show a looping spinner while their (test-VM-doomed) native load
/// is in flight, which would hang pumpAndSettle. Bounded pumps instead.
Future<void> _pump(
  WidgetTester tester, {
  required String contentType,
  required Uint8List? bytes,
  Widget Function(Widget)? wrap,
}) async {
  const panel = ResponseMediaPanel(tabId: _tabId);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>(
          create: (_) => _FakeTabsBloc(
            TabsState(
              tabs: [_tabWith(contentType: contentType, bytes: bytes)],
            ),
          ),
        ),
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
        theme: resolveTheme(kClassicThemeId)(
          Brightness.light,
          isCompact: false,
        ),
        home: Scaffold(body: wrap?.call(panel) ?? panel),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  installTestFilePicker();
  group('preview visibility', () {
    testWidgets('a hidden image replacement and RAW retire the old cache key', (
      tester,
    ) async {
      final hidden = ValueNotifier(false);
      addTearDown(hidden.dispose);
      // Equal-length replies with independent buffers.
      final first = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACk'
        'lEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
      );
      final next = Uint8List.fromList(first);
      await _pump(
        tester,
        contentType: 'image/png',
        bytes: first,
        wrap: (child) => ValueListenableBuilder(
          valueListenable: hidden,
          child: child,
          builder: (_, inactive, child) => Offstage(
            offstage: inactive,
            child: TickerMode(enabled: !inactive, child: child!),
          ),
        ),
      );
      final panel = find.byType(ResponseMediaPanel);
      final bloc = tester.element(panel).read<TabsBloc>() as _FakeTabsBloc;
      final image = find.byType(Image, skipOffstage: false);
      MemoryImage current() => tester.widget<Image>(image).image as MemoryImage;

      final original = current();
      hidden.value = true;
      await tester.pump();
      expect(imageCache.statusForKey(original).untracked, isFalse);
      bloc.replace('image/png', next);
      await tester.idle();
      await tester.pump();
      expect(image, findsNothing);
      expect(imageCache.statusForKey(original).untracked, isTrue);

      hidden.value = false;
      await tester.pump();
      final replacement = current();
      expect(replacement.bytes, same(next));
      expect(imageCache.statusForKey(replacement).untracked, isFalse);
      await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
      await tester.pump();
      expect(imageCache.statusForKey(replacement).untracked, isTrue);
      await tester.tap(find.byKey(const ValueKey('media_toggle_PREVIEW')));
      await tester.pump();
      expect(current().bytes, same(next));
      expect(imageCache.statusForKey(current()).untracked, isFalse);
    });

    testWidgets(
      'unseen replies skip decode and layout until the first visible frame',
      (tester) async {
        final hidden = ValueNotifier(true);
        addTearDown(hidden.dispose);
        final payload = Uint8List.fromList(utf8.encode('x' * (256 * 1024)));
        await _pump(
          tester,
          contentType: 'text/html',
          bytes: payload,
          wrap: (child) => ValueListenableBuilder(
            valueListenable: hidden,
            child: child,
            builder: (_, inactive, child) => Offstage(
              offstage: inactive,
              child: TickerMode(enabled: !inactive, child: child!),
            ),
          ),
        );
        final panel = find.byType(ResponseMediaPanel, skipOffstage: false);
        final bloc = tester.element(panel).read<TabsBloc>() as _FakeTabsBloc;
        final html = find.byType(SelectableText, skipOffstage: false);
        var hiddenUnits = 0;
        for (var i = 0; i < 4; i++) {
          if (i > 0) {
            final next = Uint8List.fromList(payload)
              ..[0] = '0'.codeUnitAt(0) + i;
            bloc.replace('text/html', next);
            await tester.idle();
            await tester.pump();
          }
          for (final text in tester.widgetList<SelectableText>(html)) {
            hiddenUnits += text.data?.length ?? 0;
          }
        }
        expect(hiddenUnits, 0);
        hidden.value = false;
        await tester.pump();
        expect(
          find.byKey(const ValueKey('media_preview_html')).hitTestable(),
          findsOneWidget,
        );
        expect(
          tester.widget<SelectableText>(html).data?.startsWith('3'),
          isTrue,
        );
      },
    );

    testWidgets(
      'reduced motion, theme changes and hiding keep the reading position',
      (tester) async {
        final hidden = ValueNotifier(false);
        addTearDown(hidden.dispose);
        await _pump(
          tester,
          contentType: 'text/html',
          bytes: Uint8List.fromList(utf8.encode('synthetic line\n' * 120)),
          wrap: (child) => ValueListenableBuilder(
            valueListenable: hidden,
            child: child,
            builder: (context, inactive, child) => Offstage(
              offstage: inactive,
              child: TickerMode(
                enabled: !inactive,
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: true),
                  child: Theme(
                    data: resolveTheme(kClassicThemeId)(
                      inactive ? Brightness.dark : Brightness.light,
                      isCompact: false,
                    ),
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
        final html = find.byKey(const ValueKey('media_preview_html'));
        final scroll = find
            .descendant(of: html, matching: find.byType(Scrollable))
            .first;
        final reader = tester.state<ScrollableState>(scroll);
        reader.position.jumpTo(420);
        await tester.pump();
        hidden.value = true;
        await tester.pump();
        expect(html.hitTestable(), findsNothing);
        hidden.value = false;
        await tester.pump();
        expect(html.hitTestable(), findsOneWidget);
        expect(tester.state<ScrollableState>(scroll), same(reader));
        expect(reader.position.pixels, 420);
        await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
        await tester.pumpAndSettle();
        expect(find.byType(BinaryResponseView), findsOneWidget);
        expect(html, findsNothing);
        hidden.value = true;
        await tester.pump();
        hidden.value = false;
        await tester.pump();
        expect(
          find.byKey(const ValueKey('binary_save_button')).hitTestable(),
          findsOneWidget,
        );
        expect(html, findsNothing);
      },
    );

    testWidgets(
      'nested sections keep the same preview and retire displaced data',
      (tester) async {
        final outer = TabController(length: 2, vsync: tester);
        final inner = TabController(length: 2, vsync: tester);
        addTearDown(outer.dispose);
        addTearDown(inner.dispose);
        final bytes = Uint8List.fromList(utf8.encode('visible'));
        await _pump(
          tester,
          contentType: 'text/html',
          bytes: bytes,
          wrap: (child) => MediaPreviewTab(
            controller: outer,
            index: 1,
            child: MediaPreviewTab(controller: inner, index: 0, child: child),
          ),
        );
        final html = find.byKey(
          const ValueKey('media_preview_html'),
          skipOffstage: false,
        );
        expect(html, findsNothing);
        outer.index = 1;
        await tester.pump();
        final first = tester.element(html);
        inner.index = 1;
        await tester.pump();
        expect(tester.element(html), same(first));
        final bloc =
            tester.element(find.byType(ResponseMediaPanel)).read<TabsBloc>()
                  as _FakeTabsBloc
              ..replace(
                'text/csv',
                Uint8List.fromList(utf8.encode('column\nvalue')),
              );
        await tester.idle();
        await tester.pump();
        expect(html, findsNothing);
        expect(find.byType(CsvResponseView, skipOffstage: false), findsNothing);
        outer.index = 0;
        inner.index = 0;
        await tester.pump();
        expect(find.byType(CsvResponseView, skipOffstage: false), findsNothing);
        bloc.replace('text/html', Uint8List.fromList('fresh'.codeUnits));
        await tester.idle();
        await tester.pump();
        expect(html, findsNothing);
        outer.index = 1;
        await tester.pump();
        expect(find.text('fresh').hitTestable(), findsOneWidget);
      },
    );
  });

  group('PREVIEW routing by kind', () {
    testWidgets('application/pdf routes to the PDF viewer', (tester) async {
      await _pump(
        tester,
        contentType: 'application/pdf',
        bytes: Uint8List.fromList('%PDF-1.4\n%%EOF'.codeUnits),
      );
      expect(find.byKey(const ValueKey('media_preview_pdf')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('video/mp4 routes to the video viewer', (tester) async {
      await _pump(
        tester,
        contentType: 'video/mp4',
        bytes: Uint8List.fromList(const [0, 1, 2, 3]),
      );
      expect(find.byKey(const ValueKey('media_preview_video')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('audio/mpeg routes to the audio viewer', (tester) async {
      await _pump(
        tester,
        contentType: 'audio/mpeg',
        bytes: Uint8List.fromList(const [0, 1, 2, 3]),
      );
      expect(find.byKey(const ValueKey('media_preview_audio')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('PREVIEW / RAW toggle', () {
    testWidgets('RAW always shows the binary card; PREVIEW switches back', (
      tester,
    ) async {
      final csvBytes = Uint8List.fromList(utf8.encode('a,b\n1,2'));
      await _pump(tester, contentType: 'text/csv', bytes: csvBytes);
      expect(find.byType(CsvResponseView), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('media_toggle_RAW')));
      await tester.pumpAndSettle();
      expect(find.byType(BinaryResponseView), findsOneWidget);
      expect(find.byType(CsvResponseView), findsNothing);

      await tester.tap(find.byKey(const ValueKey('media_toggle_PREVIEW')));
      await tester.pumpAndSettle();
      expect(find.byType(CsvResponseView), findsOneWidget);
      expect(find.byType(BinaryResponseView), findsNothing);
    });
  });

  group('panel-level SAVE TO FILE', () {
    testWidgets('saves the raw bytes under the media extension', (
      tester,
    ) async {
      const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null; // browser download request or native cancellation
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final csvBytes = Uint8List.fromList(utf8.encode('a,b\n1,2'));
      await _pump(tester, contentType: 'text/csv', bytes: csvBytes);

      await tester.tap(find.byTooltip('Save response to file'));
      await tester.pumpAndSettle();

      final call = calls.single;
      expect(call.method, 'save');
      final args = call.arguments as Map;
      expect(args['fileName'], 'response.csv');
      expect(args['allowedExtensions'], ['csv']);
      expect(args['bytes'], csvBytes);
      if (kIsWeb) {
        expect(find.text(english.fileDownloadRequested), findsOneWidget);
        expect(find.textContaining('Saved to'), findsNothing);
      } else {
        expect(find.byType(SnackBar), findsNothing);
      }
    });
  });
}
