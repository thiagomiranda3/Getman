// Drive real save completions out of the UI's event loop. A late disk write
// must never replace a newer setting or acknowledge an outstanding failure.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:mocktail/mocktail.dart';

class _Save extends Mock implements SaveSettingsUseCase;

void main() {
  late _Save save;
  late SettingsBloc bloc;
  final attempts = <SettingsEntity>[];
  late Future<void> Function() persist;
  const private = '/private/secret.db';

  setUpAll(() => registerFallbackValue(const SettingsEntity()));
  setUp(() {
    attempts.clear();
    persist = () async {};
    save = _Save();
    when(() => save(any())).thenAnswer((call) {
      attempts.add(call.positionalArguments.single as SettingsEntity);
      return persist();
    });
    bloc = SettingsBloc(saveSettingsUseCase: save);
    addTearDown(bloc.close);
  });

  test(
    'only the latest deletion of the same id can restore its selection',
    () async {
      final first = ClearDeletedEnvironmentSelection('a');
      final second = ClearDeletedEnvironmentSelection('a');
      bloc
        ..add(const UpdateActiveEnvironmentId('a'))
        ..add(first)
        ..add(const UpdateActiveEnvironmentId('a'))
        ..add(second)
        ..add(RestoreEnvironmentSelection(first));
      await bloc.flushPendingSaves();
      expect(bloc.state.settings.activeEnvironmentId, isNull);
      expect(attempts.last.activeEnvironmentId, isNull);

      bloc.add(RestoreEnvironmentSelection(second));
      await bloc.flushPendingSaves();
      expect(bloc.state.settings.activeEnvironmentId, 'a');
      expect(attempts.last.activeEnvironmentId, 'a');
    },
  );

  test('a queued choice precedes a deletion and a failed save retry', () async {
    final deletion = ClearDeletedEnvironmentSelection('a');
    bloc.add(const UpdateActiveEnvironmentId('a'));
    await bloc.flushPendingSaves();
    persist = () => throw const PersistenceFailure(private);
    bloc
      ..add(const UpdateActiveEnvironmentId('b'))
      ..add(deletion)
      ..add(RestoreEnvironmentSelection(deletion));
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.saveFailed, isTrue);
    expect(bloc.state.settings.activeEnvironmentId, 'b');
    persist = () async {};
    await bloc.flushPendingSaves();
    expect(attempts.map((s) => s.activeEnvironmentId), ['a', 'b', 'b']);
    expect(bloc.state.saveFailed, isFalse);
  });

  test('the latest settings reach storage after a slow write fails', () async {
    final slow = Completer<void>();
    persist = () => slow.future;
    final failures = <bool>[];
    final events = bloc.stream.listen(
      (state) => failures.add(state.saveFailed),
    );
    addTearDown(events.cancel);
    bloc
      ..add(const UpdateLanguageCode('pt'))
      ..add(const UpdateActiveEnvironmentId('old'))
      ..add(const UpdateActiveEnvironmentId('latest'));
    final flushed = bloc.flushPendingSaves();
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.settings.activeEnvironmentId, 'latest');
    expect(attempts, hasLength(1));
    persist = () async {};
    slow.completeError(const PersistenceFailure(private));
    await flushed;
    expect(attempts.last, bloc.state.settings);
    expect(attempts.last.languageCode, 'pt');
    expect(failures, isNot(contains(true)));
    expect(attempts, hasLength(2));
  });

  test(
    'a failed retry stays visible, redacted and ready for a new edit',
    () async {
      persist = () => throw const PersistenceFailure(private);
      bloc.add(const UpdateHistoryLimit(12));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.saveFailed, isTrue);
      expect(bloc.state.settings.historyLimit, 12);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(
          isA<PersistenceFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains(private)),
          ),
        ),
      );
      expect(attempts, hasLength(2));
      expect(bloc.state.saveFailed, isTrue);
      final slow = Completer<void>();
      persist = () => slow.future;
      final retry = bloc.flushPendingSaves();
      final concurrent = bloc.flushPendingSaves();
      await Future<void>.delayed(Duration.zero);
      expect(attempts, hasLength(3));
      expect(bloc.state.saveFailed, isTrue);
      final latest = Completer<void>();
      persist = () => latest.future;
      bloc.add(const UpdateLanguageCode('es'));
      slow.complete();
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.saveFailed, isTrue);
      expect(attempts.last.languageCode, 'es');
      expect(attempts.last.historyLimit, 12);
      latest.complete();
      await Future.wait([retry, concurrent]);
      expect(bloc.state.saveFailed, isFalse);
      await bloc.flushPendingSaves();
      expect(attempts, hasLength(4));
    },
  );

  test(
    'an edit made after a failure saves the complete current record',
    () async {
      persist = () async => throw StateError(private);
      bloc.add(const UpdateLanguageCode('es'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.saveFailed, isTrue);
      persist = () async {};
      bloc.add(const UpdateActiveEnvironmentId('e'));
      await bloc.flushPendingSaves();
      expect(bloc.state.saveFailed, isFalse);
      expect(attempts, hasLength(2));
      expect(attempts.last.languageCode, 'es');
      expect(attempts.last.activeEnvironmentId, 'e');
    },
  );

  test('close drains edits dispatched in the same turn', () async {
    bloc
      ..add(const UpdateLanguageCode('pt'))
      ..add(const UpdateDarkMode(isDarkMode: true));
    await bloc.close();
    expect(attempts.last.languageCode, 'pt');
    expect(attempts.last.isDarkMode, isTrue);
  });
}
