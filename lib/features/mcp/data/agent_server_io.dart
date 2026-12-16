// Native, IPv4 loopback-only Streamable HTTP transport. Optional pairing
// keeps a digest and scope beside the profile, outside shareable backups.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:getman/features/mcp/domain/agent_protocol.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';

AgentServerRepository createAgentServer({String? profilePath}) => _NativeServer(
  profilePath == null
      ? null
      : File.fromUri(File(profilePath).parent.uri.resolve('mcp-pair-v1.json')),
);

class _NativeServer implements AgentServerRepository {
  _NativeServer(this._file);
  final File? _file;
  HttpServer? _server;

  @override
  Future<AgentPair?> pairing() async {
    final file = _file;
    if (file == null || !file.existsSync()) return null;
    final data = jsonDecode(await file.readAsString()) as AgentJson;
    final port = data['port']! as int;
    final digest = data['digest']! as String;
    final full = data['full']! as bool;
    final ids = List<String>.from(data['ids']! as List);
    if (port < 1024 ||
        port > 65535 ||
        digest.length != 64 ||
        !full && ids.isEmpty) {
      throw const FormatException();
    }
    return (
      port: port,
      digest: digest,
      scope: (full: full, control: data['control']! as bool, ids: ids),
    );
  }

  @override
  Future<void> forget() async {
    final file = _file;
    if (file != null && file.existsSync()) await file.delete();
  }

  String _hash(String token) => sha256.convert(utf8.encode(token)).toString();
  bool _valid(String? header, String digest) {
    if (header == null || !header.startsWith('Bearer ')) return false;
    final actual = _hash(header.substring(7));
    var mismatch = 0;
    for (var i = 0; i < digest.length; i++) {
      mismatch |= actual.codeUnitAt(i) ^ digest.codeUnitAt(i);
    }
    return mismatch == 0;
  }

  @override
  bool get supported =>
      Platform.isMacOS || Platform.isLinux || Platform.isWindows;

  @override
  Future<AgentEndpoint> start(
    AgentHandler handler, {
    AgentPair? resume,
    AgentScope? remember,
  }) async {
    if (!supported || _server != null) throw StateError('MCP unavailable');
    final random = Random.secure();
    final token = resume != null
        ? ''
        : base64Url.encode(
            List.generate(32, (_) => random.nextInt(256)),
          );
    final digest = resume?.digest ?? _hash(token);
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      resume?.port ?? 0,
    );
    if (remember != null) {
      try {
        final file = _file!;
        final temp = File('${file.path}.new');
        await temp.writeAsString(
          jsonEncode({
            'port': server.port,
            'digest': digest,
            'control': remember.control,
            'full': remember.full,
            'ids': remember.ids,
          }),
          flush: true,
        );
        await temp.rename(file.path);
      } on Object {
        await server.close(force: true);
        rethrow;
      }
    }
    _server = server;
    final authority = '127.0.0.1:${server.port}';
    final origin = 'http://$authority';
    server
      ..idleTimeout = const Duration(seconds: 10)
      ..listen((request) async {
        final response = request.response;
        try {
          response.headers.set('Cache-Control', 'no-store');
          response.persistentConnection = false;
          final headers = request.headers;
          if (headers.value('host') != authority ||
              (headers.value('origin') ?? origin) != origin) {
            response.statusCode = 403;
          } else if (request.uri.path != '/mcp' || request.uri.hasQuery) {
            response.statusCode = 404;
          } else if (!_valid(headers.value('authorization'), digest)) {
            response.headers.set('WWW-Authenticate', 'Bearer');
            response.statusCode = 401;
          } else if (request.method != 'POST') {
            response.headers.set('Allow', 'POST');
            response.statusCode = 405;
          } else if (headers.contentType?.mimeType != 'application/json') {
            response.statusCode = 415;
          } else if (!agentVersions.contains(
            headers.value('MCP-Protocol-Version') ?? agentVersions.first,
          )) {
            response.statusCode = 400;
          } else {
            final body = await _read(
              request,
            ).timeout(const Duration(seconds: 10));
            if (body == null) {
              response.statusCode = 413;
            } else {
              final message = jsonDecode(utf8.decode(body));
              if (message is! AgentJson) throw const FormatException();
              final result = await handler(message);
              if (result == null) {
                response.statusCode = 202;
              } else {
                response.headers.contentType = ContentType.json;
                response.write(jsonEncode(result));
              }
            }
          }
        } on Object {
          response.statusCode = 400;
        } finally {
          try {
            await response.close();
          } on Object {
            // The client may disconnect or the session may end mid-response.
          }
        }
      });
    return (url: '$origin/mcp', token: token);
  }

  Future<List<int>?> _read(HttpRequest request) async {
    const limit = 65536;
    if (request.contentLength > limit) return null;
    final bytes = <int>[];
    await for (final chunk in request) {
      if (bytes.length + chunk.length > limit) return null;
      bytes.addAll(chunk);
    }
    return bytes;
  }

  @override
  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }
}
