// Owns one explicit sharing session. Secrets and approval snapshots stay
// outside emitted state. A previous listener can never call into a new session.
import 'dart:async';
import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/domain/agent_diagnostics.dart';
import 'package:getman/features/mcp/domain/agent_events.dart';
import 'package:getman/features/mcp/domain/agent_protocol.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';

typedef AgentApproval = ({String alias, int serial});
typedef _Review = ({
  HttpRequestTabEntity tab,
  ScriptVariableSnapshot variables,
  DateTime expires,
});

class AgentServerState extends Equatable {
  const new({
    required this.supported,
    this.busy = false,
    this.failed = false,
    this.url = '',
    this.control = false,
    this.full = false,
    this.paired = false,
    this.target,
    this.tick = 0,
    this.shared = const {},
    this.pending,
    this.activity = const [],
    this.decision = '',
  });
  final bool supported;
  final bool busy;
  final bool failed;
  final String url;
  final bool control;
  final bool full;
  final bool paired;
  final String? target;
  final int tick;
  final Map<String, String> shared;
  final AgentApproval? pending;
  final List<String> activity;
  final String decision;
  bool get running => url.isNotEmpty;
  @override
  List<Object?> get props => [
    supported,
    busy,
    failed,
    url,
    control,
    full,
    paired,
    target,
    tick,
    shared,
    pending,
    activity,
    decision,
  ];
}

class AgentServerCubit extends Cubit<AgentServerState> {
  new(this._server) : super(AgentServerState(supported: _server.supported));
  final AgentServerRepository _server;
  AgentWorkspace? _workspace;
  AgentEvents? _events;
  final _shared = <String, String>{};
  final _activity = <String>[];
  final _decisions = <String, String>{};
  final _copies = <String>{};
  AgentEndpoint? _endpoint;
  int _serial = 0;
  int _generation = 0;
  bool _control = false;
  bool _full = false;
  bool _paired = false;
  String? _target;
  int _tick = 0;
  bool _working = false;
  Timer? _timer;
  AgentApproval? _pending;
  _Review? _review;
  String _decision = '';

  void _publish() {
    emit(
      AgentServerState(
        supported: true,
        url: _endpoint!.url,
        control: _control,
        full: _full,
        paired: _paired,
        target: _target,
        tick: _tick,
        shared: Map.unmodifiable(_shared),
        pending: _pending,
        activity: List.unmodifiable(_activity),
        decision: _decision,
      ),
    );
  }

  Future<void> resume(AgentWorkspace workspace, AgentDesktop desktop) async {
    if (!state.supported || state.busy || state.running || isClosed) return;
    final generation = _generation;
    try {
      final pair = await _server.pairing();
      if (pair == null || generation != _generation || isClosed) return;
      await start(
        workspace,
        pair.scope.ids.toSet(),
        control: pair.scope.control,
        desktop: pair.scope.full ? desktop : null,
        resumePair: pair,
      );
    } on Object {
      if (!isClosed && generation == _generation) {
        emit(
          const AgentServerState(supported: true, failed: true, paired: true),
        );
      }
    }
  }

  Future<void> start(
    AgentWorkspace workspace,
    Set<String> ids, {
    required bool control,
    AgentDesktop? desktop,
    bool remember = false,
    AgentPair? resumePair,
  }) async {
    if (!state.supported || state.busy || state.running || isClosed) return;
    _full = desktop != null;
    for (final id in ids) {
      if (_full) break;
      if (resumePair != null ||
          workspace.lookup(id)?.config.kind == RequestKind.http) {
        _shared['tab-${_shared.length + 1}'] = id;
      }
    }
    if (!_full && _shared.isEmpty) return;
    emit(const AgentServerState(supported: true, busy: true));
    final generation = ++_generation;
    _workspace = workspace;
    if (_full) _events = AgentEvents(workspace.changes);
    _control = control || _full;
    _paired = remember || resumePair != null;
    final protocol = AgentProtocol(
      control: _control,
      runCommand: desktop == null
          ? null
          : (command, args) async {
              bool active() => generation == _generation && _endpoint != null;
              if (!active()) return {'error': 'Session ended'};
              if (command == AgentCommand.wait) {
                return await _events!.wait(args);
              }
              final cursor = _events!.cursor;
              final data = await _execute(
                generation,
                command.wire,
                () => desktop(command, args, active),
                target:
                    args['tab'] as String? ??
                    args['node'] as String? ??
                    args['panel'] as String?,
              );
              return {...data, 'cursor': cursor};
            },
      invoke: (tool, alias) => _invoke(generation, tool, alias),
    );
    try {
      final endpoint = await _server.start(
        protocol.handle,
        resume: resumePair,
        remember: remember
            ? (full: _full, control: _control, ids: _shared.values.toList())
            : null,
      );
      if (generation != _generation || isClosed) {
        await _server.stop();
        return;
      }
      _endpoint = endpoint;
      _publish();
    } on Object {
      if (generation != _generation || isClosed) return;
      _reset();
      emit(
        AgentServerState(
          supported: true,
          failed: true,
          paired: resumePair != null,
        ),
      );
    }
  }

