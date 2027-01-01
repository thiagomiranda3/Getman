import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/in_memory_cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/cookies/presentation/widgets/cookie_manager_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class _FakePersistence implements CookiePersistence {
  final saved = <String, NetworkCookie>{};
  final attempts = <String>[];
  final failing = <String>{};
  int clears = 0;
  bool failClear = false;
  Completer<void>? wait;

  @override
  List<NetworkCookie> loadAll() => saved.values.toList();
  @override
  Future<void> upsert(NetworkCookie cookie) async => saved[cookie.key] = cookie;
  @override
  Future<void> remove(String key) async {
    attempts.add(key);
    if (wait != null) await wait!.future;
    if (failing.contains(key)) throw StateError('synthetic-error');
    saved.remove(key);
  }

  @override
  Future<void> clearAll() async {
    clears++;
    if (wait != null) await wait!.future;
    if (failClear) throw StateError('synthetic-error');
    saved.clear();
  }
}

void main() {
  late InMemoryCookieStore store;
  late _FakePersistence disk;
  final uri = Uri.parse('https://api.test');
  const warning = 'Removed for this session. Cookies may return after restart.';

  setUp(() {
    disk = _FakePersistence();
    store = InMemoryCookieStore(persistence: disk, now: () => 1000);
  });

  Future<void> pumpAndOpen(
    WidgetTester tester, {
    double scale = 1,
    Locale? locale,
    bool glass = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: glass
            ? resolveTheme(kGlassThemeId)(Brightness.light, isCompact: false)
            : brutalistTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: locale == null
            ? null
            : AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: RepositoryProvider<CookieStore>.value(
          value: store,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => CookieManagerDialog.show(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  for (final clear in [false, true]) {
    Future<void> openConfirmation(WidgetTester tester) async {
      await pumpAndOpen(tester);
      await tester.tap(
        clear ? find.text('CLEAR ALL') : find.byTooltip('Delete cookie').first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'failed manual removal is recoverable on reopen (clear=$clear)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);
        store.storeFromSetCookie(uri, 'a=synthetic-value');
        final key = store.all().single.key;
        disk.failing.add(key);
        disk.failClear = true;
        await openConfirmation(tester);
        await tester.tap(find.text(clear ? 'CLEAR' : 'DELETE'));
        await tester.pump();
        expect(store.cookieHeaderFor(uri), isNull);
        await tester.pumpAndSettle();
        expect(find.text(warning).hitTestable(), findsOneWidget);
        expect(find.text('NO COOKIES STORED'), findsNothing);
        expect(find.text('Cookie jar cleared'), findsNothing);
        expect(find.text('Deleted a'), findsNothing);
        expect(find.textContaining('synthetic-'), findsNothing);
        expect(disk.saved, contains(key));
        await tester.tap(find.text('DONE'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Retry').hitTestable());
        await tester.pumpAndSettle();
        expect(find.text(warning), findsOneWidget);
        disk.failing.clear();
        await tester.tap(find.text('Retry').hitTestable());
        await tester.pumpAndSettle();
        expect(disk.saved, isEmpty);
        expect(disk.clears, clear ? 1 : 0);
        expect(find.text('NO COOKIES STORED'), findsOneWidget);
        expect(find.text(warning), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('replacements during confirmation survive (clear=$clear)', (
      tester,
    ) async {
      store.storeFromSetCookie(uri, 'a=first');
      await openConfirmation(tester);
      store
        ..storeFromSetCookie(uri, 'a=current')
        ..storeFromSetCookie(uri, 'new=arrived');
      await tester.tap(find.text(clear ? 'CLEAR' : 'DELETE'));
      await tester.pumpAndSettle();
      expect(store.cookieHeaderFor(uri), 'a=current; new=arrived');
      expect(disk.saved, hasLength(2));
      expect(find.text('new = ••••••'), findsOneWidget);
      expect(find.text('Cookie jar cleared'), findsNothing);
      expect(find.text('Deleted a'), findsNothing);
    });
  }

  testWidgets(
    'clear retry preserves new arrivals and retries only outstanding keys',
    (tester) async {
      store
        ..storeFromSetCookie(uri, 'a=first')
        ..storeFromSetCookie(uri, 'b=first')
        ..storeFromSetCookie(uri, 'c=first');
      disk
        ..failClear = true
        ..wait = Completer<void>();
      await pumpAndOpen(tester);
      await tester.tap(find.text('CLEAR ALL'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CLEAR'));
      await tester.pumpAndSettle();
      expect(store.all(), isEmpty);
      expect(find.text('NO COOKIES STORED'), findsNothing);
      expect(find.text('Cookie jar cleared'), findsNothing);
      expect(find.text('No cookies in this session.'), findsOneWidget);
      await tester.tap(find.text('DONE'));
      await tester.pumpAndSettle();
      store
        ..storeFromSetCookie(uri, 'a=current')
        ..storeFromSetCookie(uri, 'new=arrived');
      disk.wait!.complete();
      await tester.pump();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(warning), findsOneWidget);
      final failed = disk.saved.keys.singleWhere((k) => k.endsWith('|b'));
      disk.failing.add(failed);
      disk.wait = Completer<void>();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      disk.wait!.complete();
      await tester.pumpAndSettle();
      expect(disk.attempts, unorderedEquals([failed, 'api.test|/|c']));
      expect(find.text(warning), findsOneWidget);
      disk.failing.clear();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(disk.attempts.last, failed);
      expect(disk.attempts, hasLength(3));
      expect(disk.clears, 1);
      final restored = InMemoryCookieStore(persistence: disk)..hydrate();
      expect(restored.cookieHeaderFor(uri), 'a=current; new=arrived');
      expect(find.text(warning), findsNothing);
      expect(find.textContaining('synthetic-error'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a replacement resolves the pending deletion on its own', (
    tester,
  ) async {
    store.storeFromSetCookie(uri, 'a=first');
    final cookie = store.all().single;
    disk.failing.add(cookie.key);
    await expectLater(store.remove(cookie), throwsA(isA<PersistenceFailure>()));
    await pumpAndOpen(tester);
    expect(find.text(warning), findsOneWidget);
    store.storeFromSetCookie(uri, 'a=current');
    await tester.idle();
    expect(store.removalStatus.value, CookieRemovalStatus.saved);
    await tester.pump();
    expect(find.text(warning), findsNothing);
    expect(find.text('a = ••••••'), findsOneWidget);
    expect(disk.saved[cookie.key]?.value, 'current');
  });

  testWidgets('a narrow dialog keeps retry accessible above surviving rows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 400);
    addTearDown(tester.view.reset);
    store
      ..storeFromSetCookie(uri, 'a=old')
      ..storeFromSetCookie(uri, 'b=current');
    final cookie = store.all().first;
    disk.failing.add(cookie.key);
    await expectLater(store.remove(cookie), throwsA(isA<PersistenceFailure>()));
    await pumpAndOpen(tester, scale: 1.5);
    expect(tester.takeException(), isNull);
    disk.failing.clear();
    final retry = find.text('Retry');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(warning), findsNothing);
    expect(find.text('b = ••••••'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final language in ['pt', 'es', 'en']) {
    for (final glass in [false, true]) {
      testWidgets(
        'short cookie dialog fits filter, retry and rows ($language, $glass)',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = glass
                ? const Size(740, 360)
                : const Size(320, 400);
          addTearDown(tester.view.reset);
          store
            ..storeFromSetCookie(uri, 'a=synthetic')
            ..storeFromSetCookie(uri, 'b=synthetic2');
          final first = store.all().first;
          disk.failing.add(first.key);
          await expectLater(
            store.remove(first),
            throwsA(isA<PersistenceFailure>()),
          );
          await pumpAndOpen(
            tester,
            scale: 1.5,
            locale: Locale(language),
            glass: glass,
          );
          expect(tester.takeException(), isNull);
          final s = tester.element(find.byType(CookieManagerDialog)).l10n;
          final field = find.byKey(const ValueKey('cookie_filter'));
          final retry = find.text(s.persistenceRetry);
          final row = find.text('b = ••••••');
          Future<void> reveal(Finder target) async {
            await tester.ensureVisible(target);
            await tester.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget);
          }

          await reveal(retry);
          await reveal(field);
          await tester.enterText(field, 'b');
          await tester.pumpAndSettle();
          final editor = tester.state<EditableTextState>(
            find.byType(EditableText),
          );
          expect(editor.widget.controller.text, 'b');
          await reveal(row);
          await reveal(retry);
          disk.failing.clear();
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(find.text(s.cookieRemovalFailed), findsNothing);
          expect(
            tester.state<EditableTextState>(find.byType(EditableText)),
            same(editor),
          );
          expect(editor.widget.controller.text, 'b');
          await reveal(row);
          expect(find.textContaining('synthetic'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('keyboard retry keeps the filter and scrolled results', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(740, 360);
    addTearDown(tester.view.reset);
    store.storeFromSetCookie(uri, 'first=synthetic');
    final first = store.all().single;
    for (var i = 0; i < 80; i++) {
      store.storeFromSetCookie(uri, 'row$i=synthetic');
    }
    disk.failing.add(first.key);
    await expectLater(store.remove(first), throwsA(isA<PersistenceFailure>()));
    await pumpAndOpen(
      tester,
      scale: 1.5,
      locale: const Locale('pt'),
      glass: true,
    );
    final s = tester.element(find.byType(CookieManagerDialog)).l10n;
    final field = find.byKey(const ValueKey('cookie_filter'));
    final retry = find.text(s.persistenceRetry);
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'row');
    await tester.pumpAndSettle();
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, -240));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position;
    final offset = position.pixels;
    expect(offset, greaterThan(0));
    expect(find.byType(ListTile).evaluate().length, lessThan(80));
    // A pointer drag outside the field can end editing on web.
    await tester.showKeyboard(field);
    const selection = TextSelection(baseOffset: 1, extentOffset: 2);
    editor.widget.controller.selection = selection;
    await tester.pumpAndSettle();
    expect(editor.widget.focusNode.hasFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(retry)).hasFocus, isTrue);
    expect(retry.hitTestable(), findsOneWidget);
    disk.failing.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(disk.attempts, [first.key, first.key]);
    expect(retry, findsNothing);
    expect(editor.widget.controller.text, 'row');
    expect(editor.widget.controller.selection, selection);
    expect(position.pixels, offset);
    expect(find.textContaining('synthetic'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('masks values and reveals only one cookie at a time', (
    tester,
  ) async {
    store
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'sid=abc; Path=/')
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'theme=dark; Path=/');

    await pumpAndOpen(tester);

    expect(find.textContaining('sid = abc'), findsNothing);
    expect(find.textContaining('theme = dark'), findsNothing);
    expect(find.byTooltip('Reveal value'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Reveal value').first);
    await tester.pumpAndSettle();
    expect(find.text('sid = abc'), findsOneWidget);
    await tester.tap(find.byTooltip('Reveal value'));
    await tester.pumpAndSettle();
    expect(find.text('sid = abc'), findsNothing);
    expect(find.text('theme = dark'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide value'));
    await tester.pumpAndSettle();
    expect(find.text('theme = dark'), findsNothing);
    expect(find.textContaining('API.DEV'), findsOneWidget);
  });

  testWidgets(
    'filters metadata only, masks on change and protects hidden rows',
    (tester) async {
      store
        ..storeFromSetCookie(
          Uri.parse('https://api.dev/'),
          'sid=opaque; Path=/users',
        )
        ..storeFromSetCookie(
          Uri.parse('https://test.dev/'),
          'sid=other; Path=/',
        );
      await pumpAndOpen(tester);
      final field = find.byKey(const ValueKey('cookie_filter'));
      await tester.tap(find.byTooltip('Reveal value').first);
      await tester.pumpAndSettle();
      expect(find.text('sid = opaque'), findsOneWidget);
      for (final text in ['  API.DEV  ', '/USERS', 'opaque']) {
        await tester.enterText(field, text);
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('TEST.DEV'), findsNothing);
        expect(find.text('sid = opaque'), findsNothing);
        expect(
          find.text('API.DEV'),
          text == 'opaque' ? findsNothing : findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'CLEAR ALL'))
              .onPressed,
          isNull,
        );
      }
      expect(find.text('NO RESULTS FOUND'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byTooltip('Reveal value'), findsNWidgets(2));
      expect(store.all(), hasLength(2));
      expect(find.text('DONE'), findsOneWidget);
    },
  );

  testWidgets('delete confirmation distinguishes same-name cookies by path', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    store
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'sid=root; Path=/')
      ..storeFromSetCookie(
        Uri.parse('https://api.dev/'),
        'sid=other; Path=/users',
      );
    await pumpAndOpen(tester);
    await tester.tap(find.byTooltip('Delete cookie').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('api.dev/users'), findsOneWidget);
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();
    expect(store.all().single.path, '/');
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the empty state when the jar is empty', (tester) async {
    await pumpAndOpen(tester);
    expect(find.text('NO COOKIES STORED'), findsOneWidget);
  });

  testWidgets('deleting a cookie removes it from the store after confirming', (
    tester,
  ) async {
    store
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'sid=abc; Path=/')
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'theme=dark; Path=/');

    await pumpAndOpen(tester);
    expect(store.all(), hasLength(2));

    await tester.tap(find.byTooltip('Delete cookie').first);
    await tester.pumpAndSettle();
    // ConfirmDialog is up; confirm.
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();

    expect(store.all(), hasLength(1));
  });
}
