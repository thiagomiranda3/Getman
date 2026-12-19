// A deliberately bounded OpenAPI JSON subset. Unsupported schema keywords,
// external refs and cycles must never turn a partial check into a pass.
import 'dart:convert';

import 'package:getman/core/utils/openapi/ref_resolver.dart';

typedef ContractReport = ({List<String> issues, List<String> unchecked});
typedef ContractInput = ({
  String baseline,
  int status,
  String media,
  String body,
});

Map<String, Object?> responseSchemas(Object? responses, RefResolver refs) {
  if (responses is! Map) return {};
  final result = <String, Object?>{};
  for (final entry in responses.entries) {
    final raw = entry.value;
    if (raw is! Map) continue;
    final response = refs.resolve(Map<String, dynamic>.from(raw));
    final content = response['content'];
    final media = <String, Object?>{};
    void save(String type, Object? schema) {
      if (schema is Map) media[type.toLowerCase()] = refs.deepResolve(schema);
    }

    if (content is Map) {
      for (final e in content.entries) {
        if (e.value is Map) save(e.key.toString(), (e.value as Map)['schema']);
      }
    } else {
      save('application/json', response['schema']);
    }
    result[entry.key.toString()] = media;
  }
  return result;
}

ContractReport checkContract(ContractInput input) {
  var issues = <String>[];
  var unknown = <String>{};
  final spec = jsonDecode(input.baseline) as Map;
  final responses = spec['responses'] as Map;
  final media = input.media.split(';').first.trim().toLowerCase();
  final status = input.status.toString();
  final variants =
      responses[status] ?? responses['${status[0]}XX'] ?? responses['default'];
  final schema = variants is Map
      ? variants[media] ?? variants['application/*'] ?? variants['*/*']
      : null;
  if (schema is! Map ||
      !(media == 'application/json' || media.endsWith('+json'))) {
    return (issues: issues, unchecked: ['$status · $media']);
  }
  if (input.body.length > 4 * 1024 * 1024) {
    return (issues: issues, unchecked: ['JSON > 4 MiB']);
  }
  String kind(Object? value) => switch (value) {
    String() => 'string',
    bool() => 'boolean',
    int() => 'integer',
    num() => 'number',
    List() => 'array',
    Map() => 'object',
    _ => 'null',
  };
  var budget = 30000;
  void visit(Object? value, Object? rule, String path, int depth) {
    if (--budget < 0 || depth > 64 || issues.length + unknown.length > 99) {
      unknown.add('…');
      return;
    }
    if (rule is! Map || rule.isEmpty) {
      unknown.add(path);
      return;
    }
    for (final key in rule.keys) {
      if (!const {
        'description',
        'title',
        'example',
        'examples',
        'default',
        'type',
        'nullable',
        'required',
        'properties',
        'items',
        'additionalProperties',
        'enum',
        'allOf',
        'oneOf',
        'anyOf',
      }.contains(key)) {
        unknown.add('$path · $key');
      }
    }
    // Branch reports are isolated. Depth and work limits are shared.
    // A definite error dominates an unsupported keyword in that branch.
    void composition() {
      for (final key in const ['allOf', 'anyOf', 'oneOf']) {
        if (!rule.containsKey(key)) continue;
        final branches = rule[key];
        if (branches is! List || branches.isEmpty) {
          unknown.add('$path · $key');
          continue;
        }
        if (key == 'allOf') {
          for (final branch in branches) {
            visit(value, branch, path, depth + 1);
            if (budget < 0 || issues.length + unknown.length > 99) {
              unknown.add('$path · $key');
              break;
            }
          }
          continue;
        }
        var matches = 0;
        var incomplete = false;
        for (final branch in branches) {
          final savedIssues = issues;
          final savedUnknown = unknown;
          issues = <String>[];
          unknown = <String>{};
          visit(value, branch, path, depth + 1);
          if (issues.isEmpty) {
            if (unknown.isEmpty) {
              matches++;
            } else {
              incomplete = true;
            }
          }
          issues = savedIssues;
          unknown = savedUnknown;
          if (budget < 0) incomplete = true;
          if (budget < 0 || matches > 1 || (key == 'anyOf' && matches == 1)) {
            break;
          }
        }
        if (key == 'anyOf' && matches > 0) continue;
        if (key == 'oneOf' && matches > 1) {
          issues.add('$path · oneOf (≥ 2)');
        } else if (incomplete) {
          unknown.add('$path · $key');
        } else if (matches == 0) {
          issues.add('$path · $key (0)');
        }
      }
    }

    composition();
    final type = rule['type'];
    final actual = kind(value);
    if (value == null && rule['nullable'] == true) return;
    if (type != null) {
      final expected = type is List ? type : [type];
      if (!expected.contains(actual) &&
          !(actual == 'integer' && expected.contains('number'))) {
        issues.add('$path · $type ≠ $actual');
        return;
      }
    }
    final choices = rule['enum'];
    if (choices is List && !choices.contains(value)) {
      issues.add('$path · enum ≠ $actual');
    }
    if (value is Map) {
      final required = rule['required'];
      if (required is List) {
        for (final k in required) {
          if (!value.containsKey(k)) issues.add('$path.$k · required ≠ ∅');
          if (issues.length > 99) break;
        }
      }
      final props = rule['properties'];
      final extra = rule['additionalProperties'];
      if (props is! Map && extra != false && extra is! Map) return;
      for (final e in value.entries) {
        if (--budget < 0 || issues.length + unknown.length > 99) {
          unknown.add('…');
          break;
        }
        final field = '$path.${e.key}';
        if (props is Map && props.containsKey(e.key)) {
          visit(e.value, props[e.key], field, depth + 1);
        } else if (extra == false) {
          issues.add('$field · ∅ ≠ ${kind(e.value)}');
        } else if (extra is Map) {
          visit(e.value, extra, field, depth + 1);
        }
      }
    }
    if (value is List && rule.containsKey('items')) {
      for (final (i, v) in value.indexed) {
        visit(v, rule['items'], '$path[$i]', depth + 1);
        if (budget <= 0 || issues.length + unknown.length > 99) {
          unknown.add('…');
          break;
        }
      }
    }
  }

  try {
    visit(jsonDecode(input.body), schema, r'$', 0);
  } on FormatException {
    issues.add(r'$ · JSON ≠ text');
  }
  return (issues: issues, unchecked: unknown.toList());
}
