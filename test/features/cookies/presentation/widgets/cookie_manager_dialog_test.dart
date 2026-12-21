import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/in_memory_cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/cookies/presentation/widgets/cookie_manager_dialog.dart';

class _FakePersistence implements CookiePersistence {
  @override
  List<NetworkCookie> loadAll() => const [];
  @override
  Future<void> upsert(NetworkCookie cookie) async {}
  @override
  Future<void> remove(String key) async {}
  @override
  Future<void> clearAll() async {}
}

void main() {
  late InMemoryCookieStore store;

  setUp(() {
    store = InMemoryCookieStore(
      persistence: _FakePersistence(),
      now: () => 1000,
    );
  });

  Future<void> pumpAndOpen(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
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
