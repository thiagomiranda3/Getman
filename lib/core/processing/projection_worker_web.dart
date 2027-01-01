// The JSONPath worker is compiled from the same Dart evaluator as desktop.
// Resolve it relative to the deployed base and send the source just once.
import 'dart:js_interop';

import 'package:getman/core/processing/projection_worker.dart';
import 'package:web/web.dart' as web;

ProjectionWorker openProjectionWorker(String body) => _WebWorker(body);

final class _WebWorker extends ProjectionWorker {
  new(String body)
    : _worker = web.Worker(
        Uri.parse(web.document.baseURI)
            .resolve('processing/json_projection.js')
            .toString()
            .toJS,
      ) {
    try {
      _worker
        ..onerror = ((web.Event event) {
          event.preventDefault();
          dispose();
        }).toJS
        ..onmessageerror = ((web.Event _) => dispose()).toJS
        ..onmessage = _receive.toJS
        ..postMessage(body.toJS);
    } on Object {
      dispose();
      rethrow;
    }
  }

  final web.Worker _worker;

  void _receive(web.MessageEvent event) {
    try {
      final data = event.data.dartify()! as List;
      final result = data.first;
      receive((
        result: result is List
            ? (
                output: result[0] as String,
                count: result[1] as int,
                limited: result[2] as bool,
              )
            : null,
        keys: [
          for (final key in data.last as List)
            (
              key: (key as List)[0] as String,
              path: key[1] as String,
              offset: key[2] as int,
            ),
        ],
      ));
    } on Object {
      dispose();
    }
  }

  @override
  void send(String path, int? caret) =>
      _worker.postMessage([path, caret].jsify());

  @override
  void stop() => _worker.terminate();
}
