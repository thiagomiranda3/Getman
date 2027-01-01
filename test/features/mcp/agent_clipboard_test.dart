// In-process commands only. No listener, real clipboard, HTTP or automation.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/mcp/domain/agent_events.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';

class _Local extends Fake implements AgentServerRepository {
  @override
  bool get supported => true;
  late AgentHandler _handle;
  @override
  Future<AgentEndpoint> start(
    AgentHandler handler, {
    AgentPair? resume,
    AgentScope? remember,
  }) async {
    _handle = handler;
    return (url: 'local', token: 'fake');
  }

  @override
  Future<void> stop() async {}

  Future<AgentJson> send(String id) async {
    final reply = await _handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {
        'name': 'getman_request_send',
        'arguments': {'tab': id},
      },
    });
    return (reply!['result']! as AgentJson)['structuredContent']! as AgentJson;
  }
}

class _Editor extends Fake implements AgentWorkspace {
  @override
  Stream<AgentChange> get changes => const Stream.empty();

  final sent = <String>[];
  final variables = ScriptVariableSnapshot();
  String? pasting;
  Completer<AgentJson>? gate;
  final checking = Completer<void>();

  @override
  HttpRequestTabEntity lookup(String id) => HttpRequestTabEntity(
    tabId: id,
    config: HttpRequestConfigEntity(
      id: id,
      url: 'https://example.test',
      body: 'earlier',
    ),
  );
  @override
  ScriptVariableSnapshot snapshot(HttpRequestTabEntity tab) => variables;

  @override
  bool hasPendingEdit(String id) => pasting == id;

  @override
  Future<AgentJson> preflight(
    HttpRequestTabEntity tab,
    ScriptVariableSnapshot variables,
  ) async {
    if (!checking.isCompleted) checking.complete();
    return gate == null ? {} : await gate!.future;
  }

  @override
  void send(HttpRequestTabEntity tab, ScriptVariableSnapshot variables) =>
      sent.add(tab.tabId);
}

void main() {
  late _Local local;
  late _Editor editor;
  late AgentServerCubit cubit;
  setUp(() {
    local = _Local();
    editor = _Editor();
    cubit = AgentServerCubit(local);
  });
  tearDown(() => cubit.close());

  for (final full in [true, false]) {
    test(
      'a paste before or during preflight stops only its request (full=$full)',
      () async {
        final id = full ? 'first' : 'tab-1';
        await cubit.start(
          editor,
          {'first', 'second'},
          control: true,
          desktop: full ? (_, _, _) async => {} : null,
        );
        editor.pasting = 'first';
        final blocked = await local.send(id);
        expect(blocked['error'], isNotNull);
        expect(cubit.state.pending, isNull);
        expect(editor.sent, isEmpty);
        expect(editor.checking.isCompleted, isFalse);
        editor
          ..pasting = null
          ..gate = Completer<AgentJson>();
        final later = local.send(id);
        await editor.checking.future;
        editor
          ..pasting = 'first'
          ..gate!.complete({});
        expect((await later)['error'], 'Request changed');
        expect(cubit.state.pending, isNull);
        expect(editor.sent, isEmpty);
        final fresh = await local.send(full ? 'second' : 'tab-2');
        expect(fresh['error'], isNull);
        if (!full) cubit.approve(cubit.state.pending!);
        expect(editor.sent, ['second']);
      },
    );
  }

  test('a paste during approval makes the old approval obsolete', () async {
    await cubit.start(editor, {'first'}, control: true);
    await local.send('tab-1');
    final pending = cubit.state.pending!;
    editor.pasting = 'first';
    cubit.approve(pending);
    expect(cubit.state.decision, 'changed');
    expect(editor.sent, isEmpty);
    editor.pasting = null;
    cubit.approve(pending);
    expect(editor.sent, isEmpty);
    await local.send('tab-1');
    cubit.approve(cubit.state.pending!);
    expect(editor.sent, ['first']);
  });
}
