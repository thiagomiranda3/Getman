@TestOn('browser')
library;

// A DOM paste supplies its own text. A keyboard shortcut in a widget test
// does not reproduce the browser's default edit or any clipboard event.
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/smart_paste.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/features/tabs/presentation/widgets/url_field.dart';
import 'package:mocktail/mocktail.dart';
import 'package:web/web.dart' as web;

class _Environments extends Mock implements EnvironmentsBloc;

class _Settings extends Mock implements SettingsBloc;

class _Collections extends Mock implements CollectionsBloc;

class _History extends Mock implements HistoryBloc;

class _Send extends Mock implements SendRequestUseCase;

const _original = HttpRequestConfigEntity(
  id: 'order',
  url: 'https://example.test/items',
);
const _headers = 'X-Catalog: items\r\nX-Mock: one';

class _Store extends Fake implements TabsRepository {
  @override
  Future<List<PanelEntity>> getPanels() async => [
    const PanelEntity(
      id: 'panel',
      name: 'p',
      tabs: [HttpRequestTabEntity(tabId: 't', config: _original)],
      activeTabId: 't',
    ),
  ];

  @override
  Future<String?> getActivePanelId() async => 'panel';

  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}

  @override
  Future<void> putPanel(PanelEntity panel) async {}

  @override
  Future<void> savePanelMeta(
    List<String> panelOrder,
    String activePanelId,
  ) async {}
}

final Finder _field = find.byKey(const ValueKey('url_field')).hitTestable();

