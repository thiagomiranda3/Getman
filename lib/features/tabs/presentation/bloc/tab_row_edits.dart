// Request row events. Two callbacks can run before TabsBloc processes
// either one. Keep only the row intent and apply it to the live request.
// A bulk edit intentionally replaces one section, never the whole tab.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/query_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/equality.dart';
import 'package:getman/core/utils/param_row_composer.dart';
import 'package:getman/features/tabs/domain/logic/request_row_deletion.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';

List<ParamRow> _params(HttpRequestConfigEntity config) =>
    ParamRowComposer.compose(
      params: config.params,
      parked: config.disabledParams,
    );

const _rowEquality = ListEquality<ParamRow>();

// BulkKvCodec omits entries with empty names. Replace only the slots the
// user could see. Keep hidden rows in display order, clamping them to the
// end when the replacement is shorter. Read the live request, so a prior
// deletion cannot be resurrected by an older editor callback.
List<T> _replaceVisible<T>(
  Iterable<T> live,
  List<T> replacement,
  bool Function(T) hidden,
) {
  final result = <T>[];
  var next = 0;
  for (final row in live) {
    if (hidden(row)) {
      result.add(row);
    } else if (next < replacement.length) {
      result.add(replacement[next++]);
    }
  }
  return result..addAll(replacement.skip(next));
}

// The URL can gain or lose query pairs while the old rows are still on
// screen. Match the displayed occurrence, including its parked state.
int _paramIndex(List<ParamRow> visible, List<ParamRow> live, int index) {
  if (index < 0 || index >= visible.length) return -1;
  if (identical(visible, live)) return index;
  final row = visible[index];
  // Even an equal pair at the same slot can be a different occurrence
  // after a preceding insertion.
  final occurrence = visible.take(index).where((r) => r == row).length;
  final match = live.indexed
      .where((pair) => pair.$2 == row)
      .skip(occurrence)
      .firstOrNull;
  if (match != null) return match.$1;
  // A changed value at the same slot is still the user's field.
  return live.length == visible.length && live[index].key == row.key
      ? index
      : -1;
}

final class EditTabParams extends EditTabRows {
  const new(super.tabId, this.rows, {required List<ParamRow> this.previous});
  const new bulk(super.tabId, this.rows) : previous = null;
  final List<ParamRow> rows;
  // Previous editor output, including edits that have not yet been echoed.
  // Null for bulk replacement.
  final List<ParamRow>? previous;

  @override
  List<Object?> get props => [tabId, previous, rows];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    final before = previous;
    // An unnamed local draft has no query edit. Even rebuilding an
    // equivalent query would normalize the user's original URL spelling.
    if (before != null && _rowEquality.equals(before, rows)) return config;
    final live = _params(config);
    final bulk = before == null;
    // Single-cell edits may merge in place when another edit is queued.
    // Only the bulk path has an unchanged live projection to compare.
    final next = bulk ? _bulk(live) : _merge(before, live);
    if (next == null || (bulk && _rowEquality.equals(live, next))) {
      return config;
    }
    // Editing a parked field does not change the URL. In particular, keep
    // bare flags, empty separators, plus signs and percent-escape case.
    final sameQuery =
        bulk &&
        const IterableEquality<ParamRow>().equals(
          live.where((r) => r.enabled),
          next.where((r) => r.enabled),
        );
    return config.copyWith(
      params: sameQuery
          ? null
          : [
              for (final r in next)
                if (r.enabled) QueryParamEntity(key: r.key, value: r.value),
            ],
      disabledParams: [
        for (final (i, r) in next.indexed)
          if (!r.enabled)
            ParkedParamEntity(key: r.key, value: r.value, rowIndex: i),
      ],
    );
  }

  List<ParamRow> _bulk(List<ParamRow> live) {
    bool hidden(ParamRow row) => !row.enabled && row.key.isEmpty;
    return live.any(hidden) ? _replaceVisible(live, rows, hidden) : rows;
  }

  // A URL edit or toggle can change siblings while this field still shows
  // the previous frame. Apply only the changed cell in that case. Repeated
  // names stay distinct by occurrence and parked flags follow the live row.
  List<ParamRow>? _merge(List<ParamRow> before, List<ParamRow> live) {
    if (_rowEquality.equals(before, live)) return rows;
    var i = 0;
    while (i < rows.length && i < before.length && rows[i] == before[i]) {
      i++;
    }
    if (rows.length > before.length) {
      // An interior draft belongs before its next row. The trailing draft
      // appends to the live query, even if the URL gained a prefix.
      final next = _paramIndex(before, live, i);
      live.insert(next < 0 ? live.length : next, rows[i]);
      return live;
    }
    final index = _paramIndex(before, live, i);
    if (index < 0) return null;
    final old = before[i];
    if (rows.length < before.length) {
      live.removeAt(index);
    } else {
      final current = live[index];
      live[index] = ParamRow(
        key: old.key == rows[i].key ? current.key : rows[i].key,
        value: old.value == rows[i].value ? current.value : rows[i].value,
        enabled: current.enabled,
      );
    }
    return live;
  }
}

