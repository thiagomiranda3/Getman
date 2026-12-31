// Workspace-global ValueNotifier<int> for the selected request-editor
// section (PARAMS/AUTH/HEADERS/BODY/SCRIPTS); see the class doc for details.
import 'package:flutter/foundation.dart';

/// Session-global selected index of the request-editor section strip
/// (PARAMS / AUTH / HEADERS / BODY / SCRIPTS).
///
/// The selection is a workspace-level view preference, not per-request state:
/// picking BODY in one request tab means every request tab shows BODY until
/// the user picks another section. Each `RequestConfigSection` /
/// `UnifiedRequestPanel` instance keeps its own `TabController` two-way
/// synced with this notifier (up to `kMaxLiveTabViews` live views exist at
/// once in the tab content stack), and newly-mounted instances seed their
/// initial index from it. Split view gives the right editor a local
/// instance so its section can differ from the left editor.
///
/// Only the five section indices (0–4) are ever stored here — the phone
/// layout's extra RESPONSE tab is layout-specific and excluded from the
/// shared selection. Not persisted; resets to PARAMS on app restart.
///
/// Registered as a GetIt lazy singleton and exposed to the widget tree via
/// `ChangeNotifierProvider.value` in `main.dart` (same pattern as
/// `WorkspacePulseController`).
class RequestSectionIndex extends ValueNotifier<int> {
  new() : super(0);

  final _splits = <String, RequestSectionIndex>{};
  final _phones = <String, VoidCallback>{};
  VoidCallback? _release;

  /// The URL bar and global shortcuts live above the right pane's provider.
  /// Route explicit links there without changing the workspace selection.
  RequestSectionIndex splitFor(String tabId) {
    final split = RequestSectionIndex()..value = value;
    _splits[tabId] = split;
    split._release = () {
      if (_splits[tabId] == split) _splits.remove(tabId);
    };
    return split;
  }

  @override
  void dispose() {
    _release?.call();
    super.dispose();
  }

  void registerPhone(String tabId, VoidCallback reveal) =>
      _phones[tabId] = reveal;

  void unregisterPhone(String tabId, VoidCallback reveal) {
    if (_phones[tabId] == reveal) _phones.remove(tabId);
  }

  void openSection(String tabId, int section) {
    final target = _splits[tabId] ?? this;
    if (target.value == section) {
      // The selected section may be behind RESPONSE on this phone. Leave
      // other offstage phones and the shared selection exactly as they were.
      target._phones[tabId]?.call();
    } else {
      target.value = section;
    }
  }

  String? scriptTabId;
  bool scriptPostResponse = false;
  int scriptLine = 1;
  int scriptColumn = 1;
  void openScript({
    required String tabId,
    required bool postResponse,
    int line = 1,
    int column = 1,
  }) {
    scriptTabId = tabId;
    scriptPostResponse = postResponse;
    scriptLine = line;
    scriptColumn = column;
    if (value == 4) {
      notifyListeners();
    } else {
      value = 4;
    }
  }
}
