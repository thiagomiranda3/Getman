// Detects whether a decoded spec map is OpenAPI 3.x or Swagger 2.0 (by the
// `openapi`/`swagger` version key) and dispatches to the matching normalizer;
// throws FormatException for anything else.

import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/utils/openapi/normalized_api.dart';
import 'package:getman/core/utils/openapi/openapi_v3_normalizer.dart';
import 'package:getman/core/utils/openapi/ref_resolver.dart';
import 'package:getman/core/utils/openapi/spec_helpers.dart';
import 'package:getman/core/utils/openapi/swagger_v2_normalizer.dart';

/// Detects the spec version and dispatches to the matching normalizer.
/// Throws [FormatException] if [spec] is neither OpenAPI 3.x nor Swagger 2.0.
NormalizedApi normalizeSpec(Map<String, dynamic> spec) {
  if (spec['openapi'] is String &&
      (spec['openapi'] as String).startsWith('3')) {
    return normalizeOpenApiV3(spec);
  }
  if (spec['swagger'] is String &&
      (spec['swagger'] as String).startsWith('2')) {
    return normalizeSwaggerV2(spec);
  }
  throw const FormatException(
    'Unrecognized spec — expected an "openapi: 3.x" or "swagger: 2.0" '
    'document.',
  );
}

enum SpecProblem {
  duplicateId,
  missingPointer,
  externalPointer,
  missingParam,
  truncated,
}

typedef SpecDiagnostic = ({
  SpecProblem problem,
  String location,
  String detail,
});

/// Scan from each operation, including its reachable component references.
/// Report each location once. Never open a document named in a reference.
List<SpecDiagnostic> diagnoseSpec(Map<String, dynamic> spec) {
  final findings = <SpecDiagnostic>{};
  final paths = spec['paths'];
  if (paths is! Map) return [];
  final refs = RefResolver(spec);
  final ids = <String, List<String>>{};
  var remaining = kRefResolverNodeBudget;
  for (final pathEntry in paths.entries) {
    final path = pathEntry.key.toString();
    final item = pathEntry.value;
    if (item is! Map) continue;
    final pathRef = item[r'$ref'];
    if (pathRef is String && refs.localTarget(pathRef) == null) {
      findings.add((
        problem: pathRef.startsWith('#/')
            ? SpecProblem.missingPointer
            : SpecProblem.externalPointer,
        location: path,
        detail: pathRef,
      ));
    }
    for (final entry in item.entries) {
      final method = entry.key.toString().toLowerCase();
      if (!HttpMethods.all.contains(method.toUpperCase()) &&
          !const {'head', 'options', 'trace'}.contains(method)) {
        continue;
      }
      final op = entry.value;
      if (op is! Map) continue;
      final label = '${method.toUpperCase()} $path';
      final id = op['operationId'];
      if (id is String && id.isNotEmpty) {
        ids.putIfAbsent(id, () => []).add(label);
      }
      void report(SpecProblem p, String value) {
        findings.add((problem: p, location: label, detail: value));
      }

      final declared = mergedParameters(
        item['parameters'],
        op['parameters'],
        refs,
      ).where((p) => p['in'] == 'path').map((p) => p['name']).toSet();
      for (final m in RegExp(r'\{([^{}]+)\}').allMatches(path)) {
        if (!declared.contains(m[1])) report(SpecProblem.missingParam, m[1]!);
      }
      final visited = <String>{};
      void scan(Object? node, int depth) {
        if (--remaining < 0 || depth > 80) {
          report(SpecProblem.truncated, '…');
          return;
        }
        if (node is Map) {
          final ref = node[r'$ref'];
          if (ref is String && visited.add(ref)) {
            if (!ref.startsWith('#/')) {
              report(SpecProblem.externalPointer, ref);
            } else {
              final target = refs.localTarget(ref);
              if (target == null) {
                report(SpecProblem.missingPointer, ref);
              } else {
                scan(target, depth + 1);
              }
            }
          }
        }
        final values = node is Map
            ? node.values
            : node is List
            ? node
            : const <Object?>[];
        for (final v in values) {
          if (remaining < 0) break;
          scan(v, depth + 1);
        }
      }

      if (remaining >= 0) {
        scan(item['parameters'], 0);
        scan(op, 0);
      }
    }
  }
  for (final e in ids.entries) {
    if (e.value.length > 1) {
      findings.add((
        problem: SpecProblem.duplicateId,
        location: e.value.join(' · '),
        detail: e.key,
      ));
    }
  }
  return findings.toList();
}
