// Encode Postman folders, requests and variables.
part of 'package:getman/core/utils/postman/postman_collection_mapper.dart';

List<Map<String, dynamic>> _variablesToPostman(
  Map<String, String> variables,
  Set<String> secretKeys,
) {
  return [
    for (final e in variables.entries)
      if (secretKeys.contains(e.key))
        {'key': e.key, 'value': '', 'type': 'secret'}
      else
        {'key': e.key, 'value': e.value, 'type': 'default'},
  ];
}

Map<String, dynamic> _folderToPostman(FolderDefaults defaults) {
  final extra = defaults.copyWith(auth: const {});
  return {
    if (defaults.auth.isNotEmpty && defaults.auth['type'] != 'inherit')
      'auth': _authToPostman(AuthConfig.fromMap(defaults.auth)),
    if (!extra.isEmpty) 'x-getman-defaults': extra.toJson(),
  };
}

Map<String, dynamic> _nodeToItem(CollectionNodeEntity node) {
  final description = node.description;
  if (node.isFolder) {
    final item = <String, dynamic>{
      'name': node.name,
      ..._folderToPostman(node.folderDefaults),
      if (description != null && description.isNotEmpty)
        'description': description,
      'item': node.children.map(_nodeToItem).toList(),
    };
    if (node.variables.isNotEmpty) {
      item['variable'] = _variablesToPostman(node.variables, node.secretKeys);
    }
    return item;
  }
  return {
    'name': node.name,
    if (description != null && description.isNotEmpty)
      'description': description,
    'request': _configToRequest(node.config),
  };
}

Map<String, dynamic> _configToRequest(HttpRequestConfigEntity? config) {
  if (config == null) {
    return {
      'method': 'GET',
      'header': <Map<String, dynamic>>[],
      'url': {'raw': ''},
    };
  }
  final headers = config.headers.entries
      .map(
        (e) => {
          'key': e.key,
          'value': e.value,
          'type': 'text',
          if (config.disabledHeaderKeys.contains(e.key)) 'disabled': true,
        },
      )
      .toList();
  final urlObj = <String, dynamic>{'raw': config.url};
  // Emit the structured `query` array so Postman's UI renders rows, in
  // display order — built via the same ParamRowComposer the params tab
  // editor uses to interleave enabled params with parked (disabled) ones,
  // so tied rowIndexes come out in their stable sorted order instead of
  // being re-clamped (and reversed) one insertion at a time. Composer input
  // is decoded plaintext; re-encode each row for Postman's still-percent-
  // encoded url.query convention (encodeComponent keeps {{var}} intact).
  final composedRows = ParamRowComposer.compose(
    params: config.params,
    parked: config.disabledParams,
  );
  final query = [
    for (final row in composedRows)
      <String, dynamic>{
        'key': UrlQueryUtils.encodeComponent(row.key),
        'value': UrlQueryUtils.encodeComponent(row.value),
        if (!row.enabled) 'disabled': true,
      },
  ];
  if (query.isNotEmpty) {
    urlObj['query'] = query;
  }
  final result = <String, dynamic>{
    'method': config.method,
    if (!config.scripts.isEmpty)
      'x-getman-scripts': RequestScriptsJson.toJson(config.scripts),
    'header': headers,
    'url': urlObj,
    // Vendor key (inert to real Postman): round-trips the protocol so a
    // WS/SSE/MCP request doesn't silently come back as HTTP. Absent = http.
    if (config.kind != RequestKind.http) '_getman_kind': config.kind.name,
  };
  final auth = _authToPostman(config.authConfig);
  if (auth != null) result['auth'] = auth;
  final body = _configToBody(config);
  if (body != null) result['body'] = body;
  return result;
}