final class SetTabParamEnabled extends EditTabRows {
  const new(super.tabId, this.visible, this.index, {required this.enabled});
  final List<ParamRow> visible;
  final int index;
  final bool enabled;

  @override
  List<Object?> get props => [tabId, visible, index, enabled];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    final params = config.params;
    final live = ParamRowComposer.compose(
      params: params,
      parked: config.disabledParams,
    );
    final target = _paramIndex(visible, live, index);
    if (target < 0 || live[target].enabled == enabled) return config;
    final change = enabled ? ParamRowComposer.unpark : ParamRowComposer.park;
    final result = change(
      params: params,
      parked: config.disabledParams,
      displayIndex: target,
    );
    return config.copyWith(
      params: result.params,
      disabledParams: result.parked,
    );
  }
}

final class EditTabHeaders extends EditTabRows {
  const new(
    super.tabId,
    this.headers, {
    required Map<String, String> this.previous,
  }) : disabled = null;
  const new bulk(super.tabId, this.headers, Set<String> this.disabled)
    : previous = null;
  final Map<String, String> headers;
  final Map<String, String>? previous;
  final Set<String>? disabled;

  @override
  List<Object?> get props => [
    tabId,
    previous,
    previous?.keys.toList(),
    headers,
    headers.keys.toList(),
    disabled,
  ];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    final old = previous;
    if (old == null) {
      if (!config.headers.containsKey('') || headers.containsKey('')) {
        return config.copyWith(headers: headers, disabledHeaderKeys: disabled);
      }
      return config.copyWith(
        headers: Map.fromEntries(
          _replaceVisible(
            config.headers.entries,
            headers.entries.toList(),
            (e) => e.key.isEmpty,
          ),
        ),
        disabledHeaderKeys: {
          ...?disabled,
          if (config.disabledHeaderKeys.contains('')) '',
        },
      );
    }
    final removed = old.keys.whereNot(headers.containsKey).toList();
    final added = headers.keys.whereNot(old.containsKey).toList();
    final renamed = removed.length == 1 && added.length == 1;
    final mask = config.disabledHeaderKeys;
    var result = headers;
    // Preserve a generated row added moments earlier, or a new order, even
    // when the text callback still sees the old editor projection.
    if (!stringMapEquality.equals(old, config.headers) ||
        !const IterableEquality<String>().equals(
          old.keys,
          config.headers.keys,
        )) {
      result = {
        for (final entry in config.headers.entries)
          if (!removed.contains(entry.key))
            entry.key: old[entry.key] == headers[entry.key]
                ? entry.value
                : headers[entry.key]!
          else if (renamed)
            added.single: headers[added.single]!,
        for (final key in added) key: headers[key]!,
      };
    }
    return config.copyWith(
      headers: result,
      disabledHeaderKeys: {
        for (final key in mask)
          if (result.containsKey(key)) key,
        if (renamed && mask.contains(removed.single)) added.single,
      },
    );
  }
}

final class SetTabHeaderEnabled extends EditTabRows {
  const new(super.tabId, this.key, {required this.enabled});
  final String key;
  final bool enabled;

  @override
  List<Object?> get props => [tabId, key, enabled];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    // Match enabledHeaders exactly, even on an unfinished key with spaces.
    if (key.isEmpty || !config.headers.containsKey(key)) return config;
    final next = Set<String>.of(config.disabledHeaderKeys);
    enabled ? next.remove(key) : next.add(key);
    return config.copyWith(disabledHeaderKeys: next);
  }
}

/// ADD overrides a generated value. Hiding a folder default records a
/// disabled override. Neither action can discard a newer explicit header.
final class AddTabHeader extends EditTabRows {
  const new(super.tabId, this.name, this.value, {required this.enabled});
  final String name;
  final String value;
  final bool enabled;

