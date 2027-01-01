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
        deleteEnvironmentWithUndo(
          ctx,
          env,
          // Desktop approval is bound to this session and snapshot.
          canDelete: () => active() && envs.state.environments.contains(env),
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
