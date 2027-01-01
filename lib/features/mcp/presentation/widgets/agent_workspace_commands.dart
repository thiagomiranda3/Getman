// Panel selection, layout and tab opening.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _WorkspaceCommands on _Editor {
  AgentJson _layout() {
    final s = tabs.state;
    return {
      'activePanel': s.activePanelId,
      'activeTab': s.activePanel?.activeTabId,
      'splitLeft': s.splitLeftId,
      'splitRight': s.splitRightId,
      'panels': [
        for (final p in s.panels)
          {
            'panel': p.id,
            'name': p.name,
            'activeTab': p.activeTabId,
            'tabs': [
              for (final t in p.tabs)
                {
                  'tab': t.tabId,
                  'method': t.config.method,
                  'protocol': t.config.kind.name,
                  'url': t.config.url,
                  'node': t.collectionNodeId,
                  'name': t.collectionName,
                  'group': library.state.data.groups[t.tabId],
                  'pinned': t.isPinned,
                  'playground': t.playground != null,
                  'sending': t.isSending,
                },
            ],
          },
      ],
    };
  }

  Future<AgentJson> _open(
    HttpRequestConfigEntity c, {
    CollectionNodeEntity? linked,
  }) => _addTab(
    AddTab(
      config: c,
      collectionNodeId: linked?.id,
      collectionName: linked?.name,
      response: c.statusCode == null
          ? null
          : HttpResponseEntity(
              statusCode: c.statusCode!,
              body: c.responseBody ?? '',
              headers: c.responseHeaders ?? const {},
              durationMs: c.durationMs ?? 0,
            ),
    ),
  );

  Future<AgentJson> _addTab(AddTab event) async {
    final id = event.collectionNodeId;
    tabs.add(event);
    await Future<void>.delayed(Duration.zero);
    final created = all.firstWhereOrNull(
      (t) => id == null
          ? t.config.id == event.config?.id
          : t.collectionNodeId == id,
    );
    if (created == null) throw const FormatException('Could not open tab');
    return {'tab': created.tabId, 'node': id};
  }

  Future<void> _reorder(WorkspaceOrder order, int from, int to) async {
    if (tabs.isClosed) throw const FormatException('Window unavailable');
    final accepted = Completer<bool>();
    tabs.add(
      order.move(
        from,
        to,
        accepted: accepted,
        current: () => active() && ctx.mounted,
      ),
    );
    final applied = await accepted.future;
    guard();
    if (!applied) {
      throw FormatException(
        order is TabOrder ? 'Tab order changed' : 'Panel order changed',
      );
    }
  }

  Future<AgentJson> _panel() async {
    if (action == 'create') {
      final before = tabs.state.panels.map((p) => p.id).toSet();
      tabs.add(AddPanel(name: args.string('name')));
      await Future<void>.delayed(Duration.zero);
      final added = tabs.state.panels.firstWhere((p) => !before.contains(p.id));
      return {'panel': added.id, 'name': added.name};
    }
    final p = panel();
    switch (action) {
      case 'rename':
        final renamed = await renameReviewedPanel(
          tabs,
          tabs.state.panelOrigin(p),
          name,
          current: () => active() && ctx.mounted,
        );
        guard();
        if (!renamed) throw const FormatException('Panel changed');
      case 'activate':
        tabs.add(SetActivePanel(p.id));
      case 'reorder':
        final state = tabs.state;
        await _reorder(
          PanelOrder.capture(state),
          state.panels.indexWhere((item) => item.id == p.id),
          args.index(state.panels.length),
        );
      case 'close':
        if (tabs.isClosed || tabs.state.isLoading) {
          throw const FormatException('Panel changed');
        }
        if (tabs.state.panels.length == 1) {
          throw const FormatException('Keep at least one panel');
        }
        unawaited(closePanelWithSavePrompt(ctx, p.id));
        return _Editor.prompt;
    }
    return _Editor.ok;
  }
}