  @override
  List<Object?> get props => [tabId, name, value, enabled];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    final normalized = name.toLowerCase();
    final existing = config.headers.keys.firstWhereOrNull(
      (k) => k.toLowerCase() == normalized,
    );
    if (existing != null &&
        (!enabled || !config.disabledHeaderKeys.contains(existing))) {
      return config;
    }
    final key = existing ?? name;
    final mask = Set<String>.of(config.disabledHeaderKeys);
    enabled ? mask.remove(key) : mask.add(key);
    return config.copyWith(
      headers: {...config.headers, key: value},
      disabledHeaderKeys: mask,
    );
  }
}

/// A drag locally reorders enabled controllers. Keep that same projection
/// available for any further edits before the next frame. The live query is
/// always resolved again by the bloc.
final class ArrangeTabParam extends EditTabRows {
  const new move(super.tabId, this.visible, this.index, int to)
    : destination = to;
  const new duplicate(super.tabId, this.visible, this.index)
    : destination = null;
  final List<ParamRow> visible;
  final int index;
  final int? destination;

  @override
  List<Object?> get props => [tabId, visible, index, destination];

  List<ParamRow> get movedRows => _arrange(visible) ?? visible;

  List<ParamRow>? _arrange(List<ParamRow> rows) {
    final source = _paramIndex(visible, rows, index);
    if (source < 0 || !rows[source].enabled) return null;
    final to = destination;
    if (to == null) {
      return [...rows]..insert(source + 1, rows[source]);
    }
    final target = _paramIndex(visible, rows, to.clamp(0, visible.length - 1));
    if (target < 0 || source == target) return null;
    // Crossing a disabled row keeps its anchor. Only reorder the enabled
    // sequence using the post-removal drop position.
    final remaining = [...rows]..removeAt(source);
    final count = remaining.take(target).where((r) => r.enabled).length;
    final enabled = remaining.where((r) => r.enabled).toList()
      ..insert(count, rows[source]);
    var cursor = 0;
    return [
      for (final row in rows)
        if (row.enabled) enabled[cursor++] else row,
    ];
  }

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    final current = _params(config);
    final result = _arrange(current);
    if (result == null || _rowEquality.equals(current, result)) return config;
    return config.copyWith(
      params: [
        for (final r in result)
          if (r.enabled) QueryParamEntity(key: r.key, value: r.value),
      ],
    );
  }
}

final class ArrangeTabHeader extends EditTabRows {
  const new move(super.tabId, this.key, int to) : destination = to;
  const new duplicate(super.tabId, this.key) : destination = null;
  final String key;
  final int? destination;

  @override
  List<Object?> get props => [tabId, key, destination];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) {
    final entries = config.headers.entries.toList();
    final index = entries.indexWhere((entry) => entry.key == key);
    if (index < 0 || config.disabledHeaderKeys.contains(key)) return config;
    final source = entries[index];
    final target = destination;
    if (target == null) {
      final name = StringBuffer(key)..write('-copy');
      while (config.headers.containsKey(name.toString())) {
        name.write('-copy');
      }
      entries.insert(index + 1, MapEntry(name.toString(), source.value));
    } else {
      entries.removeAt(index);
      entries.insert(target.clamp(0, entries.length), source);
    }
    return config.copyWith(headers: Map.fromEntries(entries));
  }
}

// A second input may be queued between pointer down and the next frame.
// Capture the inverse from the actual removed row in the live request.
sealed class DeleteTabRow extends TabsEvent {
  new(this.tabId, this.requestId);
  final String tabId;
  final String requestId;
  final removed = Completer<DeletedRequestRow?>();

  RequestRowDeletion? removeFrom(HttpRequestConfigEntity config);
}

final class DeleteTabParam extends DeleteTabRow {
  new(super.tabId, super.requestId, this.visible, this.index);
  final List<ParamRow> visible;
  final int index;

  @override
  List<Object?> get props => [tabId, requestId, visible, index, removed];

  @override
  RequestRowDeletion? removeFrom(HttpRequestConfigEntity config) =>
      deleteRequestParam(config, _paramIndex(visible, _params(config), index));
}

final class DeleteTabHeader extends DeleteTabRow {
  new(super.tabId, super.requestId, this.key);
  final String key;

  @override
  List<Object?> get props => [tabId, requestId, key, removed];

  @override
  RequestRowDeletion? removeFrom(HttpRequestConfigEntity config) =>
      deleteRequestHeader(config, key);
}

final class RestoreTabRow extends EditTabRows {
  const new(super.tabId, this.undo);
  final DeletedRequestRow undo;

  @override
  List<Object?> get props => [tabId, undo];

  @override
  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config) =>
      undo.restore(config);
}
