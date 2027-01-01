// CollectionsBloc state: the collections forest + isLoading, plus a lazily
// memoized id -> HttpRequestConfigEntity index (configById) that lets
// TabDirtyChecker do an O(1) lookup instead of an O(nodes) tree walk per
// linked-tab check.
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart'
    show TabDirtyChecker;

// _configById is a derived memoization cache (built from `collections`);
// excluded from equality by design, so equality/immutability are unaffected.
// ignore: must_be_immutable, getman_lints/equatable_props_complete
class CollectionsState extends Equatable {
  new({
    this.collections = const [],
    this.library = const CollectionLibrary(),
    this.workspaceOpening = const Object(),
    this.isLoading = false,
    this.saveFailed = false,
  });
  final List<CollectionNodeEntity> collections;
  final bool isLoading;
  final bool saveFailed;
  final CollectionLibrary library;

  /// Transient identity of the current workspace. A new branch can contain
  /// the same request IDs or even the same tree. Ordinary edits keep it.
  final Object workspaceOpening;

  /// Flat index of every node id → its request config, built lazily and
  /// memoized once per state instance. Lets [TabDirtyChecker] do an O(1) lookup
  /// instead of an O(nodes) tree walk on every CollectionsState emission, per
  /// open linked tab (M4): T×O(N) becomes O(N)+T×O(1).
  Map<String, HttpRequestConfigEntity> get configById =>
      _configById ??= _buildConfigIndex(collections);
  Map<String, HttpRequestConfigEntity>? _configById;

  static Map<String, HttpRequestConfigEntity> _buildConfigIndex(
    List<CollectionNodeEntity> nodes,
  ) {
    final map = <String, HttpRequestConfigEntity>{};
    void walk(List<CollectionNodeEntity> ns) {
      for (final n in ns) {
        final config = n.config;
        if (config != null) map[n.id] = config;
        if (n.children.isNotEmpty) walk(n.children);
      }
    }

    walk(nodes);
    return map;
  }

  @override
  List<Object?> get props => [
    collections,
    isLoading,
    library,
    saveFailed,
    workspaceOpening,
  ];

  CollectionsState copyWith({
    List<CollectionNodeEntity>? collections,
    bool? isLoading,
    bool? saveFailed,
    CollectionLibrary? library,
    Object? workspaceOpening,
  }) {
    return CollectionsState(
      collections: collections ?? this.collections,
      library: library ?? this.library,
      workspaceOpening: workspaceOpening ?? this.workspaceOpening,
      isLoading: isLoading ?? this.isLoading,
      saveFailed: saveFailed ?? this.saveFailed,
    );
  }
}
