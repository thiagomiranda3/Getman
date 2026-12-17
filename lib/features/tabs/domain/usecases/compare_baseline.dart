// Structural response comparison. Ignore formatting and JSON object key order.
// Bound paths and recursion when inspecting deeply nested responses.
import 'dart:convert';

import 'package:getman/core/network/http_response.dart';

enum FieldChange { added, removed, type, value }

typedef BaselineReport = ({
  bool changed,
  bool slower,
  Map<FieldChange, List<String>> paths,
});
typedef BaselinePair = ({HttpResponseEntity before, HttpResponseEntity after});

BaselineReport compareBaseline(BaselinePair pair) {
  final before = pair.before;
  final after = pair.after;
  final paths = <FieldChange, List<String>>{};
  var count = 0;
  void record(FieldChange change, String path) {
    if (count++ < 100) {
      (paths[change] ??= []).add(path);
    } else if (count == 101) {
      (paths[change] ??= []).add('…');
    }
  }

  void compare(Object? a, Object? b, String path, int depth) {
    if (count > 100 || a == b) return;
    if (depth > 60) {
      record(FieldChange.value, path);
      return;
    }
    if (a is Map<String, dynamic> && b is Map<String, dynamic>) {
      for (final key in {...a.keys, ...b.keys}) {
        if (count > 100) break;
        final next = RegExp(r'^[A-Za-z_]\w*$').hasMatch(key)
            ? '$path.$key'
            : '$path[${jsonEncode(key)}]';
        if (!a.containsKey(key)) {
          record(FieldChange.added, next);
        } else if (!b.containsKey(key)) {
          record(FieldChange.removed, next);
        } else {
          compare(a[key], b[key], next, depth + 1);
        }
      }
    } else if (a is List && b is List) {
      for (var i = 0; (i < a.length || i < b.length) && count <= 100; i++) {
        final next = '$path[$i]';
        if (i >= a.length) {
          record(FieldChange.added, next);
        } else if (i >= b.length) {
          record(FieldChange.removed, next);
        } else {
          compare(a[i], b[i], next, depth + 1);
        }
      }
    } else if (a.runtimeType != b.runtimeType && !(a is num && b is num)) {
      record(FieldChange.type, path);
    } else {
      record(FieldChange.value, path);
    }
  }

  if (before.body != after.body) {
    try {
      compare(jsonDecode(before.body), jsonDecode(after.body), r'$', 0);
    } on FormatException {
      record(FieldChange.value, r'$');
    }
  }
  final slower =
      after.durationMs - before.durationMs >= 100 &&
      after.durationMs >= before.durationMs * 1.2;
  return (
    changed:
        before.statusCode != after.statusCode || paths.isNotEmpty || slower,
    slower: slower,
    paths: paths,
  );
}
