// Request checks are shared by the toolbar, URL submission and global shortcut.
// A warning belongs to a single checked snapshot, even if its editor moves.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _Tabs extends Mock implements TabsBloc;

class _Collections extends Mock implements CollectionsBloc;

class _Environments extends Mock implements EnvironmentsBloc;

class _Settings extends Mock implements SettingsBloc;

class _Routes extends NavigatorObserver {
  // Create the signal where the real worker is awaited, outside fake time.
  late final review = Completer<void>();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && !review.isCompleted) review.complete();
  }
}

const _request = HttpRequestConfigEntity(id: 'a', url: 'https://example.test');
const _a = HttpRequestTabEntity(tabId: 'one', config: _request);
const _b = HttpRequestTabEntity(
  tabId: 'two',
  config: HttpRequestConfigEntity(id: 'b', url: 'https://other.test'),
);
const _folder = CollectionNodeEntity(
  id: 'folder',
  name: 'Parent',
  children: [
    CollectionNodeEntity(id: 'leaf', name: 'Request', isFolder: false),
  ],
);

class _Harness {
  final tabs = _Tabs();
  final environments = _Environments();
  final settings = _Settings();
  final collections = _Collections();
  final section = RequestSectionIndex();
  final url = FocusNode();
  final scaffold = GlobalKey<ScaffoldState>();
  final editor = ValueNotifier<bool>(true);
  final routes = _Routes();
  final sent = <SendRequest>[];
  late BuildContext context;
  TabsState state = const TabsState(tabs: [_a, _b]);
  EnvironmentEntity environment = EnvironmentEntity(
    id: 'env',
    name: 'Test',
    variables: const {'key': 'old'},
    secretKeys: const {'key'},
  );
  SettingsEntity preferences = const SettingsEntity(
    activeEnvironmentId: 'env',
    responseHistoryLimit: 2,
    saveLargeResponsesInHistory: false,
  );
  CollectionsState tree = CollectionsState();

