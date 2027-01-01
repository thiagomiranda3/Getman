// EnvironmentsBloc events. AddEnvironment carries the full entity (not just
// a name) so the dispatching widget knows the new id synchronously;
// MergeEnvironmentVariables merges into the bloc's live entity (see its own
// doc comment) for the variable patch's concurrent-capture safety.

import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environment_writes.dart';

abstract class EnvironmentsEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

class LoadEnvironments extends EnvironmentsEvent {
  const new();
}

/// Carries the full entity (not just a name) so the dispatching widget knows
/// the new environment's id up front — bloc state updates are asynchronous,
/// so an id generated inside the handler would be unknowable at the call site.
class AddEnvironment extends EnvironmentsEvent {
  const new(this.environment, {this.restoring = false});
  final EnvironmentEntity environment;
  // Undo cannot overwrite a replacement with the same ID.
  final bool restoring;
  @override
  List<Object?> get props => [environment, restoring];
}

class UpdateEnvironment extends EnvironmentsEvent {
  const new(this.environment, {this.previous});
  final EnvironmentEntity environment;
  final EnvironmentEntity? previous;
  @override
  List<Object?> get props => [environment, previous];
}

/// Merges [variables] into the environment's CURRENT variable map inside the
/// bloc handler. Used by the variable merge: an `UpdateEnvironment`
/// carrying a full replacement built from a state snapshot loses concurrent
/// changes (two captures flushing in the same event-loop turn, or a keystroke
/// in the open env editor) — the merge must read the live entity.
class MergeEnvironmentVariables extends EnvironmentsEvent {
  const new(this.environmentId, this.variables);
  final String environmentId;
  final Map<String, String> variables;
  @override
  List<Object?> get props => [environmentId, variables];
}

class DeleteEnvironment extends EnvironmentsEvent {
  const new(this.id, {this.undo});
  final String id;
  final EnvironmentUndo? undo;
  @override
  List<Object?> get props => [id, undo];
}

class ImportEnvironments extends EnvironmentsEvent {
  const new(this.environments, {this.canApply, this.saved});
  final List<EnvironmentEntity> environments;

  /// An associated collection import must still own the workspace.
  final bool Function()? canApply;

  /// Outcome of this batch's original repository write, before any retry.
  final Completer<bool>? saved;

  @override
  List<Object?> get props => [environments, canApply, saved];
}

/// Committed repository snapshot, including writes from script execution.
class EnvironmentsChanged extends EnvironmentsEvent {
  const new(this.environments);
  final List<EnvironmentEntity> environments;
  @override
  List<Object?> get props => [environments];
}
