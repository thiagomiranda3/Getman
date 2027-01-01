// Live tab operations and request lifecycle. Closing a linked editor needs
// the local save and the original tab ownership, even after a dialog.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _TabsCommands on _Editor {
  Future<AgentJson> _tab() async {
    final t = tab;
    final id = t.tabId;
    if (t.playground != null &&
        (action == 'checkpoint' || action == 'baseline')) {
      throw const FormatException('Save the Playground first');
    }
    switch (action) {
      case 'close':
        return await _closeTab(t);
      case 'duplicate':
        if (t.playground case final source?) {
          // The source can be in a background panel. Open the copy here,
          // just as for an ordinary duplicate, without persisting it.
          final created = _Editor.uuid.v4();
          tabs.add(
            StartPlayground(
              id,
              createdTabId: created,
              expectedPlayground: source,
            ),
          );
          await Future<void>.delayed(Duration.zero);
          guard();
          if (workspace.lookup(created)?.playground != source) {
            throw const FormatException('Playground changed');
          }
          return {'tab': created, 'node': null};
        }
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
        await _reorder(
          TabOrder.capture(tabs.state, owner),
          owner.tabs.indexWhere((tab) => tab.tabId == id),
          index,
        );
      case 'split':
        if (tabs.state.tabs.length < 2 || tabs.state.tabs.byId(id) == null) {
          throw const FormatException('Need two tabs in the active panel');
        }
        tabs.add(SetSplitView(id));
      case 'group':
        if (library.state.loadFailed) {
          throw const FormatException('Tab groups unavailable');
        }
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
        final review = tabs.reviewPlayground(id);
        if (review == null) throw const FormatException('No editable source');
        guard();
        if (!await tabs.applyPlayground(review)) {
          throw const FormatException('Request changed');
        }
      case 'revert':
        ensureEditable(t);
        final c = collections.state.configById[t.collectionNodeId];
        if (c == null) throw const FormatException('No saved request');
        final target = tabs.openRevision(t);
        await collections.waitForPendingEdits();
        guard();
        if (tabs.isClosed) throw const FormatException('Window unavailable');
        final accepted = Completer<bool>();
        tabs.add(
          RevertTab(
            target: target,
            savedConfig: c,
            readSaved: (nodeId) =>
                active() &&
                    ctx.mounted &&
                    !collections.isClosed &&
                    workspace.lookup(id)?.isSending == false
                ? collections.state.configById[nodeId]
                : null,
            accepted: accepted,
          ),
        );
        final applied = await accepted.future;
        guard();
        if (!applied) throw const FormatException('Request changed');
    }
    return _Editor.ok;
  }

  Future<AgentJson> _closeTab(HttpRequestTabEntity t) async {
    final id = t.tabId;
    final panelId = tabs.state.panels
        .firstWhere((p) => p.tabs.byId(id) != null)
        .id;
    final nodeId = t.collectionNodeId;
    final pending =
        nodeId != null && collections.unconfirmedRequestIds.contains(nodeId);
    final dirty =
        ctx.read<TabDirtyChecker>()(
          tab: t,
          savedConfigs: collections.state.configById,
        ) ||
        pending && collections.state.saveFailed;
    final accepted = dirty ? null : Completer<bool>();
    final remove = RemoveTab(
      id,
      approvedConfig: t.config,
      approvedRevision: tabs.openRevision(t),
      approvedPanelId: panelId,
      accepted: accepted,
    );
    bool sameWorkspace() =>
        !tabs.isClosed &&
        !collections.isClosed &&
        identical(ctx.read<TabsBloc>(), tabs) &&
        identical(ctx.read<CollectionsBloc>(), collections);

    bool current() {
      final live = tabs.state.panels.byId(panelId)?.tabs.byId(id);
      return live != null &&
          remove.matches(panelId, live, tabs.openRevision(live)) &&
          sameWorkspace();
    }

    if (accepted == null) {
      final s = ctx.l10n;
      unawaited(
        ConfirmDialog.show(
          ctx,
          title: s.unsaved,
          message: s.closeWarning,
          confirmLabel: s.closeAnyway,
          onConfirm: () {
            if (active() && ctx.mounted && current()) tabs.add(remove);
          },
        ),
      );
      return _Editor.prompt;
    }
    if (pending) {
      final saved = await collections.confirmRequestSaves({nodeId});
      guard();
      if (!current() || collections.state.configById[nodeId] != t.config) {
        throw const FormatException('Request changed');
      }
      if (!saved) {
        throw const FormatException('Request not saved. Retry in Getman.');
      }
    }
    tabs.add(remove);
    final removed = await accepted.future;
    guard();
    if (!removed || !sameWorkspace() || workspace.lookup(id) != null) {
      throw const FormatException('Request changed');
    }
    return _Editor.ok;
  }

  Future<AgentJson> _revisions(HttpRequestTabEntity t) async {
    final target = tabs.openRevision(t);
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
    ensureEditable(t);
    final config = revisions[args.index(revisions.length)].config;
    if (!await tabs.restoreRevision(target, config)) {
      throw const FormatException('Request changed');
    }
    return _Editor.ok;
  }
}
