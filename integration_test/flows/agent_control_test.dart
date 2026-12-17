// Drive a real Getman desktop listener from a separate HTTP MCP client.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_cursor.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';
import '../support/mock_ws_server.dart';

AgentServerCubit get _server =>
    agentShellKey.currentContext!.read<AgentServerCubit>();

Future<McpConnection> _connect(String url, String token) async {
  final client = await McpService().connect(
    url,
    headers: {'Authorization': 'Bearer $token'},
  );
  addTearDown(client.close);
  return client;
}

Future<McpConnection> _start(PatrolTester $, {bool paired = false}) async {
  await requestTool($, 'MCP server');
  await $('Full access').tap();
  if (paired) await $('Pair this agent').tap();
  await $('Start session').tap();
  expect(_server.state.running, isFalse);
  await $(find.widgetWithText(TextButton, 'Start session')).tap();
  await $('Copy token').waitUntilVisible();
  expect(_server.state.full, isTrue);
  final client = await _connect(_server.state.url, _server.connectionToken());
  await $('CLOSE').tap();
  return client;
}

// The live Flutter binding needs frames while an RPC awaits endOfFrame.
Future<AgentJson> _call(
  PatrolTester $,
  McpConnection client,
  String tool, [
  AgentJson args = const {},
]) async {
  final request = client.callTool('getman_$tool', args);
  var done = false;
  unawaited(
    request.then<void>((_) => done = true, onError: (Object _) => done = true),
  );
  final deadline = Stopwatch()..start();
  while (!done && deadline.elapsed < const Duration(seconds: 8)) {
    await $.tester.pump(const Duration(milliseconds: 20));
  }
  expect(done, isTrue, reason: '$tool did not complete');
  final result = await request;
  expect(result.isError, isFalse, reason: '$tool ${result.textBlocks}');
  return jsonDecode(result.textBlocks.single) as AgentJson;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest(
    'agent pairing reopens the approved session and STOP revokes it on restart',
    ($) async {
      final profile = await bootGetman($);
      final first = await _start($, paired: true);
      final url = _server.state.url;
      final token = _server.connectionToken();
      expect(token, isNotEmpty);
      expect((await _call($, first, 'workspace'))['panels'], hasLength(1));
      await restartGetman($, profile);
      await $('Paired').waitUntilVisible();
      expect(_server.state.url, url);
      expect(_server.connectionToken(), isEmpty);
      final resumed = await _connect(url, token);
      expect(
        (await resumed.listTools()).map((t) => t.name),
        contains('getman_ui'),
      );
      await $('STOP').tap();
      expect(_server.state.running, isFalse);
      await restartGetman($, profile);
      expect(_server.state.paired, isFalse);
      expect(_server.state.running, isFalse);
      expect(find.text('Paired'), findsNothing);
    },
  );

  patrolWidgetTest(
    'agent selects a named control and observes a real request on a new panel',
    ($) async {
      final api = await MockServer.start(status: 201, json: {'id': 42});
      addTearDown(api.close);
      await bootGetman($);
      final client = await _start($);
      final ui = await _call($, client, 'ui', {
        'action': 'list',
        'query': 'Request tools',
      });
      expect(ui['controls'], isNotEmpty);
      await _call($, client, 'ui', {'action': 'tap', 'name': 'Request tools'});
      await $.tester.pump();
      expect(
        find.descendant(
          of: find.byType(AgentCursor),
          matching: find.byIcon(Icons.smart_toy_outlined),
        ),
        findsOneWidget,
      );
      await $('Snippet library').waitUntilVisible();
      await _call($, client, 'key', {'action': 'escape'});
      await $.pumpAndSettle();
      expect(find.text('Snippet library'), findsNothing);
      final panel = await _call($, client, 'panel', {
        'action': 'create',
        'name': 'Orders',
      });
      final tab = (await _call($, client, 'new_tab', {
        'url': api.url('/orders'),
        'method': 'POST',
        'body': '{"id":42}',
      }))['tab'];
      final sent = await _call($, client, 'request_send', {'tab': tab});
      final event = await _call($, client, 'wait_for_event', {
        'tab': tab,
        'event': 'response',
        'after': sent['cursor'],
        'timeoutMs': 5000,
      });
      expect(event['status'], 201);
      expect(api.received.single.body, '{"id":42}');
      expect(
        (await _call($, client, 'workspace'))['activePanel'],
        panel['panel'],
      );
      await waitForStatus($, 201);
      expect(activeUrl($), api.url('/orders'));
      await $('STOP').tap();
      expect(
        find.descendant(
          of: find.byType(AgentCursor),
          matching: find.byIcon(Icons.smart_toy_outlined),
        ),
        findsNothing,
      );
    },
  );

  patrolWidgetTest(
    'WebSocket events retain a fast incoming frame and filter by tab',
    ($) async {
      final ws = await MockWebSocketServer.start();
      addTearDown(ws.close);
      await bootGetman($);
      final client = await _start($);
      final tab = (await _call($, client, 'new_tab', {
        'protocol': 'webSocket',
        'url': ws.wsUrl,
      }))['tab'];
      Future<AgentJson> socket(String action) => _call(
        $,
        client,
        'connection',
        {'tab': tab, 'action': action, if (action == 'send') 'text': 'invoice'},
      );
      Future<AgentJson> event(String name, AgentJson operation) =>
          _call($, client, 'wait_for_event', {
            'tab': tab,
            'after': operation['cursor'],
            'event': name,
            'timeoutMs': 5000,
          });
      expect((await event('connected', await socket('connect')))['tab'], tab);
      final sent = await socket('send');
      final frame = await event('frame', sent);
      expect(ws.received, ['invoice']);
      expect(frame['tab'], tab);
      expect(frame.toString(), isNot(contains('invoice')));
      expect(
        (await socket('inspect'))['frames'],
        contains(containsPair('text', 'invoice')),
      );
      expect(
        (await _call($, client, 'wait_for_event', {
          'event': 'frame',
          'tab': 'other',
          'timeoutMs': 0,
          'after': sent['cursor'],
        }))['timeout'],
        isTrue,
      );
      expect(
        (await event('disconnected', await socket('disconnect')))['tab'],
        tab,
      );
      await $('STOP').tap();
    },
  );

  patrolWidgetTest(
    'HAR and HTTP imports strip HAR credentials and never auto-send',
    ($) async {
      final api = await MockServer.start();
      addTearDown(api.close);
      await bootGetman($);
      final client = await _start($);
      final har = jsonEncode({
        'log': {
          'entries': [
            {
              'request': {
                'url': api.url('/items'),
                'method': 'GET',
                'headers': [
                  {'name': 'Authorization', 'value': 'private'},
                  {'name': 'X-Trace', 'value': 'trace'},
                ],
              },
            },
          ],
        },
      });
      final imported = await _call($, client, 'import_request', {
        'action': 'har',
        'text': har,
      });
      final exported = await _call($, client, 'export', {
        'action': 'http',
        'tab': imported['tab'],
      });
      final text = exported['text']! as String;
      expect(text, contains('X-Trace: trace'));
      expect(text, isNot(contains('private')));
      final second = await _call($, client, 'import_request', {
        'action': 'http',
        'text': text,
      });
      expect(second['tab'], isNot(imported['tab']));
      expect(activeUrl($), api.url('/items'));
      expect(api.received, isEmpty);
      await $('STOP').tap();
    },
  );
}
