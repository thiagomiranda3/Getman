// Bridge from session identities to the live editor. No retained BuildContext.
// Compute expensive preflight and structural comparisons off the UI isolate.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/utils/request_variable_resolver.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/mcp/domain/agent_events.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/usecases/compare_baseline.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:uuid/uuid.dart';

class EditorWorkspace implements AgentWorkspace {
  new(BuildContext ctx)
    : _realtime = ctx.read<RealtimeBloc>(),
      _mcp = ctx.read<McpBloc>(),
      _tabs = ctx.read<TabsBloc>(),
      _settings = ctx.read<SettingsBloc>(),
      _environments = ctx.read<EnvironmentsBloc>(),
      _collections = ctx.read<CollectionsBloc>(),
      _journal = ctx.read<RequestJournal>();
  final RealtimeBloc _realtime;
  final McpBloc _mcp;
  final TabsBloc _tabs;
  @override
  Stream<AgentChange> get changes => Stream<AgentChange>.multi((sink) {
    final subscriptions = <StreamSubscription<Object?>>[];
    void add(String event, [String? tab, int? status]) =>
        sink.addSync((event: event, tab: tab, status: status));
    var tabs = _tabs.state;
    var live = _realtime.state;
    var mcp = _mcp.state;
    var env = _settings.state.settings.activeEnvironmentId;
    subscriptions
      ..add(
        _tabs.stream.listen((next) {
          if (tabs.activePanelId != next.activePanelId) add('panel');
          final previous = {
            for (final panel in tabs.panels)
              for (final t in panel.tabs) t.tabId: t,
          };
          for (final panel in next.panels) {
            for (final t in panel.tabs) {
              final old = previous.remove(t.tabId);
              if (old == null) {
                add('opened', t.tabId);
              } else if (old.isSending && !t.isSending) {
                add(
                  'response',
                  t.tabId,
                  identical(old.response, t.response)
                      ? null
                      : t.response?.statusCode,
                );
              } else if (!identical(old.config, t.config) &&
                  old.config != t.config) {
                add('changed', t.tabId);
              }
            }
          }
          for (final id in previous.keys) {
            add('closed', id);
          }
          tabs = next;
        }),
      )
      ..add(
        _realtime.stream.listen((next) {
          for (final entry in next.sessions.entries) {
            final old = live.sessionFor(entry.key);
            final current = entry.value;
            if (old.connected != current.connected) {
              add(current.connected ? 'connected' : 'disconnected', entry.key);
            }
            if (!identical(old.frames, current.frames) &&
                current.frames.isNotEmpty &&
                current.frames.last.direction.name == 'incoming') {
              add('frame', entry.key);
            }
          }
          live = next;
        }),
      )
      ..add(
        _mcp.stream.listen((next) {
          for (final entry in next.sessions.entries) {
            final old = mcp.sessionFor(entry.key);
            final current = entry.value;
            if (old.calling && !current.calling) add('tool', entry.key);
            if (old.status != current.status) {
              if (current.status.name == 'connected') {
                add('connected', entry.key);
              }
              if (current.status.name == 'disconnected') {
                add('disconnected', entry.key);
              }
            }
          }
          mcp = next;
        }),
      )
      ..add(_collections.stream.listen((_) => add('collections')))
      ..add(_environments.stream.listen((_) => add('environment')))
      ..add(
        _settings.stream.listen((s) {
          if (env != s.settings.activeEnvironmentId) {
            env = s.settings.activeEnvironmentId;
            add('environment');
          }
        }),
      );
    sink.onCancel = () async {
      for (final s in subscriptions) {
        await s.cancel();
      }
    };
  });

  final SettingsBloc _settings;
  final EnvironmentsBloc _environments;
  final CollectionsBloc _collections;
  final RequestJournal _journal;

  @override
  HttpRequestTabEntity? lookup(String id) =>
      _tabs.state.panels.expand((p) => p.tabs).byId(id);
  @override
  Iterable<HttpRequestTabEntity> get httpTabs => _tabs.state.panels
      .expand((p) => p.tabs)
      .where((t) => t.config.kind == RequestKind.http);
  @override
  String? get activeId => _tabs.state.activePanel?.activeTabId;
  @override
  ScriptVariableSnapshot snapshot(HttpRequestTabEntity tab) =>
      RequestVariableResolver.snapshotFor(
        environments: _environments.state.environments,
        activeEnvironmentId: _settings.state.settings.activeEnvironmentId,
        collections: _collections.state.collections,
        collectionNodeId: tab.variableNodeId,
      );
  @override
  Future<AgentJson> preflight(
    HttpRequestTabEntity tab,
    ScriptVariableSnapshot variables,
  ) async {
    final issues = await compute(checkRequest, (
      request: variables.folders.apply(tab.config),
      variables: variables.resolved,
    ));
    return {for (final e in issues.entries) e.key.name: e.value.length};
  }

  @override
  Future<AgentJson> compare(HttpRequestTabEntity tab) async {
    final after = tab.response;
    if (after == null || !canSetBaseline(after)) {
      return {'error': 'No comparable response'};
    }
    final before = await _journal.baseline(tab.config.id);
    if (before == null) return {'error': 'No saved baseline'};
    final diff = await compute(compareBaseline, (before: before, after: after));
    return {
      'baselineStatus': before.statusCode,
      'currentStatus': after.statusCode,
      'durationDeltaMs': after.durationMs - before.durationMs,
      'changed': diff.changed,
      'slower': diff.slower,
      'truncated': diff.paths.values.any((v) => v.contains('…')),
      'changes': {
        for (final e in diff.paths.entries)
          e.key.name: e.value.where((p) => p != '…').length,
      },
    };
  }

  @override
  void focus(String id) => _tabs.add(ActivateTab(id));
  @override
  String playground(String id) {
    final created = const Uuid().v4();
    _tabs.add(StartPlayground(id, createdTabId: created));
    return created;
  }

  @override
  bool hasPendingEdit(String id) => pendingRequestEdit(_tabs, id) != null;

  @override
  void send(HttpRequestTabEntity tab, ScriptVariableSnapshot variables) {
    final settings = _settings.state.settings;
    _tabs.add(
      SendRequest(
        tabId: tab.tabId,
        approvedConfig: tab.config,
        variables: variables,
        responseHistoryLimit: settings.responseHistoryLimit,
        saveLargeResponsesInHistory: settings.saveLargeResponsesInHistory,
      ),
    );
  }
}
