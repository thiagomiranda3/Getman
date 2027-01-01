// Real MCP client and native HTTP listener. All request execution stays fake.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/features/mcp/data/agent_server_io.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/domain/agent_edits.dart';
import 'package:getman/features/mcp/domain/agent_events.dart';
import 'package:getman/features/mcp/domain/agent_protocol.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';

class _Editor implements AgentWorkspace {
  @override
  Stream<AgentChange> changes = const Stream.empty();
  HttpRequestTabEntity tab = const HttpRequestTabEntity(
    tabId: 'internal',
    config: HttpRequestConfigEntity(
      id: 'secret-id',
      url: 'https://secret.example',
      body: 'secret-body',
      headers: {'Authorization': 'secret-token'},
    ),
    response: HttpResponseEntity(
      statusCode: 503,
      body: 'secret-response',
      headers: {'secret': 'secret'},
      durationMs: 315,
      timingUs: [100, 315000],
    ),
    networkFailure: NetworkFailureType.receiveTimeout,
  );
  ScriptVariableSnapshot variables = ScriptVariableSnapshot(
    environmentVariables: const {'password': 'secret'},
  );
  int sends = 0;
  String? focused;
  AgentJson issues = {};
  @override
  Iterable<HttpRequestTabEntity> get httpTabs => [tab];
  @override
  String? get activeId => tab.tabId;
  @override
  HttpRequestTabEntity? lookup(String id) => id == activeId ? tab : null;
  @override
  bool hasPendingEdit(String id) => false;
  @override
  ScriptVariableSnapshot snapshot(HttpRequestTabEntity tab) => variables;
  @override
  Future<AgentJson> compare(HttpRequestTabEntity tab) async =>
      throw StateError('secret');
  @override
  Future<AgentJson> preflight(
    HttpRequestTabEntity tab,
    ScriptVariableSnapshot variables,
  ) async => issues;
  @override
  void focus(String id) => focused = id;
  @override
  String playground(String id) => 'copy';
  @override
  void send(HttpRequestTabEntity tab, ScriptVariableSnapshot variables) =>
      sends++;
}

