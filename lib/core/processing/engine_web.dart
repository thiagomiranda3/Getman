// Reuse a single dedicated Worker per browser context. On timeout or script
// load failure release pending tasks to their callers' Dart fallbacks.
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

web.Worker? _worker;
int _sequence = 0;
final _pending = <int, Completer<Object?>>{};

void _stop() {
  _worker?.terminate();
  _worker = null;
  for (final future in _pending.values) {
    future.complete(null);
  }
  _pending.clear();
}

web.Worker _create() {
  final url = Uri.parse(web.document.baseURI).resolve('processing/worker.js');
  final worker = web.Worker(url.toString().toJS);
  worker.onmessage = ((web.MessageEvent event) {
    if (worker != _worker) return;
    final data = (event.data! as JSArray<JSAny?>).toDart;
    final id = (data[0]! as JSNumber).toDartInt;
    final op = (data[1]! as JSNumber).toDartInt;
    final value = data[2];
    final result = value == null
        ? null
        : op <= 2 || op == 9 || op == 10 || op == 12 || op == 13
        ? (value as JSString).toDart
        : op == 8
        ? (value as JSUint8Array).toDart
        : op == 6
        ? (value as JSUint16Array).toDart
        : (value as JSUint32Array).toDart;
    _pending.remove(id)?.complete(result);
  }).toJS;
  worker.onerror = ((web.Event event) {
    if (worker == _worker) _stop();
  }).toJS;
  return worker;
}

Future<Object?> process(
  int op,
  String source,
  String other,
  List<String>? labels, [
  Uint8List? bytes,
]) async {
  final id = ++_sequence;
  final result = Completer<Object?>();
  try {
    final worker = _worker ??= _create();
    _pending[id] = result;
    worker.postMessage(
      <JSAny?>[
        id.toJS,
        op.toJS,
        source.toJS,
        other.toJS,
        labels?.map((s) => s.toJS).toList().toJS,
        bytes?.toJS,
      ].toJS,
    );
    return await result.future.timeout(const Duration(seconds: 15));
  } on Object {
    _stop();
    return null;
  }
}
