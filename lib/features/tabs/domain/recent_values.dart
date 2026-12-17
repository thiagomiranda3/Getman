// Recent literal inputs come only from local history. Restrict to familiar
// non-credential fields and the same endpoint, never store a second copy.
import 'package:getman/core/domain/entities/request_config_entity.dart';

class RecentValues {
  static const _params = {
    'page',
    'pagesize',
    'page_size',
    'per_page',
    'size',
    'limit',
    'offset',
    'sort',
    'sortby',
    'order',
    'orderby',
    'direction',
    'locale',
    'lang',
    'language',
    'format',
    'status',
    'fields',
    'include',
    'expand',
    'version',
    'type',
    'category',
  };
  static const _headers = {
    'accept',
    'accept-language',
    'content-type',
    'cache-control',
    'accept-encoding',
  };

  static bool supports(String key, {required bool header}) =>
      (header ? _headers : _params).contains(key.trim().toLowerCase());

  static List<String> lookup({
    required Iterable<HttpRequestConfigEntity> history,
    required String url,
    required String key,
    required bool header,
  }) {
    if (!supports(key, header: header)) return const [];
    String endpoint(String value) => value.split(RegExp('[?#]')).first.trim();
    final scope = endpoint(url);
    if (scope.isEmpty) return const [];
    final values = <String>{};
    for (final request in history) {
      if (endpoint(request.url) != scope) continue;
      final candidates = header
          ? request.enabledHeaders.entries
                .where((e) => e.key.toLowerCase() == key.toLowerCase())
                .map((e) => e.value)
          : request.params.where((p) => p.key == key).map((p) => p.value);
      for (final value in candidates) {
        if (value.isEmpty ||
            value.length > 120 ||
            value.contains('{{') ||
            RegExp(
              r'[\x00-\x1f]|[A-Za-z0-9_-]{28,}|^(bearer|basic)\s',
              caseSensitive: false,
            ).hasMatch(value)) {
          continue;
        }
        values.add(value);
        if (values.length == 8) return values.toList();
      }
    }
    return values.toList();
  }
}
