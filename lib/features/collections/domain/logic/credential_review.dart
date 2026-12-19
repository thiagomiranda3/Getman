// Examine structured auth and sensitive headers only. Findings contain field
// names, never values. Replacement preserves literal wire values by moving the
// entire field (including a Bearer prefix) into its nearest folder.
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

typedef CredentialFinding = ({String id, String path, String field});

class CredentialReview {
  const new _();

  static final _sensitive = RegExp(
    '^(authorization|proxy-authorization|cookie|set-cookie|'
    '(?:x-)?(?:api[-_]?key|auth[-_]?token|access[-_]?token|'
    r'client[-_]?secret))$',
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
      final path = parent.isEmpty ? n.name : '$parent / ${n.name}';
      for (final (auth, key) in _fields(n)) {
        yield (
          id: n.id,
          path: path,
          field: auth ? 'auth.$key' : 'headers.$key',
        );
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
        for (final (isAuth, key) in _fields(n)) {
          final fields = isAuth ? auth : headers;
          String name;
          do {
            name = 'GETMAN_${prefix}_${++serial}';
          } while (!used.add(name));
          secrets[name] = fields[key]!;
          fields[key] = '{{$name}}';
        }
        result = n.isFolder
            ? n.copyWith(
                folderDefaults: n.folderDefaults.copyWith(
                  auth: auth,
                  headers: headers,
                ),
              )
            : n.copyWith(
                config: n.config?.copyWith(auth: auth, headers: headers),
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
