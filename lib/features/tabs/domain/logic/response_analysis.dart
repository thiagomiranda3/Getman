// Local response history statistics and manual, same-origin page links.
import 'dart:convert';

import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';

typedef Sample = ({int time, int? bytes, int status, int at});
List<Sample> responseSamples(List<ResponseHistoryEntry> items) => [
  // A local diagnostic has no server timing or payload to measure.
  for (final e in items.reversed)
    if (e.response.statusCode != 0)
      (
        time: e.response.durationMs,
        bytes: knownResponseSizeBytes(e.response),
        status: e.response.statusCode,
        at: e.capturedAt,
      ),
];

enum PageDirection { previous, next }

typedef PageSource = ({String url, HttpResponseEntity response});
Map<PageDirection, String> pageLinks(PageSource input) {
  final result = <PageDirection, String>{};
  final base = Uri.tryParse(input.url);
  if (base == null ||
      !base.hasAuthority ||
      !{'http', 'https'}.contains(base.scheme)) {
    return result;
  }
  void put(PageDirection direction, Object? raw, {String? key}) {
    if (raw == null || raw == false || raw is List) return;
    final link = raw is Map ? raw['href'] ?? raw['url'] : raw;
    if (link is! String && link is! num) return;
    final text = link.toString().trim();
    if (text.isEmpty || text == 'null' || text.contains('{{')) return;
    try {
      final dest = key != null
          ? base.replace(
              queryParameters: {...base.queryParametersAll, key: text},
            )
          : base.resolve(text);
      if (dest.scheme == base.scheme &&
          dest.userInfo.isEmpty &&
          dest.origin == base.origin &&
          dest != base) {
        result.putIfAbsent(direction, dest.toString);
      }
    } on FormatException {
      return;
    }
  }

  for (final e in input.response.headers.entries) {
    if (e.key.toLowerCase() != 'link') continue;
    for (final match in RegExp(
      r'''<([^>]+)>[^,]*?\brel\s*=\s*["']?(next|prev(?:ious)?)\b''',
      caseSensitive: false,
    ).allMatches(e.value)) {
      put(
        match[2]!.toLowerCase() == 'next'
            ? PageDirection.next
            : PageDirection.previous,
        match[1],
      );
    }
  }
  final body = input.response.body;
  if (body.trimLeft().startsWith('{')) {
    try {
      final root = jsonDecode(body) as Map<String, dynamic>;
      for (final node in [
        root,
        root['links'],
        root['_links'],
        root['pagination'],
        root['meta'],
        root['pageInfo'],
      ]) {
        if (node is! Map) continue;
        for (final d in PageDirection.values) {
          final next = d == PageDirection.next;
          final href = next
              ? node['next'] ?? node['next_page_url']
              : node['prev'] ?? node['previous'] ?? node['prev_page_url'];
          put(d, href, key: href is num ? 'page' : null);
          put(
            d,
            next
                ? node['next_cursor'] ?? node['nextCursor']
                : node['prev_cursor'] ?? node['prevCursor'],
            key: 'cursor',
          );
        }
        final page = int.tryParse(
          '${node['current_page'] ?? node['page'] ?? node['currentPage']}',
        );
        final last = int.tryParse(
          '${node['last_page'] ?? node['totalPages'] ?? node['total_pages']}',
        );
        if (page != null && last != null) {
          if (page > 1) put(PageDirection.previous, page - 1, key: 'page');
          if (page < last) put(PageDirection.next, page + 1, key: 'page');
        }
      }
    } on FormatException {
      return result;
    }
  }
  return result;
}
