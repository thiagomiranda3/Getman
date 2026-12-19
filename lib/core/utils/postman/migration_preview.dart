// Read-only interoperability layer. Never load scripts, plugin data or files
// referenced by the source. The strict Postman import path remains separate.
import 'dart:convert';

import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/query_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/postman/bruno_directory.dart'
    show PostmanFile, postmanFile;
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/core/utils/url_query_utils.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:uuid/uuid.dart';

part 'package:getman/core/utils/postman/postman_v3.dart';

typedef _Object = Map<String, dynamic>;
typedef MigrationPreview = ({
  CollectionNodeEntity root,
  List<EnvironmentEntity> environments,
  List<String> skipped,
});

const _uuid = Uuid();
Never _invalid() => throw const FormatException('Invalid collection data');
_Object _object(Object? v) => v is _Object ? v : _invalid();

MigrationPreview previewPostman(String source) {
  final doc = _object(jsonDecode(source));
  final name = _object(doc['info'])['name']?.toString() ?? 'Postman';
  final skipped = <String>[];
  bool strip(_Object n, String path) {
    final events = n.remove('event');
    if (events == null) return false;
    if (events is! List) _invalid();
    var found = false;
    for (final e in events) {
      final script = _object(e)['script'];
      if (script == null) continue;
      final map = _object(script);
      final src = map['src'];
      if (src != null && src is! String) _invalid();
      final exec = map['exec'];
      if (exec != null && exec is! String && exec is! List) _invalid();
      if (exec is List && exec.any((l) => l is! String)) _invalid();
      if ((src is String && src.isNotEmpty) ||
          (exec is String && exec.trim().isNotEmpty) ||
          (exec is List &&
              exec.cast<String>().any((l) => l.trim().isNotEmpty))) {
        found = true;
      }
    }
    if (found) skipped.add('$path · Postman event');
    return found;
  }

  String? checkAuth(Object? raw, String path, String? parent) {
    if (raw == null) {
      if (parent != null) skipped.add('$path · ↑ $parent');
      return parent;
    }
    final auth = _object(raw);
    final type = auth['type'];
    if (const {'noauth', 'bearer', 'basic', 'apikey'}.contains(type)) {
      return null;
    }
    var detail = 'auth · $type';
    if (type == 'oauth2') {
      final grant = _objects(auth['oauth2'])
          .where((e) => e['key'] == 'grant_type')
          .firstOrNull?['value'];
      if (const {
        'authorization_code',
        'authorization_code_with_pkce',
        'client_credentials',
      }.contains(grant)) {
        return null;
      }
      detail = 'auth · OAuth2 grant_type · ${grant ?? "?"}';
    }
    skipped.add('$path · $detail');
    return detail;
  }

  void walk(_Object n, String path, bool inherited, int depth, String? parent) {
    if (depth > 80) _invalid();
    final own = strip(n, path);
    final request = n['request'];
    final items = n['item'];
    if (items is List) {
      final reason = checkAuth(n['auth'], path, parent);
      final defaults = n['x-getman-defaults'];
      if (defaults is Map && defaults['headers'] is Map) {
        final headers = defaults['headers'] as Map;
        if (headers.keys.any(
          (k) => k.toString().trim().toLowerCase() == 'authorization',
        )) {
          skipped.add('$path · Authorization → AUTH');
          headers.removeWhere(
            (k, _) => k.toString().trim().toLowerCase() == 'authorization',
          );
        }
      }
      if (n['variable'] is List) {
        for (final entry in _objects(n['variable'])) {
          if (_secret(entry)) entry['type'] = 'secret';
        }
      }
      for (final item in items) {
        final child = _object(item);
        walk(
          child,
          '$path / ${child["name"] ?? "?"}',
          inherited || own,
          depth + 1,
          reason,
        );
      }
    } else {
      if (depth == 0 || (request is! Map && request is! String)) _invalid();
      if (request is _Object) strip(request, '$path / request');
      checkAuth(request is Map ? request['auth'] : null, path, parent);
      if (inherited) skipped.add('$path · ↑ Postman event');
    }
  }

  walk(doc, name, false, 0, null);
  return (
    root: PostmanCollectionMapper.fromJson(jsonEncode(doc)),
    environments: <EnvironmentEntity>[],
    skipped: skipped,
  );
}

