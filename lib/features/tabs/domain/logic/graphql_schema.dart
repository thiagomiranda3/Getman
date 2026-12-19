// On-demand GraphQL introspection. Resolve nested list and non-null types
// into documentation, navigation targets and a query with variable arguments.
import 'dart:convert';

typedef GraphField = ({
  String name,
  String type,
  String target,
  String doc,
  Map<String, String> args,
  Set<String> defaults,
});
typedef GraphSchema = ({
  Map<String, String> roots,
  Map<String, List<GraphField>> types,
});
const schemaQuery = '''
query GetmanSchema {
 __schema {
  queryType {name} mutationType {name} subscriptionType {name}
  types { name fields { name description
   args {name defaultValue type {...Ref}}
   type {...Ref}
  } }
 }
}
fragment Ref on __Type { kind name ofType {kind name ofType {kind name ofType {kind name ofType {kind name}}}} }''';

GraphSchema parseSchema(String text) {
  final doc = jsonDecode(text) as Map;
  final schema = (doc['data'] as Map)['__schema'] as Map;
  String render(dynamic t) {
    if (t is! Map) return '?';
    if (t['kind'] == 'NON_NULL') return '${render(t['ofType'])}!';
    if (t['kind'] == 'LIST') return '[${render(t['ofType'])}]';
    return t['name']?.toString() ?? '?';
  }

  final types = <String, List<GraphField>>{};
  for (final type in (schema['types'] as List).cast<Map<String, dynamic>>()) {
    final name = type['name'] as String;
    if (name.startsWith('__') || type['fields'] == null) continue;
    types[name] = [
      for (final f in (type['fields'] as List).cast<Map<String, dynamic>>())
        (
          name: f['name'] as String,
          type: render(f['type']),
          target: render(f['type']).replaceAll(RegExp(r'[\[\]!]'), ''),
          doc: f['description']?.toString() ?? '',
          defaults: {
            for (final a
                in (f['args'] as List? ?? const [])
                    .cast<Map<String, dynamic>>())
              if (a['defaultValue'] != null) a['name'] as String,
          },
          args: {
            for (final a
                in ((f['args'] as List?) ?? const <dynamic>[])
                    .cast<Map<String, dynamic>>())
              a['name'] as String: render(a['type']),
          },
        ),
    ];
  }
  if (types.isEmpty) throw const FormatException();
  return (
    roots: {
      for (final op in ['query', 'mutation', 'subscription'])
        if (schema['${op}Type'] != null)
          (schema['${op}Type'] as Map)['name'] as String: op,
    },
    types: types,
  );
}

String graphOperation(
  String operation,
  List<GraphField> path,
  GraphSchema schema,
) {
  final variables = <String, String>{};
  var result = '';
  for (final f in path.reversed) {
    final params = <String>[];
    for (final e in f.args.entries) {
      var name = e.key;
      while (variables.containsKey(name)) {
        name = '_$name';
      }
      variables[name] = e.value;
      params.add('${e.key}: \$$name');
    }
    final args = params.isEmpty ? '' : '(${params.join(', ')})';
    if (result.isEmpty && schema.types.containsKey(f.target)) {
      result = '__typename';
    }
    result = '${f.name}$args${result.isEmpty ? '' : ' { $result }'}';
  }
  final declaration = variables.entries
      .map((e) => '\$${e.key}: ${e.value}')
      .join(', ');
  return '$operation Getman${declaration.isEmpty ? '' : '($declaration)'} '
      '{\n  $result\n}';
}
