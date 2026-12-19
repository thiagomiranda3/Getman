// Converts a Swagger 2.0 spec map into a NormalizedApi: builds the single
// `scheme://host/basePath` server from the top-level `schemes`/`host`/
// `basePath` keys, walks every path/method into a NormalizedOperation via
// its `in: query/header/formData/body` parameters (unlike OpenAPI 3.x,
// Swagger 2.0 has no `requestBody` — a `body` param IS the request body, and
// `formData` params combine into one urlencoded/multipart body per
// `consumes`), and maps `securityDefinitions` the same way auth_mapper
// expects.

import 'dart:convert';

import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/utils/openapi/normalized_api.dart';
import 'package:getman/core/utils/openapi/ref_resolver.dart';
import 'package:getman/core/utils/openapi/response_contract.dart';
import 'package:getman/core/utils/openapi/schema_sampler.dart';
import 'package:getman/core/utils/openapi/spec_helpers.dart';

const _httpMethods = [
  'get',
  'post',
  'put',
  'patch',
  'delete',
  'head',
  'options',
];

/// Converts a Swagger 2.0 spec map into a [NormalizedApi].
NormalizedApi normalizeSwaggerV2(Map<String, dynamic> spec) {
  final refs = RefResolver(spec);
  // Leaf fields are producer-controlled: coerce via toString() instead of
  // `as` casts so a type-wrong-but-JSON-valid spec imports what it can
  // rather than throwing TypeError (structural `is` checks stay).
  final title =
      (spec['info'] is Map
          ? (spec['info'] as Map)['title']?.toString()
          : null) ??
      'Imported API';

  final scheme =
      (spec['schemes'] is List && (spec['schemes'] as List).isNotEmpty)
      ? (spec['schemes'] as List).first.toString()
      : 'https';
  final host = spec['host']?.toString() ?? '';
  final basePath = spec['basePath']?.toString() ?? '';
  final servers = host.isEmpty
      ? <NormalizedServer>[]
      : [NormalizedServer(url: '$scheme://$host$basePath')];

  final schemes = _securityDefinitions(spec);
  final globalSecurity = firstSecuritySchemeName(spec['security']);

  final operations = <NormalizedOperation>[];
  final paths = spec['paths'];
  if (paths is Map) {
    for (final pathEntry in paths.entries) {
      final path = pathEntry.key.toString();
      final pathItem = pathEntry.value;
      if (pathItem is! Map) continue;
      for (final method in _httpMethods) {
        final op = pathItem[method];
        if (op is! Map) continue;
        operations.add(
          _operation(
            method: method.toUpperCase(),
            path: path,
            op: Map<String, dynamic>.from(op),
            sharedParameters: pathItem['parameters'],
            refs: refs,
            schemes: schemes,
            globalSecurity: globalSecurity,
          ),
        );
      }
    }
  }
  return NormalizedApi(title: title, servers: servers, operations: operations);
}