  Future<void> mount(
    WidgetTester tester, {
    HttpRequestConfigEntity config = _request,
    Locale locale = const Locale('en'),
  }) async {
    addTearDown(section.dispose);
    addTearDown(url.dispose);
    addTearDown(editor.dispose);
    state = state.copyWith(
      tabs: [
        _a.copyWith(config: config, collectionNodeId: 'leaf'),
        _b,
      ],
    );
    when(() => tabs.state).thenAnswer((_) => state);
    when(() => tabs.isClosed).thenReturn(false);
    when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
    when(() => tabs.add(any())).thenAnswer((invocation) {
      sent.add(invocation.positionalArguments.single as SendRequest);
    });
    when(() => environments.state)
        .thenAnswer((_) => EnvironmentsState(environments: [environment]));
    when(() => settings.state)
        .thenAnswer((_) => SettingsState(settings: preferences));
    when(() => collections.state).thenAnswer((_) => tree);
    final registry = UrlFocusRegistry()..register('one', url);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        navigatorObservers: [routes],
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: MultiProvider(
          providers: [
            Provider<TabsBloc>.value(value: tabs),
            Provider<EnvironmentsBloc>.value(value: environments),
            Provider<SettingsBloc>.value(value: settings),
            Provider<CollectionsBloc>.value(value: collections),
            Provider<UrlFocusRegistry>.value(value: registry),
            ChangeNotifierProvider<RequestSectionIndex>.value(value: section),
          ],
          child: Scaffold(
            key: scaffold,
            drawer: Drawer(
              child: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showPreflight(ctx, state.activeTab!),
                  child: const Text('Check'),
                ),
              ),
            ),
            body: ValueListenableBuilder<bool>(
              valueListenable: editor,
              builder: (_, visible, child) =>
                  visible ? child! : const SizedBox.shrink(),
              child: Builder(
                builder: (ctx) {
                  context = ctx;
                  return TextField(focusNode: url);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void send() => dispatchPreflight(context, 'one');

  Future<void> checkAndSend() =>
      showPreflight(context, state.activeTab!, send: true);

  late final Future<void> _worker;

  Future<void> waitForReview(WidgetTester tester) async {
    await tester.runAsync(() async {
      _worker = checkAndSend();
      await Future.any([_worker, routes.review.future])
          .timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
  }

  Future<void> finishReview(WidgetTester tester) async {
    await tester.runAsync(() => _worker.timeout(const Duration(seconds: 10)));
    await tester.pump();
  }
}

void main() {
  setUpAll(() => registerFallbackValue(const SendRequest(tabId: 'fallback')));

  testWidgets('a clean manual check reports readiness without a modal', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester);
    unawaited(showPreflight(h.context, h.state.activeTab!));
    await tester.pump();
    expect(h.sent, isEmpty);
    expect(find.text(english.workCheck), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text(english.workReady).hitTestable(), findsOneWidget);
    expect(find.text(english.workCheck), findsNothing);
    expect(h.sent, isEmpty);
  });

  testWidgets('a clean send is bound to the checked configuration once', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester);
    h
      ..send()
      ..send();
    await tester.pump();
    expect(h.sent, hasLength(1));
    final event = h.sent.single;
    expect(event.approvedConfig, same(_request));
    expect(event.tabId, 'one');
    expect(event.variables!.environmentId, 'env');
    expect(event.variables!.resolved, {'key': 'old'});
    expect(event.responseHistoryLimit, 2);
    expect(event.saveLargeResponsesInHistory, isFalse);
    expect(find.byType(SnackBar), findsNothing);
  });

  for (final valid in [true, false]) {
    testWidgets('checking from the drawer reveals the result (valid=$valid)', (
      tester,
    ) async {
      final h = _Harness();
      await h.mount(
        tester,
        config: valid ? _request : _request.copyWith(url: ''),
      );
      final scaffold = h.scaffold.currentState!..openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check').hitTestable());
      await tester.pumpAndSettle();
      if (!valid) {
        await tester.tap(find.text(english.workBadUrl).hitTestable());
        await tester.pumpAndSettle();
        expect(h.url.hasFocus, isTrue);
      } else {
        expect(find.text(english.workReady).hitTestable(), findsOneWidget);
      }
      expect(scaffold.isDrawerOpen, isFalse);
      expect(h.sent, isEmpty);
    });
  }

  testWidgets('an evicted editor cannot approve a pending request', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester, config: _request.copyWith(body: '{'));
    h.send();
    await tester.pumpAndSettle();
    h.editor.value = false;
    await tester.pump();
    expect(h.context.mounted, isFalse);
    await tester.tap(find.text(english.workAnyway).hitTestable());
    await tester.pump();
    expect(h.sent, isEmpty);
    await tester.pumpAndSettle();
    expect(find.text(english.workNotSent).hitTestable(), findsOneWidget);
  });

  for (final width in [390.0, 980.0]) {
    testWidgets('Escape cancels approval and allows a new review at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = _Harness();
      await h.mount(tester, config: _request.copyWith(body: '{'));
      h.send();
      await tester.pumpAndSettle();
      expect(find.text(english.workAnyway).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(h.sent, isEmpty);
      await tester.pumpAndSettle();
      expect(find.text(english.workCheck), findsNothing);
      h.send();
      await tester.pumpAndSettle();
      expect(find.text(english.workAnyway).hitTestable(), findsOneWidget);
      expect(h.sent, isEmpty);
    });
  }

