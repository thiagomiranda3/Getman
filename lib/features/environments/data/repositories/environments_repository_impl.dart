// Serialized environment mutations against live Hive data, confirmed script
// patches, snapshot-based editor merges, and distinct sorted observation.

import 'package:collection/collection.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/error/guard.dart';
import 'package:getman/features/environments/data/datasources/environments_local_data_source.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/logic/environment_edit.dart';
import 'package:getman/features/environments/domain/repositories/environments_repository.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';

class EnvironmentsRepositoryImpl implements EnvironmentsRepository {
  new(this.localDataSource);
  final EnvironmentsLocalDataSource localDataSource;

  @override
  Future<List<EnvironmentEntity>> getEnvironments() =>
      guardPersistence(() async {
        final models = await localDataSource.getEnvironments();
        return models.map((m) => m.toEntity()).toList();
      });

  @override
  Stream<List<EnvironmentEntity>> watchEnvironments() => localDataSource
      .watchChanges()
      .asyncMap((_) async {
        // Hive notifies before its write future completes and can roll back.
        // Only publish data once admitted writes have been acknowledged.
        await _writes;
        return await getEnvironments();
      })
      .distinct(const ListEquality<EnvironmentEntity>().equals);

  Future<void> _writes = Future<void>.value();

  Future<T> _mutate<T>(Future<T> Function() operation) {
    final result = _writes.then((_) => guardPersistence(operation));
    // An unsuccessful write must fail its caller without poisoning the queue.
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  Future<void> applyVariablePatch(String environmentId, ScriptPatch patch) =>
      _mutate(() async {
        final current = (await localDataSource.getEnvironments())
            .firstWhereOrNull((environment) => environment.id == environmentId);
        if (current == null) {
          throw const PersistenceFailure('Environment no longer exists');
        }
        if (patch.sets.keys.any(current.toEntity().restricted.containsKey)) {
          throw const PersistenceFailure(
            'A restricted secret cannot be set by a script',
          );
        }
        final variables = {...current.variables, ...patch.sets}
          ..removeWhere((key, _) => patch.unsets.contains(key));
        await localDataSource.putEnvironment(
          EnvironmentModel.fromEntity(
            current.toEntity().copyWith(
              variables: variables,
              secretKeys: current.secretKeys.toSet().intersection(
                variables.keys.toSet(),
              ),
            ),
          ),
        );
      });

  @override
  Future<void> putEnvironment(EnvironmentEntity environment) =>
      _mutate(() async {
        await localDataSource.putEnvironment(
          EnvironmentModel.fromEntity(environment),
        );
      });

  @override
  Future<void> updateEnvironment(
    EnvironmentEntity environment, {
    required EnvironmentEntity previous,
    EnvironmentEntity? retrying,
    bool recoverAddition = false,
  }) => _mutate(() async {
    final current = (await localDataSource.getEnvironments())
        .firstWhereOrNull((item) => item.id == environment.id)
        ?.toEntity();
    // A retried insertion might already have succeeded despite a lost
    // reply. Only insert if still absent. Otherwise keep newer captures
    // and apply changes since the original insertion.
    if (current == null && recoverAddition && retrying != null) {
      await localDataSource.putEnvironment(
        EnvironmentModel.fromEntity(environment),
      );
      return;
    }
    if (current == null) {
      throw const PersistenceFailure('Environment no longer exists');
    }
    final edited = mergeEnvironmentEdit(
      current: current,
      previous: previous,
      environment: environment,
      retrying: retrying,
    );
    if (edited == current) return;
    await localDataSource.putEnvironment(EnvironmentModel.fromEntity(edited));
  });

  @override
  Future<EnvironmentEntity?> deleteEnvironment(String id) => _mutate(() async {
    final removed = (await localDataSource.getEnvironments())
        .firstWhereOrNull((item) => item.id == id)
        ?.toEntity();
    await localDataSource.deleteEnvironment(id);
    return removed;
  });

  @override
  Future<void> importEnvironments(List<EnvironmentEntity> environments) {
    final incoming = environments.map(EnvironmentModel.fromEntity).toList();
    return _mutate(() async {
      final current = await localDataSource.getEnvironments();
      await localDataSource.saveEnvironments(
        {
          for (final environment in current) environment.id: environment,
          for (final environment in incoming) environment.id: environment,
        }.values.toList(),
      );
    });
  }

  @override
  Future<void> saveEnvironments(List<EnvironmentEntity> environments) =>
      _mutate(() async {
        final models = environments.map(EnvironmentModel.fromEntity).toList();
        await localDataSource.saveEnvironments(models);
      });
}
