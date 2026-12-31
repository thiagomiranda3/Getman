// Domain entity for an environment: name + a flat variables map + a set of
// secretKeys flagging which variables render masked in the editor/export.

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:uuid/uuid.dart';

class EnvironmentEntity extends Equatable {
  new({
    required this.name,
    String? id,
    this.variables = const {},
    this.secretKeys = const {},
    this.restricted = const {},
  }) : id = id ?? const Uuid().v4();
  final String id;
  final String name;
  final Map<String, String> variables;

  /// Names of variables flagged secret: rendered masked in the editor and
  /// masked on export. Resolution at send time is unaffected.
  final Set<String> secretKeys;

  // Separate from variables so export, code generation and scripts cannot
  // resolve these values. Masking also shadows an identically named folder key.
  final Map<String, RestrictedSecret> restricted;
  Map<String, String> get previewVariables => restricted.isEmpty
      ? variables
      : {...variables, for (final key in restricted.keys) key: '***'};
  Set<String> get maskedKeys => {...secretKeys, ...restricted.keys};

  /// Apply the lock with every newly masked or edited secret. A script
  /// might have removed the value and its lock since the editor opened.
  /// Unchanged rows still respect the current state of the environment.
  Iterable<String> secretEditsSince(EnvironmentEntity previous) =>
      secretKeys.where(
        (key) =>
            !previous.secretKeys.contains(key) ||
            previous.variables[key] != variables[key],
      );

  EnvironmentEntity copyWith({
    String? name,
    Map<String, String>? variables,
    Set<String>? secretKeys,
    Map<String, RestrictedSecret>? restricted,
  }) {
    return EnvironmentEntity(
      id: id,
      name: name ?? this.name,
      variables: variables ?? this.variables,
      secretKeys: secretKeys ?? this.secretKeys,
      restricted: restricted ?? this.restricted,
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    variables,
    // Variable ORDER is user-editable (B2 row reorder in the env editor);
    // Equatable's map equality is order-insensitive, so expose the key order
    // or a pure reorder is suppressed as an equal state and the dialog shows
    // the stale order until restart.
    variables.keys.toList(),
    secretKeys,
    restricted,
  ];
}
