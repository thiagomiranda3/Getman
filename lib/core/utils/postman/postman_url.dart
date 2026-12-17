// Decode structured URLs, query order and disabled rows.
part of 'package:getman/core/utils/postman/postman_collection_mapper.dart';

String _parseUrl(dynamic url) {
  if (url is String) return url;
  if (url is Map) {
    final raw = url['raw'];
    if (raw is String) return raw;
    final host = url['host'];
    final path = url['path'];
    final hostStr = host is List
        ? host.join('.')
        : (host is String ? host : '');
    final pathStr = path is List
        ? path.join('/')
        : (path is String ? path : '');
    if (hostStr.isEmpty && pathStr.isEmpty) return '';
    final pathPart = pathStr.isNotEmpty ? '/$pathStr' : '';
    if (hostStr.isEmpty) return pathPart;
    // Postman keeps protocol/port separate from host; rebuild a sendable URL
    // (default https) instead of dropping the scheme and producing a
    // schemeless, unsendable string.
    final protocol = url['protocol'];
    final scheme = (protocol is String && protocol.isNotEmpty)
        ? protocol
        : 'https';
    final portRaw = url['port'];
    final port = (portRaw == null || (portRaw is String && portRaw.isEmpty))
        ? ''
        : ':$portRaw';
    return '$scheme://$hostStr$port$pathPart';
  }
  return '';
}

/// Returns null when the Postman payload did not include a structured
/// `url.query` array at all (caller should keep the raw URL's query intact).
/// Enabled entries land in `params` (merged back into the URL); entries
/// marked `disabled: true` land in `parked` carrying their array position
/// as rowIndex, so the params tab re-interleaves them in place.
({List<QueryParamEntity> params, List<ParkedParamEntity> parked})?
_parseQueryList(
  dynamic url,
) {
  if (url is! Map) return null;
  final query = url['query'];
  if (query is! List) return null;
  final params = <QueryParamEntity>[];
  final parked = <ParkedParamEntity>[];
  var display = 0;
  for (final entry in query.whereType<Map<dynamic, dynamic>>()) {
    final key = entry['key'];
    if (key is! String || key.isEmpty) continue;
    final value = entry['value'];
    // Postman's structured entries carry the query as it appears in
    // `url.raw`, i.e. still percent-encoded — decode before handing them to
    // replaceQuery (which encodes), or `hello%20world` arrives as
    // `hello%2520world` and the request sends a literal `%20`.
    final decodedKey = _decodeQueryPart(key);
    final decodedValue = _decodeQueryPart(
      value is String ? value : (value?.toString() ?? ''),
    );
    if (_truthy(entry['disabled'])) {
      parked.add(
        ParkedParamEntity(
          key: decodedKey,
          value: decodedValue,
          rowIndex: display,
        ),
      );
    } else {
      params.add(QueryParamEntity(key: decodedKey, value: decodedValue));
    }
    display++;
  }
  return (params: params, parked: parked);
}

/// Percent-decodes a structured query key/value; malformed sequences (a
/// literal `%` outside an escape) are kept verbatim.
String _decodeQueryPart(String s) {
  try {
    return Uri.decodeComponent(s);
  } on Object catch (_) {
    return s;
  }
}
