// Request history, imports, exports and snippets.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _LibraryCommands on _Editor {
  Future<AgentJson> _history() async {
    final history = ctx.read<HistoryBloc>().state.history;
    if (action == 'list') {
      return args.page(
        'history',
        history
            .where((c) => _matches(c.url))
            .map(
              (c) => <String, Object?>{
                'entry': c.id,
                'method': c.method,
                'url': c.url,
                'status': c.statusCode,
                'sentAt': c.sentAt?.toIso8601String(),
              },
            ),
      );
    }
    final c = history.firstWhereOrNull((c) => c.id == args['entry']);
    if (c == null) throw const FormatException('History entry not found');
    return await _addTab(AddTab.fromHistory(c));
  }

  Future<AgentJson> _importRequest() async {
    final text = args.require('text');
    if (action == 'curl') {
      final c = await importCurl(text, _Editor.uuid.v4());
      guard();
      if (c == null ||
          c.bodyFilePath != null ||
          c.formFields.any((f) => f.isFile)) {
        throw const FormatException('Expected cURL without local files');
      }
      return await _open(c);
    }
    final data = await compute(readRequests, (
      har: action == 'har',
      text: text,
      sensitive: false,
    ));
    guard();
    if (data.items.isEmpty) {
      throw const FormatException('No supported requests');
    }
    final index = args.containsKey('index') ? args.index(data.items.length) : 0;
    final item = data.items[index];
    return {
      ...await _open(item.config),
      'available': data.items.length,
      'skipped': data.skipped,
      'name': item.name,
    };
  }

  Future<AgentJson> _export() async {
    if (action == 'postman') {
      final selected = node(args.require('node'));
      if (CredentialReview.scan([selected]).isNotEmpty) {
        throw const FormatException('Review credentials before exporting');
      }
      final text = await compute(PostmanCollectionMapper.toJson, selected);
      guard();
      return {'text': text};
    }
    final t = tab;
    if (t.config.kind != RequestKind.http) {
      throw const FormatException('HTTP only');
    }
    if (action == 'http') {
      return {
        'text': writeHttp([(name: t.displayTitle, config: t.config)]),
      };
    }
    final target = CodeGenTarget.values.byName(action);
    final snapshot = workspace.snapshot(t);
    final text = await generateRequestSnippet(
      snapshot.folders.apply(t.config),
      target,
      inheritedScripts: snapshot.folders.hooks.isNotEmpty,
      variables: args['resolve'] == true ? snapshot.resolved : null,
    );
    guard();
    return {'text': text};
  }

  AgentJson _snippets() {
    if (library.state.loadFailed) {
      throw const FormatException('Snippet library unavailable');
    }
    final snippets = library.state.data.snippets;
    if (action == 'list') {
      return {
        'snippets': [
          for (final entry in snippets.entries)
            {
              'name': entry.key,
              'kind': entry.value.kind.name,
              'text': entry.value.text,
            },
        ],
      };
    }
    if (action == 'save') {
      library.snippet(name, (
        kind: SnippetKind.values.byName(args.require('kind')),
        text: args.require('text'),
      ));
    } else {
      final item = snippets[name];
      if (item == null) throw const FormatException('Unknown snippet');
      if (action == 'delete') {
        final label = name;
        final undo = SnippetUndo();
        library.removeSnippet(label, item, undo);
        if (!undo.accepted) {
          throw const FormatException('Snippet changed');
        }
        showAppSnackBar(
          ctx,
          ctx.l10n.deletedNamed(label),
          actionLabel: ctx.l10n.undo,
          duration: const Duration(seconds: 5),
          onAction: undo.restore,
        );
        return _Editor.ok;
      }
      final t = tab;
      ensureEditable(t);
      tabs.add(
        UpdateTab(
          t.copyWith(config: insertSnippet(t.config, item, replace: false)),
        ),
      );
    }
    return _Editor.ok;
  }
}
