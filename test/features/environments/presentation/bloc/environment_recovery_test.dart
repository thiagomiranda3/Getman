// Use the real repository queue and editor merge logic. Only the disk and
// the timing of its replies are controlled here.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/environments/data/datasources/environments_local_data_source.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:getman/features/environments/data/repositories/environments_repository_impl.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environment_writes.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';

const _private = '/private/user/settings/credentials';

class _Disk implements EnvironmentsLocalDataSource {
  final stored = <String, EnvironmentModel>{};
  final changes = StreamController<void>.broadcast();
  int subscriptions = 0;
  bool failReads = false;
  bool failWatch = false;
  final rejected = <String>{};
  final rejectAttempt = <int>{};
  final attempts = <String>[];
  Completer<void>? next;
  Completer<List<EnvironmentModel>>? reading;

  @override
  Future<List<EnvironmentModel>> getEnvironments() async {
    if (failReads) throw PersistenceException(_private);
    final pending = reading;
    reading = null;
    return pending == null ? stored.values.toList() : await pending.future;
  }

  @override
  Stream<void> watchChanges() {
    subscriptions++;
    if (failWatch) throw StateError(_private);
    return changes.stream;
  }

  Future<void> _admit(String id) async {
    attempts.add(id);
    final pending = next;
    next = null;
    if (pending != null) await pending.future;
    if (rejected.contains(id) || rejectAttempt.contains(attempts.length)) {
      throw PersistenceException(_private);
    }
  }

  @override
  Future<void> putEnvironment(EnvironmentModel environment) async {
    await _admit(environment.id);
    stored[environment.id] = environment;
    changes.add(null);
  }

  @override
  Future<void> deleteEnvironment(String id) async {
    await _admit('delete-$id');
    stored.remove(id);
    changes.add(null);
  }

  @override
  Future<void> saveEnvironments(List<EnvironmentModel> environments) async {
    await _admit('import');
    stored
      ..clear()
      ..addEntries(environments.map((e) => MapEntry(e.id, e)));
    changes.add(null);
  }
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  final original = EnvironmentEntity(
    id: 'e',
    name: 'Production',
    variables: const {'token': 'old', 'host': 'before', 'remove': 'v'},
    secretKeys: const {'token', 'remove'},
  );
  final second = EnvironmentEntity(id: 'b', name: 'Beta');
  late _Disk disk;
  late EnvironmentsRepositoryImpl repository;
  late EnvironmentsBloc bloc;
  EnvironmentEntity row() =>
      bloc.state.environments.singleWhere((e) => e.id == 'e');
  EnvironmentEntity saved() => disk.stored['e']!.toEntity();

  setUp(() {
    disk = _Disk();
    disk.stored['e'] = EnvironmentModel.fromEntity(original);
    repository = EnvironmentsRepositoryImpl(disk);
    bloc = EnvironmentsBloc(
      getEnvironmentsUseCase: GetEnvironmentsUseCase(repository),
      saveEnvironmentsUseCase: SaveEnvironmentsUseCase(repository),
      putEnvironmentUseCase: PutEnvironmentUseCase(repository),
      deleteEnvironmentUseCase: DeleteEnvironmentUseCase(repository),
      watchEnvironmentsUseCase: WatchEnvironmentsUseCase(repository),
      initialEnvironments: [original],
    );
    addTearDown(() async {
      await bloc.close();
      expect(disk.changes.hasListener, isFalse);
      await disk.changes.close();
    });
  });