NormalizedOperation _operation({
  required String method,
  required String path,
  required Map<String, dynamic> op,
  required dynamic sharedParameters,
  required RefResolver refs,
  required Map<String, NormalizedSecurityScheme> schemes,
  required String? globalSecurity,
}) {
  final warnings = <String>[];
  // Snapshot the resolver's budget state so only the operation that crossed
  // the node budget carries the "too complex" warning (not every later op).
  final budgetWasExhausted = refs.nodeBudgetExhausted;
  final tags = op['tags'];
  final tag = (tags is List && tags.isNotEmpty) ? tags.first.toString() : null;
  final name =
      op['summary']?.toString() ??
      op['operationId']?.toString() ??
      '$method $path';

  final query = <NormalizedParam>[];
  final headers = <NormalizedParam>[];
  final formFields = <MultipartFieldEntity>[];
  NormalizedBody? body;

  for (final param in mergedParameters(
    sharedParameters,
    op['parameters'],
    refs,
  )) {
    final location = param['in']?.toString();
    final pName = param['name']?.toString();
    switch (location) {
      case 'query':
        if (pName != null) {
          query.add(NormalizedParam(name: pName, value: _paramValue(param)));
        }
      case 'header':
        if (pName != null) {
          headers.add(NormalizedParam(name: pName, value: _paramValue(param)));
        }
      case 'formData':
        if (pName != null) {
          formFields.add(
            MultipartFieldEntity(name: pName, isFile: param['type'] == 'file'),
          );
        }
      case 'body':
        final schema = param['schema'];
        if (schema is Map) {
          final resolved = refs.deepResolve(Map<String, dynamic>.from(schema));
          final sample = resolved is Map<String, dynamic>
              ? sampleSchema(resolved)
              : null;
          body = NormalizedBody(
            bodyType: BodyType.raw,
            contentType: 'application/json',
            raw: sample == null
                ? ''
                : const JsonEncoder.withIndent('  ').convert(sample),
          );
        }
      default:
        break; // 'path' stays templated
    }
  }

  if (body == null && formFields.isNotEmpty) {
    final consumes = op['consumes'];
    final isMultipart =
        consumes is List &&
        consumes.any((c) => c.toString().contains('multipart'));
    body = NormalizedBody(
      bodyType: isMultipart ? BodyType.multipart : BodyType.urlencoded,
      formFields: formFields,
    );
  }

  NormalizedSecurityScheme? security;
  if (op.containsKey('security')) {
    final n = firstSecuritySchemeName(op['security']);
    security = n == null ? null : schemes[n];
  } else if (globalSecurity != null) {
    security = schemes[globalSecurity];
  }

  if (!budgetWasExhausted && refs.nodeBudgetExhausted) {
    warnings.add(
      'Spec too complex to fully resolve — some schema examples were '
      'truncated.',
    );
  }

  return NormalizedOperation(
    operationId: op['operationId']?.toString(),
    responses: responseSchemas(op['responses'], refs),
    parameterSignature: parameterSignature(
      mergedParameters(sharedParameters, op['parameters'], refs),
    ),
    method: method,
    path: path,
    name: name,
    tag: tag,
    queryParams: query,
    headerParams: headers,
    body: body,
    security: security,
    warnings: warnings,
  );
}

Map<String, NormalizedSecurityScheme> _securityDefinitions(
  Map<String, dynamic> spec,
) {
  final out = <String, NormalizedSecurityScheme>{};
  final raw = spec['securityDefinitions'];
  if (raw is! Map) return out;
  for (final e in raw.entries) {
    final def = e.value;
    if (def is! Map) continue;
    final type = def['type']?.toString();
    switch (type) {
      case 'basic':
        out[e.key.toString()] = const NormalizedSecurityScheme(
          kind: SecuritySchemeKind.basic,
        );
      case 'apiKey':
        out[e.key.toString()] = NormalizedSecurityScheme(
          kind: def['in'] == 'query'
              ? SecuritySchemeKind.apiKeyQuery
              : SecuritySchemeKind.apiKeyHeader,
          apiKeyName: def['name']?.toString(),
        );
      case 'oauth2':
        out[e.key.toString()] = const NormalizedSecurityScheme(
          kind: SecuritySchemeKind.oauth2,
        );
      default:
        out[e.key.toString()] = const NormalizedSecurityScheme(
          kind: SecuritySchemeKind.unsupported,
        );
    }
  }
  return out;
}

/// Extracts an example value from a Swagger 2.0 non-body parameter, which
/// carries `default` / `enum` / `x-example` directly on the parameter object
/// (unlike OpenAPI 3.x, which nests them under `schema`).
String _paramValue(Map<String, dynamic> param) {
  final explicit = param['x-example'] ?? param['default'];
  if (explicit != null) return explicit.toString();
  final enumValues = param['enum'];
  if (enumValues is List && enumValues.isNotEmpty) {
    return enumValues.first.toString();
  }
  return '';
}
