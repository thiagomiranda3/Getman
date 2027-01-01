// Only the current group/snippet snapshot can settle the recovery notice.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';

import '../../../../support/memory_editor_library.dart';

const Snippet _example = (kind: SnippetKind.body, text: 'sample');
const Snippet _current = (kind: SnippetKind.body, text: 'updated');

void main() {
  late MemoryEditorLibrary repository;
  late EditorLibraryCubit library;

  setUp(() {
    repository = MemoryEditorLibrary();
    library = EditorLibraryCubit(repository, const EditorLibrary());
    addTearDown(library.close);
  });

  test(
    'a failed earlier save never reports a newer saved record as lost',
    () async {
      final first = Completer<void>();
      final errors = <bool>[];
      final listener = library.stream.listen((s) => errors.add(s.saveFailed));
      addTearDown(listener.cancel);
      repository.beforeSave = (value) async {
        if (value.groups.isEmpty) {
          await first.future;
          throw StateError('offline');
        }
      };
      library.snippet('draft', _example);
      await Future<void>.delayed(Duration.zero);
      library.group('tab', 'Group', 1);
      first.complete();
      await Future<void>.delayed(Duration.zero);
      expect(repository.stored, library.state.data);
      expect(library.state.saveFailed, isFalse);
      expect(errors, isNot(contains(true)));
    },
  );

  test('a missing record accepts the first edit without a retry', () async {
    library.snippet('first', _example);
    await library.flushPendingSaves();
    expect(repository.reads, 0);
    expect(repository.writes, hasLength(1));
    expect(repository.stored.snippets, {'first': _example});
  });

  test(
    'an unread record accepts no edits until an explicit read succeeds',
    () async {
      final missing = EditorLibraryCubit(repository, null);
      addTearDown(missing.close);
      repository
        ..stored = const EditorLibrary(snippets: {'first': _example})
        ..beforeRead = () => throw StateError('bad data');
      missing
        ..group('x', 'G', 2)
        ..snippet('first', _current)
        ..collapse('G')
        ..toggleZen();
      final unavailable = SnippetUndo();
      missing.removeSnippet('first', _example, unavailable);
      expect(unavailable.accepted, isFalse);
      await missing.flushPendingSaves();
      expect(missing.state.loadFailed, isTrue);
      expect(repository.reads, 0);
      await missing.retryLoad();
      expect(missing.state.loadFailed, isTrue);
      expect(missing.state.zen, isTrue);
      final gate = Completer<void>();
      repository.beforeRead = () => gate.future;
      final load = missing.retryLoad();
      final concurrent = missing.retryLoad();
      missing.snippet('ignored', _current);
      gate.complete();
      await Future.wait([load, concurrent]);
      expect(repository.reads, 2);
      expect(repository.writes, isEmpty);
      expect(missing.state.loadFailed, isFalse);
      expect(missing.state.zen, isTrue);
      missing.group('x', 'G', 2);
      await missing.retryLoad();
      await missing.flushPendingSaves();
      expect(repository.reads, 2);
      expect(repository.stored.snippets, {'first': _example});
      expect(repository.stored.groups, {'x': 'G'});
    },
  );

  test('a retry finishing after shutdown cannot reopen the editor', () async {
    final gate = Completer<void>();
    final missing = EditorLibraryCubit(repository, null);
    repository.beforeRead = () => gate.future;
    final pending = missing.retryLoad();
    await missing.close();
    gate.complete();
    await pending;
    expect(missing.state.loadFailed, isTrue);
    expect(repository.writes, isEmpty);
  });

  test('a long queue writes the latest complete snapshot once', () async {
    final gate = Completer<void>();
    repository.beforeSave = (_) => gate.future;
    library.snippet('draft', _example);
    final drain = library.flushPendingSaves();
    for (var i = 0; i < 15; i++) {
      library.group('tab', 'g$i', 2);
    }
    library
      ..snippet('draft', _current)
      ..collapse('g14')
      ..toggleZen();
    expect(repository.writes, hasLength(1));
    gate.complete();
    await drain;
    expect(repository.writes, hasLength(2));
    expect(repository.stored.groups, {'tab': 'g14'});
    expect(repository.stored.colors, {'g14': 2});
    expect(repository.stored.snippets, {'draft': _current});
    expect(repository.stored.collapsed, {'g14'});
    expect(library.state.zen, isTrue);
  });

  test(
    'the last failed write stays retryable without parallel saves',
    () async {
      final gate = Completer<void>();
      repository.beforeSave = (data) async {
        if (data.groups.isEmpty) {
          await gate.future;
          return;
        }
        throw StateError('blocked');
      };
      library
        ..snippet('draft', _example)
        ..group('tab', 'G', 0);
      final drain = library.flushPendingSaves();
      gate.complete();
      await expectLater(drain, throwsA(isA<PersistenceFailure>()));
      expect(library.state.saveFailed, isTrue);
      expect(repository.writes, hasLength(2));
      expect(repository.stored.groups, isEmpty);
      final retry = Completer<void>();
      repository.beforeSave = (_) => retry.future;
      final a = library.flushPendingSaves();
      final b = library.flushPendingSaves();
      expect(library.state.saveFailed, isTrue);
      expect(repository.writes, hasLength(3));
      retry.complete();
      await Future.wait([a, b]);
      expect(library.state.saveFailed, isFalse);
      expect(repository.stored, library.state.data);
      expect(repository.writes, hasLength(3));
    },
  );

  test('the latest deletion owns Undo through name reuse', () async {
    library.snippet('sample', _example);
    final first = SnippetUndo();
    library.removeSnippet('sample', _example, first);
    expect(first.accepted, isTrue);
    library.snippet('sample', _current);
    first.restore();
    expect(library.state.data.snippets['sample'], _current);
    final stale = SnippetUndo();
    library.removeSnippet('sample', _example, stale);
    expect(stale.accepted, isFalse);
    final second = SnippetUndo();
    library
      ..removeSnippet('sample', _current, second)
      ..group('tab', 'G', 0);
    first.restore();
    expect(library.state.data.snippets, isEmpty);
    second
      ..restore()
      ..restore();
    await library.flushPendingSaves();
    expect(repository.stored.snippets, {'sample': _current});
    expect(repository.stored.groups, {'tab': 'G'});
  });
}
