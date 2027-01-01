// One read-only response snapshot per JSONPath dialog. Small inputs stay
// local. Larger inputs are sent once to a lazy, disposable worker. Worker
// creation and delivery failures fall back to the same Dart implementation.
import 'package:getman/core/processing/projection_worker.dart';
import 'package:getman/core/processing/projection_worker_io.dart'
    if (dart.library.js_interop) 'package:getman/core/processing/projection_worker_web.dart'
    as platform;
import 'package:getman/core/utils/json_path.dart';

class ProjectionSession {
  new(this._body, {this._open = platform.openProjectionWorker});

  // A browser Worker costs more to start than the native worker for small
  // responses. Keep the browser's inline path within the output budget.
  static const int _workerThreshold =
      bool.fromEnvironment('dart.library.js_interop') ? 128 * 1024 : 65536;

  final ProjectionWorker Function(String) _open;
  String _body;
  JsonProjectionDocument? _local;
  ProjectionWorker? _worker;
  bool _closed = false;

  Future<JsonProjection?> project(String path) async =>
      (await _query(path, null)).result;

  Future<List<ProjectionSuggestion>> suggest(String path, int caret) async =>
      (await _query(path, caret)).keys;

  Future<ProjectionAnswer> _query(String path, int? caret) async {
    if (_closed) return emptyProjection;
    if (_local == null &&
        _body.length >= _workerThreshold &&
        _body.length <= JsonProjectionDocument.maxLength &&
        !const bool.fromEnvironment('GETMAN_DART_ONLY')) {
      try {
        final worker = _worker ??= _open(_body);
        final reply = await worker.query(path, caret);
        if (_closed) return emptyProjection;
        if (reply != null) return reply;
      } on Object {
        // Some browsers disable Workers, including local preview contexts.
        if (_closed) return emptyProjection;
      }
      _worker?.dispose();
      _worker = null;
    }
    return evaluateProjection(
      _local ??= JsonProjectionDocument(_body),
      path,
      caret,
    );
  }

  void dispose() {
    _closed = true;
    _body = '';
    _worker?.dispose();
    _worker = null;
    _local = null;
  }
}
