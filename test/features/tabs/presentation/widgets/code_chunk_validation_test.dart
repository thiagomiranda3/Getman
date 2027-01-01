// Exercise validation after Getman's analyzer returns. On native the
// controller runs it in an isolate, so read counters from its result.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/tabs/presentation/widgets/code_fold_analyzer.dart';
import 'package:re_editor/re_editor.dart';

class _Visits {
  int pageWalks = 0;
  int markers = 0;
}

class _Document extends CodeLines {
  new(CodeLines source) : super(source.segments);
  final visits = _Visits();

  @override
  int get length {
    visits.pageWalks++;
    return super.length;
  }

  @override
  CodeLine operator [](int index) {
    visits.pageWalks++;
    return super[index];
  }
}

class _Marker extends CodeChunk {
  new(CodeChunk source, this.visits) : super(source.index, source.end);
  final _Visits visits;

  @override
  int get index {
    visits.markers++;
    return super.index;
  }
}

class _Measured implements CodeChunkAnalyzer {
  const new();

  @override
  List<CodeChunk> run(CodeLines codeLines) {
    final source = codeLines as _Document;
    return [
      for (final chunk in const CodeFoldAnalyzer().run(source))
        _Marker(chunk, source.visits),
    ];
  }
}

// The API permits custom analyzers. As with the original indexWhere, only
// the first marker at a row determines whether a fold is still valid.
class _Conflicting implements CodeChunkAnalyzer {
  const new();

  static const initial = [
    CodeChunk(3, 6),
    CodeChunk(3, 4),
    CodeChunk(1, 2),
    CodeChunk(1, 6),
    CodeChunk(0, 7),
  ];

  @override
  List<CodeChunk> run(CodeLines codeLines) {
    if (codeLines.length == 8) return initial;
    // This intermediate result is already stale after both invalid folds
    // reopen. Applying it would also expand the valid fold on row 1.
    if (codeLines.length == 9) return const [];
    return const CodeFoldAnalyzer().run(codeLines);
  }
}

Future<void> _waitFor(
  CodeChunkController folds,
  bool Function(List<CodeChunk>) ready,
) async {
  if (ready(folds.value)) return;
  final done = Completer<void>();
  void listen() {
    if (!done.isCompleted && ready(folds.value)) done.complete();
  }

  folds.addListener(listen);
  try {
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    folds.removeListener(listen);
  }
}

void main() {
  for (final folded in [false, true]) {
    test(
      'validation bounds page and marker lookups when folded=$folded',
      () async {
        const count = 400;
        final document = _Document(
          CodeLines.of([
            const CodeLine('['),
            for (var i = 0; i < count; i++) ...[
              if (folded)
                const CodeLine('{', [CodeLine('  "value": 1')])
              else ...const [CodeLine('{'), CodeLine('  "value": 1')],
              const CodeLine('},'),
            ],
            const CodeLine(']'),
          ]),
        );
        final editor = CodeLineEditingController(codeLines: document);
        addTearDown(editor.dispose);
        final folds = CodeChunkController(editor, const _Measured());
        addTearDown(folds.dispose);
        await _waitFor(folds, (value) => value.isNotEmpty);
        expect(folds.value, hasLength(count + 1));
        final work = (folds.value.first as _Marker).visits;
        expect(work.markers, lessThanOrEqualTo(4 * count));
        expect(work.pageWalks, lessThan(20));
        expect(editor.codeLines, same(document));
      },
    );
  }

  test(
    'invalid folds reopen bottom up and stale validation is ignored',
    () async {
      final document = CodeLines.of(const [
        CodeLine('['),
        CodeLine('{', [
          CodeLine('keep', [CodeLine('nested')]),
        ]),
        CodeLine('},'),
        CodeLine('{', [CodeLine('show A')]),
        CodeLine('},'),
        CodeLine('{', [CodeLine('show B')]),
        CodeLine('}'),
        CodeLine(']'),
      ]);
      final editor = CodeLineEditingController(codeLines: document)
        ..selection = const CodeLineSelection(
          baseIndex: 7,
          baseOffset: 1,
          extentIndex: 1,
          extentOffset: 0,
        );
      addTearDown(editor.dispose);
      final revisions = <List<int>>[];
      editor.addListener(() {
        final rows = editor.codeLines;
        revisions.add([
          for (var i = 0; i < rows.length; i++)
            if (rows[i].chunkParent) i,
        ]);
      });
      final folds = CodeChunkController(editor, const _Conflicting());
      addTearDown(folds.dispose);
      List<CodeChunk>? firstPublished;
      folds.addListener(() => firstPublished ??= folds.value);
      const expected = [
        CodeChunk(0, 9),
        CodeChunk(1, 2),
        CodeChunk(3, 5),
        CodeChunk(6, 8),
      ];
      await _waitFor(folds, (value) => listEquals(value, expected));
      expect(firstPublished, _Conflicting.initial);
      expect(revisions, [
        [1, 3],
        [1],
      ]);
      final kept = editor.codeLines[1].chunks.single;
      expect(kept.text, 'keep');
      expect(kept.chunks.single.text, 'nested');
      expect(editor.codeLines[4].text, 'show A');
      expect(editor.codeLines[7].text, 'show B');
      expect(
        editor.selection,
        const CodeLineSelection(
          baseIndex: 9,
          baseOffset: 1,
          extentIndex: 1,
          extentOffset: 0,
        ),
      );
    },
  );
}
