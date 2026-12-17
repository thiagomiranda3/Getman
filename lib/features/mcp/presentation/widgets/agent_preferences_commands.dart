// Environment and settings commands.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _PreferencesCommands on _Editor {
  AgentJson _environments() {
    final envs = ctx.read<EnvironmentsBloc>();
    final list = envs.state.environments;
    final selected = settings.state.settings.activeEnvironmentId;
    if (action == 'list') {
      return {
        'active': selected,
        'environments': [
          for (final e in list) {'environment': e.id, 'name': e.name},
        ],
      };
    }
    if (action == 'create') {
      final vars = args.variables({}, {});
      final env = EnvironmentEntity(
        name: name,
        variables: vars.values,
        secretKeys: vars.secrets,
      );
      envs.add(AddEnvironment(env));
      return {'environment': env.id};
    }
    final id = args.string('environment');
    final env = list.firstWhereOrNull((e) => e.id == id);
    if (action == 'activate' && (env != null || id == null)) {
      settings.add(UpdateActiveEnvironmentId(id));
      return _Editor.ok;
    }
    if (env == null) throw const FormatException('Environment not found');
    switch (action) {
      case 'inspect':
        return {
          'name': env.name,
          'variables': env.variables,
          'secretKeys': env.secretKeys.toList(),
        };
      case 'edit':
        final vars = args.variables(env.variables, env.secretKeys);
        envs.add(
          UpdateEnvironment(
            env.copyWith(
              name: args.containsKey('name') ? name : null,
              variables: vars.values,
              secretKeys: vars.secrets,
            ),
            previous: env,
          ),
        );
      case 'delete':
        final s = ctx.l10n;
        final messenger = ScaffoldMessenger.of(ctx);
        unawaited(
          ConfirmDialog.show(
            ctx,
            title: s.deleteEnvQuestion,
            message: s.deleteEnvWarning(env.name),
            onConfirm: () {
              if (!active() || !envs.state.environments.contains(env)) return;
              final wasActive =
                  settings.state.settings.activeEnvironmentId == id;
              envs.add(DeleteEnvironment(env.id));
              if (wasActive) {
                settings.add(const UpdateActiveEnvironmentId(null));
              }
              showAppSnackBarVia(
                messenger,
                s.deletedNamed(env.name),
                actionLabel: s.undo,
                duration: const Duration(seconds: 5),
                onAction: () {
                  envs.add(AddEnvironment(env));
                  if (wasActive) {
                    settings.add(UpdateActiveEnvironmentId(env.id));
                  }
                },
              );
            },
          ),
        );
        return _Editor.prompt;
    }
    return _Editor.ok;
  }

  Future<AgentJson> _settings() async {
    final theme = args.string('theme');
    if (theme != null && !appThemes.containsKey(theme)) {
      throw const FormatException('Unknown theme');
    }
    if (theme != null) settings.add(UpdateThemeId(theme));
    final lang = args.string('language');
    if (lang != null) {
      settings.add(UpdateLanguageCode(lang == 'system' ? null : lang));
    }
    if (args['dark'] case final bool v) {
      settings.add(UpdateDarkMode(isDarkMode: v));
    }
    if (args['compact'] case final bool v) {
      settings.add(UpdateCompactMode(isCompactMode: v));
    }
    if (args['zen'] case final bool v) {
      if (library.state.zen != v) library.toggleZen();
    }
    await Future<void>.delayed(Duration.zero);
    guard();
    final s = settings.state.settings;
    return {
      'theme': s.themeId,
      'themes': appThemes.keys.toList(),
      'language': s.languageCode ?? 'system',
      'dark': s.isDarkMode,
      'compact': s.isCompactMode,
      'zen': library.state.zen,
    };
  }
}