Future<TabsBloc> _mount(WidgetTester tester) async {
  var reads = 0;
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') reads++;
      return null;
    });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    expect(reads, 0);
  });
  final send = _Send();
  final tabs = TabsBloc(repository: _Store(), sendRequestUseCase: send)
    ..add(const LoadTabs());
  addTearDown(() async {
    await tabs.close();
    verifyZeroInteractions(send);
  });
  await tabs.stream.firstWhere((state) => state.activeTab != null);
  final env = _Environments();
  when(() => env.stream).thenAnswer((_) => const Stream.empty());
  when(() => env.state).thenReturn(const EnvironmentsState());
  final collections = _Collections();
  when(() => collections.stream).thenAnswer((_) => const Stream.empty());
  when(() => collections.state).thenReturn(CollectionsState());
  final settings = _Settings();
  when(() => settings.stream).thenAnswer((_) => const Stream.empty());
  when(() => settings.state)
      .thenReturn(const SettingsState(settings: SettingsEntity()));
  final history = _History();
  when(() => history.stream).thenAnswer((_) => const Stream.empty());
  when(() => history.state).thenReturn(const HistoryState());
  await tester.pumpWidget(
    RepositoryProvider<UrlFocusRegistry>(
      create: (_) => UrlFocusRegistry(),
      child: MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<CollectionsBloc>.value(value: collections),
              BlocProvider<EnvironmentsBloc>.value(value: env),
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<HistoryBloc>.value(value: history),
            ],
            child: const Column(
              children: [
                UrlField(tabId: 't'),
                TextField(key: ValueKey('other')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(_field);
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(_field).focusNode!.hasPrimaryFocus, isTrue);
  return tabs;
}

// The test binding substitutes TestTextInput for the browser editor. Supply
// only the missing DOM input, inside the actual engine's own view.
web.HTMLInputElement _input(WidgetTester tester, {bool semantics = false}) {
  final value = tester.widget<TextField>(_field).controller!.value;
  final name = semantics ? 'flt-semantics-host' : 'flt-text-editing-host';
  final host = web.document.querySelector(
    'flutter-view[flt-view-id="${tester.view.viewId}"] > $name',
  )!;
  final input = web.HTMLInputElement()..value = value.text;
  if (semantics) {
    input
      ..type = 'url'
      ..setAttribute('data-semantics-role', 'text-field');
  } else {
    input.className = 'flt-text-editing';
  }
  host.appendChild(input);
  addTearDown(() {
    if (input.isConnected) input.remove();
  });
  input
    ..focus()
    ..setSelectionRange(value.selection.start, value.selection.end);
  expect(web.document.activeElement, input);
  return input;
}

bool _paste(web.HTMLInputElement input, String text, {bool cancelable = true}) {
  final data = web.DataTransfer()..setData('text/plain', text);
  final event = web.ClipboardEvent(
    'paste',
    web.ClipboardEventInit(
      clipboardData: data,
      cancelable: cancelable,
      bubbles: true,
    ),
  );
  input.dispatchEvent(event);
  return event.defaultPrevented;
}

void main() {
  testWidgets(
    'HTTP URL reviews multi-line headers from the DOM before editing',
    (tester) async {
      final tabs = await _mount(tester);
      final input = _input(tester);
      expect(input.value, _original.url);
      expect(_paste(input, _headers), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Smart Paste').hitTestable(), findsOneWidget);
      expect(tabs.state.activeTab!.config, _original);
      await tester.tap(find.text('Apply').hitTestable());
      await tester.pumpAndSettle();
      final current = tabs.state.activeTab!;
      expect(current.config.url, _original.url);
      expect(current.config.headers, containsPair('X-Catalog', 'items'));
      expect(current.config.headers, containsPair('X-Mock', 'one'));
      expect(current.requestRevision, 1);
    },
  );

  testWidgets('accessible URL input reviews paste and Cancel keeps the draft', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester, semantics: true);
    expect(_paste(input, _headers), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Smart Paste').hitTestable(), findsOneWidget);
    await tester.tap(find.text('CANCEL').hitTestable());
    await tester.pumpAndSettle();
    expect(tabs.state.activeTab!.config, _original);
    expect(tabs.state.activeTab!.requestRevision, 0);
    expect(tester.widget<TextField>(_field).controller!.text, _original.url);
  });

  testWidgets('browser cURL applies once and JSON waits for confirmation', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester);
    const next = 'https://example.test/purchases';
    expect(_paste(input, 'curl -X POST $next'), isTrue);
    await tester.pumpAndSettle();
    final before = tabs.state.activeTab!;
    expect(before.config.method, 'POST');
    expect(before.config.url, next);
    expect(before.requestRevision, 1);
    expect(find.text('Smart Paste'), findsNothing);

    final nextInput = _input(tester);
    expect(_paste(nextInput, '{"sku":10}'), isTrue);
    await tester.pumpAndSettle();
    expect(tabs.state.activeTab!.config, before.config);
    await tester.tap(find.text('Apply').hitTestable());
    await tester.pumpAndSettle();
    final current = tabs.state.activeTab!;
    expect(current.config.url, next);
    expect(current.config.body, contains('"sku": 10'));
    expect(current.requestRevision, 2);
  });

  testWidgets('a plain browser paste retains native editing and selection', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final controller = tester.widget<TextField>(_field).controller!;
    final selected = TextSelection(
      baseOffset: _original.url.length,
      extentOffset: _original.url.length - 5,
    );
    controller.selection = selected;
    await tester.pump();
    final input = _input(tester);
    for (final text in [
      'fragment',
      'https://example.test/u',
      '{{base}}/v1',
      '[::1]:8080/v1',
      '{unfinished',
      '',
    ]) {
      expect(_paste(input, text), isFalse);
    }
    await tester.pump();
    expect(tabs.state.activeTab!.config, _original);
    expect(controller.selection, selected);
    expect(find.text('Smart Paste'), findsNothing);
    // Synthetic DOM events have no native default action. Model the browser
    // reporting the replacement through the ordinary editing connection.
    const next = 'https://example.test/fragment';
    tester.testTextInput.enterText(next);
    await tester.pump();
    expect(tabs.state.activeTab!.config.url, next);
    expect(tabs.state.activeTab!.requestRevision, 1);
  });

  testWidgets(
    'inactive or mismatched inputs and live composition stay native',
    (tester) async {
      final tabs = await _mount(tester);
      final input = _input(tester);
      expect(_paste(input, _headers, cancelable: false), isFalse);
      input.value = 'different';
      expect(_paste(input, _headers), isFalse);
      input
        ..value = _original.url
        ..setSelectionRange(1, 3);
      expect(_paste(input, _headers), isFalse);
      final editor = tester.widget<TextField>(_field).controller!;
      editor.value = editor.value.copyWith(
        selection: const TextSelection.collapsed(offset: 3),
        composing: const TextRange(start: 1, end: 3),
      );
      input.setSelectionRange(3, 3);
      expect(_paste(input, _headers), isFalse);
      editor.clearComposing();
      final unrelated = _input(tester, semantics: true)..type = 'text';
      expect(_paste(unrelated, _headers), isFalse);
      expect(_paste(input, _headers), isFalse);
      await tester.pump();
      expect(find.text('Smart Paste'), findsNothing);
      expect(tabs.state.activeTab!.config, _original);
      expect(isSmartPastePending(tabs, 't'), isFalse);
    },
  );

  testWidgets('an active HTML input cannot take a paste after focus leaves', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester);
    await tester.tap(find.byKey(const ValueKey('other')));
    await tester.pump();
    input.focus();
    expect(_paste(input, _headers), isFalse);
    await tester.pump();
    expect(find.text('Smart Paste'), findsNothing);
    expect(tabs.state.activeTab!.config, _original);
    await tester.pumpWidget(const SizedBox());
    input.focus();
    expect(_paste(input, _headers), isFalse);
    expect(isSmartPastePending(tabs, 't'), isFalse);
  });

  testWidgets('a focus request to another editor wins before the next frame', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester);
    final other = find.descendant(
      of: find.byKey(const ValueKey('other')),
      matching: find.byType(EditableText),
    );
    final focus = tester.widget<EditableText>(other).focusNode..requestFocus();
    expect(_paste(input, _headers), isFalse);
    await tester.pumpAndSettle();
    expect(focus.hasPrimaryFocus, isTrue);
    expect(find.text('Smart Paste'), findsNothing);
    expect(tabs.state.activeTab!.config, _original);
  });

  testWidgets('a modal route can cover a URL without taking its focus', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester);
    final context = tester.element(_field);
    final route = showDialog<void>(
      context: context,
      requestFocus: false,
      builder: (_) => const AlertDialog(content: Text('Review')),
    );
    await tester.pumpAndSettle();
    expect(_paste(input, _headers), isFalse);
    expect(isSmartPastePending(tabs, 't'), isFalse);
    Navigator.of(tester.element(find.text('Review'))).pop();
    await tester.pumpAndSettle();
    await route;
    expect(tabs.state.activeTab!.config, _original);
  });

  testWidgets('the old URL cannot take a paste after a tab switch', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester);
    tabs.add(const AddTab());
    await tester.idle();
    final other = tabs.state.activeTab!;
    expect(other.tabId, isNot('t'));
    expect(_paste(input, _headers), isFalse);
    await tester.pump();
    expect(find.text('Smart Paste'), findsNothing);
    expect(tabs.state.activeTab!.config, other.config);
    expect(tabs.state.tabs.byId('t')!.config, _original);
  });

  test(
    'large JSON defers classification and keeps the original text',
    () async {
      final data = 'a' * (64 * 1024);
      final json = '{"key":"$data"}';
      final input = prepareBrowserPaste(json)!;
      expect(input.result, isA<Future<SmartPaste?>>());
      final value = await input.result;
      expect(value!.kind, PasteKind.json);
      expect(value.text, json);
      final spec = '{"openapi":"3.0.0","paths":{},"info":"$data"}';
      expect((await prepareBrowserPaste(spec)!.result)!.kind, PasteKind.spec);
      expect(prepareBrowserPaste('https://example.test/$data'), isNull);
      expect(prepareBrowserPaste('{{base}}/$data'), isNull);
    },
  );

  testWidgets('changing selection while classifying JSON retires the paste', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final controller = tester.widget<TextField>(_field).controller!;
    final input = _input(tester);
    final json = '{"key":"${'a' * (64 * 1024)}"}';
    expect(_paste(input, json), isTrue);
    expect(isSmartPastePending(tabs, 't'), isTrue);
    controller.selection = const TextSelection(baseOffset: 1, extentOffset: 5);
    // Also cover a missing Worker in the test server. Advance the binding's
    // clock through the existing processing deadline with no wall-clock wait.
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(isSmartPastePending(tabs, 't'), isFalse);
    expect(find.text('Smart Paste'), findsNothing);
    expect(tabs.state.activeTab!.config, _original);
    expect(
      controller.selection,
      const TextSelection(baseOffset: 1, extentOffset: 5),
    );
  });

  testWidgets('a native text paste supersedes a pending JSON classification', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final input = _input(tester);
    final json = '{"key":"${'a' * (64 * 1024)}"}';
    expect(_paste(input, json), isTrue);
    expect(isSmartPastePending(tabs, 't'), isTrue);
    // The browser can report no text change, e.g. pasting the same text.
    // The new intent must still retire the slower structured paste.
    expect(_paste(input, _original.url), isFalse);
    expect(isSmartPastePending(tabs, 't'), isFalse);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.text('Smart Paste'), findsNothing);
    expect(tabs.state.activeTab!.config, _original);
  });

  testWidgets('a non-HTTP URL leaves structured paste with the browser', (
    tester,
  ) async {
    final tabs = await _mount(tester);
    final config = _original.copyWith(kind: RequestKind.webSocket);
    tabs.add(UpdateTab(tabs.state.activeTab!.copyWith(config: config)));
    await tester.pump();
    final input = _input(tester);
    expect(_paste(input, _headers), isFalse);
    await tester.pump();
    expect(find.text('Smart Paste'), findsNothing);
    expect(tabs.state.activeTab!.config, config);
  });
}
