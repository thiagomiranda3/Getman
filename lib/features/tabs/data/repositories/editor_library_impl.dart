// One versioned JSON record in tabs_meta, included in portable backups.
import 'dart:convert';

import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';

class BackgroundEditorLibrary implements EditorLibraryRepository {
  const BackgroundEditorLibrary(this.storage);
  final StorageConnection storage;
  @override
  Future<EditorLibrary> load() async {
    final raw = await storage.invoke<String?>(StorageOperation.libraryGet);
    if (raw == null) return const EditorLibrary();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final snippets = data['snippets'] as Map<String, dynamic>;
    return EditorLibrary(
      groups: Map<String, String>.from(data['groups'] as Map),
      colors: Map<String, int>.from(data['colors'] as Map),
      collapsed: Set<String>.from(data['collapsed'] as List),
      snippets: {
        for (final e in snippets.entries)
          e.key: (
            kind: SnippetKind.values.byName((e.value as List)[0] as String),
            text: (e.value as List)[1] as String,
          ),
      },
    );
  }

  @override
  Future<void> save(EditorLibrary library) => storage.invoke(
    StorageOperation.libraryPut,
    jsonEncode({
      'groups': library.groups,
      'colors': library.colors,
      'collapsed': library.collapsed.toList(),
      'snippets': {
        for (final e in library.snippets.entries)
          e.key: [e.value.kind.name, e.value.text],
      },
    }),
  );
}