  HttpRequestTabEntity? _lookup(String alias) {
    final id = _full ? alias : _shared[alias];
    final tab = id == null ? null : _workspace?.lookup(id);
    return tab?.config.kind == RequestKind.http ? tab : null;
  }

  Future<AgentJson> _execute(
    int generation,
    String label,
    Future<AgentJson> Function() operation, {
    String? target,
  }) async {
    if (generation != _generation || _endpoint == null) {
      return {'error': 'Access denied'};
    }
    if (_working) return {'error': 'Another tool is running'};
    _working = true;
    _target = target;
    _tick++;
    try {
      _activity.insert(0, label);
      if (_activity.length > 10) _activity.removeLast();
      _publish();
      final result = await operation();
      if (generation != _generation) return {'error': 'Session ended'};
      return result;
    } finally {
      if (generation == _generation) _working = false;
    }
  }

  Future<AgentJson> _invoke(
    int generation,
    AgentTool tool,
    String? alias,
  ) async {
    if (generation != _generation ||
        _endpoint == null ||
        tool.control && !_control) {
      return {'error': 'Access denied'};
    }
    if (_working) return {'error': 'Another tool is running'};
    if (_full && tool == AgentTool.focus && alias != null) {
      if (_workspace!.lookup(alias) == null) {
        return {'error': 'Tab unavailable'};
      }
      return await _execute(generation, tool.wire, () async {
        _workspace!.focus(alias);
        return {'focused': alias};
      }, target: alias);
    }
    if (tool != AgentTool.tabs && _lookup(alias!) == null) {
      return {'error': 'Tab unavailable'};
    }
    return await _execute(
      generation,
      alias == null || _full ? tool.wire : '${tool.wire} · $alias',
      () => _run(generation, _workspace!, tool, alias),
      target: _full ? alias : _shared[alias],
    );
  }

