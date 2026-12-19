// Plan a three-way OpenAPI import against a local snapshot.
// Never delete a request. Accepting removal only detaches its operation link.
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:getman/core/utils/openapi/collection_builder.dart';
import 'package:getman/core/utils/openapi/operation_baseline.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/openapi/spec_normalizer.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

enum Drift { added, removed, changed, ambiguous }

typedef SyncChange = ({
  String id,
  String route,
  Drift kind,
  List<String> fields,
  List<String> kept,
  CollectionNodeEntity? next,
  String? baseline,
});
typedef SyncInput = ({
  CollectionNodeEntity root,
  Map<String, String> baselines,
  String spec,
});
typedef _Map = Map<String, dynamic>;
typedef OperationMap = Map<String, _Map>;

Map<String, CollectionNodeEntity> _leaves(CollectionNodeEntity root) {
  final result = <String, CollectionNodeEntity>{};
  void visit(CollectionNodeEntity node) {
    if (node.isFolder) {
      node.children.forEach(visit);
    } else if (node.config != null) {
      result[node.id] = node;
    }
  }

  visit(root);
  return result;
}

Map<String, List<String>> _index(OperationMap ops, String field) {
  final ids = <String, List<String>>{};
  for (final e in ops.entries) {
    final key = e.value[field] as String?;
    if (key != null && key.isNotEmpty) {
      ids.putIfAbsent(key, () => []).add(e.key);
    }
  }
  return ids;
}

List<SyncChange> planOperationSync(SyncInput input) {
  final incoming = buildImport(normalizeSpec(loadSpec(input.spec)));
  final leaves = _leaves(input.root);
  final proposed = _leaves(incoming.root);
  final before = {
    for (final id in leaves.keys)
      if (input.baselines[id] case final text?) id: jsonDecode(text) as _Map,
  };
  final after = incoming.baselines.map(
    (k, v) => MapEntry(k, jsonDecode(v) as _Map..['root'] = input.root.id),
  );
  final matches = <String, String>{};
  final claimed = <String>{};
  // Claim unique IDs first so a renamed operation does not accidentally
  // match another request which reuses its old path.
  for (final field in ['operationId', 'route']) {
    final local = _index(before, field);
    final remote = _index(after, field);
    for (final e in remote.entries) {
      final source = local[e.key]?.singleOrNull;
      final target = e.value.singleOrNull;
      if (source != null &&
          target != null &&
          !claimed.contains(source) &&
          !matches.containsKey(target)) {
        matches[target] = source;
        claimed.add(source);
      }
    }
  }
  final oldIds = _index(before, 'operationId');
  final newIds = _index(after, 'operationId');
  final changes = <SyncChange>[];
  for (final e in after.entries) {
    final previousId = matches[e.key];
    final route = e.value['route'] as String;
    final opId = e.value['operationId'];
    if (previousId == null) {
      final ambiguous =
          oldIds.containsKey(opId) || (newIds[opId]?.length ?? 0) > 1;
      changes.add((
        id: e.key,
        route: route,
        kind: ambiguous ? Drift.ambiguous : Drift.added,
        fields: <String>[],
        kept: <String>[],
        next: proposed[e.key],
        baseline: jsonEncode(e.value),
      ));
      continue;
    }
    final base = before[previousId]!;
    final changed = e.value.keys
        .where(
          (k) => !const DeepCollectionEquality().equals(e.value[k], base[k]),
        )
        .toList();
    if (changed.isEmpty) continue;
    final current = leaves[previousId]!;
    final local = fieldSignatures(current);
    final kept = local.keys
        .where((k) => local[k] != base[k] && local[k] != e.value[k])
        .toList();
    bool update(String key) => changed.contains(key) && !kept.contains(key);
    final replacement = proposed[e.key]!;
    final config = replacement.config!;
    final next = current.copyWith(
      name: update('name') ? replacement.name : null,
      config: current.config!.copyWith(
        method: update('method') ? config.method : null,
        url: update('url') ? config.url : null,
        headers: update('headers') ? config.headers : null,
        auth: update('auth') ? config.auth : null,
        body: update('body') ? config.body : null,
        bodyType: update('body') ? config.bodyType : null,
        formFields: update('body') ? config.formFields : null,
      ),
    );
    changes.add((
      id: previousId,
      route: route,
      kind: Drift.changed,
      fields: changed,
      kept: kept,
      next: next,
      baseline: jsonEncode(e.value),
    ));
  }
  for (final e in before.entries) {
    if (claimed.contains(e.key)) continue;
    changes.add((
      id: e.key,
      route: e.value['route'] as String,
      kind: newIds.containsKey(e.value['operationId'])
          ? Drift.ambiguous
          : Drift.removed,
      fields: <String>[],
      kept: <String>[],
      next: null,
      baseline: null,
    ));
  }
  return changes;
}

typedef SyncPatch = ({
  CollectionNodeEntity root,
  Map<String, String> updated,
  Set<String> detached,
});

SyncPatch applyOperationSync(
  CollectionNodeEntity root,
  Iterable<SyncChange> selected,
) {
  final updates = <String, CollectionNodeEntity>{};
  final links = <String, String>{};
  final detached = <String>{};
  final added = <CollectionNodeEntity>[];
  for (final item in selected) {
    switch (item.kind) {
      case Drift.ambiguous:
        continue;
      case Drift.removed:
        detached.add(item.id);
        continue;
      case Drift.added:
        added.add(item.next!);
      case Drift.changed:
        updates[item.id] = item.next!;
    }
    links[item.id] = item.baseline!;
  }
  CollectionNodeEntity visit(CollectionNodeEntity n) {
    if (!n.isFolder) return updates[n.id] ?? n;
    final children = n.children.map(visit).toList();
    if (n.id == root.id) children.addAll(added);
    return n.copyWith(children: children);
  }

  return (root: visit(root), updated: links, detached: detached);
}
