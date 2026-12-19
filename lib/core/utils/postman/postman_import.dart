// Validate the full input before mapping folders and variables.
part of 'package:getman/core/utils/postman/postman_collection_mapper.dart';

// Validate the complete tree before constructing any node. Import callers
// receive a single failure and cannot dispatch a partial collection.
void _rejectExternalEvents(Map<dynamic, dynamic> node, String path) {
  final events = node['event'];
  if (events != null && (events is! List || events.any(_hasExternalScript))) {
    throw FormatException('Postman scripts are not supported: $path');
  }
  final request = node['request'];
  if (request is Map) _rejectExternalEvents(request, '$path/request');
  final items = node['item'];
  if (items is List) {
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is Map) {
        _rejectExternalEvents(
          item,
          '$path/item[$i] (${item['name'] ?? 'Unnamed'})',
        );
      }
    }
  }
}

// Postman exports unused hooks as script.exec: ['']. Inspect the source,
// not the presence of an event, without interpreting or executing JavaScript.
bool _hasExternalScript(dynamic event) {
  if (event is! Map) return true;
  final script = event['script'];
  if (script == null) return false;
  if (script is! Map) return true;
  final src = script['src'];
  if (src != null && src != '') return true;
  final exec = script['exec'];
  if (exec == null) return false;
  if (exec is String) return exec.trim().isNotEmpty;
  if (exec is List) {
    return exec.any((line) => line is! String || line.trim().isNotEmpty);
  }
  return true;
}

/// Postman flag values arrive from third-party exporters as booleans OR as
/// the strings 'true'/'false' — read both shapes, or a disabled row imports
/// as enabled and gets sent.
bool _truthy(dynamic v) => v == true || v == 'true';

({Map<String, String> variables, Set<String> secretKeys}) _variablesFromPostman(
  dynamic raw,
) {
  final variables = <String, String>{};
  final secretKeys = <String>{};
  if (raw is List) {
    for (final entry in raw.whereType<Map<dynamic, dynamic>>()) {
      if (_truthy(entry['disabled'])) continue;
      final key = entry['key'];
      if (key is! String || key.isEmpty) continue;
      final value = entry['value'];
      variables[key] = value is String ? value : (value?.toString() ?? '');
      if (entry['type'] == 'secret') secretKeys.add(key);
    }
  }
  return (variables: variables, secretKeys: secretKeys);
}

FolderDefaults _folderFromPostman(Map<dynamic, dynamic> item) {
  final extra = FolderDefaults.fromJson(item['x-getman-defaults']);
  if (item['auth'] == null) return extra.copyWith(auth: const {});
  final auth = _parseAuth(item['auth']);
  return extra.copyWith(auth: auth.isEmpty ? const {'type': 'noauth'} : auth);
}

CollectionNodeEntity _itemToNode(Map<String, dynamic> item) {
  final name = item['name']?.toString() ?? 'Untitled';
  final nestedItems = item['item'];
  if (nestedItems is List) {
    final children = nestedItems
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => _itemToNode(m.cast<String, dynamic>()))
        .toList();
    final vars = _variablesFromPostman(item['variable']);
    return CollectionNodeEntity(
      id: _uuid.v4(),
      name: name,
      description: _parseDescription(item['description']),
      children: children,
      folderDefaults: _folderFromPostman(item),
      variables: vars.variables,
      secretKeys: vars.secretKeys,
    );
  }
  final request = item['request'];
  // Postman v2.1 also allows the string shorthand `"request": "<url>"`
  // (a bare GET at that URL) — keep the URL instead of importing an empty
  // default config.
  final HttpRequestConfigEntity config;
  if (request is Map) {
    config = _requestToConfig(request.cast<String, dynamic>());
  } else if (request is String) {
    config = HttpRequestConfigEntity(
      id: _uuid.v4(),
      url: request,
      auth: const {'type': 'inherit'},
    );
  } else {
    config = HttpRequestConfigEntity(id: _uuid.v4());
  }
  return CollectionNodeEntity(
    id: _uuid.v4(),
    name: name,
    isFolder: false,
    description:
        _parseDescription(item['description']) ??
        (request is Map ? _parseDescription(request['description']) : null),
    config: config,
  );
}

/// Postman descriptions are either a plain string or `{content, type}`.
String? _parseDescription(dynamic description) {
  if (description is String && description.isNotEmpty) return description;
  if (description is Map) {
    final content = description['content'];
    if (content is String && content.isNotEmpty) return content;
  }
  return null;
}
