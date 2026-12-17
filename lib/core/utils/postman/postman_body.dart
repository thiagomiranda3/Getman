// Translate raw, structured and multipart bodies in both directions.
part of 'package:getman/core/utils/postman/postman_collection_mapper.dart';

/// Maps the request's body type to a Postman `body` block. Returns null when
/// there's nothing to emit (no body / empty raw / empty file path). Form rows
/// with an empty key are skipped, matching the send pipeline and the import
/// side (which skips empty keys too).
Map<String, dynamic>? _configToBody(HttpRequestConfigEntity config) {
  switch (config.bodyType) {
    case BodyType.none:
      return null;
    case BodyType.raw:
      if (config.body.isEmpty) return null;
      final isJson = config.headers.entries.any(
        (e) =>
            e.key.toLowerCase() == 'content-type' &&
            e.value.toLowerCase().contains('json'),
      );
      return {
        'mode': 'raw',
        'raw': config.body,
        if (isJson)
          'options': {
            'raw': {'language': 'json'},
          },
      };
    case BodyType.urlencoded:
      return {
        'mode': 'urlencoded',
        'urlencoded': [
          for (final f in config.formFields)
            if (!f.isFile && f.name.isNotEmpty)
              {'key': f.name, 'value': f.value},
        ],
      };
    case BodyType.multipart:
      return {
        'mode': 'formdata',
        'formdata': [
          for (final f in config.formFields)
            if (f.name.isNotEmpty)
              if (f.isFile)
                {
                  'key': f.name,
                  'type': 'file',
                  'src': f.filePath ?? '',
                  // Postman v2.1 supports contentType on formdata natively.
                  if (f.contentType != null) 'contentType': f.contentType,
                }
              else
                {
                  'key': f.name,
                  'type': 'text',
                  'value': f.value,
                  if (f.contentType != null) 'contentType': f.contentType,
                },
        ],
      };
    case BodyType.binary:
      final path = config.bodyFilePath;
      if (path == null || path.isEmpty) return null;
      return {
        'mode': 'file',
        'file': {'src': path},
      };
    case BodyType.graphql:
      return {
        'mode': 'graphql',
        'graphql': {
          'query': config.body,
          'variables': config.graphqlVariables,
        },
      };
  }
}

/// Reconstructs the body fields from a Postman `body` block. Mirrors the
/// export side: raw → raw body; urlencoded/formdata → form rows + body type;
/// file → binary path. Anything unrecognized falls back to an empty raw body.
({
  BodyType bodyType,
  String body,
  String graphqlVariables,
  List<MultipartFieldEntity> formFields,
  String? bodyFilePath,
})
_parseBody(dynamic body) {
  if (body is Map) {
    switch (body['mode']) {
      case 'raw':
        final raw = body['raw'];
        return (
          bodyType: BodyType.raw,
          body: raw is String ? raw : '',
          graphqlVariables: '',
          formFields: const [],
          bodyFilePath: null,
        );
      case 'urlencoded':
        return (
          bodyType: BodyType.urlencoded,
          body: '',
          graphqlVariables: '',
          formFields: _parseFormList(body['urlencoded'], multipart: false),
          bodyFilePath: null,
        );
      case 'formdata':
        return (
          bodyType: BodyType.multipart,
          body: '',
          graphqlVariables: '',
          formFields: _parseFormList(body['formdata'], multipart: true),
          bodyFilePath: null,
        );
      case 'file':
        final file = body['file'];
        final src = file is Map ? file['src'] : null;
        return (
          bodyType: BodyType.binary,
          body: '',
          graphqlVariables: '',
          formFields: const [],
          bodyFilePath: src is String && src.isNotEmpty ? src : null,
        );
      case 'graphql':
        final gql = body['graphql'];
        final query = gql is Map ? gql['query'] : null;
        final vars = gql is Map ? gql['variables'] : null;
        return (
          bodyType: BodyType.graphql,
          body: query is String ? query : '',
          graphqlVariables: vars is String ? vars : '',
          formFields: const [],
          bodyFilePath: null,
        );
    }
  }
  return (
    bodyType: BodyType.raw,
    body: '',
    graphqlVariables: '',
    formFields: const [],
    bodyFilePath: null,
  );
}

/// Parses a Postman `urlencoded` / `formdata` array into form rows. Disabled
/// and empty-key entries are skipped (matching headers/query parsing). For
/// multipart, `type:'file'` rows become file rows carrying `src` as the path.
List<MultipartFieldEntity> _parseFormList(
  dynamic list, {
  required bool multipart,
}) {
  if (list is! List) return const [];
  final result = <MultipartFieldEntity>[];
  for (final entry in list.whereType<Map<dynamic, dynamic>>()) {
    if (_truthy(entry['disabled'])) continue;
    final key = entry['key'];
    if (key is! String || key.isEmpty) continue;
    // Postman v2.1 formdata entries may carry a per-row contentType.
    final rawContentType = entry['contentType']?.toString();
    final contentType = (rawContentType != null && rawContentType.isNotEmpty)
        ? rawContentType
        : null;
    if (multipart && entry['type'] == 'file') {
      final src = entry['src'];
      result.add(
        MultipartFieldEntity(
          name: key,
          isFile: true,
          filePath: src is String ? src : null,
          contentType: contentType,
        ),
      );
    } else {
      final value = entry['value'];
      result.add(
        MultipartFieldEntity(
          name: key,
          value: value is String ? value : (value?.toString() ?? ''),
          contentType: multipart ? contentType : null,
        ),
      );
    }
  }
  return result;
}
