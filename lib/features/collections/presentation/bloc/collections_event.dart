// CollectionsBloc events: CRUD on the collection tree (folders/requests,
// description, collection-scoped variables, favorites, saved examples),
// plus move/import/replace-whole-tree and RestoreNodeSubtree/RestoreExample
// (the undo side of DeleteNode/DeleteExample). Identity-addressed by node id
// (id/nodeId), not position.
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';

abstract class CollectionsEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

/// Dialog edits carry the opening that owns the draft. Check it in event
/// order, even when the new tree contains exactly the same node and text.
/// [accepted] acknowledges the live change, independently of disk writes.
abstract class CollectionDialogEdit extends CollectionsEvent {
  const new({this.canApply, this.accepted});

  final bool Function()? canApply;
  final Completer<bool>? accepted;

  @override
  List<Object?> get props => [canApply, accepted];
}

class SetSharedTags extends CollectionDialogEdit {
  const new(this.id, this.tags, {super.canApply, super.accepted});
  final String id;
  final Set<String> tags;
  @override
  List<Object?> get props => [id, tags, ...super.props];
}

class UpdateFolderDefaults extends CollectionDialogEdit {
  const new(
    this.id,
    this.defaults, {
    this.expected,
    super.canApply,
    super.accepted,
  });
  final String id;
  final FolderDefaults defaults;
  // A dialog compares just what it opened, independent of other node edits.
  // Acknowledgement covers the in-memory change, like UpdateNodeRequest.
  final FolderDefaults? expected;
  @override
  List<Object?> get props => [id, defaults, expected, ...super.props];
}

class SetWorkspacePaused extends CollectionsEvent {
  const new(this.paused, {this.preferencesSaved = false});
  final bool paused;

  /// A completed preference write can cover only an announced connection.
  final bool preferencesSaved;

  @override
  List<Object> get props => [paused, preferencesSaved];
}

/// Connecting an empty folder or disconnecting keeps the local tree, but
/// actions offered in the previous connection no longer target this one.
class CollectionWorkspaceChanged extends CollectionsEvent {
  const new({this.pauseOnEdit = false});

  /// A saved connection without access may return at the next launch.
  /// Preserve a clean boot until a local change actually needs protection.
  final bool pauseOnEdit;

  @override
  List<Object> get props => [pauseOnEdit];
}

class LoadCollections extends CollectionsEvent {
  const new();
}

class AddFolder extends CollectionDialogEdit {
  const new(
    this.name, {
    this.parentId,
    this.id,
    super.canApply,
    super.accepted,
  });
  final String? id;
  final String name;
  final String? parentId;
  @override
  List<Object?> get props => [name, parentId, id, ...super.props];
}

class SaveRequestToCollection extends CollectionsEvent {
  const new(
    this.name,
    this.config, {
    this.parentId,
    this.id,
    this.accepted,
    this.canSave,
  });
  final String name;
  final HttpRequestConfigEntity config;
  final String? parentId;

  /// Optional pre-generated node id. When supplied (by the save dialog) the
  /// caller can link the open tab to the new node immediately by setting the
  /// tab's `collectionNodeId` to the same value — otherwise the id is generated
  /// inside the bloc and is unknowable at the call site (mirrors how
  /// `AddEnvironment` carries a caller-built entity).
  final String? id;

  /// Panel review waits for the in-memory tree before closing its editor.
  final Completer<bool>? accepted;

  /// A reviewed save must still refer to the same editor and destination.
  final bool Function()? canSave;

  @override
  List<Object?> get props => [name, config, parentId, id, accepted, canSave];
}

class UpdateNodeRequest extends CollectionsEvent {
  const new(
    this.id,
    this.config, {
    this.expectedConfig,
    this.accepted,
    this.canSave,
  });
  final String id;
  final HttpRequestConfigEntity config;

  /// The saved request at the start of a user action. Changes to its name
  /// or location do not change the version the user intended to replace.
  final HttpRequestConfigEntity? expectedConfig;

  /// A pending reload can remove the destination before this event runs.
  final Completer<bool>? accepted;
  final bool Function()? canSave;

