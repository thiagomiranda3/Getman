// Postman v3 directory projection. Only definition and request files can
// provide fields. File references, scripts and example resources stay opaque.
part of 'package:getman/core/utils/postman/migration_preview.dart';

/// Paths are relative, with forward slashes, from the bounded directory scan.
/// Reject ambiguous sibling names before assigning a folder's credentials.
MigrationPreview previewPostmanV3(Map<String, String> files) {
  final reader = _Reader();
  final folders = <String, _Object>{};
  final children = <String, List<String>>{};
  final requests = <String, _Object>{};
  final order = <String, num>{};
  final canonical = <String>{};

  String parentOf(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  void claim(String path) {
    if (!canonical.add(path.toLowerCase())) _invalid();
  }

  void folder(String path) {
    if (children.containsKey(path)) return;
    if (path.isNotEmpty) {
      claim(path);
      final parent = parentOf(path);
      folder(parent);
      children[parent]!.add(path);
    }
    children[path] = [];
  }

  folder('');
  for (final path in files.keys.toList()..sort()) {
    final parts = path.split('/');
    if (parts.length > 62 ||
        path.contains(r'\') ||
        parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
      _invalid();
    }
    final type = postmanFile(path);
    final source = files[path]!;
    if (type == PostmanFile.unsupported || source.trim().isEmpty) {
      reader.skipped.add(path);
      continue;
    }
    final doc = loadSpec(source);
    final kind = doc[r'$kind'];
    final isDefinition = type == PostmanFile.definition;
    final target = isDefinition
        ? parentOf(parentOf(path))
        : path.replaceFirst(RegExp(r'\.request\.ya?ml$'), '');
    // The CLI emits $kind: collection for both scopes.
    if (kind != null &&
        !(isDefinition
            ? kind == 'collection' || (target.isNotEmpty && kind == 'folder')
            : kind == 'http-request')) {
      reader.skip(path, kind.toString());
      continue;
    }
    final supported = {
      r'$kind',
      'id',
      'name',
      'description',
      'auth',
      'order',
      if (isDefinition)
        'variables'
      else ...[
        'method',
        'url',
        'headers',
        'queryParams',
        'pathVariables',
        'body',
      ],
    };
    for (final key in doc.keys.where((key) => !supported.contains(key))) {
      reader.skip(path, key);
    }
    if (isDefinition && doc['variables'] is List) {
      for (final row in _objects(doc['variables'])) {
        if (row['source'] != null || row['disabled'] == true) {
          reader.skip(path, 'variables · ${row["key"]}');
        }
      }
    }
    final data = <String, dynamic>{
      'name':
          doc['name'] ?? (target.isEmpty ? 'Postman' : target.split('/').last),
      'description': doc['description'],
      'auth': _postmanAuth(reader, doc['auth'], path),
      'variables': doc['variables'],
      if (!isDefinition) 'headers': doc['headers'],
      'source': path,
    };
    final rank = doc['order'];
    order[target] = rank is num ? rank : double.infinity;
    if (isDefinition) {
      if (folders.containsKey(target)) _invalid();
      folder(target);
      folders[target] = data;
    } else {
      if (target.isEmpty || target.endsWith('/')) _invalid();
      claim(target);
      final parent = parentOf(target);
      folder(parent);
      children[parent]!.add(target);
      requests[target] = {
        ...data,
        'method': doc['method'],
        'url': doc['url'],
        'pathVariables': doc['pathVariables'],
        'queryParams': doc['queryParams'],
        'body': doc['body'],
      };
    }
  }
  CollectionNodeEntity build(String path) {
    final meta = folders[path] ?? <String, dynamic>{};
    final list = children[path]!
      ..sort((a, b) {
        final diff = (order[a] ?? double.infinity).compareTo(
          order[b] ?? double.infinity,
        );
        return diff == 0 ? a.compareTo(b) : diff;
      });
    final name = reader.nameOf(
      meta,
      path.isEmpty ? 'Postman' : path.split('/').last,
    );
    final entity = reader.folder(
      meta,
      name,
      meta['source']?.toString() ?? path,
      0,
    );
    final nodes = <CollectionNodeEntity>[];
    for (final child in list) {
      final data = requests[child];
      if (data == null) {
        nodes.add(build(child));
      } else {
        final leaf = _postmanRequest(reader, data);
        if (leaf != null) nodes.add(leaf);
      }
    }
    return entity.copyWith(children: nodes);
  }

  return reader.finish(build(''));
}

Object? _postmanAuth(_Reader reader, Object? raw, String path) {
  if (raw is! Map) return raw;
  final credentials = reader.vars(raw['credentials'], path);
  return {...credentials, 'type': raw['type'], 'placement': credentials['in']};
}

Iterable<_Object> _rows(Object? data) sync* {
  if (data is Map) {
    for (final e in data.entries) {
      yield {'key': e.key, 'value': e.value};
    }
  } else {
    yield* _objects(data);
  }
}

CollectionNodeEntity? _postmanRequest(_Reader reader, _Object data) {
  final path = data['source'].toString();
  final headers = <String, String>{};
  final disabled = <String>{};
  for (final row in _rows(data['headers'])) {
    final name = row['key'].toString();
    if (headers.containsKey(name)) reader.skip(path, 'headers · $name');
    headers[name] = reader.value(row['value'], path);
    if (row['disabled'] == true) {
      disabled.add(name);
    } else {
      disabled.remove(name);
    }
  }
  final variables = _rows(data['pathVariables']).toList();
  for (final row in variables) {
    if (row['disabled'] == true) {
      reader.skip(path, 'pathVariables · ${row["key"]}');
    }
  }
  final body = data['body'];
  final type = body is Map ? body['type'] : null;
  final content = body is Map ? body['content'] : null;
  final leaf = reader.leaf(
    {
      'description': data['description'],
      'method': data['method'],
      'url': data['url'],
      'auth': data['auth'],
      'headers': headers,
      'parameters': [
        for (final row in variables)
          {...row, 'name': row['key'], 'type': 'path'},
      ],
      if (type != null &&
          !const {'none', 'urlencoded', 'formdata', 'graphql'}.contains(type))
        'body': {
          'type': type,
          if (const {
            'text',
            'json',
            'xml',
            'html',
            'javascript',
          }.contains(type))
            'text': content,
          if (type == 'html') 'mimeType': 'text/html',
          if (type == 'javascript') 'mimeType': 'application/javascript',
        },
    },
    data['name'].toString(),
    path,
  );
  if (leaf == null) return null;
  final config = leaf.config!;
  final query = _postmanQuery(reader, data['queryParams'], path, config.url);
  var next = config.copyWith(
    url: query.url,
    disabledParams: query.parked,
    disabledHeaderKeys: disabled,
  );
  if (type == 'formdata' || type == 'urlencoded') {
    final fields = <MultipartFieldEntity>[];
    for (final row in _rows(content)) {
      if (row['disabled'] == true ||
          row['type'] == 'file' ||
          row.containsKey('src')) {
        reader.skip(path, 'body · ${row["key"]}');
        continue;
      }
      fields.add(
        MultipartFieldEntity(
          name: row['key'].toString(),
          value: reader.value(row['value'], path),
          contentType: row['contentType']?.toString(),
        ),
      );
    }
    next = next.copyWith(
      bodyType: type == 'formdata' ? BodyType.multipart : BodyType.urlencoded,
      formFields: fields,
    );
  } else if (type == 'graphql' && content is Map) {
    if (content['operationName'] != null) {
      reader.skip(path, 'body · operationName');
    }
    next = next.copyWith(
      bodyType: BodyType.graphql,
      body: reader.value(content['query'], path),
      graphqlVariables: reader.value(content['variables'], path),
    );
  }
  return leaf.copyWith(config: next);
}

/// URL and queryParams describe the same rows. Use structured rows where
/// present and preserve URL-only keys, including repeated values.
({String url, List<ParkedParamEntity> parked}) _postmanQuery(
  _Reader reader,
  Object? data,
  String path,
  String url,
) {
  final declared = <String>{};
  final active = <QueryParamEntity>[];
  final parked = <ParkedParamEntity>[];
  for (final (i, row) in _rows(data).indexed) {
    final key = row['key']?.toString() ?? '';
    if (key.isEmpty) {
      reader.skip(path, 'queryParams[$i]');
      continue;
    }
    final value = reader.value(row['value'], path);
    declared.add(key);
    if (row['disabled'] == true) {
      parked.add(ParkedParamEntity(key: key, value: value, rowIndex: i));
    } else {
      active.add(QueryParamEntity(key: key, value: value));
    }
  }
  if (declared.isEmpty) return (url: url, parked: parked);
  final original = UrlQueryUtils.parseQuery(url);
  final expected = active.toSet();
  for (final q in original) {
    if (!declared.contains(q.key)) {
      active.add(q);
    } else if (!expected.contains(q)) {
      reader.skip(path, 'url · ${q.key}');
    }
  }
  return (url: UrlQueryUtils.replaceQuery(url, active), parked: parked);
}
