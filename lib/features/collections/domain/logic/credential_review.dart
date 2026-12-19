// Examine structured auth, headers, query rows and text form fields.
// Findings contain names only. Preserve wire values by moving the
// entire field (including a Bearer prefix) into its nearest folder.
import 'package:getman/core/utils/url_query_utils.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

typedef CredentialFinding = ({String id, String path, String field});

class CredentialReview {
  const new _();

  static final _sensitive = RegExp(
    '^(authorization|proxy-authorization|cookie|set-cookie|'
    '(?:x-)?(?:api[-_]?key|auth[-_]?token|access[-_]?token|'
    r'client[-_]?secret|refresh[-_]?token|token|password))$',
    caseSensitive: false,
  );
  static final _reference = RegExp(
    r'^(?:(?:Bearer|Basic|Token)\s+)?\{\{[^{}]+\}\}$',
    caseSensitive: false,
  );

  static bool sensitiveHeader(String name, String value) =>
      _sensitive.hasMatch(name.trim()) &&
      value.trim().isNotEmpty &&
      !_reference.hasMatch(value.trim());

  static Iterable<(bool, String)> _fields(CollectionNodeEntity node) sync* {
    final auth = node.config?.auth ?? node.folderDefaults.auth;
    final headers = node.config?.headers ?? node.folderDefaults.headers;
    bool literal(String text) =>
        text.trim().isNotEmpty && !_reference.hasMatch(text.trim());
    for (final e in auth.entries) {
      if (const {
            'token',
            'password',
            'value',
            'clientSecret',
            'client_secret',
            'accessToken',
            'refreshToken',
          }.contains(e.key) &&
          literal(e.value)) {
        yield (true, e.key);
      }
    }
    for (final e in headers.entries) {
      if (sensitiveHeader(e.key, e.value)) {
        yield (false, e.key);
      }
    }
  }

  static Iterable<CredentialFinding> scan(
    Iterable<CollectionNodeEntity> nodes, [
    String parent = '',
  ]) sync* {
    for (final n in nodes) {
      // Request names can be derived from the entire URL.
      final name = n.name.split('?').first;
      final path = parent.isEmpty ? name : '$parent / $name';
      for (final (auth, key) in _fields(n)) {
        yield (
          id: n.id,
          path: path,
          field: auth ? 'auth.$key' : 'headers.$key',
        );
      }
      final config = n.config;
      if (config != null) {
        for (final (index, row) in config.params.indexed) {
          if (sensitiveHeader(row.key, row.value)) {
            yield (
              id: n.id,
              path: path,
              field: 'query[${index + 1}].${row.key}',
            );
          }
        }
        for (final (index, row) in config.disabledParams.indexed) {
          if (sensitiveHeader(row.key, row.value)) {
            yield (
              id: n.id,
              path: path,
              field: 'disabledParams[${index + 1}].${row.key}',
            );
          }
        }
        for (final (index, row) in config.formFields.indexed) {
          if (!row.isFile && sensitiveHeader(row.name, row.value)) {
            yield (
              id: n.id,
              path: path,
              field: 'form[${index + 1}].${row.name}',
            );
          }
        }
      }
      yield* scan(n.children, path);
    }
  }

  static List<CollectionNodeEntity> move(
    List<CollectionNodeEntity> roots,
    Set<String> ids,
    String prefix,
  ) {
    final used = <String>{};
    void index(CollectionNodeEntity n) {
      used.addAll(n.variables.keys);
      n.children.forEach(index);
    }

    roots.forEach(index);
    var serial = 0;
    CollectionNodeEntity visit(
      CollectionNodeEntity n,
      Map<String, String>? parent,
    ) {
      final secrets = n.isFolder ? <String, String>{} : parent;
      var result = n;
      if (secrets != null && ids.contains(n.id)) {
        final auth = {...n.config?.auth ?? n.folderDefaults.auth};
        final headers = {...n.config?.headers ?? n.folderDefaults.headers};
        String protect(String value) {
          String name;
          do {
            name = 'GETMAN_${prefix}_${++serial}';
          } while (!used.add(name));
          secrets[name] = value;
          return '{{$name}}';
        }

        String protectRow(String key, String value) =>
            sensitiveHeader(key, value) ? protect(value) : value;
        for (final (isAuth, key) in _fields(n)) {
          final fields = isAuth ? auth : headers;
          fields[key] = protect(fields[key]!);
        }
        final config = n.config;
        result = n.isFolder
            ? n.copyWith(
                folderDefaults: n.folderDefaults.copyWith(
                  auth: auth,
                  headers: headers,
                ),
              )
            : n.copyWith(
                config: config?.copyWith(
                  auth: auth,
                  headers: headers,
                  url: UrlQueryUtils.mapValues(config.url, protectRow),
                  disabledParams: [
                    for (final row in config.disabledParams)
                      row.copyWith(value: protectRow(row.key, row.value)),
                  ],
                  formFields: [
                    for (final row in config.formFields)
                      if (row.isFile)
                        row
                      else
                        row.copyWith(value: protectRow(row.name, row.value)),
                  ],
                ),
              );
      }
      if (!n.isFolder) return result;
      final children = [for (final child in n.children) visit(child, secrets)];
      return result.copyWith(
        children: children,
        variables: {...n.variables, ...secrets!},
        secretKeys: {...n.secretKeys, ...secrets.keys},
      );
    }

    return [for (final root in roots) visit(root, null)];
  }
}