  @override
  List<Object?> get props => [id, config, expectedConfig, accepted, canSave];
}

class DeleteNode extends CollectionsEvent {
  const new(this.id, {this.canApply, this.undo});
  final String id;
  final bool Function()? canApply;
  final Completer<RestoreNodeSubtree?>? undo;
  @override
  List<Object?> get props => [id, canApply, undo];
}

class RenameNode extends CollectionDialogEdit {
  const new(this.id, this.newName, {super.canApply, super.accepted});
  final String id;
  final String newName;
  @override
  List<Object?> get props => [id, newName, ...super.props];
}

/// Sets the free-text description on a node. An empty string clears it.
class UpdateNodeDescription extends CollectionDialogEdit {
  const new(
    this.id,
    this.description, {
    this.expected,
    super.canApply,
    super.accepted,
  });
  final String id;
  final String description;
  final ({bool isFolder, String text})? expected;
  @override
  List<Object?> get props => [id, description, expected, ...super.props];
}

/// Sets the collection-scoped variables (and their secret flags) on a folder.
class UpdateNodeVariables extends CollectionDialogEdit {
  const new(
    this.id,
    this.variables,
    this.secretKeys, {
    this.expectedVariables,
    this.expectedSecretKeys,
    super.canApply,
    super.accepted,
  });
  final String id;
  final Map<String, String> variables;
  final Set<String> secretKeys;
  final Map<String, String>? expectedVariables;
  final Set<String>? expectedSecretKeys;
  @override
  List<Object?> get props => [
    id,
    variables,
    secretKeys,
    expectedVariables,
    expectedSecretKeys,
    ...super.props,
  ];
}

class ToggleFavorite extends CollectionsEvent {
  const new(this.id, {this.canApply, this.result});
  final String id;
  final bool Function()? canApply;
  // The resulting favorite state or null when the action was rejected.
  final Completer<bool?>? result;
  @override
  List<Object?> get props => [id, canApply, result];
}

/// Appends a saved request+response snapshot to a leaf (request) node.
class SaveExampleToNode extends CollectionDialogEdit {
  const new(this.nodeId, this.example, {super.canApply, super.accepted});
  final String nodeId;
  final SavedExampleEntity example;
  @override
  List<Object?> get props => [nodeId, example, ...super.props];
}

/// Removes a saved example from a node.
class DeleteExample extends CollectionsEvent {
  const new(this.nodeId, this.exampleId, {this.canApply, this.undo});
  final String nodeId;
  final String exampleId;
  final bool Function()? canApply;
  final Completer<RestoreExample?>? undo;
  @override
  List<Object?> get props => [nodeId, exampleId, canApply, undo];
}

/// Renames a saved example.
class RenameExample extends CollectionDialogEdit {
  const new(
    this.nodeId,
    this.exampleId,
    this.newName, {
    super.canApply,
    super.accepted,
  });
  final String nodeId;
  final String exampleId;
  final String newName;
  @override
  List<Object?> get props => [nodeId, exampleId, newName, ...super.props];
}

class MoveNode extends CollectionsEvent {
  const new(this.nodeId, this.newParentId, {this.accepted, this.canApply});
  final String nodeId;
  final String? newParentId;

  /// Another branch can contain the same IDs in the same relative order.
  final bool Function()? canApply;

  /// Optional result for a picker that may outlive the destination.
  /// Reports whether the in-memory tree accepted the move.
  final Completer<bool>? accepted;

  @override
  List<Object?> get props => [nodeId, newParentId, accepted, canApply];
}

class ImportCollections extends CollectionDialogEdit {
  const new(
    this.rootNodes, {
    this.operations = const {},
    this.sourceOrder = const {},
    super.canApply,
    super.accepted,
    this.saved,
  });
  final Map<String, String> operations;
  final Map<String, int> sourceOrder;
  final List<CollectionNodeEntity> rootNodes;

  /// Outcome of the first write covering these roots and their metadata.
  final Completer<bool>? saved;

  @override
  List<Object?> get props => [
    rootNodes,
    operations,
    sourceOrder,
    saved,
    ...super.props,
  ];
}

