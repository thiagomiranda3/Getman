// Cross-platform workspace-folder picker; see the function doc below for the
// macOS security-scoped-bookmark path vs. plain file_picker elsewhere.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/utils/workspace/workspace_bookmark.dart';

/// Prompts for a workspace directory. Desktop/mobile only — returns null on web
/// (no filesystem) and on cancel/error.
///
/// On macOS the native picker also mints a security-scoped bookmark (so writes
/// survive relaunch under the App Sandbox); other platforms have no sandbox
/// bookmark requirement and use `file_picker` with a null bookmark.
Future<WorkspaceLocation?> pickWorkspaceDirectory() async {
  if (kIsWeb) return null;
  if (WorkspaceBookmarks.supported) {
    return await WorkspaceBookmarks.pickDirectory();
  }
  try {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Choose workspace folder',
    );
    if (uri == null || uri.scheme != 'file') return null;
    return WorkspaceLocation(uri.toFilePath());
  } on Object catch (e) {
    debugPrint('Workspace picker failed: $e');
    return null;
  }
}
