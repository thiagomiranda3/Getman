// Abstract repository for environments: get/put/delete one, or save
// (replace) the whole list for import.

import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';

abstract class EnvironmentsRepository {
  Future<List<EnvironmentEntity>> getEnvironments();

  /// Starts with the current sorted list and observes subsequent changes.
  Stream<List<EnvironmentEntity>> watchEnvironments();

  /// Applies an admitted script patch to the live environment.
  /// A deleted environment is never recreated.
  Future<void> applyVariablePatch(String environmentId, ScriptPatch patch);

  /// Inserts or overwrites one environment (single keyed write).
  Future<void> putEnvironment(EnvironmentEntity environment);

  /// Merges only editor fields changed from [previous] into the live record.
  /// [retrying] is the failed draft, if any, before the latest edit. Preserve
  /// newer captures over those failed values, then apply any fresh edit.
  /// [recoverAddition] is reserved for unconfirmed new rows. A delayed
  /// editor update must never recreate a deleted environment.
  Future<void> updateEnvironment(
    EnvironmentEntity environment, {
    required EnvironmentEntity previous,
    EnvironmentEntity? retrying,
    bool recoverAddition = false,
  });

  /// Returns the row removed in the mutation queue, including any earlier
  /// script captures which have yet to reach the editor's watch.
  Future<EnvironmentEntity?> deleteEnvironment(String id);

  /// Adds or replaces incoming records against live data in the write queue.
  Future<void> importEnvironments(List<EnvironmentEntity> environments);

  /// Explicitly replaces the whole list; normal imports use importEnvironments.
  Future<void> saveEnvironments(List<EnvironmentEntity> environments);
}
