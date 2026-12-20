// Browser-only integration check for Dart JS interop with the shipped Worker.
// Compile next to processing/ with "fvm dart compile js" and serve via HTTP.
import 'package:getman/core/processing/engine.dart';
import 'package:web/web.dart' as web;

Future<void> main() async {
  try {
    final pretty = await processDocument<String>(DocumentTask.pretty, '[1,2]');
    final offsets = await browserIndex(DocumentTask.find, '🚀abcdAB', 'ab');
    final index = await processDocument<List<int>>(
      DocumentTask.lines,
      'a\r\nb',
    );
    final edits = await processDocument<List<int>>(DocumentTask.diff, 'a', 'b');
    final tokens = await processDocument<String>(
      DocumentTask.variableTokens,
      '{{hello}} {{🚀}}' * 40000,
    );
    final bytes = await processDocument<List<int>>(
      DocumentTask.encodeUtf8,
      'ação🚀',
    );
    final labels = await browserIndex(DocumentTask.rank, '', 'aa', [
      'abc',
      'aa',
      'AA',
    ]);
    if (pretty != '[\n    1,\n    2\n]' ||
        offsets?.join(',') != '2,6' ||
        index?.first != 2 ||
        edits?.join(',') != '2,1' ||
        tokens != '{{hello}}{{🚀}}' ||
        bytes?.length != 10 ||
        labels?.join(',') != '1,2') {
      throw StateError('Document worker contract failed');
    }
    web.document.body!.textContent = 'Getman WebAssembly passed';
  } on Object catch (error) {
    web.document.body!.textContent = 'Worker failed $error';
  }
}
