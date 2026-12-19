// Bidirectional Postman v2.1 collection mapper: toJson serializes a
// CollectionNodeEntity subtree to Postman collection JSON (a folder root's
// children become top-level items; a leaf root is wrapped as the single
// item); fromJson deserializes Postman JSON back into a Getman folder tree.
// Backs the collections import/export UI.
//
// Gotchas: collection-/folder-scoped variables mask secret values on export
// (empty value, `type:'secret'`) via _variablesToPostman — never emit the
// real secret. Saved examples (CollectionNodeEntity.examples) are local-only
// and this mapper never reads that field, so they're excluded from export.
// Query-string handling: export composes `url.query` via
// ParamRowComposer.compose over the decoded (params, disabledParams) pair —
// the same interleaving logic the params tab editor uses — then
// re-percent-encodes each row's key/value (matching Postman's own
// still-percent-encoded convention; `{{var}}` tokens pass through intact).
// Reusing the composer keeps parked-param display order correct by
// construction, including when two parked params tie on the same rowIndex.
// Import prefers a structured `url.query` when present (percent-decoded
// before merging back in, else double-encoding results), otherwise keeps the
// raw URL's query as-is.
// Disabled rows (B1) map to Postman's native `disabled: true` both ways:
// export marks parked (composer-interleaved) query rows and disabled header
// entries (key in disabledHeaderKeys) with `disabled: true`; import keeps
// disabled headers in the map + set and turns disabled query entries into
// ParkedParamEntity at their array position (previously they were dropped).
// Producer leniency: leaf values (names, method) are coerced via toString,
// never `as`-cast (a numeric name must not abort the whole file import), and
// disabled flags accept the string forms 'true'/'false' via _truthy.
// Getman-only fidelity rides keys inert to real Postman: the `_getman_kind`
// vendor key round-trips RequestKind (WS/SSE/MCP; absent = http), and
// formdata entries carry Postman-native `contentType` both ways.
// Empty Postman event placeholders (including exec: ['']) are harmless;
// actual script sources, external references and malformed events are rejected
// recursively before any collection nodes are constructed.

import 'dart:convert';

import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/query_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/utils/body_type_utils.dart';
import 'package:getman/core/utils/header_utils.dart';
import 'package:getman/core/utils/param_row_composer.dart';
import 'package:getman/core/utils/request_scripts_json.dart';
import 'package:getman/core/utils/url_query_utils.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:uuid/uuid.dart';

part 'package:getman/core/utils/postman/postman_auth.dart';
part 'package:getman/core/utils/postman/postman_body.dart';
part 'package:getman/core/utils/postman/postman_export.dart';
part 'package:getman/core/utils/postman/postman_import.dart';
part 'package:getman/core/utils/postman/postman_request.dart';
part 'package:getman/core/utils/postman/postman_url.dart';

const _uuid = Uuid();

class PostmanCollectionMapper {
  static const String _schemaV21 =
      'https://schema.getpostman.com/json/collection/v2.1.0/collection.json';

  /// Encodes a Getman collection node as a Postman v2.1 collection JSON string.
  ///
  /// If [rootNode] is a folder, its children become top-level `item` entries.
  /// If [rootNode] is a request leaf, it is wrapped as the single item.
  static String toJson(CollectionNodeEntity rootNode) {
    final items = rootNode.isFolder
        ? rootNode.children.map(_nodeToItem).toList()
        : [_nodeToItem(rootNode)];
    // A leaf root's own description is already carried on its wrapping item
    // (see _nodeToItem) — info.description only applies to a folder root.
    final rootDescription = rootNode.description;
    final collection = <String, dynamic>{
      'info': {
        '_postman_id': _uuid.v4(),
        'name': rootNode.name,
        'schema': _schemaV21,
        '_exporter_id': 'getman',
        if (rootNode.isFolder &&
            rootDescription != null &&
            rootDescription.isNotEmpty)
          'description': rootDescription,
      },
      'item': items,
      if (rootNode.isFolder) ..._folderToPostman(rootNode.folderDefaults),
    };
    if (rootNode.isFolder && rootNode.variables.isNotEmpty) {
      collection['variable'] = _variablesToPostman(
        rootNode.variables,
        rootNode.secretKeys,
      );
    }
    return const JsonEncoder.withIndent('  ').convert(collection);
  }

  /// Decodes a Postman v2.1 collection JSON string into a Getman folder whose
  /// name is the collection's `info.name` and whose children mirror the
  /// Postman `item` tree.
  ///
  /// Throws [FormatException] on invalid JSON or when `info.schema` is missing
  /// or not a v2.1 schema.
  static CollectionNodeEntity fromJson(String source) {
    final dynamic parsed;
    try {
      parsed = jsonDecode(source);
    } on FormatException catch (e) {
      throw FormatException('Invalid JSON: ${e.message}');
    }
    if (parsed is! Map) {
      throw const FormatException('Expected a JSON object at the root.');
    }
    final info = parsed['info'];
    if (info is! Map) {
      throw const FormatException(
        'Missing "info" object — not a Postman collection.',
      );
    }
    final schema = info['schema'];
    if (schema is! String || !schema.contains('v2.1')) {
      throw const FormatException(
        'Unsupported collection schema — expected Postman v2.1.',
      );
    }
    final name = info['name']?.toString() ?? 'Imported Collection';
    _rejectExternalEvents(parsed, name);
    final rawItems = parsed['item'];
    final items = rawItems is List ? rawItems : const <dynamic>[];
    final children = items
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => _itemToNode(m.cast<String, dynamic>()))
        .toList();
    final vars = _variablesFromPostman(parsed['variable']);
    return CollectionNodeEntity(
      id: _uuid.v4(),
      name: name,
      folderDefaults: _folderFromPostman(parsed),
      description: _parseDescription(info['description']),
      children: children,
      variables: vars.variables,
      secretKeys: vars.secretKeys,
    );
  }
}
