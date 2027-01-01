import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/client_certificate.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/in_memory_cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/git_identity_settings_tile.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _MockSaveSettings extends Mock implements SaveSettingsUseCase;

class _MockCookieStore extends Mock implements CookieStore;

class _CookieDisk extends Mock implements CookiePersistence;

class _FakeUpdateRepository implements UpdateRepository {
  @override
  Future<ReleaseInfo?> fetchLatestRelease(UpdatePlatform platform) async =>
      null;
}

SettingsBloc _bloc({SettingsEntity initial = const SettingsEntity()}) {
  final save = _MockSaveSettings();
  when(() => save(any())).thenAnswer((_) async {});
  return SettingsBloc(saveSettingsUseCase: save, initialSettings: initial);
}

/// Like [_bloc] but also returns the save-use-case mock so tests can assert
/// on how many `Update*` events actually reached persistence.
(SettingsBloc, _MockSaveSettings) _blocWithMock() {
  final save = _MockSaveSettings();
  when(() => save(any())).thenAnswer((_) async {});
  final bloc = SettingsBloc(
    saveSettingsUseCase: save,
    initialSettings: const SettingsEntity(),
  );
  return (bloc, save);
}

UpdateController _controller() => UpdateController(_FakeUpdateRepository());

Future<void> _open(
  WidgetTester tester,
  SettingsBloc bloc, {
  SettingsTab initialTab = SettingsTab.general,
  CookieStore? cookieStore,
  ThemeData? theme,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  final controller = _controller();
  addTearDown(controller.dispose);
  final app = ChangeNotifierProvider<UpdateController>.value(
    value: controller,
    child: MaterialApp(
      theme: theme ?? brutalistTheme(Brightness.light),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: BlocProvider.value(
        value: bloc,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  SettingsDialog.show(context, initialTab: initialTab),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    cookieStore == null
        ? app
        : RepositoryProvider<CookieStore>.value(value: cookieStore, child: app),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    registerFallbackValue(const SettingsEntity());
  });

  testWidgets('a settings failure can be retried from the narrow dialog', (
    tester,
  ) async {
    final (bloc, save) = _blocWithMock();
    addTearDown(bloc.close);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    const locale = Locale('pt');
    final strings = lookupAppLocalizations(locale);
    await _open(
      tester,
      bloc,
      locale: locale,
      textScaler: const TextScaler.linear(1.5),
    );
    expect(find.text(strings.persistenceRetry), findsNothing);
    when(() => save(any()))
        .thenThrow(const PersistenceFailure('/private/user'));
    bloc.add(const UpdateHistoryLimit(123));
    await tester.pump();
    await tester.pump();
    expect(
      find.text(strings.persistenceSettings).hitTestable(),
      findsOneWidget,
    );
    expect(find.textContaining('/private/user'), findsNothing);
    expect(find.text(strings.close).hitTestable(), findsOneWidget);
    when(() => save(any())).thenAnswer((_) async {});
    await tester.tap(find.text(strings.persistenceRetry));
    await tester.pumpAndSettle();
    expect(bloc.state.saveFailed, isFalse);
    expect(bloc.state.settings.historyLimit, 123);
    expect(find.text(strings.persistenceRetry), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final tab in SettingsTab.values) {
    testWidgets('Portuguese ${tab.name} fits with enlarged text', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      await _open(
        tester,
        bloc,
        initialTab: tab,
        locale: const Locale('pt'),
        textScaler: const TextScaler.linear(1.5),
        theme: resolveThemeData(
          kAurisThemeId,
          Brightness.light,
          isCompact: false,
          reduceEffects: true,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('FECHAR').hitTestable(), findsOneWidget);
      if (tab == SettingsTab.appearance) {
        expect(find.text('PRÉVIA').hitTestable(), findsOneWidget);
      }
    });
  }

  testWidgets('preview reflects theme and density edits immediately', (
    tester,
  ) async {
    final bloc = _bloc();
    addTearDown(bloc.close);
    await _open(tester, bloc, initialTab: SettingsTab.appearance);
    expect(find.text('/api/theme'), findsOneWidget);
    expect(
      find.textContaining('"CLASSIC"', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.text('COMPACT MODE'));
    await tester.pump();
    expect(
      find.textContaining('"compact": true', findRichText: true),
      findsOneWidget,
    );
    bloc.add(const UpdateThemeId(kDraculaThemeId));
    await tester.pump();
    expect(
      find.textContaining('"DRACULA"', findRichText: true),
      findsOneWidget,
    );
  });

  for (final compact in [false, true]) {
    testWidgets(
      'glass settings keep content width on wide windows compact=$compact',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(2400, 1200);
        addTearDown(tester.view.reset);
        final bloc = _bloc();
        addTearDown(bloc.close);
        await _open(
          tester,
          bloc,
          initialTab: SettingsTab.appearance,
          theme: resolveTheme('glass')(Brightness.light, isCompact: compact),
        );
        final pane = find.byType(TabBarView);
        expect(tester.getSize(pane).width, compact ? 480 : 600);
        tester.view.physicalSize = const Size(1200, 900);
        await tester.pump();
        expect(tester.getSize(pane).width, compact ? 480 : 600);
        expect(find.text('CLOSE').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('CLOSE'));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('shows five tabs; GENERAL is the default pane', (tester) async {
    final bloc = _bloc();
    addTearDown(bloc.close);
    await _open(tester, bloc);

    expect(
      find.byKey(const ValueKey('settingstab_tab_GENERAL')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settingstab_tab_APPEARANCE')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settingstab_tab_NETWORK')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settingstab_tab_WORKSPACE')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settingstab_tab_SHORTCUTS')),
      findsOneWidget,
    );

    // GENERAL active → history limit visible; APPEARANCE's theme dropdown not.
    expect(find.byKey(const ValueKey('history_limit_field')), findsOneWidget);
    expect(find.byKey(const ValueKey('theme_dropdown')), findsNothing);
  });

  testWidgets("switching tabs reveals each pane's controls", (tester) async {
    final bloc = _bloc();
    addTearDown(bloc.close);
    await _open(tester, bloc);

    await tester.tap(find.byKey(const ValueKey('settingstab_tab_APPEARANCE')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme_dropdown')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settingstab_tab_NETWORK')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('receive_timeout_field')), findsOneWidget);
    expect(find.byKey(const ValueKey('cookies_manage_button')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settingstab_tab_WORKSPACE')));
    await tester.pumpAndSettle();
    final choose = find.text(english.chooseFolder);
    if (kIsWeb) {
      expect(choose, findsNothing);
      expect(
        find
            .descendant(
              of: find.byType(WorkspaceSettingsTile),
              matching: find.text(english.nativeOnly),
            )
            .hitTestable(),
        findsOneWidget,
      );
    } else {
      expect(find.text(english.noWorkspace).hitTestable(), findsOneWidget);
      expect(choose.hitTestable(), findsOneWidget);
      expect(tester.getSemantics(choose), isSemantics(hasTapAction: true));
    }

    await tester.tap(find.byKey(const ValueKey('settingstab_tab_SHORTCUTS')));
    await tester.pumpAndSettle();
    // Section headers + a representative shortcut row (platform-independent).
    expect(find.text('REQUEST'), findsOneWidget);
    expect(find.text('PANELS'), findsOneWidget);
    expect(find.text('Send request'), findsOneWidget);
    expect(find.text('Jump to panel 1–9'), findsOneWidget);
  });

  testWidgets('GENERAL offers update controls only on installed builds', (
    tester,
  ) async {
    final bloc = _bloc();
    addTearDown(bloc.close);
    await _open(tester, bloc);

    final startup = find.byKey(const ValueKey('check_updates_switch'));
    final manual = find.byKey(const ValueKey('check_updates_button'));
    final updates = tester
        .element(find.byType(SettingsDialog))
        .read<UpdateController>();
    var checks = 0;
    updates.triggerCheck = () => checks++;

    if (kIsWeb || const bool.fromEnvironment('GETMAN_PORTABLE')) {
      expect(startup, findsNothing);
      expect(manual, findsNothing);
      expect(find.text(english.startupUpdate), findsNothing);
      expect(find.text(english.checkUpdates), findsNothing);
      // The preceding preference remains reachable at the end of General.
      final large = find.byKey(const ValueKey('save_large_responses_switch'));
      await tester.ensureVisible(large);
      await tester.pumpAndSettle();
      await tester.tap(large.hitTestable());
      await tester.pump();
      expect(bloc.state.settings.saveLargeResponsesInHistory, isFalse);
      expect(bloc.state.settings.checkForUpdatesOnStartup, isTrue);
      expect(checks, 0);
    } else {
      await tester.ensureVisible(startup);
      await tester.pumpAndSettle();
      await tester.tap(startup.hitTestable());
      await tester.pump();
      expect(bloc.state.settings.checkForUpdatesOnStartup, isFalse);
      expect(checks, 0);
      await tester.ensureVisible(manual);
      await tester.pumpAndSettle();
      await tester.tap(manual.hitTestable());
      await tester.pump();
      expect(checks, 1);
      expect(bloc.state.settings.checkForUpdatesOnStartup, isFalse);
    }
  });

  group('numeric settings fields commit on blur/submit, not per keystroke', () {
    testWidgets(
      'clamping twice to the same limit restores the effective value',
      (tester) async {
        final bloc = _bloc();
        addTearDown(bloc.close);
        await _open(tester, bloc);
        final field = find.byKey(
          const ValueKey('response_history_limit_field'),
        );
        for (final value in ['100', '101']) {
          await tester.enterText(field, value);
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          expect(tester.widget<TextField>(field).controller!.text, '50');
        }
      },
    );
    testWidgets('typing a partial value does not dispatch until blur', (
      tester,
    ) async {
      final (bloc, save) = _blocWithMock();
      addTearDown(bloc.close);
      await _open(tester, bloc);

      // "50" typed one keystroke at a time — the "5" midpoint must never
      // reach the bloc (it would irreversibly trim the history box to 5
      // if a send completed in that window).
      await tester.enterText(
        find.byKey(const ValueKey('history_limit_field')),
        '5',
      );
      await tester.pump();
      verifyNever(() => save(any()));
      expect(
        bloc.state.settings.historyLimit,
        const SettingsEntity().historyLimit,
      );

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      verify(() => save(any())).called(1);
      expect(bloc.state.settings.historyLimit, 5);
    });

    testWidgets(
      'an out-of-range value is clamped on blur, the field echoes the '
      'effective value, and exactly one Update event is dispatched',
      (tester) async {
        final (bloc, save) = _blocWithMock();
        addTearDown(bloc.close);
        await _open(tester, bloc);

        await tester.enterText(
          find.byKey(const ValueKey('response_history_limit_field')),
          '999',
        );
        await tester.pump();

        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(bloc.state.settings.responseHistoryLimit, 50);
        verify(() => save(any())).called(1);
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('response_history_limit_field')),
        );
        expect(field.controller!.text, '50');
      },
    );

    testWidgets(
      'clearing a numeric field reverts to the current effective value on '
      'blur, dispatching nothing',
      (tester) async {
        final (bloc, save) = _blocWithMock();
        addTearDown(bloc.close);
        await _open(tester, bloc);

        await tester.enterText(
          find.byKey(const ValueKey('history_limit_field')),
          '',
        );
        await tester.pump();

        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        verifyNever(() => save(any()));
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('history_limit_field')),
        );
        expect(
          field.controller!.text,
          const SettingsEntity().historyLimit.toString(),
        );
      },
    );

    testWidgets(
      'submitting via Enter commits without waiting for a separate blur',
      (tester) async {
        final (bloc, save) = _blocWithMock();
        addTearDown(bloc.close);
        await _open(tester, bloc);

        await tester.enterText(
          find.byKey(const ValueKey('history_limit_field')),
          '42',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        verify(() => save(any())).called(1);
        expect(bloc.state.settings.historyLimit, 42);
      },
    );

    testWidgets(
      'closing the dialog with a field still focused commits the pending '
      'value instead of dropping it',
      (tester) async {
        final (bloc, save) = _blocWithMock();
        addTearDown(bloc.close);
        await _open(tester, bloc);

        // enterText focuses the field; no blur ever happens before the pop.
        await tester.enterText(
          find.byKey(const ValueKey('history_limit_field')),
          '42',
        );
        await tester.pump();
        verifyNever(() => save(any()));

        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();

        verify(() => save(any())).called(1);
        expect(bloc.state.settings.historyLimit, 42);
      },
    );
  });

  group('APPEARANCE pane controls dispatch their Update events', () {
    testWidgets('tapping the DARK MODE row toggles isDarkMode', (tester) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.appearance);

      expect(bloc.state.settings.isDarkMode, isFalse);
      await tester.tap(find.text('DARK MODE'));
      await tester.pumpAndSettle();

      expect(bloc.state.settings.isDarkMode, isTrue);
    });

    testWidgets('selecting a theme in the dropdown dispatches UpdateThemeId', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.appearance);

      await tester.tap(find.byKey(const ValueKey('theme_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DRACULA').last);
      await tester.pumpAndSettle();

      expect(bloc.state.settings.themeId, kDraculaThemeId);
    });

    testWidgets('tapping the COMPACT MODE row toggles isCompactMode', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.appearance);

      await tester.tap(find.text('COMPACT MODE'));
      await tester.pumpAndSettle();

      expect(bloc.state.settings.isCompactMode, isTrue);
    });
  });

  // The browser owns its certificates. On web, CLEAR cookies below also
  // exercises the messenger from inside the real NETWORK pane.
  if (!kIsWeb) {
    group('NETWORK certificate Undo', () {
      const binding = ClientCertificate(
        authority: 'example.test:443',
        certificate: '/synthetic/cert.pem',
        privateKey: '/synthetic/key.pem',
      );
      final undo = find.text(english.undo);
      const wide = Size(1080, 800);
      const narrow = Size(390, 800);
      Future<SettingsBloc> remove(WidgetTester tester, Size size) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final bloc = _bloc(
          initial: const SettingsEntity(clientCertificates: [binding]),
        );
        addTearDown(bloc.close);
        await _open(tester, bloc, initialTab: SettingsTab.network);
        final delete = find.byIcon(Icons.delete_outline);
        await tester.ensureVisible(delete);
        await tester.pumpAndSettle();
        await tester.tap(delete.hitTestable());
        await tester.pump();
        expect(bloc.state.settings.clientCertificates, isEmpty);
        await tester.pumpAndSettle();
        return bloc;
      }

      for (final size in [wide, narrow]) {
        testWidgets('works above the barrier and after resizing from $size', (
          tester,
        ) async {
          final bloc = await remove(tester, size);
          final settings = find.byType(SettingsDialog);
          final state = tester.state(settings);
          expect(undo.hitTestable(), findsOneWidget);
          expect(tester.getSemantics(undo), isSemantics(hasTapAction: true));
          tester.view.physicalSize = size == wide ? narrow : wide;
          await tester.pump();
          expect(undo.hitTestable(), findsOneWidget);
          expect(tester.state(settings), same(state));
          await tester.tap(undo.hitTestable());
          await tester.pumpAndSettle();
          expect(bloc.state.settings.clientCertificates, [binding]);
          expect(find.text(binding.authority), findsOneWidget);
          expect(undo, findsNothing);
        });
      }

      testWidgets(
        'accessible navigation can Tab and confirm after five seconds',
        (tester) async {
          tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(accessibleNavigation: true);
          addTearDown(
            tester
                .binding
                .platformDispatcher
                .clearAccessibilityFeaturesTestValue,
          );
          final bloc = await remove(tester, wide);
          await tester.pump(const Duration(seconds: 7));
          await tester.pumpAndSettle();
          expect(undo.hitTestable(), findsOneWidget);
          bool focused() => Focus.of(tester.element(undo)).hasFocus;
          expect(focused(), isFalse);
          for (var step = 0; step < 32 && !focused(); step++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          expect(focused(), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(bloc.state.settings.clientCertificates, [binding]);
          expect(find.byType(SettingsDialog), findsOneWidget);
        },
      );

      testWidgets('closing Settings retires the pending Undo', (tester) async {
        final bloc = await remove(tester, wide);
        final lateUndo = tester
            .widget<SnackBarAction>(find.byType(SnackBarAction))
            .onPressed;
        await tester.tapAt(const Offset(8, 8));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsDialog), findsNothing);
        expect(undo, findsNothing);
        lateUndo();
        await tester.pump();
        expect(bloc.state.settings.clientCertificates, isEmpty);
      });
    });
  }

  testWidgets('network inputs announce their own localized names', (
    tester,
  ) async {
    final bloc = _bloc();
    addTearDown(bloc.close);
    await _open(
      tester,
      bloc,
      initialTab: SettingsTab.network,
      locale: const Locale('pt'),
    );
    final fields = find.byType(EditableText);
    final strings = tester.element(fields.first).l10n;
    final labels = <String>[];
    for (final field in fields.evaluate()) {
      final input = find.byWidget(field.widget);
      await tester.ensureVisible(input);
      await tester.pumpAndSettle();
      labels.add(tester.getSemantics(input).label);
    }
    expect(
      labels,
      containsAll([
        strings.connectTimeout,
        strings.sendTimeout,
        strings.receiveTimeout,
        strings.maxRedirects,
        contains(strings.proxy),
      ]),
    );
  });

  group('NETWORK pane controls dispatch their Update events', () {
    testWidgets('turning FOLLOW REDIRECTS off hides the MAX REDIRECTS row', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.network);

      expect(find.text('MAX REDIRECTS'), findsOneWidget);

      await tester.tap(find.text('FOLLOW REDIRECTS'));
      await tester.pumpAndSettle();

      expect(bloc.state.settings.followRedirects, isFalse);
      expect(find.text('MAX REDIRECTS'), findsNothing);
    });

    testWidgets('tapping the VERIFY SSL row toggles verifySsl', (tester) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.network);

      await tester.tap(find.text('VERIFY SSL'));
      await tester.pumpAndSettle();

      expect(bloc.state.settings.verifySsl, isFalse);
    });

    testWidgets('editing the proxy does not rebuild timeout fields', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.network);
      final timeout = find.byKey(const ValueKey('receive_timeout_field'));
      final before = tester.widget<TextField>(timeout);
      await tester.enterText(
        find.widgetWithText(TextField, 'e.g. 127.0.0.1:8888'),
        'localhost:8080',
      );
      await tester.pump();
      expect(bloc.state.settings.proxyUrl, 'localhost:8080');
      await tester.pump();
      expect(tester.widget<TextField>(timeout), same(before));
    });
    testWidgets('proxy field sets proxyUrl per keystroke; blank clears it', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc, initialTab: SettingsTab.network);

      final proxyField = find.widgetWithText(TextField, 'e.g. 127.0.0.1:8888');
      await tester.enterText(proxyField, ' 127.0.0.1:8888 ');
      await tester.pump();
      expect(bloc.state.settings.proxyUrl, '127.0.0.1:8888');

      await tester.enterText(proxyField, '   ');
      await tester.pump();
      expect(bloc.state.settings.proxyUrl, isNull);
    });

    testWidgets(
      'CLEAR cookies confirms via ConfirmDialog, clears the store, and shows '
      'a snackbar',
      (tester) async {
        final bloc = _bloc();
        addTearDown(bloc.close);
        final store = _MockCookieStore();
        when(store.all).thenReturn(const []);
        when(store.clear).thenAnswer((_) async {});
        await _open(
          tester,
          bloc,
          initialTab: SettingsTab.network,
          cookieStore: store,
        );

        // The COOKIES row is the last item in the scrollable NETWORK pane —
        // scroll it into view or the tap lands on nothing.
        final clearButton = find.widgetWithText(TextButton, 'CLEAR');
        await tester.ensureVisible(clearButton);
        await tester.pumpAndSettle();
        await tester.tap(clearButton);
        await tester.pumpAndSettle();

        expect(find.text('Clear cookies?'), findsOneWidget);
        verifyNever(store.clear);

        await tester.tap(
          find.descendant(
            of: find.byType(ConfirmDialog),
            matching: find.text('CLEAR'),
          ),
        );
        await tester.pumpAndSettle();

        verify(store.clear).called(1);
        expect(find.text('Cookie jar cleared').hitTestable(), findsOneWidget);
      },
    );

    testWidgets('CLEAR retries failed cookies without clearing arrivals', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      final disk = _CookieDisk();
      const initial = NetworkCookie(
        name: 'a',
        value: 'initial',
        domain: 'api.test',
      );
      when(disk.loadAll).thenReturn([initial]);
      when(disk.clearAll).thenThrow(StateError('synthetic-error'));
      when(() => disk.remove(initial.key)).thenAnswer((_) async {});
      final store = InMemoryCookieStore(persistence: disk)..hydrate();
      await _open(
        tester,
        bloc,
        initialTab: SettingsTab.network,
        cookieStore: store,
      );
      final clear = find.widgetWithText(TextButton, 'CLEAR');
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ConfirmDialog),
          matching: find.text('CLEAR'),
        ),
      );
      await tester.pumpAndSettle();
      expect(store.all(), isEmpty);
      expect(find.text('Cookie jar cleared'), findsNothing);
      expect(find.textContaining('synthetic-error'), findsNothing);
      final retry = find.text('Retry');
      expect(retry.hitTestable(), findsOneWidget);
      const arrival = NetworkCookie(
        name: 'b',
        value: 'current',
        domain: 'api.test',
        hostOnly: true,
      );
      when(() => disk.upsert(arrival)).thenAnswer((_) async {});
      store.storeFromSetCookie(Uri.parse('https://api.test'), 'b=current');
      await tester.tap(retry.hitTestable());
      await tester.pumpAndSettle();
      expect(store.all(), [arrival]);
      verify(disk.clearAll).called(1);
      verify(() => disk.remove(initial.key)).called(1);
      expect(retry, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty CLEAR reports a storage error without a blind retry', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      final disk = _CookieDisk();
      when(disk.clearAll).thenThrow(StateError('synthetic-error'));
      final store = InMemoryCookieStore(persistence: disk);
      await _open(
        tester,
        bloc,
        initialTab: SettingsTab.network,
        cookieStore: store,
      );
      final clear = find.widgetWithText(TextButton, 'CLEAR');
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ConfirmDialog),
          matching: find.text('CLEAR'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cookie jar cleared'), findsNothing);
      expect(
        find.text('Unable to read or update local storage.'),
        findsOneWidget,
      );
      // Q66 retries only confirmed keys. With none, use CLEAR to confirm again.
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('synthetic-error'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cancelling the clear-cookies confirm leaves the store alone', (
      tester,
    ) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      final store = _MockCookieStore();
      when(store.all).thenReturn(const []);
      when(store.clear).thenAnswer((_) async {});
      await _open(
        tester,
        bloc,
        initialTab: SettingsTab.network,
        cookieStore: store,
      );

      final clearButton = find.widgetWithText(TextButton, 'CLEAR');
      await tester.ensureVisible(clearButton);
      await tester.pumpAndSettle();
      await tester.tap(clearButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();

      verifyNever(store.clear);
      expect(find.text('Cookie jar cleared'), findsNothing);
    });
  });

  testWidgets('show(initialTab:) deep-links straight to the requested pane', (
    tester,
  ) async {
    const initial = SettingsEntity(
      workspacePath: '/synthetic/workspace',
      gitUserName: 'Sample Author',
      gitUserEmail: 'author@example.test',
    );
    final bloc = _bloc(initial: initial);
    addTearDown(bloc.close);
    await _open(tester, bloc, initialTab: SettingsTab.workspace);

    expect(find.text(english.commitIdentity), findsOneWidget);
    expect(find.byKey(const ValueKey('history_limit_field')), findsNothing);
    final disconnect = find.text(english.disconnect);
    if (kIsWeb) {
      expect(find.text(english.chooseFolder), findsNothing);
      expect(find.text(english.reloadDisk), findsNothing);
      expect(disconnect, findsNothing);
      expect(find.text(initial.workspacePath!), findsNothing);
      expect(find.text(initial.gitUserName!), findsNothing);
      expect(find.text(initial.gitUserEmail!), findsNothing);
      expect(
        find.descendant(
          of: find.byType(GitIdentitySettingsTile),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      expect(
        find
            .descendant(
              of: find.byType(GitIdentitySettingsTile),
              matching: find.text(english.nativeOnly),
            )
            .hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.text(english.close).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsNothing);
      expect(bloc.state.settings, initial);
    } else {
      expect(find.text(english.chooseFolder).hitTestable(), findsOneWidget);
      expect(find.text(english.reloadDisk).hitTestable(), findsOneWidget);
      expect(find.text(initial.workspacePath!), findsOneWidget);
      await tester.tap(disconnect.hitTestable());
      await tester.pumpAndSettle();
      expect(bloc.state.settings.workspacePath, isNull);
      expect(find.text(english.noWorkspace).hitTestable(), findsOneWidget);
      expect(disconnect, findsNothing);
      expect(find.text(initial.gitUserName!), findsOneWidget);
      expect(find.text(initial.gitUserEmail!), findsOneWidget);
    }
  });

  testWidgets('narrow viewports render the dialog as a full-screen page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bloc = _bloc();
    addTearDown(bloc.close);
    await _open(tester, bloc);

    // Fullscreen chrome: back arrow instead of a floating AlertDialog.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byTooltip('BACK'), findsOneWidget);
    // The panes still work.
    expect(
      find.byKey(const ValueKey('settingstab_tab_GENERAL')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('history_limit_field')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a settings emission from elsewhere echoes into unfocused number fields',
    (tester) async {
      final bloc = _bloc();
      addTearDown(bloc.close);
      await _open(tester, bloc);

      // Dispatch straight on the bloc (as another widget/service would). The
      // bloc was created inside this test's FakeAsync zone, so plain pumps
      // flush its emission through to the dialog's BlocConsumer — do NOT wrap
      // this in runAsync (awaiting the fake-zone stream there deadlocks).
      bloc.add(const UpdateHistoryLimit(7));
      await tester.pumpAndSettle();
      expect(bloc.state.settings.historyLimit, 7);

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('history_limit_field')),
      );
      expect(field.controller!.text, '7');
    },
  );
}
