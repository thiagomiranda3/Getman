// Serializes metadata changes. Zen mode is deliberately session-only.
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';

class LibraryState extends Equatable {
  const LibraryState(this.data, {this.zen = false, this.error = false});
  final EditorLibrary data;
  final bool zen;
  final bool error;
  @override
  List<Object?> get props => [data, zen, error];
}

class EditorLibraryCubit extends Cubit<LibraryState> {
  EditorLibraryCubit(this._repository, EditorLibrary initial)
    : super(LibraryState(initial));
  final EditorLibraryRepository _repository;
  Future<void> _writes = Future.value();
  void toggleZen() =>
      emit(LibraryState(state.data, zen: !state.zen, error: state.error));
  void _save(EditorLibrary data) {
    emit(LibraryState(data, zen: state.zen));
    _writes = _writes.then((_) => _repository.save(data)).catchError((
      Object e,
    ) {
      if (!isClosed) {
        emit(LibraryState(state.data, zen: state.zen, error: true));
      }
    });
  }

  void snippet(String name, Snippet? item) {
    final map = {...state.data.snippets}..remove(name);
    if (item != null) map[name] = item;
    _save(state.data.copyWith(snippets: map));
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
    await _writes;
    await super.close();
  }
}
