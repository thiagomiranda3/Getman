// Browser entry point for a single JSONPath snapshot. See docs/BUILD.md
// for the command that generates web/processing/json_projection.js.
import 'dart:js_interop';

import 'package:getman/core/processing/projection_worker.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:web/web.dart' as web;

@JS('self')
external web.DedicatedWorkerGlobalScope get _worker;

void main() {
  late final JsonProjectionDocument document;
  _worker.onmessage = ((web.MessageEvent event) {
    final input = event.data.dartify();
    if (input is String) {
      document = JsonProjectionDocument(input);
      return;
    }
    final query = input! as List;
    final answer = evaluateProjection(
      document,
      query.first as String,
      query.last as int?,
    );
    final result = answer.result;
    _worker.postMessage(
      [
        if (result == null)
          null
        else
          [result.output, result.count, result.limited],
        [
          for (final key in answer.keys) [key.key, key.path, key.offset],
        ],
      ].jsify(),
    );
  }).toJS;
}