MigrationPreview previewInsomnia(String source) {
  final doc = loadSpec(source);
  if (doc['type'] != 'collection.insomnia.rest/5.0' ||
      doc['collection'] is! List) {
    _invalid();
  }
  final reader = _Reader();
  final name = doc['name']?.toString() ?? 'Insomnia';
  final environments = doc['environments'];
  if (environments is Map) {
    final baseSecrets = <String>{};
    final base = reader.vars(environments['data'], name, secrets: baseSecrets);
    if (base.isNotEmpty) {
      reader.environment(
        environments['name']?.toString() ?? name,
        base,
        baseSecrets,
      );
    }
    for (final sub in _objects(environments['subEnvironments'])) {
      final label = sub['name']?.toString() ?? name;
      final secrets = {...baseSecrets};
      reader.environment(label, {
        ...base,
        ...reader.vars(sub['data'], label, secrets: secrets),
      }, secrets);
    }
  } else if (environments != null) {
    reader.skip(name, 'environments');
  }
  return reader.finish(reader.folder(doc, name, name, 0));
}

Iterable<_Object> _objects(Object? entries) sync* {
  if (entries == null) return;
  if (entries is! List) _invalid();
  for (final entry in entries) {
    yield _object(entry);
  }
}

/// Relative paths come from a bounded scan, never YAML-supplied paths.
MigrationPreview previewBruno(Map<String, String> files) {
  final reader = _Reader();
  final root = <String, dynamic>{'children': <dynamic>[]};
  final folders = {'': root};
  _Object folderAt(String path) {
    if (folders[path] case final data?) return data;
    final split = path.lastIndexOf('/');
    final folder = <String, dynamic>{
      'name': path.substring(split + 1),
      'children': <dynamic>[],
    };
    final parent = folderAt(split < 0 ? '' : path.substring(0, split));
    (parent['children'] as List).add(folder);
    return folders[path] = folder;
  }

  for (final file in files.keys.toList()..sort()) {
    if (file.endsWith('.bru')) {
      reader.skip(file, '.bru');
      continue;
    }
    final path = file.split('/');
    if (path.length > 64) _invalid();
    final base = path.removeLast();
    if (!base.endsWith('.yml') && !base.endsWith('.yaml')) continue;
    final doc = loadSpec(files[file]!);
    if (path.firstOrNull == 'environments') {
      final label = doc['name']?.toString() ?? base;
      final secrets = <String>{};
      reader.environment(
        label,
        reader.vars(doc['variables'] ?? doc['vars'], label, secrets: secrets),
        secrets,
      );
      continue;
    }
    final dir = folderAt(path.join('/'));
    if (base == 'opencollection.yml' ||
        base == 'opencollection.yaml' ||
        base == 'folder.yml' ||
        base == 'folder.yaml') {
      final version = doc['opencollection'];
      if (version != null &&
          !RegExp(r'^0\.1(?:\.0)?$').hasMatch(version.toString())) {
        reader.skip(file, 'OpenCollection $version');
        return reader.finish(
          const CollectionNodeEntity(id: '', name: 'OpenCollection'),
        );
      }
      final bundled = doc['items'];
      if (bundled is List) (dir['children'] as List).addAll(bundled);
      for (final key in doc.keys.where((k) => k != 'children')) {
        dir[key] = doc[key];
      }
    } else if (doc['http'] is Map) {
      (dir['children'] as List).add(doc);
    } else {
      reader.skip(file, 'HTTP');
    }
  }
  if (root['opencollection'] == null) {
    reader.skip('opencollection.yml', 'version ?');
  }
  num order(dynamic item) {
    final info = _object(item)['info'];
    return info is Map && info['seq'] is num
        ? info['seq'] as num
        : double.infinity;
  }

  for (final folder in folders.values) {
    final items = folder['children'] as List;
    final sorted = items.indexed.toList()
      ..sort((a, b) {
        final diff = order(a.$2).compareTo(order(b.$2));
        return diff != 0 ? diff : a.$1.compareTo(b.$1);
      });
    folder['children'] = sorted.map((e) => e.$2).toList();
  }
  final title = reader.nameOf(root, 'Bruno');
  return reader.finish(reader.folder(root, title, title, 0));
}

