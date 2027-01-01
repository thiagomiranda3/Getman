// Remove and restore one request row without rolling back the rest of the
// request. A pending Undo never needs a body, response or the whole tab.
import 'package:collection/collection.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/query_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/param_row_composer.dart';
import 'package:getman/core/utils/url_query_utils.dart';

typedef RequestRowDeletion = ({
  HttpRequestConfigEntity config,
  DeletedRequestRow undo,
});

sealed class DeletedRequestRow {
  const new(this._id);
  final String _id;

  HttpRequestConfigEntity restore(HttpRequestConfigEntity current) =>
      current.id == _id ? _restore(current) : current;

  HttpRequestConfigEntity _restore(HttpRequestConfigEntity current);
}

/// A header's spelling and mask belong to the exact map entry. When a new
/// entry already covers the same HTTP name it wins over an old Undo.
RequestRowDeletion? deleteRequestHeader(
  HttpRequestConfigEntity config,
  String key,
) {
  final value = config.headers[key];
  // A stored header can have an empty name. Only the exact map entry
  // counts. Unnamed editor drafts never issue a request deletion.
  if (value == null) return null;
  final index = config.headers.keys.toList().indexOf(key);
  final headers = {...config.headers}..remove(key);
  final disabled = {...config.disabledHeaderKeys}..remove(key);
  final next = config.copyWith(headers: headers, disabledHeaderKeys: disabled);
  return (
    config: next,
    undo: _DeletedHeader(
      config.id,
      key,
      value,
      config.disabledHeaderKeys.contains(key),
      _Slot(index, _headerKeys(headers)),
      _variants(next, key),
    ),
  );
}

List<_Pair> _headerKeys(Map<String, String> headers) => [
  for (final key in headers.keys) (key, ''),
];

// Imported requests can already have two spellings for one HTTP name.
// Restore only if no spelling was added or edited since the deletion.
typedef _Variant = (String, bool);

Map<String, _Variant> _variants(HttpRequestConfigEntity config, String key) {
  final name = key.toLowerCase();
  return Map.unmodifiable({
    for (final entry in config.headers.entries)
      if (entry.key.toLowerCase() == name)
        entry.key: (entry.value, config.disabledHeaderKeys.contains(entry.key)),
  });
}

final class _DeletedHeader extends DeletedRequestRow {
  const new(
    super._id,
    this.key,
    this.value,
    this.disabled,
    this.slot,
    this.variants,
  );
  final String key;
  final String value;
  final bool disabled;
  final _Slot slot;
  final Map<String, _Variant> variants;

  @override
  HttpRequestConfigEntity _restore(HttpRequestConfigEntity current) {
    if (!const MapEquality<String, _Variant>().equals(
      variants,
      _variants(current, key),
    )) {
      return current;
    }
    final entries = current.headers.entries.toList()
      ..insert(slot.locate(_headerKeys(current.headers)), MapEntry(key, value));
    final mask = {...current.disabledHeaderKeys};
    disabled ? mask.add(key) : mask.remove(key);
    return current.copyWith(
      headers: Map.fromEntries(entries),
      disabledHeaderKeys: mask,
    );
  }
}

/// [index] is the displayed position including disabled rows. Only enabled
/// rows correspond to query segments. Never re-encode adjacent values.
RequestRowDeletion? deleteRequestParam(
  HttpRequestConfigEntity config,
  int index,
) {
  final query = _RawQuery(config);
  final rows = query.rows;
  if (index < 0 || index >= rows.length) return null;
  final canonical = _parkedEquality.equals(
    config.disabledParams,
    _parked(rows),
  );
  final deleted = rows.removeAt(index);
  var url = config.url;
  _Segment? segment;
  if (deleted.enabled) {
    final position = _enabledBefore(rows, index);
    final rawIndex = query.slots[position];
    final text = query.parts.removeAt(rawIndex);
    segment = (
      text: text,
      gap: rawIndex - query.start(position),
      leftEmpty: query.bare,
    );
    url = query.build();
  }
  final remaining = _parked(rows);
  return (
    config: config.copyWith(url: url, disabledParams: remaining),
    undo: _DeletedParam(
      config.id,
      deleted,
      segment,
      _Slot(index, _pairs(rows)),
      rows.where((r) => r.key == deleted.key).length,
      rows
          .where((r) => r.key == deleted.key && r.value == deleted.value)
          .length,
      canonical
          ? null
          : (
              before: List.unmodifiable(config.disabledParams),
              after: remaining,
            ),
    ),
  );
}

List<_Pair> _pairs(List<ParamRow> rows) => [
  for (final row in rows) (row.key, row.value),
];

int _enabledBefore(List<ParamRow> rows, int index) =>
    rows.take(index).where((row) => row.enabled).length;

List<ParkedParamEntity> _parked(List<ParamRow> rows) => List.unmodifiable([
  for (final (i, r) in rows.indexed)
    if (!r.enabled) ParkedParamEntity(key: r.key, value: r.value, rowIndex: i),
]);

const _parkedEquality = ListEquality<ParkedParamEntity>();
typedef _ParkedLayout = ({
  List<ParkedParamEntity> before,
  List<ParkedParamEntity> after,
});

