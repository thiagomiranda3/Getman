// Converts an OpenAPI 3.x spec map into a NormalizedApi: walks every
// path/method into a NormalizedOperation, resolving `$ref`s via RefResolver,
// merging path-item + operation-level shared parameters, and preferring a
// JSON request body (else urlencoded/multipart form fields, else the first
// declared content type as raw). Body/param examples are synthesized by
// schema_sampler when the spec gives no literal example. Operation- then
// path-item- then global-level `servers` cascades per the OpenAPI spec.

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

/// Converts an OpenAPI 3.x spec map into a [NormalizedApi].
NormalizedApi normalizeOpenApiV3(Map<String, dynamic> spec) {
  final refs = RefResolver(spec);
  // Leaf fields are producer-controlled: coerce via toString() instead of
  // `as` casts so a type-wrong-but-JSON-valid spec imports what it can
  // rather than throwing TypeError (structural `is` checks stay).
  final title =
      (spec['info'] is Map
          ? (spec['info'] as Map)['title']?.toString()
          : null) ??
      'Imported API';

  final servers = _parseServers(spec['servers']);

  final schemes = _securitySchemes(spec, refs);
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
            pathItemServers: pathItem['servers'],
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

/// Parses a raw OpenAPI `servers` array (top-level, path-item, or operation
/// scope — all share the same shape) into [NormalizedServer]s.
List<NormalizedServer> _parseServers(dynamic rawServers) {
  final servers = <NormalizedServer>[];
  if (rawServers is List) {
    for (final s in rawServers.whereType<Map<String, dynamic>>()) {
      final vars = <String, String>{};
      final rawVars = s['variables'];
      if (rawVars is Map) {
        for (final e in rawVars.entries) {
          final def = e.value is Map ? (e.value as Map)['default'] : null;
          vars[e.key.toString()] = def?.toString() ?? '';
        }
      }
      servers.add(
        NormalizedServer(
          url: s['url']?.toString() ?? '',
          description: s['description']?.toString(),
          variables: vars,
        ),
      );
    }
  }
  return servers;
}

NormalizedOperation _operation({
  required String method,
  required String path,
  required Map<String, dynamic> op,
  required dynamic sharedParameters,
  required dynamic pathItemServers,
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
  for (final resolved in mergedParameters(
    sharedParameters,
    op['parameters'],
    refs,
  )) {
    final location = resolved['in']?.toString();
    final pName = resolved['name']?.toString();
    if (pName == null) continue;
    final value = _paramExample(resolved, refs);
    if (location == 'query') {
      query.add(NormalizedParam(name: pName, value: value));
    } else if (location == 'header') {
      headers.add(NormalizedParam(name: pName, value: value));
    }
    // 'path' params stay templated in the path; 'cookie' ignored.
  }

  NormalizedBody? body;
  final requestBody = op['requestBody'];
  if (requestBody is Map) {
    final resolvedBody = refs.resolve(Map<String, dynamic>.from(requestBody));
    final content = resolvedBody['content'];
    if (content is Map) {
      body = _body(content, refs, warnings);
    }
  }

  // Operation-level security overrides global; [] means "no auth".
  NormalizedSecurityScheme? security;
  if (op.containsKey('security')) {
    final opSecName = firstSecuritySchemeName(op['security']);
    security = opSecName == null ? null : schemes[opSecName];
  } else if (globalSecurity != null) {
    security = schemes[globalSecurity];
  }

  // Op-level `servers` overrides path-item-level; global is the fallback
  // (left as null here — callers use the shared global server(s) for that).
  final opServers = _parseServers(op['servers']);
  final effectiveServers = opServers.isNotEmpty
      ? opServers
      : _parseServers(pathItemServers);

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
    server: effectiveServers.isEmpty ? null : effectiveServers.first,
    warnings: warnings,
  );
}

String _paramExample(Map<String, dynamic> param, RefResolver refs) {
  if (param['example'] != null) return param['example'].toString();
  final schema = param['schema'];
  if (schema is Map) {
    final resolved = refs.deepResolve(Map<String, dynamic>.from(schema));
    if (resolved is Map<String, dynamic>) {
      final sample = sampleSchema(resolved);
      if (sample is String) return sample;
      if (sample is num || sample is bool) return sample.toString();
    }
  }
  return '';
}

NormalizedBody? _body(
  Map<dynamic, dynamic> content,
  RefResolver refs,
  List<String> warnings,
) {
  // Prefer JSON.
  String? chosenType;
  if (content.containsKey('application/json')) {
    chosenType = 'application/json';
  } else if (content.containsKey('application/x-www-form-urlencoded')) {
    chosenType = 'application/x-www-form-urlencoded';
  } else if (content.containsKey('multipart/form-data')) {
    chosenType = 'multipart/form-data';
  } else if (content.isNotEmpty) {
    chosenType = content.keys.first.toString();
  }
  if (chosenType == null) return null;

  final media = content[chosenType];
  final schema = media is Map && media['schema'] is Map
      ? refs.deepResolve(Map<String, dynamic>.from(media['schema'] as Map))
      : null;

  if (chosenType == 'application/x-www-form-urlencoded' ||
      chosenType == 'multipart/form-data') {
    final fields = _formFields(schema);
    return NormalizedBody(
      bodyType: chosenType == 'multipart/form-data'
          ? BodyType.multipart
          : BodyType.urlencoded,
      formFields: fields,
    );
  }

  // Raw JSON (or any other single content type treated as raw text).
  final sample = schema is Map<String, dynamic> ? sampleSchema(schema) : null;
  final raw = sample == null
      ? ''
      : const JsonEncoder.withIndent('  ').convert(sample);
  return NormalizedBody(
    bodyType: BodyType.raw,
    raw: raw,
    contentType: chosenType,
  );
}

List<MultipartFieldEntity> _formFields(Object? schema) {
  final out = <MultipartFieldEntity>[];
  if (schema is Map && schema['properties'] is Map) {
    for (final e in (schema['properties'] as Map).entries) {
      final prop = e.value;
      final isFile =
          prop is Map &&
          (prop['format'] == 'binary' || prop['format'] == 'byte');
      out.add(MultipartFieldEntity(name: e.key.toString(), isFile: isFile));
    }
  }
  return out;
}

Map<String, NormalizedSecurityScheme> _securitySchemes(
  Map<String, dynamic> spec,
  RefResolver refs,
) {
  final out = <String, NormalizedSecurityScheme>{};
  final components = spec['components'];
  final raw = components is Map ? components['securitySchemes'] : null;
  if (raw is! Map) return out;
  for (final e in raw.entries) {
    final value = e.value;
    if (value is! Map) continue; // type-wrong scheme entry: skip, don't throw
    final scheme = refs.resolve(Map<String, dynamic>.from(value));
    out[e.key.toString()] = _scheme(scheme);
  }
  return out;
}

NormalizedSecurityScheme _scheme(Map<String, dynamic> scheme) {
  final type = scheme['type']?.toString();
  switch (type) {
    case 'http':
      final s = scheme['scheme']?.toString().toLowerCase();
      if (s == 'bearer') {
        return const NormalizedSecurityScheme(kind: SecuritySchemeKind.bearer);
      }
      if (s == 'basic') {
        return const NormalizedSecurityScheme(kind: SecuritySchemeKind.basic);
      }
      return const NormalizedSecurityScheme(
        kind: SecuritySchemeKind.unsupported,
      );
    case 'apiKey':
      final location = scheme['in']?.toString();
      return NormalizedSecurityScheme(
        kind: location == 'query'
            ? SecuritySchemeKind.apiKeyQuery
            : SecuritySchemeKind.apiKeyHeader,
        apiKeyName: scheme['name']?.toString(),
      );
    case 'oauth2':
    case 'openIdConnect':
      return const NormalizedSecurityScheme(kind: SecuritySchemeKind.oauth2);
    default:
      return const NormalizedSecurityScheme(
        kind: SecuritySchemeKind.unsupported,
      );
  }
}
