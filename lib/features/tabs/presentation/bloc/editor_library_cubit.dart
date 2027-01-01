// One record holds every tab group and snippet. An unread record is never
// editable. Queue the newest complete snapshot behind any in-flight write.
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';

class LibraryState extends Equatable {
  const new(
    this.data, {
    this.zen = false,
    this.loadFailed = false,
    this.saveFailed = false,
  });

  final EditorLibrary data;
  final bool zen;
  final bool loadFailed;
  final bool saveFailed;

  LibraryState copyWith({
    EditorLibrary? data,
    bool? zen,
    bool? loadFailed,
    bool? saveFailed,
  }) => LibraryState(
    data ?? this.data,
    zen: zen ?? this.zen,
    loadFailed: loadFailed ?? this.loadFailed,
    saveFailed: saveFailed ?? this.saveFailed,
  );

  @override
  List<Object?> get props => [data, zen, loadFailed, saveFailed];
}

// A removed value belongs to its short-lived undo action, never to
// the persisted library or to a queue of past deletions.
class SnippetUndo {
  void Function()? _restore;
  bool get accepted => _restore != null;
  void restore() => _restore?.call();
}

class EditorLibraryCubit extends Cubit<LibraryState> {
  // The repository decodes an absent key as a valid empty library. Null
  // means that we did not get a snapshot we can safely replace.
  new(this._repository, EditorLibrary? initial)
    : super(
        LibraryState(
          initial ?? const EditorLibrary(),
          loadFailed: initial == null,
        ),
      );

  final EditorLibraryRepository _repository;
  Future<void>? _reading;
  Future<void>? _writing;
  bool _pending = false;
  bool _closing = false;
  ({String name, Object token})? _removed;

  bool get _editable => !_closing && !isClosed && !state.loadFailed;

  void toggleZen() => emit(state.copyWith(zen: !state.zen));

  Future<void> retryLoad() {
    if (!state.loadFailed || _closing || isClosed) return Future.value();
    return _reading ??= _load().whenComplete(() => _reading = null);
  }

  Future<void> _load() async {
    try {
      final data = await _repository.load();
      if (!_closing && !isClosed) {
        emit(state.copyWith(data: data, loadFailed: false));
      }
    } on Object {
      // Retain the retry action. Failure details may include snippet text.
    }
  }

  void _save(EditorLibrary data) {
    if (!_editable || state.data == data) return;
    emit(state.copyWith(data: data));
    _pending = true;
    _writeIfNeeded();
  }

  void _writeIfNeeded({bool retry = false}) {
    if (_writing != null || !(_pending || retry && state.saveFailed)) return;
    _pending = false;
    _writing = _store(state.data).then((saved) {
      _writing = null;
      if (_pending) {
        _writeIfNeeded();
      } else if (!isClosed) {
        final failed = !saved;
        if (state.saveFailed != failed) {
          emit(state.copyWith(saveFailed: failed));
        }
      }
    });
  }

  Future<bool> _store(EditorLibrary data) async {
    try {
      await _repository.save(data);
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _drain() async {
    _writeIfNeeded(retry: true);
    while (_writing != null) {
      await _writing;
    }
  }

  // Hide, exit, update and backup share a single attempt. A failed read has
  // no local edits to save and must not block quitting an unchanged session.
  Future<void> flushPendingSaves() async {
    await _drain();
    if (state.saveFailed) {
      throw const PersistenceFailure('Editor library save failed');
    }
  }

  void snippet(String name, Snippet item) {
    if (!_editable) return;
    if (_removed?.name == name) _removed = null;
    _save(state.data.copyWith(snippets: {...state.data.snippets, name: item}));
  }

  // Only the snackbar holds the removed value. A later removal of the
  // same name is a different operation, even for identical contents.
  void removeSnippet(String name, Snippet reviewed, SnippetUndo undo) {
    if (!_editable || undo.accepted || state.data.snippets[name] != reviewed) {
      return;
    }
    final removal = (name: name, token: Object());
    _removed = removal;
    _save(
      state.data.copyWith(snippets: {...state.data.snippets}..remove(name)),
    );
    undo._restore = () {
      if (_removed == removal && !state.data.snippets.containsKey(name)) {
        snippet(name, reviewed);
      }
    };
  }

  void group(String id, String? name, int color) {
    final groups = {...state.data.groups}..remove(id);
    if (name != null) groups[id] = name;
    final colors = {...state.data.colors, ?name: color}
      ..removeWhere((k, _) => !groups.containsValue(k));
    _save(
      state.data.copyWith(
        groups: groups,
        colors: colors,
        collapsed: state.data.collapsed.intersection(colors.keys.toSet()),
      ),
    );
  }

  void collapse(String name) {
    final set = {...state.data.collapsed};
    if (!set.remove(name)) set.add(name);
    _save(state.data.copyWith(collapsed: set));
  }

  @override
  Future<void> close() async {
    _closing = true;
    await _drain();
    await super.close();
  }
}