  testWidgets('review focuses the URL without sending or changing sections', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester, config: _request.copyWith(url: ''));
    h.section.value = 3;
    h.send();
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.workBadUrl).hitTestable());
    await tester.pump();
    expect(h.sent, isEmpty);
    expect(h.section.value, 3);
    await tester.pumpAndSettle();
    expect(find.text(english.workCheck), findsNothing);
    expect(h.url.hasFocus, isTrue);
    expect(h.section.value, 3);
    expect(h.sent, isEmpty);
  });

  testWidgets('manual review links to headers and never offers a send', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(
      tester,
      config: _request.copyWith(headers: {'X': 'one', 'x': 'two'}),
    );
    unawaited(showPreflight(h.context, h.state.activeTab!));
    await tester.pumpAndSettle();
    expect(find.text(english.workAnyway), findsNothing);
    await tester.tap(find.text(english.headers).hitTestable());
    await tester.pump();
    expect(h.section.value, 2);
    expect(h.sent, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('repeated Send shares one review and one approval', (
    tester,
  ) async {
    final h = _Harness();
    final config = _request.copyWith(body: '{');
    await h.mount(tester, config: config);
    h
      ..send()
      ..send();
    await tester.pumpAndSettle();
    h.send();
    await tester.pumpAndSettle();
    expect(find.text(english.workCheck, skipOffstage: false), findsOneWidget);
    expect(h.sent, isEmpty);
    final button = find.text(english.workAnyway).hitTestable();
    final again = tester
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, english.workAnyway),
        )
        .onPressed!;
    await tester.tap(button);
    // A queued keyboard activation may still hold the old callback.
    again();
    await tester.pump();
    expect(h.sent, hasLength(1));
    expect(h.sent.single.approvedConfig, same(config));
    await tester.pumpAndSettle();
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    h.send();
    await tester.pumpAndSettle();
    expect(find.text(english.workAnyway).hitTestable(), findsOneWidget);
    expect(h.sent, hasLength(1));
  });

  testWidgets('worker checks coalesce and retain the templated snapshot', (
    tester,
  ) async {
    final h = _Harness();
    final config = _request.copyWith(
      url: 'https://example.test/{{key}}',
      body: '{"note":"{{key}}"}',
    );
    await h.mount(tester, config: config);
    await tester.runAsync(() async {
      await Future.wait([h.checkAndSend(), h.checkAndSend()]);
    });
    await tester.pump();
    expect(h.sent, hasLength(1));
    expect(h.sent.single.approvedConfig, same(config));
    expect(h.sent.single.variables!.resolved, {'key': 'old'});
    expect(find.byType(SnackBar), findsNothing);
    expect(h.routes.review.isCompleted, isFalse);
  });

  testWidgets('a new edit can supersede a slow warning without an old dialog', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester, config: _request.copyWith(body: '{{missing}}'));
    final updated = _request.copyWith(url: 'https://revised.test');
    await tester.runAsync(() async {
      final slow = h.checkAndSend();
      h.state = h.state.copyWith(
        tabs: [
          _a.copyWith(config: updated),
          _b,
        ],
      );
      await h.checkAndSend();
      await slow;
    });
    await tester.pump();
    expect(h.sent, hasLength(1));
    expect(h.sent.single.approvedConfig, same(updated));
    expect(h.routes.review.isCompleted, isFalse);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a second tab can send while the first check is cancelled', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(
      tester,
      config: _request.copyWith(url: 'https://example.test/{{key}}'),
    );
    await tester.runAsync(() async {
      final first = h.checkAndSend();
      h.state = h.state.copyWith(activeIndex: 1);
      await h.checkAndSend();
      await first;
    });
    await tester.pump();
    expect(h.sent.single.tabId, 'two');
    expect(h.sent.single.approvedConfig, same(_b.config));
    await tester.pumpAndSettle();
    expect(find.text(english.workNotSent).hitTestable(), findsOneWidget);
  });

  testWidgets('a delayed review cannot cover a newer dialog', (tester) async {
    final h = _Harness();
    await h.mount(tester, config: _request.copyWith(body: '{'));
    h.send();
    unawaited(
      showDialog<void>(
        context: h.context,
        builder: (_) => const AlertDialog(
          content: TextField(autofocus: true, key: ValueKey('other_input')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(english.workAnyway), findsNothing);
    expect(h.sent, isEmpty);
    expect(
      find.byKey(const ValueKey('other_input')).hitTestable(),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(english.workAnyway), findsNothing);
  });

  testWidgets('a pending warning leaves the newly focused editor alone', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester, config: _request.copyWith(body: '{'));
    h.send();
    h.url.requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    await tester.pumpAndSettle();
    expect(h.sent, isEmpty);
    expect(h.url.hasFocus, isTrue);
    expect(find.text(english.workAnyway), findsNothing);
  });

  testWidgets('returning to a tab cannot revive its pending worker', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(
      tester,
      config: _request.copyWith(url: 'https://example.test/{{key}}'),
    );
    final changes = StreamController<TabsState>.broadcast(sync: true);
    addTearDown(changes.close);
    when(() => h.tabs.stream).thenAnswer((_) => changes.stream);
    await tester.runAsync(() async {
      final pending = h.checkAndSend();
      changes
        ..add(h.state.copyWith(activeIndex: 1))
        ..add(h.state);
      await pending;
    });
    await tester.pump();
    expect(h.sent, isEmpty);
    expect(changes.hasListener, isFalse);
    await tester.pumpAndSettle();
    expect(find.text(english.workNotSent).hitTestable(), findsOneWidget);
  });

  testWidgets('unresolved secrets are never rendered in the review', (
    tester,
  ) async {
    final h = _Harness();
    h.environment = h.environment.copyWith(
      variables: const {'key': '{{hidden-secret}}'},
      restricted: {
        'restricted': RestrictedSecret(
          value: 'private-token',
          destinations: const ['https://example.test'],
        ),
      },
    );
    await h.mount(
      tester,
      config: _request.copyWith(
        headers: const {
          'bad:literal-secret': 'private-value',
          'X-Token': '{{restricted}}',
        },
        body: '{"secret":"{{key}}","quantity":{{missing}}}',
      ),
    );
    await h.waitForReview(tester);
    expect(find.text(english.workMissing).hitTestable(), findsOneWidget);
    expect(find.textContaining('missing').hitTestable(), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(find.textContaining('hidden-secret'), findsNothing);
    expect(find.textContaining('literal-secret'), findsNothing);
    expect(h.sent, isEmpty);
    await tester.tap(find.text(english.body).hitTestable());
    await h.finishReview(tester);
    expect(h.section.value, 3);
    expect(h.sent, isEmpty);
    await tester.pumpAndSettle();
  });

  for (final (label, index) in [(english.params, 0), (english.auth, 1)]) {
    testWidgets('an unresolved variable opens $label without sending', (
      tester,
    ) async {
      final h = _Harness();
      h.section.value = 4;
      await h.mount(
        tester,
        config: _request.copyWith(
          url: 'https://example.test/?mode={{mode}}',
          auth: const {'type': 'bearer', 'token': '{{token}}'},
        ),
      );
      await h.waitForReview(tester);
      expect(find.text(english.workAnyway).hitTestable(), findsOneWidget);
      expect(h.sent, isEmpty);
      await tester.tap(find.text(label).hitTestable());
      await h.finishReview(tester);
      expect(h.section.value, index);
      expect(h.sent, isEmpty);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('an unresolved request is sent only after explicit review', (
    tester,
  ) async {
    final h = _Harness();
    final config = _request.copyWith(url: 'https://example.test/{{missing}}');
    await h.mount(tester, config: config);
    await h.waitForReview(tester);
    expect(h.sent, isEmpty);
    expect(find.text(english.workMissing).hitTestable(), findsOneWidget);
    expect(find.text('missing').hitTestable(), findsOneWidget);
    await tester.tap(find.text(english.workAnyway).hitTestable());
    await h.finishReview(tester);
    expect(h.sent.single.approvedConfig, same(config));
    expect(h.sent.single.variables!.secretKeys, {'key'});
    await tester.pumpAndSettle();
  });

  testWidgets('inherited header problems navigate to the correct split', (
    tester,
  ) async {
    final h = _Harness();
    final right = h.section.splitFor('one');
    addTearDown(right.dispose);
    h.tree = CollectionsState(
      collections: [
        _folder.copyWith(
          folderDefaults: const FolderDefaults(headers: {'bad:name': 'test'}),
        ),
      ],
    );
    await h.mount(tester);
    h.send();
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.folderHeaders).hitTestable());
    await tester.pump();
    expect(right.value, 2);
    expect(h.section.value, 0);
    expect(h.sent, isEmpty);
    await tester.pumpAndSettle();
  });

  for (final lang in ['pt', 'es']) {
    testWidgets('narrow $lang approval shows precise JSON coordinates', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final h = _Harness();
      final locale = Locale(lang);
      final strings = lookupAppLocalizations(locale);
      await h.mount(
        tester,
        config: _request.copyWith(body: '{\n "a": }'),
        locale: locale,
      );
      h.send();
      await tester.pumpAndSettle();
      expect(find.text(strings.workAnyway).hitTestable(), findsOneWidget);
      expect(find.text(strings.workJson(7, 2)).hitTestable(), findsOneWidget);
      await tester.tap(find.text(strings.body).hitTestable());
      await tester.pump();
      expect(h.section.value, 3);
      expect(h.sent, isEmpty);
      await tester.pumpAndSettle();
    });
  }

  for (final (change, invalidate) in <(String, void Function(_Harness))>[
    (
      'revision after Undo',
      (h) => h.state = h.state.copyWith(
        tabs: [h.state.activeTab!.copyWith(requestRevision: 2), _b],
      ),
    ),
    ('request', (h) => h.state = const TabsState(tabs: [_a, _b])),
    ('tab', (h) => h.state = h.state.copyWith(activeIndex: 1)),
    ('closed tab', (h) => h.state = const TabsState(tabs: [_b])),
    (
      'folder defaults',
      (h) => h.tree = CollectionsState(
        collections: [
          _folder.copyWith(
            folderDefaults: const FolderDefaults(preRequest: 'changed'),
          ),
        ],
      ),
    ),
    (
      'collection variables',
      (h) => h.tree = CollectionsState(
        collections: [
          _folder.copyWith(variables: const {'key': 'changed'}),
        ],
      ),
    ),
    (
      'environment values',
      (h) => h.environment = h.environment.copyWith(
        variables: const {'key': 'new-secret'},
      ),
    ),
    (
      'active environment',
      (h) =>
          h.preferences = h.preferences.copyWith(activeEnvironmentId: 'other'),
    ),
  ]) {
    testWidgets('changing $change mid-worker cancels the old send visibly', (
      tester,
    ) async {
      final h = _Harness();
      await h.mount(
        tester,
        config: _request.copyWith(url: 'https://example.test/{{key}}'),
      );
      await tester.runAsync(() async {
        final pending = h.checkAndSend();
        invalidate(h);
        await pending;
      });
      await tester.pump();
      expect(h.sent, isEmpty);
      expect(h.routes.review.isCompleted, isFalse);
      await tester.pumpAndSettle();
      expect(find.text(english.workNotSent).hitTestable(), findsOneWidget);
      expect(find.textContaining('new-secret'), findsNothing);
    });

    testWidgets('a change to $change invalidates a pending approval', (
      tester,
    ) async {
      final h = _Harness();
      await h.mount(tester, config: _request.copyWith(body: '{'));
      h.send();
      await tester.pumpAndSettle();
      invalidate(h);
      await tester.tap(find.text(english.workAnyway).hitTestable());
      await tester.pump();
      expect(h.sent, isEmpty);
      await tester.pumpAndSettle();
      expect(find.text(english.workNotSent).hitTestable(), findsOneWidget);
      expect(find.textContaining('new-secret'), findsNothing);
    });
  }
}
