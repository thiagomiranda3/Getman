// Clipboard writes can resolve after a response, route or visible row changes.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/l10n/l10n.dart';

const Key _key = ValueKey('copy');

Widget _button(Object source) => CopyFeedback(
  source: source,
  builder: (copy, status) => IconButton(
    key: _key,
    tooltip: 'Copy response',
    icon: Icon(status ?? Icons.copy),
    onPressed: () => copy('data', 'Copied'),
  ),
);

Iterable<String> _liveLabels() => find.semantics
    .byPredicate((node) => node.flagsCollection.isLiveRegion)
    .evaluate()
    .map((node) => node.label);

Widget _host({
  Object source = 'A',
  bool offstage = false,
  bool withScaffold = true,
}) {
  final control = Offstage(
    offstage: offstage,
    child: TickerMode(enabled: !offstage, child: _button(source)),
  );
  return MaterialApp(
    theme: classicTheme(Brightness.light),
    home: withScaffold ? Scaffold(body: control) : Material(child: control),
  );
}

void _clipboard(WidgetTester tester, Future<void> Function() write) {
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') await write();
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void main() {
  testWidgets('ten quick copies keep the same target and a single timer', (
    tester,
  ) async {
    var count = 0;
    _clipboard(tester, () async => count++);
    await tester.pumpWidget(_host());
    final target = find.byKey(_key);
    final bounds = tester.getRect(target);
    for (var i = 0; i < 10; i++) {
      await tester.tap(target);
      await tester.pump();
      expect(tester.getRect(target), bounds);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.bySemanticsLabel('Copied'), findsOneWidget);
      expect(_liveLabels(), ['Copied']);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(count, 10);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.copy), findsOneWidget);
    expect(find.bySemanticsLabel('Copied'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('an offstage response change drops a late acknowledgement', (
    tester,
  ) async {
    final write = Completer<void>();
    _clipboard(tester, () => write.future);
    await tester.pumpWidget(_host());
    await tester.tap(find.byKey(_key));
    await tester.pump();
    expect(find.byIcon(Icons.copy), findsOneWidget);
    await tester.pumpWidget(_host(offstage: true));
    await tester.pumpWidget(_host(source: 'B', offstage: true));
    write.complete();
    await tester.pump();
    await tester.pumpWidget(_host(source: 'B'));
    expect(find.byKey(_key).hitTestable(), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.bySemanticsLabel('Copied'), findsNothing);
  });

  testWidgets('pending clipboard write completes after disposal', (
    tester,
  ) async {
    final write = Completer<void>();
    _clipboard(tester, () => write.future);
    await tester.pumpWidget(_host());
    await tester.tap(find.byKey(_key));
    await tester.pumpWidget(const SizedBox.shrink());
    write.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('clipboard rejection is visible without exposing the value', (
    tester,
  ) async {
    _clipboard(
      tester,
      () async => throw PlatformException(code: 'denied', message: 'data'),
    );
    await tester.pumpWidget(_host());
    await tester.tap(find.byKey(_key));
    await tester.pump();
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.text('Could not copy to the clipboard'), findsOneWidget);
    expect(find.textContaining('data'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_liveLabels(), ['Could not copy to the clipboard']);
    expect(find.byType(SnackBar).hitTestable(), findsOneWidget);
  });

  testWidgets('retrying from the keyboard keeps focus and one status', (
    tester,
  ) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    var count = 0;
    _clipboard(tester, () async {
      if (++count == 1) throw PlatformException(code: 'denied');
    });
    await tester.pumpWidget(_host());
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_liveLabels(), ['Could not copy to the clipboard']);
    expect(FocusManager.instance.primaryFocus, same(focus));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(_liveLabels(), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(count, 2);
    expect(_liveLabels(), ['Copied']);
    expect(FocusManager.instance.primaryFocus, same(focus));
    await tester.pump(const Duration(seconds: 2));
    expect(_liveLabels(), isEmpty);
  });

  testWidgets('a dialog reports a localized failure on its own control', (
    tester,
  ) async {
    _clipboard(tester, () async => throw PlatformException(code: 'denied'));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: classicTheme(Brightness.light),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    );
    await tester.pumpAndSettle();
    final page = tester.element(find.byType(Scaffold));
    final dialog = showDialog<void>(
      context: page,
      builder: (_) => AlertDialog(content: _button('dialog')),
    );
    await tester.pumpAndSettle();
    tester.semantics.tap(
      find.semantics.byPredicate((node) => node.tooltip == 'Copy response'),
    );
    await tester.pump();
    expect(_liveLabels(), [page.l10n.copyFailed]);
    expect(find.byIcon(Icons.error_outline).hitTestable(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    Navigator.pop(page);
    await tester.pumpAndSettle();
    await dialog;
    expect(_liveLabels(), isEmpty);
  });

  testWidgets('a dialog without a Scaffold can report rejection in place', (
    tester,
  ) async {
    _clipboard(tester, () async => throw PlatformException(code: 'denied'));
    await tester.pumpWidget(_host(withScaffold: false));
    await tester.tap(find.byKey(_key));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(
      find.bySemanticsLabel('Could not copy to the clipboard'),
      findsOneWidget,
    );
    expect(_liveLabels(), ['Could not copy to the clipboard']);
  });
}
