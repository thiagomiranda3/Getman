// Local-only operation links. Keep hashes rather than copies of generated
// requests so drift detection doesn't retain old credentials or edited bodies.
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:getman/core/utils/openapi/normalized_api.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

Map<String, String> fieldSignatures(CollectionNodeEntity leaf) {
  final c = leaf.config!;
  final fields = <String, Object?>{
    'name': leaf.name,
    'method': c.method,
    'url': [c.url, c.disabledParams.length],
    'headers': [c.headers, c.disabledHeaderKeys.toList()],
    'auth': c.auth,
    'body': [
      c.bodyType.name,
      c.body,
      c.bodyFilePath,
      c.graphqlVariables,
      for (final f in c.formFields) f.props,
    ],
  };
  return fields.map(
    (k, v) =>
        MapEntry(k, sha256.convert(utf8.encode(jsonEncode(v))).toString()),
  );
}

/// Change the owning collection only. The imported signatures must stay
/// anchored to the spec even if the saved request already has local edits.
Map<String, dynamic> rebaseOperation(String baseline, String root) =>
    jsonDecode(baseline) as Map<String, dynamic>..['root'] = root;

String operationBaseline(
  String root,
  CollectionNodeEntity leaf,
  NormalizedOperation op,
) => jsonEncode({
  'root': root,
  'operationId': op.operationId,
  'route': '${op.method} ${op.path}',
  'parameters': op.parameterSignature,
  'responses': op.responses,
  ...fieldSignatures(leaf),
});
