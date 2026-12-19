// Per-tab in-memory schema indexes loaded only by GraphQL Explorer. Bind
// each to the endpoint, active auth, headers and variables without retaining
// raw credentials. Keep the four most recent loads, never persist schemas.
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/domain/logic/graphql_completion.dart';
import 'package:getman/features/tabs/domain/logic/graphql_schema.dart';

typedef _Entry = ({String scope, GraphIndex index});

class GraphEditorState extends Equatable {
  const new([this._entries = const {}]);
  final Map<String, _Entry> _entries;

  GraphIndex? lookup(String id, String scope) {
    final entry = _entries[id];
    return entry?.scope == scope ? entry?.index : null;
  }

  bool contains(String id) => _entries.containsKey(id);
  @override
  List<Object?> get props => [_entries];
}

class GraphEditorCubit extends Cubit<GraphEditorState> {
  new() : super(const GraphEditorState());

  static String scope(
    HttpRequestConfigEntity config,
    Map<String, String> variables,
  ) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            config.url,
            config.auth,
            config.enabledHeaders,
            variables,
          ]),
        ),
      )
      .toString();

  void loaded(String id, String scope, GraphSchema schema) {
    final entries = {...state._entries}..remove(id);
    entries[id] = (scope: scope, index: GraphIndex(schema));
    if (entries.length > 4) entries.remove(entries.keys.first);
    emit(GraphEditorState(entries));
  }

  void forget(Set<String> ids) {
    if (!ids.any(state.contains)) return;
    emit(
      GraphEditorState(
        {...state._entries}..removeWhere((id, _) => ids.contains(id)),
      ),
    );
  }
}
