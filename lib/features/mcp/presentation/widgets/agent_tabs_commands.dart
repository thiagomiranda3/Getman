// Live tab operations and request lifecycle.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _TabsCommands on _Editor {
  Future<AgentJson> _tab() async {
    final t = tab;
    final id = t.tabId;
    switch (action) {
      case 'close':
        return _closeTab(t);
      case 'duplicate':
        return await _open(requestOnly(t.config).withId(_Editor.uuid.v4()));
      case 'pin':
      case 'unpin':
        if (t.isPinned != (action == 'pin')) tabs.add(ToggleTabPin(id));
      case 'move':
        if (t.playground != null) {
          throw const FormatException('Save the Playground first');
        }
        tabs.add(MoveTabToPanel(id, panel().id));
      case 'reorder':
        final owner = tabs.state.panels.firstWhere(
          (p) => p.tabs.byId(id) != null,
        );
        final index = args.index(owner.tabs.length);
        if (owner.tabs[index].isPinned != t.isPinned) {
          throw const FormatException('Cannot cross pin boundary');
        }
        tabs.add(ReorderTabs(owner.tabs.indexOf(t), index, panelId: owner.id));
      case 'split':
        if (tabs.state.tabs.length < 2 || tabs.state.tabs.byId(id) == null) {
          throw const FormatException('Need two tabs in the active panel');
        }
        tabs.add(SetSplitView(id));
      case 'group':
        final group =
            args.string('name') ??
            (throw const FormatException('Missing name'));
        library.group(
          id,
          group.isEmpty ? null : group,
          library.state.data.colors[group] ?? 0,
        );
      case 'cancel':
        tabs.add(CancelRequest(id));
      case 'history':
        final entry = args.require('entry');
        if (!t.responseHistory.any((e) => e.id == entry)) {
          throw const FormatException('Unknown history entry');
        }
        tabs.add(ViewResponseHistoryEntry(tabId: id, entryId: entry));
      case 'baseline':
        final r = t.response;
        if (r == null || !canSetBaseline(r)) {
          throw const FormatException('No comparable response');
        }
        await journal.setBaseline(t.config.id, r);
      case 'checkpoint':
        await journal.checkpoint(t.config, name: args.string('name'));
      case 'revisions':
      case 'restore':
        return await _revisions(t);
      case 'apply_playground':
        ensureEditable(t);
        if (t.playground == null ||
            workspace.lookup(t.playground!.tabId)?.isSending != false) {
          throw const FormatException('No editable source');
        }
        tabs.add(ApplyPlayground(id));
      case 'revert':
        ensureEditable(t);
        final c = collections.state.configById[t.collectionNodeId];
        if (c == null) throw const FormatException('No saved request');
        tabs.add(RevertTab(tabId: id, savedConfig: c));
    }
    return _Editor.ok;
  }

  AgentJson _closeTab(HttpRequestTabEntity t) {
    final id = t.tabId;
    if (ctx.read<TabDirtyChecker>()(
      tab: t,
      savedConfigs: collections.state.configById,
    )) {
      final s = ctx.l10n;
      unawaited(
        ConfirmDialog.show(
          ctx,
          title: s.unsaved,
          message: s.closeWarning,
          confirmLabel: s.closeAnyway,
          onConfirm: () {
            if (active() && workspace.lookup(id)?.config == t.config) {
              tabs.add(RemoveTab(id));
            }
          },
        ),
      );
      return _Editor.prompt;
    }
    tabs.add(RemoveTab(id));
    return _Editor.ok;
  }

  Future<AgentJson> _revisions(HttpRequestTabEntity t) async {
    final id = t.tabId;
    final revisions = await journal.revisions(t.config.id);
    if (action == 'revisions') {
      return {
        'revisions': [
          for (final r in revisions)
            {
              'name': r.name,
              'timestamp': r.capturedAt,
              'method': r.config.method,
              'url': r.config.url,
            },
        ],
      };
    }
    guard();
    if (workspace.lookup(id)?.config != t.config) {
      throw const FormatException('Request changed');
    }
    ensureEditable(t);
    tabs.add(
      RestoreRevision(id, revisions[args.index(revisions.length)].config),
    );
    return _Editor.ok;
  }
}
