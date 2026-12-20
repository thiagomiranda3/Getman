// Pure JSON (de)serialization for the on-disk git-workspace format (request
// leaf / folder / manifest); see the class doc below for what's curated out
// of the request file on purpose (response cache fields, saved examples).

import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/utils/request_scripts_json.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

/// Pure JSON shaping for the on-disk workspace format. The directory layout and
/// I/O live in the data source; this only encodes/decodes individual nodes.
///
/// A request file is a **curated projection** of the entity that deliberately
/// OMITS the response cache fields (responseBody/headers/statusCode/durationMs)
/// — they would leak response data into git and create churny diffs. On read
/// they default to null, exactly like a freshly-imported request.
///
/// Saved examples are likewise OMITTED: they carry captured responses (same
/// leak/churn concern) and are a local convenience, not a git-tracked artifact.
/// `requestFromJson` therefore reconstructs leaves with no examples.
///
/// B1 disabled-row state (`disabledParams`, `disabledHeaderKeys`) IS
/// round-tripped — it is request-shaping user intent, not response cache —
/// with empty values omitted so pre-B1 files do not churn.
class WorkspaceCollectionSerializer {
  new _();

  static const int version = 1;

  static Set<String> _sharedTags(Map<String, dynamic> data) => {
    for (final value
        in ((data['sharedTags'] as List?) ?? const []).cast<String>())
      if (value.trim().isNotEmpty) value.trim().toLowerCase(),
  };

  // ---- request leaf ----

  static Map<String, dynamic> requestToJson(CollectionNodeEntity leaf) {
    final c = leaf.config ?? HttpRequestConfigEntity(id: leaf.id);
    final description = leaf.description;
    return {
      'id': leaf.id,
      'name': leaf.name,
      'isFavorite': leaf.isFavorite,
      if (leaf.sharedTags.isNotEmpty)
        'sharedTags': leaf.sharedTags.toList()..sort(),
      if (description != null && description.isNotEmpty)
        'description': description,
      'request': _configToJson(c),
    };
  }

