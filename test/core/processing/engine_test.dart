// Exercise real FFI against the Dart reference implementations.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/fuzzy_matcher.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/large_response_text.dart';
import 'package:getman/core/utils/line_diff.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  test(
    'indexed text preserves CRLF, CR, trailing lines and copy on edit',
    () async {
      final source = 'one\r\n🚀\rthree\n' * 10000;
      final lines = await indexCodeLines(source);
      expect(lines.length, 30001);
      expect(lines.lineCount, 30001);
      expect(indexedPageHasLongLine(lines.segments.first, 5), isFalse);
      expect(indexedPageHasLongLine(lines.segments.first, 4), isTrue);
      expect(lines.first.text, 'one');
      expect(lines.last.text, '');
      expect(lines[256].text, '🚀');
      final edited = CodeLines.from(lines);
      edited[256] = const CodeLine('changed');
      expect(edited[256].text, 'changed');
      expect(lines[256].text, '🚀');
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      controller.value = CodeLineEditingValue(codeLines: lines);
      expect(controller.text, source.textLines.join('\n'));
      controller.value = CodeLineEditingValue(codeLines: edited);
      expect(currentDocumentText(controller), controller.text);
      expect(edited.segments.first, same(lines.segments.first));
      expect(edited.segments[1], isNot(same(lines.segments[1])));
    },
  );

  test('shared text survives page edits, undo, redo and replacement', () async {
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    final source = 'a\r\n🚀b\rc\n' * 900;
    final initial = await indexCodeLines(source);
    controller.value = CodeLineEditingValue(codeLines: initial);
    final original = controller.text;
    for (final line in [256, 0, 2047, 2700]) {
      controller.replaceSelection(
        'new\nline',
        CodeLineSelection.collapsed(index: line, offset: 0),
      );
      final text = currentDocumentText(controller);
      expect(text, controller.text);
      expect(identical(text, currentDocumentText(controller)), isTrue);
    }
    final edited = currentDocumentText(controller);
    controller.undo();
    expect(currentDocumentText(controller), controller.text);
    expect(controller.text, isNot(edited));
    controller.redo();
    expect(currentDocumentText(controller), edited);
    controller.value = CodeLineEditingValue(codeLines: initial);
    expect(currentDocumentText(controller), original);
    controller.text = 'small replacement';
    expect(currentDocumentText(controller), 'small replacement');
  });

  test(
    'preserves escapes, duplicate keys, large numbers and malformed input',
    () async {
      const text =
          r'{"é":[1e999,9223372036854775809,"\u1234",true,{},null],"é":-0}';
      final large = '[${List.filled(500, text).join(',')}]';
      final pretty = await processDocument<String>(DocumentTask.pretty, large);
      expect(pretty, JsonUtils.formatChecked(large));
      expect(
        await processDocument<String>(DocumentTask.minify, pretty!),
        large,
      );
      expect(
        await processDocument<String>(DocumentTask.pretty, '[01]'),
        isNull,
      );
      expect(await JsonUtils.prettify('$large,'), '$large,');
    },
  );
  test(
    'an expanded document keeps exact tokens and rejects a late error',
    () async {
      const row = r'{"n":1e+999,"n":-0,"v":"\u00a0🍐"}';
      final source =
          '${'[' * 128}${List.filled(256, row).join(',')}${']' * 128}';
      final formatted = await processDocument<String>(
        DocumentTask.pretty,
        source,
      );
      expect(formatted, JsonUtils.formatChecked(source));
      expect(
        await processDocument<String>(DocumentTask.previewJson, source),
        formatted,
      );
      expect(formatted!.length, greaterThan(source.length * 4));
      expect(
        await processDocument<String>(DocumentTask.minify, formatted),
        source,
      );
      expect(await processDocument<List<int>>(DocumentTask.validate, source), [
        1,
      ]);

      final bad = '$source!';
      expect(
        await processDocument<List<int>>(DocumentTask.validate, bad),
        isNull,
      );
      expect(await processDocument<String>(DocumentTask.pretty, bad), isNull);
      expect(
        await processDocument<String>(DocumentTask.previewJson, bad),
        isEmpty,
      );
      expect(await JsonUtils.prettify(bad), bad);
    },
  );

  test(
    'native token reduction preserves the resolver grammar and order',
    () async {
      // Enumerate every eight-character sequence of opening braces, closing
      // braces and ordinary text. Include tokens that straddle separators.
      final body = List.generate(6561, (i) {
        final pattern = i.toRadixString(3).padLeft(8, '0');
        return pattern
            .replaceAll('0', '{')
            .replaceAll('1', '}')
            .replaceAll('2', 'x');
      }).join('\n');
      final reduced = await processDocument<String>(
        DocumentTask.variableTokens,
        body,
      );
      expect(reduced, isNotNull);
      List<String> names(String text) =>
          EnvironmentResolver.findVariables(text)
              .map((match) => match.name)
              .toSet()
              .toList();
      expect(names(reduced!), names(body));
    },
  );

  test('document offsets use UTF-16, prefer LF, and respect CRLF', () async {
    final text = '${'x' * 4095}🚀\r\n${'z' * 4095}\r\n${'b' * 5000}';
    expect(
      await processDocument<List<int>>(DocumentTask.chunks, text),
      responseTextChunkEnds(text),
    );
    expect(
      await processDocument<List<int>>(DocumentTask.find, '🚀FoOfOoFoo', 'FOO'),
      [2, 5, 8],
    );
    expect(await processDocument<List<int>>(DocumentTask.find, 'İiıİ', 'i'), [
      1,
    ]);
    expect(await processDocument<List<int>>(DocumentTask.find, 'ςΣσ', 'σ'), [
      0,
      1,
      2,
    ]);
  });
  test(
    'native token offsets survive moving a line and invalidate on edit',
    () async {
      final lines = await indexCodeLines('{"field":"🚀","other":true}\n');
      final line = lines.first as IndexedCodeLine;
      expect(line.tokens.last >> 3, line.text.length);
      expect(line.tokens.map((token) => token & 7), containsAll([1, 2, 4, 5]));
      final edited = CodeLines.from(lines);
      edited[0] = const CodeLine('new');
      expect(edited.first, isNot(isA<IndexedCodeLine>()));
      expect(lines.first, same(line));
    },
  );

  test('stable rank including ties and non-ASCII labels', () async {
    const labels = ['aa', 'b', 'a_a', 'Alex', 'AA', 'Àa', 'Aa💡', 'aa', ''];
    final expected = FuzzyMatcher.filter(
      'aa',
      Iterable<int>.generate(labels.length),
      (i) => labels[i],
    );
    expect(
      await processDocument<List<int>>(DocumentTask.rank, '', 'aa', labels),
      expected,
    );
  });
  test(
    'LCS instructions match Dart with prefix, blank lines and ties',
    () async {
      final prefix = 'first\n' * 500;
      final a = '$prefix\nabc\ndef\n';
      final b = '$prefix\ndef\nabc';
      expect(
        await processDocument<List<int>>(DocumentTask.diff, a, b),
        isNotNull,
      );
      expect(await LineDiff.compare(a, b), LineDiff.diffText(a, b));
      expect(
        await processDocument<List<int>>(
          DocumentTask.diff,
          'x\n' * 1000,
          'y\n' * 1000,
        ),
        isNull,
      );
    },
  );
}
