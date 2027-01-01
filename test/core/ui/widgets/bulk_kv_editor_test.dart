import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/bulk_kv_editor.dart';
import 'package:getman/core/utils/bulk_kv_codec.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        // BulkKvEditor's TextField uses `expands: true`, so it needs a bounded
        // height. The split-pane / unified panel hosts always give it one; in
        // the harness we wrap in a fixed-height box so every case (including
        // the Column-wrapped echo test) has a bound.
        home: Scaffold(body: SizedBox(height: 400, child: child)),
      ),
    );
  }

  testWidgets('seeds the field from initialText', (tester) async {
    await pump(
      tester,
      const BulkKvEditor(
        initialText: 'Accept: */*\nAuthorization: Bearer x',
        onChanged: _noop,
      ),
    );

    expect(
      find.widgetWithText(TextField, 'Accept: */*\nAuthorization: Bearer x'),
      findsOneWidget,
    );
  });

  testWidgets('reports the raw edited text on change', (tester) async {
    final emissions = <String>[];
    await pump(tester, BulkKvEditor(initialText: '', onChanged: emissions.add));

    await tester.enterText(find.byType(TextField), 'A: 1');
    await tester.pump();

    expect(emissions.last, 'A: 1');
  });

  testWidgets('does not reset the field when the SAME text echoes back', (
    tester,
  ) async {
    // Mirror the BLoC round-trip: the owner re-passes the text the editor
    // just emitted. The controller must not be re-seeded (cursor preserved).
    var current = 'A: 1';
    await pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Column(
          children: [
            // Expanded resolves the unbounded height a Column hands its
            // children, which BulkKvEditor's `expands: true` field requires.
            Expanded(
              child: BulkKvEditor(
                initialText: current,
                onChanged: (text) => setState(() => current = text),
              ),
            ),
          ],
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'A: 12');
    await tester.pump();

    // Field shows what the user typed, not a stale re-seed.
    expect(find.widgetWithText(TextField, 'A: 12'), findsOneWidget);
  });

  testWidgets(
    'does not reset the field when the CANONICALIZED text echoes back '
    '(parents re-serialize, so the echo rarely equals the raw keystrokes)',
    (tester) async {
      // Mirror the real parents (params/headers tabs): the emitted raw text
      // comes back as BulkKvCodec.serialize(parse(raw)) — e.g. typing a new
      // key 'X' echoes back as 'X: ', which used to overwrite the field
      // mid-type and invalidate the caret.
      String canonicalize(String raw) =>
          BulkKvCodec.serialize(BulkKvCodec.parse(raw));
      var current = 'Accept: */*';
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => Column(
            children: [
              Expanded(
                child: BulkKvEditor(
                  initialText: current,
                  canonicalize: canonicalize,
                  onChanged: (text) =>
                      setState(() => current = canonicalize(text)),
                ),
              ),
            ],
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), 'Accept: */*\nX');
      await tester.pump();

      expect(
        find.widgetWithText(TextField, 'Accept: */*\nX'),
        findsOneWidget,
        reason: 'the canonical echo (X: ) must not rewrite in-progress typing',
      );
    },
  );

  testWidgets('re-seeds when initialText genuinely changes externally', (
    tester,
  ) async {
    await pump(
      tester,
      const BulkKvEditor(initialText: 'A: 1', onChanged: _noop),
    );
    expect(find.widgetWithText(TextField, 'A: 1'), findsOneWidget);

    await pump(
      tester,
      const BulkKvEditor(initialText: 'B: 2', onChanged: _noop),
    );
    expect(find.widgetWithText(TextField, 'B: 2'), findsOneWidget);
  });

  group('external bulk row updates', () {
    String canonical(String raw) =>
        BulkKvCodec.serializeRows(BulkKvCodec.parseRows(raw));

    Future<void> render(
      WidgetTester tester,
      String text, {
      bool hidden = false,
      ValueChanged<String> onChanged = _noop,
    }) => pump(
      tester,
      Offstage(
        offstage: hidden,
        child: TickerMode(
          enabled: !hidden,
          child: BulkKvEditor(
            initialText: text,
            canonicalize: canonical,
            onChanged: onChanged,
            fieldPrefix: 'param',
          ),
        ),
      ),
    );

    Future<void> checkInsert(
      WidgetTester tester, {
      required String raw,
      required String incoming,
      required String expected,
      bool offstage = false,
      bool echo = true,
    }) async {
      final emissions = <String>[];
      Future<void> show(String text, {bool hidden = false}) =>
          render(tester, text, hidden: hidden, onChanged: emissions.add);

      TextEditingValue editing(String text) {
        final start = text.indexOf('lápis');
        final end = start + 'lápis'.length;
        return TextEditingValue(
          text: text,
          selection: TextSelection(
            baseOffset: end,
            extentOffset: start + 1,
            affinity: TextAffinity.upstream,
            isDirectional: true,
          ),
          composing: TextRange(start: start, end: end),
        );
      }

      await show('seed: value');
      final field = find.byType(TextField).hitTestable();
      await tester.showKeyboard(field);
      final controller = tester.widget<TextField>(field).controller!;
      tester.testTextInput.updateEditingValue(editing(raw));
      if (echo) await show(canonical(raw));
      expect(controller.value, editing(raw));
      if (offstage) {
        await show(canonical(raw), hidden: true);
        await show(incoming, hidden: true);
      }
      await show(incoming);
      expect(tester.widget<TextField>(field).controller, same(controller));
      expect(controller.value, editing(expected));
      expect(canonical(controller.text), incoming);
      expect(emissions, [raw]);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
    }

    const first = '  A :  one  ';
    const draft = '//\n  : sem chave\n  lápis  ';
    const raw = '$first\n$draft\n\n';
    const restored = r'//tag: a\nb\\c';

    testWidgets('inserts before a line being composed', (tester) async {
      await checkInsert(
        tester,
        raw: '  lápis',
        incoming: '$restored\nlápis: ',
        expected: '$restored\n  lápis',
      );
    });

    testWidgets('inserts amid unacknowledged edits', (tester) async {
      await checkInsert(
        tester,
        raw: raw,
        incoming: 'A: one\n$restored\nlápis: ',
        expected: '$first\n$restored\n$draft\n\n',
        echo: false,
      );
    });

    testWidgets('keeps trailing blank lines', (tester) async {
      await checkInsert(
        tester,
        raw: raw,
        incoming: 'A: one\nlápis: \n$restored',
        expected: '$first\n$draft\n$restored\n\n',
      );
    });

    testWidgets('appending keeps the selection at the end', (tester) async {
      await checkInsert(
        tester,
        raw: '//  X : lápis',
        incoming: '//X: lápis\n$restored',
        expected: '//  X : lápis\n$restored',
      );
    });

    testWidgets('restores amid unnamed drafts', (tester) async {
      await checkInsert(
        tester,
        raw: ' : lápis\n//\n ',
        incoming: restored,
        expected: '$restored\n : lápis\n//\n ',
      );
    });

    testWidgets('keeps CRLF and repeated pairs offstage', (tester) async {
      await checkInsert(
        tester,
        raw: 'tag:a\r\n tag   : a \r\n lápis',
        incoming: 'tag: a\ntag: a\ntag: a\nlápis: ',
        expected: 'tag:a\r\n tag   : a \r\ntag: a\r\n lápis',
        offstage: true,
      );
    });

    testWidgets('a selection can end at the insertion', (tester) async {
      await render(tester, 'A: one\nB: two');
      final field = find.byType(TextField).hitTestable();
      await tester.showKeyboard(field);
      final controller = tester.widget<TextField>(field).controller!;
      const value = TextEditingValue(
        text: 'A:one\nB:two',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
        composing: TextRange(start: 0, end: 6),
      );
      tester.testTextInput.updateEditingValue(value);
      await render(tester, 'A: one\nZ: 3\nB: two');
      expect(controller.value, value.copyWith(text: 'A:one\nZ: 3\nB:two'));
    });

    testWidgets('keeps original literal spaces', (tester) async {
      await render(tester, 'A:  one  \nB: two');
      final field = find.byType(TextField).hitTestable();
      await tester.showKeyboard(field);
      final controller = tester.widget<TextField>(field).controller!
        ..selection = const TextSelection.collapsed(offset: 3);
      const incoming = 'A:  one  \nAdded:  literal  \nB: two';
      await render(tester, incoming);
      expect(controller.text, incoming);
      expect(controller.selection, const TextSelection.collapsed(offset: 3));
    });

    testWidgets('a rebuild preserves unconfirmed drafts', (tester) async {
      await render(tester, 'A: one');
      final field = find.byType(TextField).hitTestable();
      await tester.enterText(field, 'A:one\n: sem chave\n X');
      final controller = tester.widget<TextField>(field).controller!;
      final pending = controller.value;
      await render(tester, 'A: one');
      expect(controller.value, pending);
    });

    testWidgets('an edit plus an extra line takes precedence', (tester) async {
      const initial = 'A: one\nB: two';
      const replacement = 'A: one\nextra: x\nB: edited';
      await render(tester, initial);
      final field = find.byType(TextField).hitTestable();
      final controller = tester.widget<TextField>(field).controller!;
      await tester.enterText(field, 'A:one\n: incomplete\nB: two  ');
      await render(tester, replacement);
      expect(controller.text, replacement);
      expect(controller.value.composing, TextRange.empty);
    });
  });

  testWidgets('fieldPrefix anchors a ValueKey for E2E targeting', (
    tester,
  ) async {
    await pump(
      tester,
      const BulkKvEditor(
        initialText: '',
        onChanged: _noop,
        fieldPrefix: 'param',
      ),
    );

    expect(find.byKey(const ValueKey('param_bulk')), findsOneWidget);
  });
}

void _noop(String _) {}
