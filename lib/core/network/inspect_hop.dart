// Record the actual outgoing hop, respecting OAuth masking.
part of 'package:getman/core/network/network_service.dart';

void _inspect(RequestInspection trace, RequestOptions options, int status) {
  final headers = <String, String>{
    for (final e in options.headers.entries)
      if (e.value != null)
        e.key: trace.oauth && e.key.toLowerCase() == 'authorization'
            ? 'Bearer ***'
            : e.value.toString(),
  };
  final agent = defaultUserAgent();
  if (agent != null) {
    if (!HeaderUtils.hasHeader(headers, 'user-agent')) {
      headers['User-Agent'] = agent;
    }
    if (!HeaderUtils.hasHeader(headers, 'accept-encoding')) {
      headers['Accept-Encoding'] = 'gzip';
    }
    if (!HeaderUtils.hasHeader(headers, 'host')) {
      headers['Host'] = options.uri.replace(userInfo: '').authority;
    }
  }
  final payload = options.data;
  final data = payload is _UploadStream ? payload.original : payload;
  final preview = data is FormData || data is List<int>;
  final text = switch (data) {
    null => '',
    final FormData form => [
      for (final e in form.fields) '${e.key}=${e.value}',
      for (final e in form.files) '${e.key}=@${e.value.filename ?? ''}',
    ].join('\n'),
    final List<int> bytes => '${bytes.length} bytes',
    final Map<String, dynamic> map => Transformer.urlEncodeMap(
      map,
      options.listFormat,
    ),
    _ => data.toString(),
  };
  trace.hops.add((
    method: options.method,
    url: options.uri.removeFragment().toString(),
    status: status,
    headers: headers,
    body: text.length > RequestInspection.limit
        ? text.substring(0, RequestInspection.limit)
        : text,
    previewOnly: preview || text.length > RequestInspection.limit,
  ));
}
