// Match all terms across the three fields visible in the history sidebar.
// Keep the repository's newest-first order and never search saved payloads.
import 'package:getman/core/domain/entities/request_config_entity.dart';

List<HttpRequestConfigEntity> filterHistory(
  List<HttpRequestConfigEntity> history,
  String query,
) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return history;
  final terms = normalized.split(RegExp(r'\s+'));
  return history.where((item) {
    final url = item.url.toLowerCase();
    final method = item.method.toLowerCase();
    final status = item.statusCode?.toString() ?? '';
    return terms.every(
      (term) =>
          url.contains(term) || method.contains(term) || status.contains(term),
    );
  }).toList();
}
