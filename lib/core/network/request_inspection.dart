// A bounded, in-memory trace of the most recent HTTP execution. Generated
// after interceptors, separate from persisted request and response data.
import 'dart:convert';

typedef RequestHop = ({
  String method,
  String url,
  int status,
  Map<String, String> headers,
  String body,
  bool previewOnly,
});

class RequestInspection {
  RequestInspection({this.apiKey = '', this.oauth = false});
  final String apiKey;
  final bool oauth;
  final hops = <RequestHop>[];
  static const int limit = 64 * 1024;

  RequestHop display(int index, Set<String> secrets, {required bool reveal}) {
    final hop = hops[index];
    if (reveal) return hop;
    const mask = '***';
    final sensitive = RegExp(
      'authorization|cookie|token|password|passwd|secret|api[-_]?key|signature'
      r'|credential|^key$|^code$',
      caseSensitive: false,
    );
    bool hidden(String key) =>
        sensitive.hasMatch(key) ||
        (apiKey.isNotEmpty && key.toLowerCase() == apiKey.toLowerCase());
    final known = secrets.where((v) => v.isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final patterns = <String>{
      for (final v in known) ...{
        v,
        Uri.encodeComponent(v),
        Uri.encodeQueryComponent(v),
        jsonEncode(v).substring(1, jsonEncode(v).length - 1),
      },
    };
    String redact(String value) {
      var result = value;
      for (final pattern in patterns) {
        result = result.replaceAll(pattern, mask);
      }
      return result;
    }

    String pairs(String input) => input
        .split('&')
        .map((pair) {
          final i = pair.indexOf('=');
          if (i < 0) return redact(pair);
          final key = pair.substring(0, i);
          try {
            if (hidden(Uri.decodeQueryComponent(key))) return '$key=$mask';
            // Uri.decodeQueryComponent throws this on malformed % escapes.
            // ignore: avoid_catching_errors
          } on ArgumentError {
            return mask;
          } on FormatException {
            return mask;
          }
          return redact(pair);
        })
        .join('&');
    String url(String text) {
      final uri = Uri.tryParse(text);
      if (uri == null) return mask;
      final base = uri
          .replace(userInfo: '')
          .removeFragment()
          .toString()
          .split('?')
          .first;
      return redact(base) + (uri.hasQuery ? '?${pairs(uri.query)}' : '');
    }

    Object? filter(Object? v) {
      if (v is Map<String, dynamic>) {
        return {
          for (final e in v.entries)
            e.key: hidden(e.key) ? mask : filter(e.value),
        };
      }
      if (v is List) return v.map(filter).toList();
      return v;
    }

    String body() {
      if (hop.body.isEmpty) return '';
      if (hop.previewOnly) return mask;
      final text = hop.body;
      if (text.trimLeft().startsWith('{') || text.trimLeft().startsWith('[')) {
        try {
          final data = jsonDecode(text);
          final safe = filter(data);
          return redact(
            jsonEncode(data) == jsonEncode(safe) ? text : jsonEncode(safe),
          );
        } on FormatException {
          return mask;
        }
      }
      if (text.contains('=')) return pairs(text);
      return redact(text);
    }

    return (
      method: hop.method,
      url: url(hop.url),
      status: hop.status,
      headers: {
        for (final e in hop.headers.entries)
          e.key: hidden(e.key) ? mask : redact(e.value),
      },
      body: body(),
      previewOnly: hop.previewOnly,
    );
  }

  static String curl(RequestHop hop) {
    String quote(String s) => "'${s.replaceAll("'", r"'\''")}'";
    return [
      'curl -X ${quote(hop.method)}',
      quote(hop.url),
      for (final e in hop.headers.entries)
        if (!const {
          'content-length',
          'host',
          'transfer-encoding',
        }.contains(e.key.toLowerCase()))
          '-H ${quote('${e.key}: ${e.value}')}',
      if (hop.body.isNotEmpty && !hop.previewOnly)
        '--data-raw ${quote(hop.body)}',
    ].join(' ');
  }
}
