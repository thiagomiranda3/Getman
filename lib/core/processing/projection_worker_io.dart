// Keep the decoded response on a private isolate for this dialog. Only
// bounded results cross back to the UI. A late spawn cannot outlive close.
import 'dart:async';
import 'dart:isolate';

import 'package:getman/core/processing/projection_worker.dart';
import 'package:getman/core/utils/json_path.dart';

ProjectionWorker openProjectionWorker(String body) => _NativeWorker(body);

final class _NativeWorker extends ProjectionWorker {
  new(String body) {
    _messages.listen(_receive);
    unawaited(_start(body));
  }

  final _messages = ReceivePort();
  final _waiting = <(String, int?)>[];
  SendPort? _port;
  Isolate? _isolate;

  Future<void> _start(String body) async {
    try {
      final isolate = await Isolate.spawn(
        _run,
        (body, _messages.sendPort),
        onError: _messages.sendPort,
        onExit: _messages.sendPort,
        debugName: 'getman.jsonpath',
      );
      if (closed) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } on Object {
      dispose();
    }
  }

  void _receive(dynamic message) {
    if (message is SendPort) {
      _port = message;
      _waiting
        ..forEach(message.send)
        ..clear();
    } else if (message is ProjectionAnswer) {
      receive(message);
    } else {
      // Exit or an uncaught error. Never print response data.
      dispose();
    }
  }

  @override
  void send(String path, int? caret) {
    final port = _port;
    if (port == null) {
      _waiting.add((path, caret));
    } else {
      port.send((path, caret));
    }
  }

  @override
  void stop() {
    _messages.close();
    _waiting.clear();
    _isolate?.kill(priority: Isolate.immediate);
  }
}

void _run((String, SendPort) initial) {
  final (source, reply) = initial;
  final document = JsonProjectionDocument(source);
  final port = ReceivePort();
  reply.send(port.sendPort);
  port.listen((dynamic command) {
    final (path, caret) = command as (String, int?);
    reply.send(evaluateProjection(document, path, caret));
  });
}