bool _secret(Map<dynamic, dynamic> entry) =>
    entry['secret']?.toString() == 'true' || entry['type'] == 'secret';

class _Reader {
  final skipped = <String>[];
  final environments = <EnvironmentEntity>[];
  void skip(String path, String feature) => skipped.add('$path · $feature');
  void environment(
    String name,
    Map<String, String> variables,
    Set<String> marked,
  ) {
    environments.add(
      EnvironmentEntity(
        name: name,
        variables: variables,
        secretKeys: {..._secretKeys(variables), ...marked},
      ),
    );
  }

  Set<String> _secretKeys(Map<String, String> vars) => vars.keys
      .where(
        (k) => RegExp(
          'password|token|secret|key',
          caseSensitive: false,
        ).hasMatch(k),
      )
      .toSet();
  MigrationPreview finish(CollectionNodeEntity root) =>
      (root: root, environments: environments, skipped: skipped);
  String nameOf(_Object node, String fallback) {
    final info = node['info'];
    return ((info is Map ? info['name'] : null) ?? node['name'] ?? fallback)
        .toString();
  }

  String value(Object? input, String path) {
    final raw = input?.toString() ?? '';
    if (raw.contains('{%') || raw.contains(r'{{$') || raw.contains(r'{{ $')) {
      skip(path, 'template');
      return '';
    }
    return raw.replaceAllMapped(
      RegExp(r'\{\{\s*_\.(\w+)\s*\}\}'),
      (m) => '{{${m[1]}}}',
    );
  }

  Map<String, String> vars(Object? data, String path, {Set<String>? secrets}) {
    final result = <String, String>{};
    if (data is Map) {
      for (final e in data.entries) {
        final field = e.value;
        if (secrets != null && field is Map && _secret(field)) {
          final key = e.key.toString();
          secrets.add(key);
          result[key] = value(field['value'], path);
          continue;
        }
        if (e.value is List || e.value is Map) {
          skip(path, 'variables · ${e.key}');
          continue;
        }
        result[e.key.toString()] = value(e.value, path);
      }
    } else {
      for (final entry in _objects(data)) {
        if (entry['disabled'] == true || entry['enabled'] == false) continue;
        final key = entry['name'] ?? entry['key'];
        if (key != null) {
          result[key.toString()] = value(entry['value'], path);
          if (_secret(entry)) secrets?.add(key.toString());
        }
      }
    }
    return result;
  }

  Map<String, String> auth(Object? a, String path, {bool folder = false}) {
    final type = a is Map ? a['type'] : a;
    if (a == null || type == 'inherit') {
      return folder ? {} : {'type': 'inherit'};
    }
    if (type == 'none' ||
        type == 'noauth' ||
        (a is Map && a['disabled'] == true)) {
      return folder ? {'type': 'noauth'} : {};
    }
    if (a is Map) {
      String get(String field) => value(a[field], path);
      switch (type) {
        case 'bearer':
          return {'type': 'bearer', 'token': get('token')};
        case 'basic':
          return {
            'type': 'basic',
            'username': get('username'),
            'password': get('password'),
          };
        case 'apikey':
        case 'api-key':
          return {
            'type': 'apikey',
            'key': get('key'),
            'value': get('value'),
            'addTo': get('placement') == 'query' || get('addTo') == 'query'
                ? 'query'
                : 'header',
          };
      }
    }
    skip(path, 'auth');
    return folder ? {'type': 'noauth'} : {};
  }

