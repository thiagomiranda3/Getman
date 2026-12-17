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
    final hits = await compute<WorkspaceQuery, List<SearchHit>>(
      searchWorkspace,
      (
        text: query,
        savedOnly: saved,
        roots: state.collections,
        tags: state.library.tags,
        tabs: saved ? [] : all.toList(),
        history: saved ? [] : ctx.read<HistoryBloc>().state.history,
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

  AgentJson _organize() {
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
        collections.add(SaveSmartCollection(name, args.require('query')));
      case 'remove_smart':
        final label = name;
        final filter = library.smart[label];
        if (filter == null) {
          throw const FormatException('Unknown smart collection');
        }
        final bloc = collections;
        bloc.add(SaveSmartCollection(label, null));
        showAppSnackBar(
          ctx,
          ctx.l10n.deletedNamed(label),
          actionLabel: ctx.l10n.undo,
          duration: const Duration(seconds: 5),
          onAction: () => bloc.add(SaveSmartCollection(label, filter)),
        );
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
        if (t == null || !canRestore(collections.state.collections, t.node)) {
          throw const FormatException('Missing or conflicting deleted item');
        }
        collections.add(
          RestoreNodeSubtree(
            node: t.node,
            ancestorIds: t.ancestors,
            siblingIndex: t.index,
          ),
        );
    }
    return _Editor.ok;
  }
}
