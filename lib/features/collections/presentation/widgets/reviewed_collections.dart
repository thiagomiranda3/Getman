// Coordinate a reviewed whole-tree change with CollectionsBloc. Callers
// own any mirroring suspension and decide how to report a stale decision.
import 'dart:async';

import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';

/// Protect both sides of the asynchronous event queue. The bloc rejects
/// changes made before it applies this event. Listeners can queue further
/// changes in reaction to the import, so compare again after they run.
Future<bool> replaceReviewedCollections(
  CollectionsBloc collections, {
  required List<CollectionNodeEntity> before,
  required List<CollectionNodeEntity> next,
  bool keepWorkspace = false,
  bool protectUntilConnected = false,
}) async {
  if (collections.isClosed) return false;
  final applied = Completer<List<CollectionNodeEntity>?>();
  collections.add(
    ReplaceCollections(
      next,
      expected: before,
      applied: applied,
      keepWorkspace: keepWorkspace,
      protectUntilConnected: protectUntilConnected,
    ),
  );
  final imported = await applied.future;
  if (imported == null) return false;
  // A mirroring gate must still cover the import's own notification.
  await Future<void>.delayed(Duration.zero);
  return !collections.isClosed &&
      identical(imported, collections.state.collections);
}