final class _DeletedParam extends DeletedRequestRow {
  const new(
    super._id,
    this.row,
    this.segment,
    this.slot,
    this.names,
    this.copies,
    this.layout,
  );
  final ParamRow row;
  final _Segment? segment;
  final _Slot slot;
  final int names;
  final int copies;
  final _ParkedLayout? layout;

  @override
  HttpRequestConfigEntity _restore(HttpRequestConfigEntity current) {
    final query = _RawQuery(current);
    final rows = query.rows;
    final sameName = rows.where((r) => r.key == row.key);
    // A native URL Undo or manual recreation can already have restored this
    // occurrence. When identical copies remain, an altered count makes it
    // unsafe to guess which one belongs to the old deletion.
    if (sameName.where((r) => r.value == row.value).length > copies ||
        (copies > 0 && sameName.length != names)) {
      return current;
    }
    final index = slot.locate(_pairs(rows));
    var url = current.url;
    final raw = segment;
    if (raw != null) {
      // A newly typed '?' contributes no segment. A '?' left by deleting
      // from '?flag&' or '?&flag' stands for the original empty segment.
      if (query.bare && !raw.leftEmpty) query.parts.clear();
      final position = _enabledBefore(rows, index);
      final end = query.slots.elementAtOrNull(position) ?? query.parts.length;
      final insert = (query.start(position) + raw.gap).clamp(0, end);
      query.parts.insert(insert, raw.text);
      url = query.build();
    }
    rows.insert(index, row);
    // Preserve the exact stored anchors (including ties and clamped
    // positions) when possible. A later change of the mask always wins.
    final saved = layout;
    var preferred = row.enabled
        ? current.disabledParams
        : const <ParkedParamEntity>[];
    if (saved != null &&
        _parkedEquality.equals(current.disabledParams, saved.after)) {
      preferred = saved.before;
    }
    if (preferred.isNotEmpty) {
      final exact = current.copyWith(url: url, disabledParams: preferred);
      final displayed = ParamRowComposer.compose(
        params: exact.params,
        parked: preferred,
      );
      if (const ListEquality<ParamRow>().equals(rows, displayed)) return exact;
    }
    return current.copyWith(url: url, disabledParams: _parked(rows));
  }
}

// Keep empty segments and segments with no key, which have no editor row.
// The gap is the number of such segments between this pair and the preceding
// named pair. It distinguishes e.g. '?a&&b' from '?&a&b' after removing a.
typedef _Segment = ({String text, int gap, bool leftEmpty});

final class _RawQuery {
  new(HttpRequestConfigEntity config) {
    final url = config.url;
    final hash = url.indexOf('#');
    final end = hash < 0 ? url.length : hash;
    final question = url.indexOf('?');
    final hasQuery = question >= 0 && question < end;
    base = url.substring(0, hasQuery ? question : end);
    fragment = url.substring(end);
    parts = hasQuery ? url.substring(question + 1, end).split('&') : <String>[];
    final params = <QueryParamEntity>[];
    for (final (i, text) in parts.indexed) {
      final param = UrlQueryUtils.parsePair(text);
      if (param == null) continue;
      slots.add(i);
      params.add(param);
    }
    rows = ParamRowComposer.compose(
      params: params,
      parked: config.disabledParams,
    );
  }
  late final String base;
  late final String fragment;
  late final List<String> parts;
  final slots = <int>[];
  late final List<ParamRow> rows;

  bool get bare => parts.length == 1 && parts.single.isEmpty;
  int start(int position) => position == 0 ? 0 : slots[position - 1] + 1;
  String build() =>
      parts.isEmpty ? '$base$fragment' : '$base?${parts.join('&')}$fragment';
}

// Find the original gap by its neighbors, tracking repeated query keys by
// occurrence. A sibling value can change while the Undo action is visible.
typedef _Pair = (String, String);

final class _Slot {
  new(this.index, List<_Pair> rows)
    : left = index > 0 ? _Neighbor(rows, index - 1) : null,
      right = index < rows.length ? _Neighbor(rows, index) : null;
  final int index;
  final _Neighbor? left;
  final _Neighbor? right;

  int locate(List<_Pair> rows) {
    final next = right?.find(rows);
    if (next != null) return next;
    final previous = left?.find(rows);
    return previous != null ? previous + 1 : index.clamp(0, rows.length);
  }
}

final class _Neighbor {
  new(List<_Pair> rows, int index)
    : row = rows[index],
      occurrence = rows.take(index).where((r) => r == rows[index]).length,
      copies = rows.where((r) => r == rows[index]).length,
      byName = rows.take(index).where((r) => r.$1 == rows[index].$1).length;
  final _Pair row;
  final int occurrence;
  final int copies;
  final int byName;

  int? find(List<_Pair> rows) {
    final matches = rows.indexed.where((p) => p.$2.$1 == row.$1);
    final exact = matches.where((p) => p.$2 == row);
    // When a twin is edited, the surviving exact match can be its sibling.
    if (exact.length == copies) return exact.elementAt(occurrence).$1;
    return matches.elementAtOrNull(byName)?.$1 ??
        exact.elementAtOrNull(occurrence)?.$1;
  }
}