  static CollectionNodeEntity requestFromJson(Map<String, dynamic> json) {
    final request =
        (json['request'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CollectionNodeEntity(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Request',
      isFolder: false,
      sharedTags: _sharedTags(json),
      isFavorite: json['isFavorite'] == true,
      description: json['description'] as String?,
      config: _configFromJson(request),
    );
  }

  // ---- folder ----

  static Map<String, dynamic> folderToJson(
    CollectionNodeEntity folder,
    List<String> childOrder,
  ) {
    final description = folder.description;
    final json = <String, dynamic>{
      'id': folder.id,
      'name': folder.name,
      if (!folder.folderDefaults.isEmpty)
        'defaults': folder.folderDefaults.toJson(),
      'isFavorite': folder.isFavorite,
      if (folder.sharedTags.isNotEmpty)
        'sharedTags': folder.sharedTags.toList()..sort(),
      if (description != null && description.isNotEmpty)
        'description': description,
      'childOrder': childOrder,
    };
    if (folder.variables.isNotEmpty) {
      // Secret values are masked to empty so secrets never land in git.
      json['variables'] = {
        for (final e in folder.variables.entries)
          e.key: folder.secretKeys.contains(e.key) ? '' : e.value,
      };
      if (folder.secretKeys.isNotEmpty) {
        json['secretKeys'] = folder.secretKeys.toList()..sort();
      }
    }
    return json;
  }

  static CollectionNodeEntity folderFromJson(
    Map<String, dynamic> json,
    List<CollectionNodeEntity> children,
  ) {
    final rawVars = json['variables'];
    final variables = rawVars is Map
        ? rawVars.map((k, v) => MapEntry('$k', v is String ? v : '${v ?? ''}'))
        : const <String, String>{};
    final secretKeys = ((json['secretKeys'] as List?) ?? const [])
        .map((e) => '$e')
        .toSet();
    return CollectionNodeEntity(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Folder',
      isFavorite: json['isFavorite'] == true,
      description: json['description'] as String?,
      children: children,
      sharedTags: _sharedTags(json),
      folderDefaults: FolderDefaults.fromJson(json['defaults']),
      variables: variables,
      secretKeys: secretKeys,
    );
  }

  static List<String> childOrder(Map<String, dynamic> folderJson) =>
      ((folderJson['childOrder'] as List?) ?? const []).cast<String>();

  // ---- workspace manifest ----

  static Map<String, dynamic> manifestToJson(List<String> rootOrder) => {
    'version': version,
    'rootOrder': rootOrder,
  };

  static List<String> rootOrder(Map<String, dynamic> manifest) =>
      ((manifest['rootOrder'] as List?) ?? const []).cast<String>();

  // ---- config (response fields omitted) ----

  static Map<String, dynamic> _configToJson(HttpRequestConfigEntity c) => {
    'id': c.id,
    if (!c.scripts.isEmpty) 'scripts': RequestScriptsJson.toJson(c.scripts),
    'method': c.method,
    'url': c.url,
    // Human-readable name (not the int wire value) — this file lives in git.
    if (c.kind != RequestKind.http) 'kind': c.kind.name,
    'headers': c.headers,
    'body': c.body,
    'bodyType': c.bodyType.wire,
    if (c.graphqlVariables.isNotEmpty) 'graphqlVariables': c.graphqlVariables,
    'auth': c.auth,
    if (c.formFields.isNotEmpty)
      'formFields': [
        for (final f in c.formFields)
          {
            'name': f.name,
            'value': f.value,
            'isFile': f.isFile,
            if (f.filePath != null) 'filePath': f.filePath,
            if (f.contentType != null) 'contentType': f.contentType,
          },
      ],
    if (c.bodyFilePath != null) 'bodyFilePath': c.bodyFilePath,
    // B1 per-row disable state; omitted when empty so pre-B1 request files
    // do not churn. disabledHeaderKeys is sorted for deterministic diffs
    // (same convention as folder secretKeys).
    if (c.disabledParams.isNotEmpty)
      'disabledParams': [
        for (final p in c.disabledParams)
          {'key': p.key, 'value': p.value, 'rowIndex': p.rowIndex},
      ],
    if (c.disabledHeaderKeys.isNotEmpty)
      'disabledHeaderKeys': c.disabledHeaderKeys.toList()..sort(),
  };

  static HttpRequestConfigEntity _configFromJson(Map<String, dynamic> json) {
    return HttpRequestConfigEntity(
      id: (json['id'] as String?) ?? '',
      scripts: RequestScriptsJson.fromJson(json['scripts']),
      method: (json['method'] as String?) ?? 'GET',
      url: (json['url'] as String?) ?? '',
      kind: RequestKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => RequestKind.http,
      ),
      // Eager coercion, never `.cast<String, String>()`: cast() is a LAZY
      // view, so a hand-edited file with a non-string value ({"X-Retry": 3})
      // would sail through read() — and through WorkspaceSyncService.read's
      // malformed-file guard around it — then detonate a TypeError far later
      // (render/send/mirror). Same convention as folderFromJson's variables.
      headers: _stringMap(json['headers']),
      body: (json['body'] as String?) ?? '',
      bodyType: BodyType.fromWire(json['bodyType'] as String?),
      graphqlVariables: (json['graphqlVariables'] as String?) ?? '',
      auth: _stringMap(json['auth']),
      formFields: [
        for (final Map<String, dynamic> m
            in ((json['formFields'] as List?) ?? const [])
                .cast<Map<String, dynamic>>())
          MultipartFieldEntity(
            name: (m['name'] as String?) ?? '',
            value: (m['value'] as String?) ?? '',
            isFile: m['isFile'] == true,
            filePath: m['filePath'] as String?,
            contentType: m['contentType'] as String?,
          ),
      ],
      bodyFilePath: json['bodyFilePath'] as String?,
      disabledParams: [
        for (final Map<String, dynamic> m
            in ((json['disabledParams'] as List?) ?? const [])
                .cast<Map<String, dynamic>>())
          // Coerced like headers/auth above: a hand-edited numeric key/value
          // reads back as its string form instead of failing the whole file.
          ParkedParamEntity(
            key: '${m['key'] ?? ''}',
            value: '${m['value'] ?? ''}',
            rowIndex: (m['rowIndex'] as num?)?.toInt() ?? 0,
          ),
      ],
      disabledHeaderKeys: ((json['disabledHeaderKeys'] as List?) ?? const [])
          .map((e) => '$e')
          .toSet(),
      // response cache fields intentionally not persisted → null on read.
    );
  }

  /// Materializes a JSON map into a real `Map<String, String>`, stringifying
  /// non-string values (`3` → `'3'`, `null` → `''`). Mirrors the coercion
  /// [folderFromJson] applies to `variables`; see the headers/auth comment in
  /// [_configFromJson] for why a lazy `.cast` view is never acceptable here.
  static Map<String, String> _stringMap(Object? raw) => raw is Map
      ? raw.map((k, v) => MapEntry('$k', v is String ? v : '${v ?? ''}'))
      : const <String, String>{};
}
