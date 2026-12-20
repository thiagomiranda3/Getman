// Classifies a `{{var}}` name against the active environment (classify) or
// against both the environment and inherited collection layers
// (classifyLayered, environment wins) for the hover tooltip and
// autocomplete preview. Pure Dart, lives beside EnvironmentResolver so core
// widgets don't need to reach into a feature.

import 'package:equatable/equatable.dart';
import 'package:getman/core/utils/environment_resolver.dart';

/// How a `{{var}}` token resolves against the active environment.
enum VariableValueKind { resolved, secret, dynamicValue, unresolved }

/// The classification of a single variable name for the hover tooltip.
class ResolvedVariable extends Equatable {
  const new({
    required this.name,
    required this.kind,
    this.value,
    this.environmentName,
  });

  final String name;
  final VariableValueKind kind;

  /// The value to display: the resolved string for resolved/secret kinds, a
  /// freshly-generated sample for dynamicValue, or null for unresolved.
  final String? value;

  /// Active environment display name; null when no environment is active.
  final String? environmentName;

  @override
  List<Object?> get props => [name, kind, value, environmentName];
}

/// Classifies a variable name against the active environment. Pure Dart — no
/// Flutter, no Hive. Lives beside [EnvironmentResolver] in core/utils so core
/// widgets can depend on it without reaching into a feature.
class VariableResolutionHelper {
  const new _();

  static ResolvedVariable classify({
    required String name,
    required Map<String, String> variables,
    required Set<String> secretKeys,
    required String? environmentName,
  }) {
    final key = EnvironmentResolver.sourceKey(name, variables);
    if (key != name) {
      return _transform(name, variables, secretKeys, environmentName);
    }
    // An env var always wins over a dynamic name of the same spelling, matching
    // EnvironmentResolver.resolve.
    if (variables.containsKey(name)) {
      return ResolvedVariable(
        name: name,
        kind: secretKeys.contains(name)
            ? VariableValueKind.secret
            : VariableValueKind.resolved,
        value: variables[name],
        environmentName: environmentName,
      );
    }
    if (EnvironmentResolver.isDynamic(name)) {
      return ResolvedVariable(
        name: name,
        kind: VariableValueKind.dynamicValue,
        value: EnvironmentResolver.resolveDynamic(name),
        environmentName: environmentName,
      );
    }
    return ResolvedVariable(
      name: name,
      kind: VariableValueKind.unresolved,
      environmentName: environmentName,
    );
  }

  static ResolvedVariable _transform(
    String name,
    Map<String, String> variables,
    Set<String> secretKeys,
    String? environmentName,
  ) {
    final token = '{{$name}}';
    final masked = EnvironmentResolver.dependencies([
      token,
    ], variables).any(secretKeys.contains);
    final value = masked ? null : EnvironmentResolver.resolve(token, variables);
    return ResolvedVariable(
      name: name,
      environmentName: environmentName,
      kind: masked
          ? VariableValueKind.secret
          : value == token
          ? VariableValueKind.unresolved
          : VariableValueKind.resolved,
      value: value == token ? null : value,
    );
  }

  /// Like [classify] but aware of both layers: the active environment overrides
  /// the collection layer (env wins). A collection-sourced value reports its
  /// source as `'Collection'` via [ResolvedVariable.environmentName] so the
  /// hover tooltip renders `from Collection`.
  static ResolvedVariable classifyLayered({
    required String name,
    required Map<String, String> collectionVariables,
    required Set<String> collectionSecrets,
    required Map<String, String> environmentVariables,
    required Set<String> environmentSecrets,
    required String? environmentName,
  }) {
    if (name.startsWith(r'$') &&
        !environmentVariables.containsKey(name) &&
        !collectionVariables.containsKey(name)) {
      final variables = {...collectionVariables, ...environmentVariables};
      final key = EnvironmentResolver.sourceKey(name, variables);
      if (key != name) {
        return _transform(
          name,
          variables,
          {...collectionSecrets, ...environmentSecrets},
          environmentVariables.containsKey(key)
              ? environmentName
              : 'Collection',
        );
      }
    }
    if (environmentVariables.containsKey(name)) {
      return ResolvedVariable(
        name: name,
        kind: environmentSecrets.contains(name)
            ? VariableValueKind.secret
            : VariableValueKind.resolved,
        value: environmentVariables[name],
        environmentName: environmentName,
      );
    }
    if (collectionVariables.containsKey(name)) {
      return ResolvedVariable(
        name: name,
        kind: collectionSecrets.contains(name)
            ? VariableValueKind.secret
            : VariableValueKind.resolved,
        value: collectionVariables[name],
        environmentName: 'Collection',
      );
    }
    if (EnvironmentResolver.isDynamic(name)) {
      return ResolvedVariable(
        name: name,
        kind: VariableValueKind.dynamicValue,
        value: EnvironmentResolver.resolveDynamic(name),
        environmentName: environmentName,
      );
    }
    return ResolvedVariable(
      name: name,
      kind: VariableValueKind.unresolved,
      environmentName: environmentName,
    );
  }
}
