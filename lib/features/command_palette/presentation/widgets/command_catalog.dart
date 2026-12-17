// Build the live command snapshot for one palette opening.
part of 'package:getman/features/command_palette/presentation/widgets/command_palette.dart';

class _CommandCatalog {
  _CommandCatalog(this.widget, this.context);
  final CommandPalette widget;
  final BuildContext context;
  List<_Command> build() {
    final cmds = <_Command>[];
    _collectRequests(widget.collectionsBloc.state.collections, '', cmds);

    cmds.add(
      _Command(
        label: context.l10n.noEnvironment,
        subtitle: context.l10n.environmentLabel,
        icon: Icons.layers_clear_outlined,
        run: () =>
            widget.settingsBloc.add(const UpdateActiveEnvironmentId(null)),
      ),
    );
    for (final env in widget.environmentsBloc.state.environments) {
      cmds.add(
        _Command(
          label: env.name,
          subtitle: context.l10n.environmentLabel,
          icon: Icons.layers_outlined,
          run: () => widget.settingsBloc.add(UpdateActiveEnvironmentId(env.id)),
        ),
      );
    }

    for (final t in appThemes.values) {
      cmds.add(
        _Command(
          label: t.displayName,
          subtitle: context.l10n.themeLabel,
          icon: Icons.palette_outlined,
          run: () => widget.settingsBloc.add(UpdateThemeId(t.id)),
        ),
      );
    }

    // History source: newest-first (the repository already reverses insertion
    // order). Opens an UNLINKED tab from the stored, templated config —
    // matching history_list.dart verbatim (no collectionNodeId/Name) so a
    // re-send never compares against / overwrites a collection node, and the
    // {{var}} placeholders stay unresolved for re-sending under another env.
    // Fresh config id per open (copyWith would PIN the stored id): local script
    // approvals are keyed by config id, so tabs opened from the same history
    // entry must not inherit another request's approval — same reason
    // TabsBloc._onDuplicateTab mints withId(uuid). matchExtra folds in the
    // status code so the palette finds history by '404' etc., matching the
    // HISTORY tab's own search (URL/method/status code).
    for (final config in widget.historyBloc.state.history) {
      cmds.add(
        _Command(
          label: config.url.isEmpty ? context.l10n.noUrl : config.url,
          subtitle: context.l10n.historyLabel,
          icon: Icons.history,
          matchExtra: '${config.method} ${config.statusCode ?? ''}',
          run: () => widget.tabsBloc.add(
            AddTab(config: config.withId(const Uuid().v4())),
          ),
        ),
      );
    }
    cmds.addAll(_actions());
    return cmds;
  }

  Iterable<_Command> _actions() sync* {
    final strings = context.l10n;
    final tabs = widget.tabsBloc;
    final shell = widget.shell;
    yield action(strings.newTab, Icons.add, () => tabs.add(const AddTab()));
    yield action(
      strings.newPanel,
      Icons.dashboard_outlined,
      () => tabs.add(const AddPanel()),
    );
    if (shell == null) return;
    yield* _tools(shell);
    yield* _tabActions(shell);
    yield* _workspaceActions(shell);
  }

  _Command action(String label, IconData icon, VoidCallback run) => _Command(
    label: label,
    icon: icon,
    subtitle: context.l10n.actionLabel,
    run: run,
    action: true,
  );

  Iterable<_Command> _tools(BuildContext shell) sync* {
    final strings = context.l10n;
    yield _Command(
      label: strings.developerToolbox,
      subtitle: strings.actionLabel,
      icon: Icons.handyman_outlined,
      action: true,
      matchExtra: 'Developer Toolbox',
      run: () => unawaited(DeveloperToolboxDialog.show(shell)),
    );
    for (final tool in DeveloperTool.values) {
      yield _Command(
        label: tool.label(strings),
        subtitle: strings.developerToolbox,
        icon: tool.icon,
        action: true,
        matchExtra: tool.keywords,
        run: () => unawaited(DeveloperToolboxDialog.show(shell, initial: tool)),
      );
    }
    for (final item in toolCommands(shell, palette: true)) {
      yield _Command(
        label: item.label,
        action: true,
        subtitle: strings.workMenu,
        icon: item.icon,
        matchExtra: item.search,
        run: item.run,
      );
    }
  }