class ApplyOpenApiSync extends CollectionDialogEdit {
  const new(
    this.original,
    this.next,
    this.updated,
    this.detached, {
    super.canApply,
    super.accepted,
  });
  final CollectionNodeEntity original;
  final CollectionNodeEntity next;
  final Map<String, String> updated;
  final Set<String> detached;
  @override
  List<Object?> get props => [
    original,
    next,
    updated,
    detached,
    ...super.props,
  ];
}

/// Replaces the entire collection tree (used when opening a workspace folder).
class ReplaceCollections extends CollectionsEvent {
  const new(
    this.rootNodes, {
    this.expected,
    this.applied,
    this.keepWorkspace = false,
    this.protectUntilConnected = false,
  });
  final List<CollectionNodeEntity> rootNodes;

  /// Only replace the exact tree the caller reviewed, including edits that
  /// were already queued when it decided to submit this event.
  final List<CollectionNodeEntity>? expected;

  /// Identity of the emitted, sorted tree. Null if the baseline changed.
  /// This acknowledges the in-memory change, independently of disk I/O.
  final Completer<List<CollectionNodeEntity>?>? applied;

  /// Local bulk edits use the same review and write barrier as a reload.
  final bool keepWorkspace;

  /// A different folder may still be selected on the next launch.
  final bool protectUntilConnected;
  @override
  List<Object?> get props => [
    rootNodes,
    expected,
    applied,
    keepWorkspace,
    protectUntilConnected,
  ];
}

/// Re-inserts a previously deleted node — with its full subtree, saved
/// examples, and collection variables — at its original position. The UNDO
/// side of [DeleteNode]. [ancestorIds] is the node's ancestor-folder chain
/// (root first, nearest parent last) captured at delete time: the handler
/// restores under the NEAREST SURVIVING ancestor, falling back to root when
/// none survive (never crashes). No-op when the node id already exists.
class RestoreNodeSubtree extends CollectionDialogEdit {
  /// Direct insertion for a standalone tree without a Trash repository.
  const new({
    required this.node,
    required this.ancestorIds,
    required this.siblingIndex,
    super.canApply,
  }) : receipt = null;

  new fromTrash(TrashedNode item, {super.canApply, super.accepted})
    : node = item.node,
      ancestorIds = item.ancestors,
      siblingIndex = item.index,
      receipt = item.receipt;

  final CollectionNodeEntity node;
  final List<String> ancestorIds;
  final int siblingIndex;
  final Object? receipt;
  @override
  List<Object?> get props => [
    node,
    ancestorIds,
    siblingIndex,
    receipt,
    ...super.props,
  ];
}

/// Re-inserts a previously deleted saved example at its original index — the
/// UNDO side of [DeleteExample]. No-op when the owning node is gone (an
/// example cannot outlive its request node).
class RestoreExample extends CollectionsEvent {
  const new({
    required this.nodeId,
    required this.example,
    required this.exampleIndex,
    this.canApply,
  });
  final String nodeId;
  final SavedExampleEntity example;
  final int exampleIndex;
  final bool Function()? canApply;
  @override
  List<Object?> get props => [nodeId, example, exampleIndex, canApply];
}

class SetNodeTags extends CollectionDialogEdit {
  const new(this.id, this.tags, {super.canApply, super.accepted});
  final String id;
  final Set<String> tags;
  @override
  List<Object?> get props => [id, tags, ...super.props];
}

class SaveSmartCollection extends CollectionDialogEdit {
  const new(
    this.name,
    this.expression, {
    this.restoring = false,
    this.expected,
    super.canApply,
    super.accepted,
  });

  final String name;
  final String? expression;
  final bool restoring;

  /// A reviewed edit distinguishes a new name (query: null) from a
  /// programmatic upsert that did not start from a saved filter.
  final ({String? query})? expected;

  @override
  List<Object?> get props => [
    name,
    expression,
    restoring,
    expected,
    ...super.props,
  ];
}

class PurgeTrash extends CollectionDialogEdit {
  const new(this.captures, {super.canApply, super.accepted});
  final Map<String, Object> captures;
  @override
  List<Object?> get props => [captures, ...super.props];
}
