// Intent classes for every global keyboard shortcut wired in main.dart's
// appShortcuts map (new/close/send/save/beautify tab, command palette,
// environment switcher, tab/panel navigation + jump-to-index, focus URL,
// reopen closed tab, save all, shortcuts help).
// Pure markers with no logic; the matching Actions live in MainScreen or
// deeper, wherever their dependencies are reachable (see
// docs/architecture/app-shell.md).

import 'package:flutter/widgets.dart';

class NewTabIntent extends Intent {
  const new();
}

class CloseTabIntent extends Intent {
  const new();
}

class SendRequestIntent extends Intent {
  const new();
}

class SaveRequestIntent extends Intent {
  const new();
}

class BeautifyJsonIntent extends Intent {
  const new();
}

class CommandPaletteIntent extends Intent {
  const new();
}

/// Open the quick environment switcher overlay. Bound to Cmd/Ctrl+E.
class SwitchEnvironmentIntent extends Intent {
  const new();
}

/// Activate the next tab (wraps around). Bound to Ctrl+Tab.
class NextTabIntent extends Intent {
  const new();
}

/// Activate the previous tab (wraps around). Bound to Ctrl+Shift+Tab.
class PrevTabIntent extends Intent {
  const new();
}

/// Jump to the tab at [index] (0-based). Bound to Cmd/Ctrl+1..9.
class JumpToTabIntent extends Intent {
  const new(this.index);
  final int index;
}

/// Focus the active tab's URL field. Bound to Cmd/Ctrl+L.
class FocusUrlIntent extends Intent {
  const new();
}

/// Create a new panel (Cmd/Ctrl+Shift+N).
class NewPanelIntent extends Intent {
  const new();
}

/// Activate the next panel, wrapping (Cmd/Ctrl+Shift+]).
class NextPanelIntent extends Intent {
  const new();
}

/// Activate the previous panel, wrapping (Cmd/Ctrl+Shift+[).
class PrevPanelIntent extends Intent {
  const new();
}

/// Jump to the panel at [panelIndex] (0-based) (Cmd/Ctrl+Shift+1..9).
class JumpToPanelIntent extends Intent {
  const new(this.panelIndex);
  final int panelIndex;
}

/// Reopen the most recently closed tab from TabsBloc's in-memory stack
/// (Cmd/Ctrl+Shift+T). Empty stack → the MainScreen action shows the
/// 'Nothing to reopen' snackbar instead of dispatching.
class ReopenClosedTabIntent extends Intent {
  const new();
}

/// Save every dirty collection-linked tab across all panels
/// (Cmd/Ctrl+Alt+S) via the save-all coordinator.
class SaveAllTabsIntent extends Intent {
  const new();
}

/// Open the keyboard-shortcuts cheat sheet (Cmd/Ctrl+/) — or, when invoked
/// from INSIDE the open dialog (whose local Actions maps it to pop), close
/// it again: the same chord toggles.
class ShowShortcutsIntent extends Intent {
  const new();
}
