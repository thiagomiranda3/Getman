// Workspace search and organization.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _SearchCommands on _Editor {
  Future<AgentJson> _search() async {
    final state = collections.state;
    final saved = args.containsKey('name');
    final query = saved ? state.library.smart[name] : args.string('query');
    if (query == null || query.trim().isEmpty) {
      throw const FormatException('Missing query or unknown smart collection');
    }
    final sources = workspaceSearchSources(query, savedOnly: saved);
    final hits = await compute<WorkspaceQuery, List<SearchHit>>(
      searchWorkspace,
      (
        text: query,
        savedOnly: saved,
        roots: sources.tree ? state.collections : const [],
        tags: sources.tree ? state.library.tags : const {},
        tabs: sources.tabs ? workspaceTabInputs(all) : const [],
        history: sources.history
            ? ctx.read<HistoryBloc>().state.history
            : const [],
      ),
    );
    return args.page(
      'results',
      hits.map(
        (h) => <String, Object?>{
          'source': h.source.name,
          'id': h.id,
          'node': h.node,
          'title': h.title,
          'method': h.method,
          'tags': h.tags.toList(),
        },
      ),
    );
  }

  Future<AgentJson> _organize() async {
    final library = collections.state.library;
    switch (action) {
      case 'tags':
        final n = node(args.require('node'));
        final tags = args['tags'] as List<Object?>?;
        if (tags == null) return {'tags': library.tags[n.id]?.toList() ?? []};
        collections.add(SetNodeTags(n.id, tags.cast<String>().toSet()));
      case 'smart':
        return {'smart': library.smart};
      case 'save_smart':
        final label = name.trim();
        final saved = await applySmartFilter(
          collections,
          label,
          expected: library.smart[label],
          query: args.require('query'),
          canApply: () => active() && ctx.mounted,
        );
        guard();
        if (!saved) throw const FormatException('Smart collection changed');
      case 'remove_smart':
        final label = name;
        final filter = library.smart[label];
        if (filter == null) {
          throw const FormatException('Unknown smart collection');
        }
        final removed = await deleteSmartCollectionWithUndo(
          ctx,
          collections,
          label,
          filter,
          canApply: () => active() && ctx.mounted,
        );
        guard();
        if (!removed) throw const FormatException('Smart collection changed');
      case 'trash':
        return {
          'trash': [
            for (final item in library.trash.values)
              {
                'node': item.node.id,
                'name': item.node.name,
                'deletedAt': item.deletedAt,
              },
          ],
        };
      case 'restore':
        final t = library.trash[args.require('node')];
        if (t == null) {
          throw const FormatException('Missing or conflicting deleted item');
        }
        final origin = CollectionActionOrigin.capture(ctx, collections);
        final accepted = Completer<bool>();
        collections.add(
          RestoreNodeSubtree.fromTrash(
            t,
            canApply: () => active() && ctx.mounted && origin.current(),
            accepted: accepted,
          ),
        );
        final restored = await accepted.future;
        guard();
        if (!restored) {
          throw const FormatException('Missing or conflicting deleted item');
        }
    }
    return _Editor.ok;
  }
}
