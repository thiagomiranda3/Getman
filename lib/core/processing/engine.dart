// Large-document processing facade. Null means this input needs the existing
// Dart implementation (budget, unsupported platform, or worker unavailable).
import 'dart:typed_data';

import 'package:getman/core/processing/engine_io.dart'
    if (dart.library.js_interop) 'package:getman/core/processing/engine_web.dart'
    as backend;

enum DocumentTask {
  pretty(1),
  minify(2),
  chunks(3),
  find(4),
  rank(5),
  diff(6),
  lines(7),
  encodeUtf8(8),
  decodeBytes(9),
  treeFilter(10),
  validate(11),
  variableTokens(12),

  // Display only. A working formatter can decline a document without
  // making the caller reparse it. Empty means retain the source. Null
  // still means the worker was unavailable. The toolbox uses pretty.
  previewJson(13);

  new(this.code);
  final int code;
}

// On desktop the measured cost of copying whole strings exceeds the Dart
// scan for these tasks. Web still needs the Worker to avoid UI stalls.
Future<List<int>?> browserIndex(
  DocumentTask task,
  String source, [
  String other = '',
  List<String>? labels,
]) async {
  if (!const bool.fromEnvironment('dart.library.js_interop')) return null;
  return await processDocument<List<int>>(task, source, other, labels);
}

Future<T?> processDocument<T>(
  DocumentTask task,
  String source, [
  String other = '',
  List<String>? labels,
  Uint8List? bytes,
]) async {
  if (const bool.fromEnvironment('GETMAN_DART_ONLY')) return null;
  final result = await backend.process(task.code, source, other, labels, bytes);
  return result is T ? result : null;
}
