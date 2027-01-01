// Long log rows remain one selection, even when split for layout.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/large_response_text.dart';
import 'package:getman/l10n/l10n.dart';

Finder get _parts => find.descendant(
  of: find.byType(SelectionArea),
  matching: find.byType(Text),
);

AppLogLine _line(String text) =>
    AppLogLine(text: text, kind: AppLogLineKind.incoming, source: Object());

Widget _log(
  List<AppLogLine> lines, {
  double width = 340,
  ScrollController? controller,
  double scale = 1,
}) => MaterialApp(
  theme: brutalistTheme(Brightness.light),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SizedBox(
        width: width,
        child: Builder(
          builder: (context) => context.appComponents.logView(
            context,
            lines: lines,
            controller: controller,
          ),
        ),
      ),
    ),
  ),
);

List<String> _clipboard(WidgetTester tester) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

void main() {
  testWidgets('a surviving message follows theme, locale and text scale', (
    tester,
  ) async {
    const message = AppLogLine(
      text: 'opened here',
      kind: AppLogLineKind.open,
      source: Object(),
    );
    Future<void> show(Locale locale, Brightness mode, double scale) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: classicTheme(mode),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Builder(
                builder: (context) =>
                    context.appComponents.logView(context, lines: [message]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(const Locale('en'), Brightness.light, 1);
    expect(find.text('OPEN'), findsOneWidget);
    final payload = find.byType(SelectableText);
    final first = tester.element(payload);
    final color = tester.widget<SelectableText>(payload).style!.color;
    final height = tester.getSize(payload).height;
    await show(const Locale('pt'), Brightness.dark, 1.5);
    expect(tester.element(payload), same(first));
    expect(find.text('ABERTA'), findsOneWidget);
    expect(tester.widget<SelectableText>(payload).style!.color, isNot(color));
    expect(tester.getSize(payload).height, greaterThan(height));
  });

  testWidgets('small messages and regular lines keep the original control', (
    tester,
  ) async {
    for (final text in ['ok', 'short lines\r\n' * 1024]) {
      await tester.pumpWidget(_log([_line(text)]));
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        text,
      );
      expect(find.byType(SelectionArea), findsNothing);
    }
  });

  testWidgets('a long message has no inserted separators or broken graphemes', (
    tester,
  ) async {
    final prefix = 'a' * (kResponseTextChunkChars - 1);
    final suffix = 'z' * (kResponseTextChunkChars + 10);
    for (final grapheme in ['👩🏾‍🚀', 'e\u0301', '🇧🇷', '🚲']) {
      final text = 'one\r\n\n$prefix$grapheme$suffix\r\nlast';
      await tester.pumpWidget(_log([_line(text)], scale: 1.6));
      final pieces = tester
          .widgetList<Text>(_parts)
          .map((w) => w.data!)
          .toList();
      expect(pieces.length, greaterThan(1));
      expect(pieces.join(), text);
      expect(pieces.where((s) => s.contains(grapheme)), hasLength(1));
      expect(pieces.first, 'one\r\n\n$prefix');
      expect(pieces.last, endsWith('\r\nlast'));
      expect(tester.getSemantics(_parts.first).label, contains('one'));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('select all copies one frame after a resize and rollover', (
    tester,
  ) async {
    final writes = _clipboard(tester);
    final body = 'a\r\n${'0123456789' * 26210}🐦\nlast\n';
    final message = _line(body);
    final next = _line('outside selection');
    await tester.pumpWidget(_log([_line('old'), message, next], width: 700));
    await tester.tapAt(tester.getTopLeft(_parts.first) + const Offset(4, 4));
    await tester.pump();
    Actions.invoke(
      tester.element(_parts.first),
      const SelectAllTextIntent(SelectionChangedCause.keyboard),
    );
    await tester.pump();
    Actions.invoke(tester.element(_parts.first), CopySelectionTextIntent.copy);
    await tester.pump();
    expect(writes.single, body);
    final payload = tester.element(_parts.first);
    await tester.pumpWidget(_log([message, next, _line('new')]));
    await tester.pump();
    expect(tester.element(_parts.first), same(payload));
    Actions.invoke(tester.element(_parts.first), CopySelectionTextIntent.copy);
    await tester.pump();
    expect(writes, [body, body]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pointer can select across a layout break', (tester) async {
    final writes = _clipboard(tester);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final body = '${'a' * (kResponseTextChunkChars - 3)}ABCDEF${'z' * 4300}';
    await tester.pumpWidget(
      _log([_line(body)], controller: controller, width: 700),
    );
    final nextTop = tester.getTopLeft(_parts.at(1)).dy;
    controller.jumpTo(nextTop - 200);
    await tester.pump();
    Offset position(int part, int offset) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: _parts.at(part), matching: find.byType(RichText)),
      );
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: offset + 1),
          )
          .single
          .toRect();
      return paragraph.localToGlobal(Offset(box.left + 1, box.center.dy));
    }

    final gesture = await tester.startGesture(
      position(0, kResponseTextChunkChars - 3),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(position(1, 3));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    Actions.invoke(tester.element(_parts.first), CopySelectionTextIntent.copy);
    await tester.pump();
    expect(writes.single, 'ABCDEF');
    expect(tester.takeException(), isNull);
  });
}