  test(
    'retry preserves script changes, row order, masks and local intent',
    () async {
      disk.rejected.add('e');
      bloc.add(
        UpdateEnvironment(
          original.copyWith(
            name: 'Alpha',
            variables: {'host': 'local', 'token': 'failed'},
            secretKeys: {'token', 'host'},
          ),
          previous: original,
        ),
      );
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      expect(row().name, 'Alpha');
      expect(saved(), original);
      // Success for a different id cannot acknowledge the original edit.
      bloc.add(AddEnvironment(second));
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      expect(bloc.state.environments.map((e) => e.id), ['e', 'b']);
      disk.rejected.clear();
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'script', 'session': '42'}),
      );
      await _settle();
      expect(row().variables, {
        'host': 'local',
        'token': 'script',
        'session': '42',
      });
      expect(row().variables.keys, ['host', 'token', 'session']);
      expect(row().secretKeys, {'host', 'token'});
      expect(bloc.state.saveFailed, isTrue);
      await bloc.flushPendingSaves();
      expect(bloc.state.saveFailed, isFalse);
      expect(saved(), row());
      expect(saved().name, 'Alpha');
      expect(saved().variables.keys, ['host', 'token', 'session']);
      expect(disk.attempts, ['e', 'b', 'e', 'e']);
    },
  );

  test(
    'a failed unlock cannot unmask the next script capture on retry',
    () async {
      disk.rejected.add('e');
      bloc.add(
        UpdateEnvironment(
          original.copyWith(secretKeys: {'remove'}),
          previous: original,
        ),
      );
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      disk.rejected.clear();
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'new capture'}),
      );
      await _settle();
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved().variables['token'], 'new capture');
      expect(saved().secretKeys, contains('token'));
      expect(row(), saved());
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test(
    'queued script wins a failed key even before its watch notification',
    () async {
      disk.rejected.add('e');
      bloc.add(
        const MergeEnvironmentVariables('e', {'token': 'failed', 'new': 'yes'}),
      );
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      disk.rejected.clear();
      final slow = disk.next = Completer<void>();
      final patch = repository.applyVariablePatch(
        'e',
        ScriptPatch(unsets: const {'token'}),
      );
      final retry = bloc.flushPendingSaves();
      await _settle();
      slow.complete();
      await Future.wait([patch, retry]);
      await _settle();
      expect(saved().variables, {
        'host': 'before',
        'remove': 'v',
        'new': 'yes',
      });
      expect(saved().secretKeys, {'remove'});
      expect(row(), saved());
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  for (final independentEdit in [false, true]) {
    test('a capture received during a failed edit is visible after failure '
        'and retry, independent edit=$independentEdit', () async {
      final capture = disk.next = Completer<void>();
      final script = repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'script'}),
      );
      await _settle();
      final notification = disk.reading = Completer<List<EnvironmentModel>>();
      capture.complete();
      await script;
      await _settle();
      expect(disk.reading, isNull);
      expect(saved().variables['token'], 'script');
      final write = disk.next = Completer<void>();
      disk.rejected.add('e');
      bloc.add(
        UpdateEnvironment(
          original.copyWith(
            variables: {
              ...original.variables,
              'token': 'draft',
              if (independentEdit) 'host': 'local',
            },
          ),
          previous: original,
        ),
      );
      await _settle();
      notification.complete(disk.stored.values.toList());
      await _settle();
      expect(row().variables['token'], 'draft');
      write.complete();
      await _settle();
      expect(row().variables['token'], 'script');
      expect(row().variables['host'], independentEdit ? 'local' : 'before');
      expect(bloc.state.saveFailed, independentEdit);
      disk.rejected.clear();
      await bloc.flushPendingSaves();
      await _settle();
      expect(bloc.state.saveFailed, isFalse);
      expect(saved().variables['token'], 'script');
      expect(saved().variables['host'], independentEdit ? 'local' : 'before');
      expect(row(), saved());
      expect(disk.attempts, hasLength(independentEdit ? 3 : 2));
    });
  }

  test(
    'a new edit retries the failed delta and can override a newer capture',
    () async {
      disk.rejected.add('e');
      bloc.add(
        UpdateEnvironment(original.copyWith(name: 'Local'), previous: original),
      );
      await _settle();
      disk.rejected.clear();
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'captured', 'other': 'script'}),
      );
      await _settle();
      final before = row();
      bloc.add(
        UpdateEnvironment(
          before.copyWith(variables: {...before.variables, 'token': 'latest'}),
          previous: before,
        ),
      );
      await _settle();
      expect(bloc.state.saveFailed, isFalse);
      expect(saved(), row());
      expect(saved().name, 'Local');
      expect(saved().variables['token'], 'latest');
      expect(saved().variables['other'], 'script');
    },
  );

  test(
    'a rapid edit after a capture wins that key during a slow save',
    () async {
      final stalled = disk.next = Completer<void>();
      final first = original.copyWith(name: 'First');
      final next = first.copyWith(
        variables: {...first.variables, 'token': 'edited'},
      );
      bloc.add(UpdateEnvironment(first, previous: original));
      await _settle();
      final script = repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'captured', 'other': 'other'}),
      );
      bloc.add(UpdateEnvironment(next, previous: first));
      await _settle();
      stalled.complete();
      await script;
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved().variables['token'], 'edited');
      expect(saved().variables['other'], 'other');
      expect(saved().name, 'First');
      expect(row(), saved());
    },
  );

  test(
    'a failure between successes cannot strand an independent edit',
    () async {
      disk.rejectAttempt.add(2);
      final first = original.copyWith(
        variables: {...original.variables, 'token': 'first'},
      );
      final next = first.copyWith(
        variables: {...first.variables, 'token': 'second'},
      );
      final last = next.copyWith(name: 'Last');
      bloc
        ..add(UpdateEnvironment(first, previous: original))
        ..add(UpdateEnvironment(next, previous: first))
        ..add(UpdateEnvironment(last, previous: next));
      await _settle();
      expect(row(), last);
      expect(saved(), last);
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test(
    'continue editing after multiple failures without extra writes',
    () async {
      disk.rejectAttempt.addAll([1, 2]);
      final first = original.copyWith(name: 'First');
      final next = first.copyWith(
        variables: {...first.variables, 'host': 'edited'},
      );
      bloc
        ..add(UpdateEnvironment(first, previous: original))
        ..add(UpdateEnvironment(next, previous: first));
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      expect(row(), next);
      final last = next.copyWith(
        variables: {...next.variables, 'token': 'last'},
      );
      bloc.add(UpdateEnvironment(last, previous: next));
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved(), last);
      expect(row(), last);
      expect(bloc.state.saveFailed, isFalse);
      expect(disk.attempts, hasLength(3));
    },
  );

  test(
    'a capture after a rapid edit wins the same key during a slow save',
    () async {
      final stalled = disk.next = Completer<void>();
      final first = original.copyWith(name: 'First');
      final second = first.copyWith(
        variables: {...first.variables, 'token': 'edited'},
      );
      bloc
        ..add(UpdateEnvironment(first, previous: original))
        ..add(UpdateEnvironment(second, previous: first));
      await _settle();
      final script = repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'last', 'other': 'other'}),
      );
      stalled.complete();
      await script;
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved().variables['token'], 'last');
      expect(saved().variables['other'], 'other');
      expect(saved().name, 'First');
      expect(row(), saved());
    },
  );

  test(
    'a stalled add followed by an edit survives the first failure',
    () async {
      final stalled = disk.next = Completer<void>();
      final renamed = second.copyWith(name: 'Latest');
      bloc
        ..add(AddEnvironment(second))
        ..add(UpdateEnvironment(renamed, previous: second));
      final flushed = bloc.flushPendingSaves();
      await _settle();
      expect(bloc.state.environments.first, renamed);
      stalled.completeError(PersistenceException(_private));
      await flushed;
      await _settle();
      expect(disk.stored['b']?.name, 'Latest');
      expect(bloc.state.saveFailed, isFalse);
      expect(bloc.state.environments.first, renamed);
    },
  );

  test(
    'read recovery never acknowledges its own unsaved in-memory draft',
    () async {
      disk.rejected.add('e');
      final edited = original.copyWith(name: 'Only local');
      bloc.add(UpdateEnvironment(edited, previous: original));
      await _settle();
      disk.changes.addError(StateError(_private));
      await _settle();
      expect(bloc.state.loadFailed, isTrue);
      expect(bloc.state.saveFailed, isTrue);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(bloc.state.loadFailed, isFalse);
      expect(bloc.state.saveFailed, isTrue);
      expect(saved(), original);
      expect(row(), edited);
      disk.rejected.clear();
      await bloc.flushPendingSaves();
      expect(saved(), edited);
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test('a later committed deletion supersedes an old failed edit', () async {
    disk.rejected.add('e');
    bloc.add(
      UpdateEnvironment(
        original.copyWith(name: 'Only local'),
        previous: original,
      ),
    );
    await _settle();
    expect(bloc.state.saveFailed, isTrue);
    await repository.deleteEnvironment('e');
    await _settle();
    expect(bloc.state.environments, isEmpty);
    await bloc.flushPendingSaves();
    expect(disk.stored, isEmpty);
    expect(bloc.state.saveFailed, isFalse);
  });

  test('immediate Undo waits for a capture queued ahead of deletion', () async {
    final stalled = disk.next = Completer<void>();
    final patch = repository.applyVariablePatch(
      'e',
      ScriptPatch(sets: const {'token': 'in flight'}, unsets: const {'remove'}),
    );
    final undo = EnvironmentUndo();
    bloc.add(DeleteEnvironment('e', undo: undo));
    await _settle();
    expect(bloc.state.environments, isEmpty);
    final restoring = undo.removed;
    stalled.complete();
    await patch;
    final removed = (await restoring)!;
    expect(removed.variables, {'token': 'in flight', 'host': 'before'});
    expect(removed.secretKeys, {'token'});
    bloc.add(AddEnvironment(removed, restoring: true));
    await bloc.flushPendingSaves();
    await _settle();
    expect(saved(), removed);
    expect(row(), removed);
    expect(bloc.state.saveFailed, isFalse);
  });

  test(
    'Undo after retry combines unsaved edits with a newer capture',
    () async {
      disk.rejected.addAll(['e', 'delete-e']);
      final edited = original.copyWith(
        name: 'Draft',
        variables: {...original.variables, 'host': 'local'},
        secretKeys: {'token', 'host'},
      );
      bloc.add(UpdateEnvironment(edited, previous: original));
      await _settle();
      final undo = EnvironmentUndo();
      bloc.add(DeleteEnvironment('e', undo: undo));
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      disk.rejected.clear();
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'newer'}),
      );
      await bloc.flushPendingSaves();
      await _settle();
      expect(disk.stored, isEmpty);
      final removed = (await undo.removed)!;
      bloc.add(AddEnvironment(removed, restoring: true));
      await bloc.flushPendingSaves();
      await _settle();
      expect(
        saved(),
        edited.copyWith(variables: {...edited.variables, 'token': 'newer'}),
      );
      expect(row(), saved());
    },
  );

  test(
    'Undo preserves a same-ID replacement before its watch arrives',
    () async {
      final undo = EnvironmentUndo();
      bloc.add(DeleteEnvironment('e', undo: undo));
      await bloc.flushPendingSaves();
      final removed = (await undo.removed)!;
      final replacement = original.copyWith(name: 'Replacement');
      final stalled = disk.next = Completer<void>();
      final put = repository.putEnvironment(replacement);
      bloc.add(AddEnvironment(removed, restoring: true));
      await _settle();
      stalled.complete();
      await put;
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved(), replacement);
      expect(row(), replacement);
      expect(disk.attempts, ['delete-e', 'e']);
    },
  );

  test(
    'failed deletion stays hidden until retry and Undo supersedes it',
    () async {
      disk.rejected.add('delete-e');
      bloc.add(const DeleteEnvironment('e'));
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'new'}),
      );
      await _settle();
      expect(bloc.state.environments, isEmpty);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(
          isA<PersistenceFailure>().having(
            (e) => e.message,
            'message',
            isNot(contains(_private)),
          ),
        ),
      );
      bloc.add(AddEnvironment(original));
      await bloc.flushPendingSaves();
      expect(disk.attempts.where((e) => e == 'delete-e'), hasLength(2));
      expect(saved().variables['token'], 'new');
      expect(row(), saved());
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test(
    'Undo during a failing deletion keeps a capture from the shared queue',
    () async {
      disk.rejectAttempt.add(1);
      final stalled = disk.next = Completer<void>();
      bloc.add(const DeleteEnvironment('e'));
      await _settle();
      final patch = repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'live'}),
      );
      bloc.add(AddEnvironment(original));
      await _settle();
      stalled.complete();
      await patch;
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved().variables['token'], 'live');
      expect(row(), saved());
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test('Undo survives a retried delete whose first reply was lost', () async {
    disk.rejected.add('delete-e');
    final undo = EnvironmentUndo();
    bloc.add(DeleteEnvironment('e', undo: undo));
    await _settle();
    expect(bloc.state.saveFailed, isTrue);
    // The first delete committed before the connection dropped.
    disk.stored.remove('e');
    disk.rejected.clear();
    await bloc.flushPendingSaves();
    expect(bloc.state.saveFailed, isFalse);
    expect(await undo.removed, original);
    bloc.add(AddEnvironment((await undo.removed)!, restoring: true));
    await bloc.flushPendingSaves();
    expect(saved(), original);
  });

  test('Undo recreates a deleted row when only the reply was lost', () async {
    disk.rejected.add('delete-e');
    bloc.add(const DeleteEnvironment('e'));
    await _settle();
    disk.stored.remove('e');
    bloc.add(AddEnvironment(original));
    await bloc.flushPendingSaves();
    await _settle();
    expect(saved(), original);
    expect(row(), saved());
    expect(bloc.state.saveFailed, isFalse);
  });

  test(
    'a failed Undo after a committed delete can retry the restoration',
    () async {
      disk.rejectAttempt.add(2);
      bloc
        ..add(const DeleteEnvironment('e'))
        ..add(AddEnvironment(original));
      await _settle();
      expect(disk.stored, isEmpty);
      expect(row(), original);
      expect(bloc.state.saveFailed, isTrue);
      await bloc.flushPendingSaves();
      await _settle();
      expect(saved(), original);
      expect(row(), saved());
      expect(disk.attempts, ['delete-e', 'e', 'e']);
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test(
    'lost acknowledgement of a new row cannot overwrite a later capture',
    () async {
      disk.rejected.add('b');
      bloc.add(AddEnvironment(second));
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      disk.rejected.clear();
      // Storage got the edit and a script changed it before our retry.
      disk.stored['b'] = EnvironmentModel.fromEntity(second);
      await repository.applyVariablePatch(
        'b',
        ScriptPatch(sets: const {'extra': 'script'}),
      );
      await _settle();
      expect(bloc.state.environments.first.variables, {'extra': 'script'});
      await bloc.flushPendingSaves();
      expect(disk.stored['b']?.variables, {'extra': 'script'});
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  for (final imported in [false, true]) {
    final kind = imported ? 'import' : 'addition';
    test(
      'retrying a lost $kind acknowledgement preserves queued captures',
      () async {
        disk.rejectAttempt.add(1);
        bloc.add(
          imported ? ImportEnvironments([second]) : AddEnvironment(second),
        );
        await _settle();
        expect(bloc.state.saveFailed, isTrue);
        disk.stored['b'] = EnvironmentModel.fromEntity(second);
        final stalled = disk.next = Completer<void>();
        final patch = repository.applyVariablePatch(
          'b',
          ScriptPatch(sets: const {'extra': 'script'}),
        );
        final retry = bloc.flushPendingSaves();
        await _settle();
        stalled.complete();
        await Future.wait([patch, retry]);
        await _settle();
        expect(disk.stored['b']?.variables, {'extra': 'script'});
        expect(bloc.state.environments.first.variables, {'extra': 'script'});
        expect(bloc.state.saveFailed, isFalse);
      },
    );
  }

  test('lost insert followed by a failed edit keeps the edit', () async {
    disk.rejectAttempt.addAll([1, 2]);
    bloc.add(AddEnvironment(second));
    await _settle();
    disk.stored['b'] = EnvironmentModel.fromEntity(second);
    final renamed = second.copyWith(name: 'New name');
    bloc.add(UpdateEnvironment(renamed, previous: second));
    await _settle();
    expect(bloc.state.saveFailed, isTrue);
    await repository.applyVariablePatch(
      'b',
      ScriptPatch(sets: const {'extra': 'script'}),
    );
    await _settle();
    expect(bloc.state.environments.first.name, 'New name');
    expect(bloc.state.environments.first.variables, {'extra': 'script'});
    await bloc.flushPendingSaves();
    expect(disk.stored['b']?.name, 'New name');
    expect(disk.stored['b']?.variables, {'extra': 'script'});
    expect(bloc.state.saveFailed, isFalse);
  });

  test(
    'provisional Hive notifications cannot acknowledge an uncommitted edit',
    () async {
      final stalled = disk.next = Completer<void>();
      final edited = original.copyWith(name: 'Editable');
      final snapshots = <List<EnvironmentEntity>>[];
      final stream = repository.watchEnvironments().listen(snapshots.add);
      addTearDown(stream.cancel);
      bloc.add(UpdateEnvironment(edited, previous: original));
      await _settle();
      disk.stored['e'] = EnvironmentModel.fromEntity(edited);
      disk.changes.add(null);
      await _settle();
      expect(snapshots, isEmpty);
      disk.stored['e'] = EnvironmentModel.fromEntity(original);
      stalled.completeError(PersistenceException(_private));
      await _settle();
      expect(snapshots.single, [original]);
      expect(row(), edited);
      expect(bloc.state.saveFailed, isTrue);
      await bloc.flushPendingSaves();
      expect(saved(), edited);
    },
  );

  test(
    'failed import retries only remaining records and never replaces the list',
    () async {
      disk.rejected.add('import');
      final third = EnvironmentEntity(id: 'c', name: 'Charlie');
      bloc.add(ImportEnvironments([second, third]));
      await _settle();
      expect(bloc.state.saveFailed, isTrue);
      bloc.add(const DeleteEnvironment('b'));
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'session': 'new'}),
      );
      await _settle();
      expect(bloc.state.environments.map((e) => e.id), ['c', 'e']);
      disk.rejected.clear();
      await bloc.flushPendingSaves();
      expect(disk.stored.keys, unorderedEquals(['e', 'c']));
      expect(saved().variables['session'], 'new');
      expect(bloc.state.saveFailed, isFalse);
    },
  );

  test(
    'failed reads preserve live rows and cannot be repaired by a write',
    () async {
      disk.failReads = true;
      bloc.add(const LoadEnvironments());
      await _settle();
      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.loadFailed, isTrue);
      expect(row(), original);
      bloc.add(AddEnvironment(second));
      await _settle();
      expect(bloc.state.loadFailed, isTrue);
      expect(bloc.state.environments, [second, original]);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(bloc.state.loadFailed, isTrue);
      disk.failReads = false;
      await bloc.flushPendingSaves();
      expect(bloc.state.loadFailed, isFalse);
      expect(bloc.state.environments, [second, original]);
      expect(disk.attempts, ['b']);
    },
  );

  test(
    'watch errors are recoverable, including a synchronous restart error',
    () async {
      disk.changes.addError(StateError(_private));
      await _settle();
      expect(bloc.state.loadFailed, isTrue);
      disk.failWatch = true;
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(bloc.state.loadFailed, isTrue);
      disk.failWatch = false;
      await bloc.flushPendingSaves();
      expect(bloc.state.loadFailed, isFalse);
      expect(disk.subscriptions, 3);
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'session': 'later'}),
      );
      await _settle();
      expect(row().variables['session'], 'later');
    },
  );

  test(
    'a late load cannot erase local edits or a newer script update',
    () async {
      final read = disk.reading = Completer<List<EnvironmentModel>>();
      bloc.add(const LoadEnvironments());
      await _settle();
      expect(bloc.state.isLoading, isTrue);
      bloc.add(AddEnvironment(second));
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'session': 'later'}),
      );
      await _settle();
      read.complete([EnvironmentModel.fromEntity(original)]);
      await _settle();
      expect(bloc.state.isLoading, isFalse);
      expect(row().variables['session'], 'later');
      expect(bloc.state.environments.first, second);
      expect(bloc.state.loadFailed, isFalse);
    },
  );

  test(
    'a stale editor update cannot turn a destination secret into plaintext',
    () async {
      final rule = RestrictedSecret(
        value: 'token',
        destinations: const ['https://site.test'],
      );
      final secured = original.copyWith(
        restricted: {'token': rule},
        variables: {'host': 'before', 'remove': 'v'},
        secretKeys: {'remove'},
      );
      await repository.putEnvironment(secured);
      await _settle();
      bloc.add(
        UpdateEnvironment(
          original.copyWith(name: 'Latest'),
          previous: original,
        ),
      );
      await bloc.flushPendingSaves();
      expect(row().restricted, {'token': rule});
      expect(row().variables.containsKey('token'), isFalse);
      expect(saved(), row());
    },
  );
}
