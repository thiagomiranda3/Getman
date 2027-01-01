// A dialog owns one serial JSONPath worker. Every accepted request yields
// one answer in order. An empty answer means an invalid path. A null reply
// means the transport stopped and the owner should use its local fallback.
import 'dart:async';
import 'dart:collection';

import 'package:getman/core/utils/json_path.dart';

typedef ProjectionAnswer = ({
  JsonProjection? result,
  List<ProjectionSuggestion> keys,
});

const ProjectionAnswer emptyProjection = (
  result: null,
  keys: <ProjectionSuggestion>[],
);

/// No caret means an explicit projection. Suggestions never encode matches.
ProjectionAnswer evaluateProjection(
  JsonProjectionDocument document,
  String path,
  int? caret,
) => caret == null
    ? (result: document.project(path), keys: const [])
    : (result: null, keys: document.suggest(path, caret));

abstract base class ProjectionWorker {
  final _pending = ListQueue<Completer<ProjectionAnswer?>>();
  bool _closed = false;
  bool get closed => _closed;

  Future<ProjectionAnswer?> query(String path, int? caret) async {
    if (_closed) return null;
    final reply = Completer<ProjectionAnswer?>();
    _pending.addLast(reply);
    try {
      send(path, caret);
      return await reply.future.timeout(const Duration(seconds: 10));
    } on Object {
      dispose();
      return null;
    }
  }

  void receive(ProjectionAnswer answer) {
    if (!_closed) _pending.removeFirst().complete(answer);
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    while (_pending.isNotEmpty) {
      _pending.removeFirst().complete(null);
    }
    stop();
  }

  void send(String path, int? caret);
  void stop();
}