void main() {
  late AgentServerCubit cubit;
  late _Editor editor;
  late Dio dio;
  const args = {'tab': 'tab-1'};
  setUp(() {
    cubit = AgentServerCubit(createAgentServer());
    editor = _Editor();
    dio = Dio();
  });
  tearDown(() async {
    await cubit.close();
    dio.close(force: true);
  });
  Future<McpConnection> connect({bool control = false}) async {
    await cubit.start(editor, {'internal'}, control: control);
    final conn = await McpService(dio: dio).connect(
      cubit.state.url,
      headers: {'Authorization': 'Bearer ${cubit.connectionToken()}'},
    );
    addTearDown(conn.close);
    return conn;
  }

  test('pairing restores only the approved scope until stopped', () async {
    final dir = await Directory.systemTemp.createTemp('getman_pair');
    addTearDown(() => dir.delete(recursive: true));
    AgentServerRepository fresh() =>
        createAgentServer(profilePath: '${dir.path}/settings.hive');
    final first = AgentServerCubit(fresh());
    await first.start(editor, {'internal'}, control: true, remember: true);
    final token = first.connectionToken();
    final url = first.state.url;
    await first.close();
    expect(token, isNotEmpty);
    final saved = await dir.list().single as File;
    expect(await saved.readAsString(), isNot(contains(token)));
    final resumed = AgentServerCubit(fresh());
    addTearDown(resumed.close);
    await resumed.resume(editor, (_, _, _) async => {});
    expect(resumed.state.url, url);
    expect(resumed.state.paired, isTrue);
    expect(resumed.state.control, isTrue);
    expect(resumed.state.full, isFalse);
    expect(resumed.state.shared, {'tab-1': 'internal'});
    expect(resumed.connectionToken(), isEmpty);
    final conn = await McpService(dio: dio)
        .connect(url, headers: {'Authorization': 'Bearer $token'});
    addTearDown(conn.close);
    expect(
      (await conn.listTools()).map((t) => t.name),
      isNot(contains('getman_ui')),
    );
    await resumed.stop();
    expect(await fresh().pairing(), isNull);
  });

  test('occupied paired port fails closed and can be forgotten', () async {
    final dir = await Directory.systemTemp.createTemp('getman_busy_pair');
    addTearDown(() => dir.delete(recursive: true));
    final repo = createAgentServer(profilePath: '${dir.path}/settings.hive');
    final first = AgentServerCubit(repo);
    await first.start(editor, {'internal'}, control: false, remember: true);
    final url = Uri.parse(first.state.url);
    await first.close();
    final busy = await HttpServer.bind(InternetAddress.loopbackIPv4, url.port);
    addTearDown(() => busy.close(force: true));
    final resumed = AgentServerCubit(repo);
    addTearDown(resumed.close);
    await resumed.resume(editor, (_, _, _) async => {});
    expect(resumed.state.failed, isTrue);
    expect(resumed.state.running, isFalse);
    expect(resumed.state.paired, isTrue);
    expect(resumed.connectionToken(), isEmpty);
    await resumed.stop();
    expect(await repo.pairing(), isNull);
    await resumed.resume(editor, (_, _, _) async => {});
    expect(resumed.state.running, isFalse);
    expect(resumed.state.paired, isFalse);
  });

  test(
    'an event wait over HTTP lets a second connection edit the workspace',
    () async {
      final changes = StreamController<AgentChange>.broadcast(sync: true);
      editor.changes = changes.stream;
      addTearDown(changes.close);
      await cubit.start(
        editor,
        {},
        control: true,
        desktop: (cmd, args, active) async {
          expect(cmd, AgentCommand.edit);
          changes.add((event: 'changed', tab: 'internal', status: null));
          return {'updated': true};
        },
      );
      Future<McpConnection> open() async {
        final client = await McpService(dio: dio).connect(
          cubit.state.url,
          headers: {'Authorization': 'Bearer ${cubit.connectionToken()}'},
        );
        addTearDown(client.close);
        return client;
      }

      final watcher = await open();
      final writer = await open();
      final pending = watcher.callTool('getman_wait_for_event', {
        'event': 'changed',
        'tab': 'internal',
        'after': 0,
        'timeoutMs': 5000,
      });
      // Exercise the second connection while the wait is pending.
      await writer.listTools();
      final edit = await writer.callTool('getman_edit_request', {
        'tab': 'internal',
        'body': 'opaque-body',
      });
      expect(edit.isError, isFalse);
      final reply = await pending;
      expect(reply.isError, isFalse);
      expect(jsonDecode(reply.textBlocks.single), {
        'event': 'changed',
        'tab': 'internal',
        'cursor': 1,
      });
      await cubit.stop();
      expect(changes.hasListener, isFalse);
    },
  );

  test('events can be awaited, paged, expired and stopped', () async {
    final changes = StreamController<AgentChange>(sync: true);
    final events = AgentEvents(changes.stream);
    final pending = events.wait({'event': 'response', 'tab': 'a'});
    changes
      ..add((event: 'response', tab: 'b', status: 400))
      ..add((event: 'response', tab: 'a', status: 201));
    expect((await pending)['status'], 201);
    expect((await events.wait({'after': 0, 'timeoutMs': 0}))['tab'], 'b');
    expect((await events.wait({'timeoutMs': 0}))['timeout'], isTrue);
    for (var i = 0; i < 128; i++) {
      changes.add((event: 'frame', tab: 'b', status: null));
    }
    expect((await events.wait({'after': 0}))['error'], 'Cursor expired');
    final waiting = events.wait({});
    await events.close();
    expect((await waiting)['error'], 'Session ended');
    await changes.close();
  });

  test(
    'stdio bridge negotiates, lists tools and diagnoses a tab',
    () async {
      await connect();
      final process = await Process.start(
        'python3',
        ['tool/getman_mcp.py'],
        environment: {
          'GETMAN_MCP_PORT': Uri.parse(cubit.state.url).port.toString(),
          'GETMAN_MCP_TOKEN': cubit.connectionToken(),
        },
      );
      final output = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList();
      final errors = process.stderr.transform(utf8.decoder).join();
      for (final msg in [
        {
          'id': 1,
          'method': 'initialize',
          'params': {'protocolVersion': '2025-11-25'},
        },
        {'method': 'notifications/initialized'},
        {'id': 2, 'method': 'tools/list'},
        {
          'id': 3,
          'method': 'tools/call',
          'params': {'name': 'getman_diagnose', 'arguments': args},
        },
      ]) {
        process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...msg}));
      }
      await process.stdin.close();
      expect(await process.exitCode, 0, reason: await errors);
      final lines = await output;
      expect(lines, hasLength(3));
      expect(lines.first, contains('2025-11-25'));
      expect(lines[1], contains('getman_list_tabs'));
      expect(lines.last, contains('receiveTimeout'));
      expect(lines.join(), isNot(contains(cubit.connectionToken())));
    },
    skip:
        Platform.isWindows ||
        !Platform.environment.containsKey('GETMAN_TEST_STDIO'),
  );

  test(
    'full access schemas reject malformed commands before dispatch',
    () async {
      var invoked = false;
      final protocol = AgentProtocol(
        control: true,
        invoke: (_, _) async => {},
        runCommand: (command, args) async {
          invoked = true;
          return {};
        },
      );
      for (final (command, args) in <(AgentCommand, AgentJson)>[
        (
          AgentCommand.edit,
          {
            'tab': 'abc',
            'headers': {'x': 5},
          },
        ),
        (AgentCommand.node, {'action': 'oops'}),
        (AgentCommand.ui, {'action': 'tap', 'control': '2'}),
        (
          AgentCommand.organize,
          {
            'action': 'tags',
            'tags': [42],
          },
        ),
        (AgentCommand.wait, {'event': 'bogus'}),
        (AgentCommand.wait, {'timeoutMs': -1}),
        (AgentCommand.newTab, {'method': 'unknown'}),
        (AgentCommand.pointer, {'action': 'click', 'x': 1}),
        (AgentCommand.panel, {'action': 'reorder', 'index': -1}),
        (AgentCommand.newTab, {'bodyFilePath': 'private'}),
      ]) {
        final reply = await protocol.handle({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {'name': command.wire, 'arguments': args},
        });
        expect(reply, contains('error'));
      }
      expect(invoked, isFalse);
    },
  );

  test('local notices stay out of response pages and byte counts', () {
    const response = HttpResponseEntity(
      statusCode: 200,
      body: kHistoryBodyNotKeptPlaceholder,
      headers: {'content-type': 'text/plain'},
      durationMs: 3,
    );
    final page = readResponse(response, {});
    expect(page['bodyUnavailable'], 'historyLimit');
    expect(page['bytes'], isNull);
    expect(page['status'], 200);
    expect(page['headers'], response.headers);
    expect(page['body'], isEmpty);
    expect(page['length'], 0);
    expect(page, isNot(contains('nextOffset')));
    expect(() => readResponse(response, {'offset': 1}), throwsFormatException);
    final empty = readResponse(response.copyWithBody(''), {});
    expect(empty, isNot(contains('bodyUnavailable')));
    expect(empty['bytes'], 0);
    expect(empty['body'], isEmpty);
  });

  test('binary response pages reconstruct the complete base64 stream', () {
    final bytes = Uint8List.fromList(List.generate(257, (i) => i % 256));
    final response = HttpResponseEntity(
      statusCode: 200,
      body: '',
      headers: const {},
      durationMs: 1,
      bodyBytes: bytes,
    );
    int? offset = 0;
    final data = StringBuffer();
    while (offset != null) {
      final page = readResponse(response, {'offset': offset, 'limit': 13});
      data.write(page['body']);
      offset = page['nextOffset'] as int?;
    }
    expect(data.toString(), base64Encode(bytes));
    expect(readResponse(response, {'offset': data.length})['body'], isEmpty);
  });

  test('default session only advertises aggregate diagnostics', () async {
    expect(cubit.state.running, isFalse);
    final conn = await connect();
    final names = (await conn.listTools()).map((t) => t.name);
    expect(names, hasLength(5));
    await expectLater(
      conn.callTool('getman_new_tab', {}),
      throwsA(isA<McpException>()),
    );
    expect(names, isNot(contains('getman_request_send')));
    for (final name in names) {
      final reply = await conn.callTool(
        name,
        name == 'getman_list_tabs' ? {} : args,
      );
      final text = reply.textBlocks.single;
      expect(text, isNot(contains('secret')));
      expect(text, isNot(contains('internal')));
      if (name == 'getman_diagnose') {
        expect(text, contains('receiveTimeout'));
        expect(text, contains('503'));
        expect(text, contains('315000'));
      }
    }
    await expectLater(
      conn.callTool('getman_request_send', args),
      throwsA(isA<McpException>()),
    );
    expect(
      (await conn.callTool('getman_diagnose', {'tab': 'internal'})).isError,
      isTrue,
    );
    expect(editor.sends, 0);
  });
  test('control is scoped, preflighted and approved locally once', () async {
    final conn = await connect(control: true);
    expect(await conn.listTools(), hasLength(8));
    await expectLater(
      conn.callTool('getman_workspace', {}),
      throwsA(isA<McpException>()),
    );
    await conn.callTool('getman_focus_tab', args);
    expect(editor.focused, 'internal');
    await expectLater(
      conn.callTool('getman_request_send', {
        ...args,
        'url': 'https://secret.example',
      }),
      throwsA(isA<McpException>()),
    );
    Future<bool> request() async =>
        (await conn.callTool('getman_request_send', args)).isError;
    editor.issues = {'variable': 1};
    expect(await request(), isTrue);
    editor.issues = {};
    expect(await request(), isFalse);
    expect(editor.sends, 0);
    final first = cubit.state.pending!;
    expect(await request(), isTrue);
    cubit.deny(first);
    expect(await request(), isFalse);
    cubit.approve(first);
    editor.variables = ScriptVariableSnapshot();
    cubit.approve(cubit.state.pending!);
    expect(cubit.state.decision, 'changed');
    expect(await request(), isFalse);
    editor.tab = editor.tab.copyWith(
      config: editor.tab.config.copyWith(method: 'POST'),
    );
    cubit.approve(cubit.state.pending!);
    expect(editor.sends, 0);
    expect(await request(), isFalse);
    final approved = cubit.state.pending!;
    cubit
      ..approve(approved)
      ..approve(approved);
    expect(editor.sends, 1);
    expect(await request(), isFalse);
    final stale = cubit.state.pending!;
    await cubit.stop();
    cubit.approve(stale);
    expect(editor.sends, 1);
  });
  test(
    'loopback enforces origin, token, protocol and request limits',
    () async {
      await connect();
      final uri = Uri.parse(cubit.state.url);
      expect(uri.host, '127.0.0.1');
      final token = cubit.connectionToken();
      expect(cubit.state.toString(), isNot(contains(token)));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> status({
        String? origin,
        String? version,
        String? host,
        String? data,
        String method = 'POST',
        String? auth,
      }) async {
        final request = await client.openUrl(
          method,
          Uri.parse(cubit.state.url),
        );
        request.headers
          ..contentType = ContentType.json
          ..set('Authorization', 'Bearer ${auth ?? token}');
        if (host != null) request.headers.set('Host', host);
        if (origin != null) request.headers.set('Origin', origin);
        if (version != null) {
          request.headers.set('MCP-Protocol-Version', version);
        }
        if (method == 'POST') {
          request.write(
            data ?? jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}),
          );
        }
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await status(), 200);
      expect(await status(host: 'other.example'), 403);
      expect(await status(origin: 'https://other.example'), 403);
      expect(await status(auth: 'bad'), 401);
      expect(await status(method: 'GET'), 405);
      expect(await status(version: 'unsupported'), 400);
      expect(await status(data: 'x' * 65537), 413);
      expect(await status(data: 'broken json'), 400);
      await cubit.stop();
      expect(cubit.connectionToken(), isEmpty);
      expect(cubit.state.shared, isEmpty);
      await connect();
      expect(cubit.connectionToken(), isNot(token));
      expect(await status(), 401);
    },
  );
}