  Iterable<_Command> _tabActions(BuildContext shell) sync* {
    final strings = context.l10n;
    final tabs = widget.tabsBloc;
    final state = tabs.state;
    final tab = state.activeTab;
    void invoke(Intent intent) => Actions.maybeInvoke(shell, intent);
    if (tabs.canReopenClosedTab) {
      yield action(
        strings.reopenTab,
        Icons.restore,
        () => tabs.add(const ReopenClosedTab()),
      );
    }
    if (tab != null) {
      if (tab.playground == null) {
        yield _Command(
          label: strings.timeMachine,
          subtitle: strings.actionLabel,
          icon: Icons.history,
          action: true,
          matchExtra: 'Request Time Machine',
          run: () => unawaited(RequestTimeMachine.show(shell, tab.tabId)),
        );
        yield action(
          strings.playground,
          Icons.science_outlined,
          () => tabs.add(StartPlayground(tab.tabId)),
        );
      }
      yield action(
        strings.smartPaste,
        Icons.content_paste,
        () => unawaited(smartPaste(shell, tab.tabId)),
      );
      yield action(
        tab.isPinned ? strings.unpinTab : strings.pinTab,
        Icons.push_pin_outlined,
        () => tabs.add(ToggleTabPin(tab.tabId)),
      );
      yield action(
        strings.duplicate,
        Icons.copy,
        () => tabs.add(DuplicateTab(tab.tabId)),
      );
      if (state.isSplit || (!shell.isPhone && state.tabs.length > 1)) {
        yield action(
          state.isSplit ? strings.closeSplit : strings.splitView,
          Icons.vertical_split,
          () => tabs.add(SetSplitView(state.isSplit ? null : tab.tabId)),
        );
      }
      if (!tab.isSending && tab.config.url.isNotEmpty) {
        yield action(
          strings.sendRequest,
          Icons.send_outlined,
          () => invoke(const SendRequestIntent()),
        );
      }
    }
  }

  Iterable<_Command> _workspaceActions(BuildContext shell) sync* {
    final strings = context.l10n;
    final collections = widget.collectionsBloc;
    final tabs = widget.tabsBloc;
    final state = tabs.state;
    void invoke(Intent intent) => Actions.maybeInvoke(shell, intent);
    yield action(
      strings.saveAll,
      Icons.save_outlined,
      () => invoke(const SaveAllTabsIntent()),
    );
    yield action(
      strings.newFolder,
      Icons.create_new_folder_outlined,
      () => unawaited(
        NamePromptDialog.show(
          shell,
          title: strings.newFolder,
          hintText: strings.folderName,
          onConfirm: (name) => collections.add(AddFolder(name)),
        ),
      ),
    );
    yield action(
      strings.importCurl,
      Icons.terminal,
      () => unawaited(
        NamePromptDialog.show(
          shell,
          title: strings.importCurl,
          multiline: true,
          onConfirm: (text) async {
            final config = await importCurl(text.trim(), const Uuid().v4());
            if (!shell.mounted || tabs.isClosed) return;
            if (config == null) {
              if (shell.mounted) showAppSnackBar(shell, strings.invalidCurl);
              return;
            }
            tabs.add(AddTab(config: config));
          },
        ),
      ),
    );
    yield action(
      strings.settings,
      Icons.settings_outlined,
      () => unawaited(SettingsDialog.show(shell)),
    );
    yield action(
      strings.keyboardShortcuts,
      Icons.keyboard,
      () => invoke(const ShowShortcutsIntent()),
    );
    for (final panel in state.panels) {
      for (final open in panel.tabs) {
        yield _Command(
          label: open.titleWithFallback(strings.newRequest),
          subtitle: panel.name,
          icon: Icons.tab,
          matchExtra: open.config.url,
          run: () => tabs.add(ActivateTab(open.tabId)),
        );
      }
    }
  }

  void _collectRequests(
    List<CollectionNodeEntity> nodes,
    String path,
    List<_Command> out,
  ) {
    for (final node in nodes) {
      if (node.isFolder) {
        _collectRequests(
          node.children,
          path.isEmpty ? node.name : '$path / ${node.name}',
          out,
        );
      } else {
        final config = node.config;
        out.add(
          _Command(
            label: node.name,
            subtitle: path.isEmpty ? context.l10n.requestLabel : path,
            icon: Icons.http,
            matchExtra: config == null ? '' : '${config.method} ${config.url}',
            run: () => widget.tabsBloc.add(
              AddTab(
                config: config,
                collectionNodeId: node.id,
                collectionName: node.name,
              ),
            ),
          ),
        );
      }
    }
  }
}

class _Command {
  const _Command({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.run,
    this.action = false,
    this.matchExtra = '',
  });
  final String label;
  final String subtitle;
  final IconData icon;
  final bool action;
  final VoidCallback run;

  /// Extra text folded into the fuzzy-match string but NOT displayed — lets a
  /// saved request match by method + URL (and a history entry by method +
  /// status code) without changing the visible label/subtitle. Default `''`
  /// keeps environment/theme commands matching on label + subtitle only.
  final String matchExtra;

  String get searchText =>
      matchExtra.isEmpty ? '$label $subtitle' : '$label $subtitle $matchExtra';
}
