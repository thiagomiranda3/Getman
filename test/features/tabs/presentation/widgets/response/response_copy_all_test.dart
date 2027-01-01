import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/hover_copy_row.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_cookies_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_headers_view.dart';

class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  void replace(Map<String, String> headers) {
    final tab = state.tabs.single;
    emit(
      state.copyWith(
        tabs: [
          tab.copyWith(
            response: HttpResponseEntity(
              statusCode: 200,
              body: '',
              headers: headers,
              durationMs: 10,
            ),
          ),
        ],
      ),
    );
  }

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

const _kTabId = 'tab-copy-all';

Future<void> _pump(
  WidgetTester tester, {
  required Map<String, String> headers,
  required Widget view,
}) async {
  final tab = HttpRequestTabEntity(
    tabId: _kTabId,
    config: const HttpRequestConfigEntity(id: 'cfg', url: 'https://x.test'),
    response: HttpResponseEntity(
      statusCode: 200,
      body: '',
      headers: headers,
      durationMs: 10,
    ),
  );
  await tester.pumpWidget(
    BlocProvider<TabsBloc>(
      create: (_) => _FakeTabsBloc(TabsState(tabs: [tab])),
      child: MaterialApp(
        theme: resolveTheme(kClassicThemeId)(
          Brightness.light,
          isCompact: false,
        ),
        home: Scaffold(body: view),
      ),
    ),
  );
  await tester.pumpAndSettle();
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

void main() {
  for (final (name, view) in [
    ('headers', const ResponseHeadersView(tabId: _kTabId)),
    ('cookies', const ResponseCookiesView(tabId: _kTabId)),
  ]) {
    final cookies = name == 'cookies';
    Map<String, String> rows(String value) => cookies
        ? {'set-cookie': 'scope=$value, other=second'}
        : {'scope': value, 'other': 'second'};
    final all = find.byKey(ValueKey('${name}_copy_all_button'));
    final one = find.byKey(const ValueKey('row_copy_value_button')).first;
    final filter = find.byKey(const ValueKey('row_filter_field'));

    Future<void> hover(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(HoverCopyRow).first));
      await tester.pump();
      expect(one.hitTestable(), findsOneWidget);
    }

    for (final filtered in [false, true]) {
      for (final row in [false, true]) {
        for (final painted in [false, true]) {
          testWidgets('$name held ${row ? 'value' : 'all'} '
              'filtered=$filtered painted=$painted', (tester) async {
            final clips = _mockClipboard(tester);
            await _pump(tester, headers: rows('aaa'), view: view);
            final tabs =
                tester.element(find.byWidget(view)).read<TabsBloc>()
                    as _FakeTabsBloc;
            if (filtered) {
              await tester.tap(find.byKey(const ValueKey('row_filter_toggle')));
              await tester.pumpAndSettle();
              await tester.enterText(filter, 'scope');
              await tester.pump();
              expect(find.text('second'), findsNothing);
            }
            if (row) await hover(tester);
            final button = row ? one : all;
            final press = await tester.startGesture(tester.getCenter(button));
            await tester.pump();
            tabs.replace(rows('bbb'));
            if (painted) {
              await tester.idle();
              await tester.pump();
              expect(find.text('bbb'), findsOneWidget);
            }
            await press.up();
            await tester.pumpAndSettle();
            expect(clips, isEmpty);
            if (filtered) {
              final input = find.descendant(
                of: filter,
                matching: find.byType(EditableText),
              );
              expect(
                tester.widget<EditableText>(input).controller.text,
                'scope',
              );
              expect(find.text('second'), findsNothing);
            }
            await tester.tap(button.hitTestable());
            await tester.pump();
            expect(clips, [if (row) 'bbb' else 'scope: bbb\nother: second']);
            await tester.pump(const Duration(seconds: 3));
          });
        }
      }
    }
    testWidgets('$name keeps a valid press and keyboard focus on rebuild', (
      tester,
    ) async {
      final clips = _mockClipboard(tester);
      await _pump(tester, headers: rows('aaa'), view: view);
      await hover(tester);
      final press = await tester.startGesture(tester.getCenter(one));
      tester.element(find.byWidget(view)).markNeedsBuild();
      await tester.pump();
      await press.up();
      await tester.pump();
      expect(clips, ['aaa']);
      await tester.pump(const Duration(seconds: 2));

      final icon = find.descendant(of: one, matching: find.byType(Icon));
      final focus = Focus.of(tester.element(icon))..requestFocus();
      await tester.pump();
      tester.element(find.byWidget(view)).markNeedsBuild();
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(clips, ['aaa', 'aaa']);
      await tester.pump(const Duration(seconds: 3));
    });

    for (final value in ['aaa', 'second']) {
      testWidgets('$name rejects a click shifted by a filter from $value', (
        tester,
      ) async {
        final clips = _mockClipboard(tester);
        await _pump(tester, headers: rows(value), view: view);
        await tester.tap(find.byKey(const ValueKey('row_filter_toggle')));
        await tester.pumpAndSettle();
        await hover(tester);
        final press = await tester.startGesture(tester.getCenter(one));
        await tester.enterText(filter, 'other');
        await tester.pump();
        expect(find.byType(HoverCopyRow), findsOneWidget);
        await press.up();
        await tester.pump();
        expect(clips, isEmpty);
        await tester.tap(one.hitTestable());
        await tester.pump();
        expect(clips, ['second']);
        await tester.pump(const Duration(seconds: 3));
      });
    }
  }

  testWidgets('a new list of the same rows keeps scroll and Copy All', (
    tester,
  ) async {
    const view = ResponseHeadersView(tabId: _kTabId);
    final clips = _mockClipboard(tester);
    final headers = {for (var i = 0; i < 50; i++) 'key$i': 'value$i'};
    await _pump(tester, headers: headers, view: view);
    final list = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(list).position.jumpTo(180);
    await tester.pump();
    final button = find.byKey(const ValueKey('headers_copy_all_button'));
    final press = await tester.startGesture(tester.getCenter(button));
    tester.element(find.byWidget(view)).markNeedsBuild();
    await tester.pump();
    expect(tester.state<ScrollableState>(list).position.pixels, 180);
    await press.up();
    await tester.pump();
    expect(clips, [
      headers.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
    ]);
    await tester.pump(const Duration(seconds: 3));
  });

  group('HEADERS copy all', () {
    testWidgets(r'copies Key: value lines in wire casing, \n-joined', (
      tester,
    ) async {
      final clips = _mockClipboard(tester);
      await _pump(
        tester,
        headers: {
          'content-type': 'application/json',
          'x-request-id': 'abc-123',
        },
        view: const ResponseHeadersView(tabId: _kTabId),
      );

      final button = find.byKey(const ValueKey('headers_copy_all_button'));
      expect(button, findsOneWidget);
      expect(find.text('COPY ALL'), findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      expect(clips, ['content-type: application/json\nx-request-id: abc-123']);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a narrow filtered table still copies every header', (
      tester,
    ) async {
      final clips = _mockClipboard(tester);
      await _pump(
        tester,
        headers: const {'X-Id': 'first', 'X-Other': 'second'},
        view: const ResponseHeadersView(tabId: _kTabId),
      );
      await tester.tap(find.byKey(const ValueKey('row_filter_toggle')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('row_filter_field'));
      await tester.enterText(field, 'first');
      await tester.pump();
      expect(find.text('1 / 2'), findsOneWidget);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(250, 340);
      await tester.pump();
      expect(tester.getSize(field).width, greaterThan(110));
      expect(find.text('first'), findsWidgets);
      expect(find.text('second'), findsNothing);
      await tester.tap(find.byTooltip('COPY ALL'));
      await tester.pump();
      expect(clips, ['X-Id: first\nX-Other: second']);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('no toolbar on the empty state', (tester) async {
      await _pump(
        tester,
        headers: const {},
        view: const ResponseHeadersView(tabId: _kTabId),
      );
      expect(
        find.byKey(const ValueKey('headers_copy_all_button')),
        findsNothing,
      );
      expect(find.text('NO RESPONSE HEADERS'), findsOneWidget);
    });
  });

  group('COOKIES copy all', () {
    testWidgets('copies name: value; attributes lines', (tester) async {
      final clips = _mockClipboard(tester);
      await _pump(
        tester,
        headers: const {
          'set-cookie': 'sessionId=abc123; Path=/; HttpOnly, plain=1',
        },
        view: const ResponseCookiesView(tabId: _kTabId),
      );

      final button = find.byKey(const ValueKey('cookies_copy_all_button'));
      expect(button, findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      expect(clips, ['sessionId: abc123; Path=/; HttpOnly\nplain: 1']);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('no toolbar when there are no cookies', (tester) async {
      await _pump(
        tester,
        headers: const {},
        view: const ResponseCookiesView(tabId: _kTabId),
      );
      expect(
        find.byKey(const ValueKey('cookies_copy_all_button')),
        findsNothing,
      );
    });
  });
}
