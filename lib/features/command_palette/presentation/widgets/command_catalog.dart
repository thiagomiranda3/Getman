// Build the live command snapshot for one palette opening.
part of 'package:getman/features/command_palette/presentation/widgets/command_palette.dart';

class _CommandCatalog {
  new(this.widget, this.context)
    : _origin = CollectionActionOrigin.capture(
        widget.shell ?? context,
        widget.collectionsBloc,
      );

  final CollectionActionOrigin _origin;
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
      final id = env.id;
      cmds.add(
        _Command.target(
          label: env.name,
          subtitle: context.l10n.environmentLabel,
          icon: Icons.layers_outlined,
          resolve: () {
            final live = widget.environmentsBloc.state.environments;
            if (!live.any((item) => item.id == id)) return null;
            return () => widget.settingsBloc.add(UpdateActiveEnvironmentId(id));
          },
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

    // Capture the row ID, never the response. Resolve the current snapshot
    // only on selection. A repeated send can replace an old search result.
    for (final config in widget.historyBloc.state.history) {
      final id = config.id;
      cmds.add(
        _Command.target(
          label: config.url.isEmpty ? context.l10n.noUrl : config.url,
          subtitle: context.l10n.historyLabel,
          icon: Icons.history,
          matchExtra: '${config.method} ${config.statusCode ?? ''}',
          resolve: () {
            final entry = widget.historyBloc.state.entryById(id);
            if (entry == null) return null;
            return () => widget.tabsBloc.add(AddTab.fromHistory(entry));
          },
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
    final draft = state.activeDraft;
    bool current() => shell.mounted && tabs.state.activeDraft == draft;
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
          run: () {
            if (current()) unawaited(RequestTimeMachine.show(shell, tab.tabId));
          },
        );
        yield action(strings.playground, Icons.science_outlined, () {
          if (current()) tabs.add(StartPlayground(tab.tabId));
        });
      }
      yield action(strings.smartPaste, Icons.content_paste, () {
        if (current()) unawaited(smartPaste(shell, tab.tabId));
      });
      yield action(
        tab.isPinned ? strings.unpinTab : strings.pinTab,
        Icons.push_pin_outlined,
        () {
          if (current() && tabs.state.activeTab?.isPinned == tab.isPinned) {
            tabs.add(ToggleTabPin(tab.tabId));
          }
        },
      );
      yield action(strings.duplicate, Icons.copy, () {
        if (current()) tabs.add(DuplicateTab(tab.tabId));
      });
      if (state.isSplit || (!shell.isPhone && state.tabs.length > 1)) {
        yield action(
          state.isSplit ? strings.closeSplit : strings.splitView,
          Icons.vertical_split,
          () {
            final live = tabs.state;
            if (current() &&
                state.splitLeftId == live.splitLeftId &&
                state.splitRightId == live.splitRightId) {
              tabs.add(SetSplitView(state.isSplit ? null : tab.tabId));
            }
          },
        );
      }
      if (!tab.isSending && tab.config.url.isNotEmpty) {
        final environment =
            widget.settingsBloc.state.settings.activeEnvironmentId;
        yield action(strings.sendRequest, Icons.send_outlined, () {
          // The intent resolves the active tab after the dialog closes.
          // Keep that target, visit, body and environment tied to the row.
          if (!current() ||
              tabs.state.activeTab?.executionId != tab.executionId ||
              widget.settingsBloc.state.settings.activeEnvironmentId !=
                  environment) {
            if (shell.mounted) showAppSnackBar(shell, strings.workNotSent);
            return;
          }
          Actions.maybeInvoke(shell, const SendRequestIntent());
        });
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
    yield _Command.target(
      label: strings.newFolder,
      subtitle: strings.actionLabel,
      icon: Icons.create_new_folder_outlined,
      action: true,
      resolve: () => !_origin.current()
          ? null
          : () {
              // Dialog actions run after the palette has popped.
              if (_origin.current()) {
                unawaited(showNewFolderDialog(shell, collections));
              }
            },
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
        final id = open.tabId;
        yield _Command.target(
          label: open.titleWithFallback(strings.newRequest),
          subtitle: panel.name,
          icon: Icons.tab,
          matchExtra: open.config.url,
          resolve: () => tabs.state.findTab(id) == null
              ? null
              : () => tabs.add(ActivateTab(id)),
        );
      }
    }
  }

  VoidCallback? _resolveRequest(String id) {
    if (!_origin.current()) return null;
    final node = CollectionsTreeHelper.findNode(
      widget.collectionsBloc.state.collections,
      id,
    );
    if (node == null || node.isFolder) return null;
    return () => widget.tabsBloc.add(
      AddTab(
        config: node.config,
        collectionNodeId: node.id,
        collectionName: node.name,
      ),
    );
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
        final id = node.id;
        out.add(
          _Command.target(
            label: node.name,
            subtitle: path.isEmpty ? context.l10n.requestLabel : path,
            icon: Icons.http,
            matchExtra: config == null ? '' : '${config.method} ${config.url}',
            resolve: () => _resolveRequest(id),
          ),
        );
      }
    }
  }
}

class _Command {
  new({
    required this.label,
    required this.subtitle,
    required this.icon,
    required VoidCallback run,
    this.action = false,
    this.matchExtra = '',
  }) : resolve = (() => run);

  new target({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.resolve,
    this.action = false,
    this.matchExtra = '',
  });
  final String label;
  final String subtitle;
  final IconData icon;
  final bool action;
  // A disappearing target has no action. Resolve once at activation, so
  // refreshing the list never redirects a selection to another object.
  final VoidCallback? Function() resolve;

  /// Extra text folded into the fuzzy-match string but NOT displayed — lets a
  /// saved request match by method + URL (and a history entry by method +
  /// status code) without changing the visible label/subtitle. Default `''`
  /// keeps environment/theme commands matching on label + subtitle only.
  final String matchExtra;

  String get searchText =>
      matchExtra.isEmpty ? '$label $subtitle' : '$label $subtitle $matchExtra';
}
