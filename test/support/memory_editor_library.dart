// Stand-in for the editor metadata record, including delayed reads/writes.
import 'dart:async';

import 'package:getman/features/tabs/domain/repositories/editor_library.dart';

class MemoryEditorLibrary implements EditorLibraryRepository {
  final writes = <EditorLibrary>[];
  EditorLibrary stored = const EditorLibrary();
  int reads = 0;
  FutureOr<void> Function()? beforeRead;
  FutureOr<void> Function(EditorLibrary)? beforeSave;

  @override
  Future<EditorLibrary> load() async {
    reads++;
    await beforeRead?.call();
    return stored;
  }

  @override
  Future<void> save(EditorLibrary library) async {
    writes.add(library);
    await beforeSave?.call(library);
    stored = library;
  }
}