  void unsupported(_Object data, String path) {
    for (final key in [
      'runtime',
      'scripts',
      'plugins',
      'pluginData',
      'preRequestScript',
      'afterResponseScript',
      'tests',
    ]) {
      final v = data[key];
      if (v != null &&
          v != '' &&
          !(v is Map && v.isEmpty) &&
          !(v is List && v.isEmpty)) {
        skip(path, key);
      }
    }
  }

  CollectionNodeEntity folder(
    _Object data,
    String name,
    String path,
    int depth,
  ) {
    if (depth > 80) _invalid();
    unsupported(data, path);
    final children = <CollectionNodeEntity>[];
    for (final child in _objects(
      data['children'] ?? data['collection'] ?? data['items'],
    )) {
      final label = nameOf(child, '?');
      final location = '$path / $label';
      if (child['children'] is List || child['items'] is List) {
        children.add(folder(child, label, location, depth + 1));
      } else {
        final request = leaf(child, label, location);
        if (request != null) children.add(request);
      }
    }
    final defaults = data['request'] is _Object
        ? _object(data['request'])
        : data;
    final secrets = <String>{};
    final variables = vars(
      defaults['variables'] ??
          defaults['vars'] ??
          data['vars'] ??
          data['environment'],
      path,
      secrets: secrets,
    );
    final headers = vars(defaults['headers'], path)
      ..removeWhere((key, _) {
        if (key.trim().toLowerCase() != 'authorization') return false;
        skip(path, 'Authorization → AUTH');
        return true;
      });
    return CollectionNodeEntity(
      id: _uuid.v4(),
      name: name,
      children: children,
      description: data['description']?.toString(),
      variables: variables,
      secretKeys: {..._secretKeys(variables), ...secrets},
      folderDefaults: FolderDefaults(
        headers: headers,
        auth: auth(
          defaults['auth'] ?? defaults['authentication'],
          path,
          folder: true,
        ),
      ),
    );
  }

  CollectionNodeEntity? leaf(_Object data, String name, String path) {
    unsupported(data, path);
    final req = data['http'] == null ? data : _object(data['http']);
    final method = req['method']?.toString().toUpperCase() ?? '';
    var url = value(req['url'], path);
    if (!HttpMethods.all.contains(method) || url.isEmpty) {
      skip(path, 'HTTP');
      return null;
    }
    final query = UrlQueryUtils.parseQuery(url).toList();
    for (final row in _objects(req['parameters'] ?? req['params'])) {
      if (row['disabled'] == true || row['enabled'] == false) continue;
      final key = row['name']?.toString() ?? '';
      final v = value(row['value'], path);
      if (row['type'] == 'path') {
        url = url.replaceAll(
          ':$key',
          Uri.encodeComponent(v).replaceAll('%7B', '{').replaceAll('%7D', '}'),
        );
      } else if (!query.any((q) => q.key == key && q.value == v)) {
        query.add(QueryParamEntity(key: key, value: v));
      }
    }
    if (query.isNotEmpty) url = UrlQueryUtils.replaceQuery(url, query);
    final headers = vars(req['headers'], path);
    final body = req['body'];
    var text = '';
    if (body is Map && body.isNotEmpty) {
      final raw = body['text'] ?? body['data'];
      if (raw is String && !{'file', 'binary'}.contains(body['type'])) {
        text = value(raw, path);
        final mime =
            body['mimeType'] ??
            const {
              'json': 'application/json',
              'xml': 'application/xml',
              'text': 'text/plain',
            }[body['type']];
        if (mime != null &&
            !headers.keys.any((k) => k.toLowerCase() == 'content-type')) {
          headers['Content-Type'] = mime.toString();
        }
      } else {
        skip(path, 'body');
      }
    }
    return CollectionNodeEntity(
      id: _uuid.v4(),
      name: name,
      isFolder: false,
      description: data['description']?.toString(),
      config: HttpRequestConfigEntity(
        id: _uuid.v4(),
        method: method,
        url: url,
        headers: headers,
        body: text,
        bodyType: text.isEmpty ? BodyType.none : BodyType.raw,
        auth: auth(req['authentication'] ?? req['auth'], path),
      ),
    );
  }
}