  Future<AgentJson> _run(
    int generation,
    AgentWorkspace workspace,
    AgentTool tool,
    String? alias,
  ) async {
    if (tool == AgentTool.tabs) {
      if (_full) {
        return {
          'control': true,
          'full': true,
          'tabs': [
            for (final t in workspace.httpTabs)
              {
                'tab': t.tabId,
                'active': workspace.activeId == t.tabId,
                'method': agentMethod(t),
                'playground': t.playground != null,
              },
          ],
        };
      }
      return {
        'control': _control,
        'tabs': [
          for (final entry in _shared.entries)
            if (_lookup(entry.key) case final tab?)
              {
                'tab': entry.key,
                'active': workspace.activeId == entry.value,
                'method': agentMethod(tab),
                'playground': tab.playground != null,
              },
        ],
      };
    }
    final tab = _lookup(alias!)!;
    switch (tool) {
      case AgentTool.tabs:
        throw StateError('Expected tab action');
      case AgentTool.diagnose:
        return {...diagnoseTab(tab), 'approval': _decisions[alias] ?? 'none'};
      case AgentTool.history:
        return {
          'responses': [
            for (final e in tab.responseHistory.take(20))
              responseMetrics(e.response),
          ],
        };
      case AgentTool.preflight:
        return {
          'issues': await workspace.preflight(tab, workspace.snapshot(tab)),
        };
      case AgentTool.compare:
        return await workspace.compare(tab);
      case AgentTool.focus:
        workspace.focus(tab.tabId);
        return {'focused': alias};
      case AgentTool.playground:
        if (tab.playground != null || !_full && !_copies.add(alias)) {
          return {'error': 'One playground per source per session'};
        }
        if (_full) return {'tab': workspace.playground(tab.tabId)};
        final key = 'tab-${_shared.length + 1}';
        _shared[key] = workspace.playground(tab.tabId);
        _publish();
        return {'tab': key};
      case AgentTool.send:
        if (tab.isSending ||
            _pending != null ||
            workspace.hasPendingEdit(tab.tabId)) {
          return {'error': 'Busy or awaiting approval'};
        }
        final variables = workspace.snapshot(tab);
        final issues = await workspace.preflight(tab, variables);
        if (generation != _generation ||
            workspace.hasPendingEdit(tab.tabId) ||
            _lookup(alias)?.config != tab.config ||
            workspace.snapshot(tab) != variables) {
          return {'error': 'Request changed'};
        }
        if (issues.isNotEmpty) {
          return {
            'error': 'Resolve preflight issues in Getman',
            'issues': issues,
          };
        }
        if (_full) {
          if (_lookup(alias)?.isSending != false) {
            return {'error': 'Request in progress'};
          }
          final cursor = _events!.cursor;
          workspace.send(tab, variables);
          _decisions[alias] = 'approved';
          return {
            'dispatched': true,
            'cursor': cursor,
            'next': 'Poll getman_diagnose for completion',
          };
        }
        final approval = (alias: alias, serial: ++_serial);
        _pending = approval;
        _review = (
          tab: tab,
          variables: variables,
          expires: DateTime.now().add(const Duration(minutes: 1)),
        );
        _decisions[alias] = _decision = 'pending';
        _timer = Timer(
          const Duration(minutes: 1),
          () => _finish(approval, 'expired'),
        );
        _publish();
        return {
          'approval': 'pending',
          'next': 'Wait for local approval, then use getman_diagnose',
        };
    }
  }

  void deny(AgentApproval approval) => _finish(approval, 'denied');

  void approve(AgentApproval approval) {
    if (_pending != approval) return;
    final review = _review!;
    final tab = _lookup(approval.alias);
    if (!DateTime.now().isBefore(review.expires)) {
      _finish(approval, 'expired');
    } else if (tab == null ||
        tab.isSending ||
        _workspace!.hasPendingEdit(tab.tabId) ||
        tab.config != review.tab.config ||
        tab.executionId != review.tab.executionId ||
        _workspace!.snapshot(tab) != review.variables) {
      _finish(approval, 'changed');
    } else {
      _workspace!.send(tab, review.variables);
      _finish(approval, 'approved');
    }
  }

  void _finish(AgentApproval approval, String decision) {
    if (approval != _pending) return;
    _timer?.cancel();
    _decisions[approval.alias] = _decision = decision;
    _pending = null;
    _review = null;
    _publish();
  }

  void _reset() {
    _generation++;
    unawaited(_events?.close());
    _events = null;
    _timer?.cancel();
    _pending = null;
    _review = null;
    _endpoint = null;
    _workspace = null;
    _working = false;
    _decision = '';
    _shared.clear();
    _activity.clear();
    _target = null;
    _decisions.clear();
    _copies.clear();
  }

  Future<void> stop() async {
    if (!state.running && !state.paired) return;
    final revoke = state.paired;
    _reset();
    emit(const AgentServerState(supported: true, busy: true));
    await _server.stop();
    if (revoke) {
      try {
        await _server.forget();
      } on Object {
        if (!isClosed) {
          emit(
            const AgentServerState(supported: true, failed: true, paired: true),
          );
        }
        return;
      }
    }
    if (!isClosed) emit(const AgentServerState(supported: true));
  }

  @override
  Future<void> close() async {
    _reset();
    await _server.stop();
    return await super.close();
  }
}

/// Read-only dialog values. Keep the pairing secret out of emitted state
/// and diagnostics, and never display a stale approval's request.
extension AgentServerPresentation on AgentServerCubit {
  String connectionToken() => _endpoint?.token ?? '';
  String configuration() => jsonEncode({
    'mcpServers': {
      'getman': {
        'type': 'http',
        'url': state.url,
        'headers': {'Authorization': 'Bearer ${connectionToken()}'},
      },
    },
  });

  String reviewLabel(AgentApproval approval) {
    if (approval != _pending) return '';
    final config = _review!.tab.config;
    return '${config.method} ${config.url}';
  }
}
