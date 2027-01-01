// Collection nodes, examples and saving requests.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _CollectionsCommands on _Editor {
  String? _parent() {
    final parent = args.string('parent');
    if (parent != null && !node(parent).isFolder) {
      throw const FormatException('Parent is not a folder');
    }
    return parent;
  }

  AgentJson _list() {
    final parent = _parent();
    Iterable<AgentJson> walk(
      List<CollectionNodeEntity> nodes,
      String? parentId,
    ) sync* {
      for (final n in nodes) {
        if (_matches(n.name)) {
          yield {
            'node': n.id,
            'parent': parentId,
            'name': n.name,
            'folder': n.isFolder,
            'favorite': n.isFavorite,
            if (n.config != null) 'method': n.config!.method,
          };
        }
        if (parent == null) yield* walk(n.children, n.id);
      }
    }

    return args.page(
      'nodes',
      walk(
        parent == null ? collections.state.collections : node(parent).children,
        parent,
      ),
    );
  }

  Future<AgentJson> _collection() async {
    if (action == 'create_folder') {
      final id = _Editor.uuid.v4();
      collections.add(AddFolder(name, parentId: _parent(), id: id));
      await Future<void>.delayed(Duration.zero);
      return {'node': node(id).id};
    }
    final n = node(args.require('node'));
    final id = n.id;
    final example = args.containsKey('example')
        ? n.examples.firstWhereOrNull((e) => e.id == args['example']) ??
              (throw const FormatException('Unknown example'))
        : null;
    switch (action) {
      case 'inspect':
        return {
          'node': id,
          'name': n.name,
          'folder': n.isFolder,
          'description': n.description,
          'favorite': n.isFavorite,
          'variables': n.variables,
          'secretKeys': n.secretKeys.toList(),
          if (n.config != null) 'request': requestData(n.config!),
          'examples': [
            for (final e in n.examples)
              {'example': e.id, 'name': e.name, 'status': e.config.statusCode},
          ],
        };
      case 'open':
        if (example != null) {
          return await _open(example.config.withId(_Editor.uuid.v4()));
        }
        if (n.config == null) throw const FormatException('Choose a request');
        return await _open(n.config!, linked: n);
      case 'rename':
        collections.add(RenameNode(id, name));
        for (final t in all.where((t) => t.collectionNodeId == id)) {
          tabs.add(UpdateTab(t.copyWith(collectionName: name)));
        }
      case 'move':
        final parent = _parent();
        if (parent != null &&
            (parent == id ||
                CollectionsTreeHelper.findNode(n.children, parent) != null)) {
          throw const FormatException('Circular move');
        }
        // A reload may already be queued ahead of this command.
        final accepted = Completer<bool>();
        collections.add(MoveNode(id, parent, accepted: accepted));
        if (!await accepted.future) {
          throw const FormatException('Collection changed. Nothing was moved.');
        }
      case 'delete':
        deleteNodeWithUndo(ctx, n);
        if (n.isFolder) return _Editor.prompt;
      case 'favorite':
      case 'unfavorite':
        if (n.isFavorite != (action == 'favorite')) {
          collections.add(ToggleFavorite(id));
        }
      case 'describe':
        collections.add(
          UpdateNodeDescription(
            id,
            args.string('text') ??
                (throw const FormatException('Missing text')),
          ),
        );
      case 'variables':
        if (!n.isFolder) throw const FormatException('Choose a folder');
        final updated = args.variables(n.variables, n.secretKeys);
        collections.add(
          UpdateNodeVariables(id, updated.values, updated.secrets),
        );
      case 'save_example':
        return _saveExample(n);
      case 'rename_example':
        if (example == null) throw const FormatException('Missing example');
        collections.add(RenameExample(id, example.id, name));
      case 'delete_example':
        if (example == null) throw const FormatException('Missing example');
        final bloc = collections..add(DeleteExample(id, example.id));
        showAppSnackBar(
          ctx,
          ctx.l10n.deletedNamed(example.name),
          actionLabel: ctx.l10n.undo,
          duration: const Duration(seconds: 5),
          onAction: () => bloc.add(
            RestoreExample(
              nodeId: id,
              example: example,
              exampleIndex: n.examples.indexOf(example),
            ),
          ),
        );
    }
    return _Editor.ok;
  }

  AgentJson _saveExample(CollectionNodeEntity n) {
    final id = n.id;
    final t = tab;
    final r = t.response;
    if (n.isFolder || r == null || !canSetBaseline(r)) {
      throw const FormatException('Need a request and a text response');
    }
    final exampleId = _Editor.uuid.v4();
    collections.add(
      SaveExampleToNode(
        id,
        SavedExampleEntity(
          id: exampleId,
          name: name,
          capturedAt: DateTime.now(),
          config: t.config.copyWith(
            statusCode: r.statusCode,
            responseHeaders: r.headers,
            responseBody: r.body,
            durationMs: r.durationMs,
          ),
        ),
      ),
    );
    return {'example': exampleId};
  }

  Future<AgentJson> _save() async {
    final t = tab;
    ensureEditable(t);
    final existing = t.collectionNodeId;
    final copy = args.containsKey('name');
    if (!copy) {
      if (existing == null || node(existing).config == null) {
        throw const FormatException('Provide name to save as new');
      }
      if (args.containsKey('parent')) {
        throw const FormatException('Use collection move to change parent');
      }
    }
    final result = await saveReviewedRequest(
      tabs: tabs,
      collections: collections,
      source: tabs.openRevision(t),
      expected: collections.state.configById[existing],
      name: copy ? name : null,
      parentId: copy ? _parent() : null,
      linkCopy: existing == null,
      active: () =>
          active() &&
          ctx.mounted &&
          workspace.lookup(t.tabId)?.isSending == false,
    );
    guard();
    if (result == null) throw const FormatException('Request changed');
    return {
      'node': result.nodeId,
      if (copy) 'linked': result.linked else 'tab': t.tabId,
    };
  }
}
