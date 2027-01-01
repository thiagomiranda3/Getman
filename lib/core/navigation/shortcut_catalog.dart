// Single source of truth for keyboard-shortcut LABELS: every surface that
// displays a shortcut (settings SHORTCUTS tab, the ⌘/ cheat-sheet overlay,
// tooltip hints) reads shortcutCatalog()/shortcutHint() so they can never
// drift. The BINDINGS themselves live in main.dart's buildAppShortcuts —
// BodyCodeEditor handles completion and JsonCodeEditor handles traversal.
// Other shortcuts go in both.
// Also home to
// useMetaShortcuts, the single macOS-vs-everything-else predicate every
// platform-aware surface reads.

import 'package:flutter/foundation.dart';
import 'package:getman/l10n/l10n.dart';

/// Whether shortcuts use ⌘ (meta) as the primary modifier — true only on
/// macOS (web on a Mac reports TargetPlatform.macOS too). THE single
/// platform predicate: buildAppShortcuts(useMeta:) in main.dart, every E2
/// tooltip hint, and the shortcut reference table/dialog all read this
/// getter — never re-derive from Theme.of(context).platform or
/// Platform.isMacOS.
bool get useMetaShortcuts => defaultTargetPlatform == TargetPlatform.macOS;

/// Every user-facing keyboard action Getman advertises. `reopenClosedTab`,
/// `saveAll`, and `shortcutsHelp` are cataloged ahead of their intents
/// landing (A2/A3/E1) so label surfaces ship in sync.
enum AppShortcutAction {
  newTab,
  closeTab,
  reopenClosedTab,
  save,
  saveAll,
  send,
  beautifyJson,
  completeBody,
  leaveCodeEditor,
  commandPalette,
  envSwitcher,
  focusUrl,
  nextTab,
  prevTab,
  jumpToTab,
  newPanel,
  nextPanel,
  prevPanel,
  jumpToPanel,
  shortcutsHelp,
}

/// One catalog row. [keys] is the compact hint ('⌘⇧T' / 'Ctrl+Shift+T') for
/// tooltips; [keyCaps] is the same combo as individual key-cap tokens
/// (['⌘', '⇧', 'T']) for the settings tab / cheat-sheet rendering; [section]
/// is the display group heading ('REQUEST' / 'TABS' / 'PANELS' / 'HELP').
class ShortcutCatalogEntry {
  const new({
    required this.action,
    required this.title,
    required this.description,
    required this.keys,
    required this.keyCaps,
    required this.section,
  });
  final AppShortcutAction action;
  final String title;
  final String description;
  final String keys;
  final List<String> keyCaps;
  final String section;
}

/// The full catalog in display order (sections contiguous). [useMeta] picks
/// macOS glyphs (⌘ ⇧ ⌥ ⌃, concatenated hints) vs spelled-out modifiers
/// (Ctrl/Shift/Alt, '+'-joined hints) — same platform split as
/// buildAppShortcuts(useMeta:). Next/Previous tab are Control-based on every
/// platform (⌘+Tab is the macOS app switcher), so they always render with
/// the Control modifier.
List<ShortcutCatalogEntry> shortcutCatalog({
  required bool useMeta,
  AppLocalizations? localizations,
}) {
  final strings = localizations ?? english;
  final mod = useMeta ? '⌘' : 'Ctrl';
  final shift = useMeta ? '⇧' : 'Shift';
  final alt = useMeta ? '⌥' : 'Alt';
  final ctrl = useMeta ? '⌃' : 'Ctrl';
  String hint(List<String> parts) => useMeta ? parts.join() : parts.join('+');

  return [
    // REQUEST
    ShortcutCatalogEntry(
      action: AppShortcutAction.send,
      title: strings.sendRequest,
      description: strings.sendHint,
      keys: hint([mod, if (useMeta) '↩' else 'Enter']),
      keyCaps: [mod, 'Enter'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.save,
      title: strings.saveRequest,
      description: strings.saveHint,
      keys: hint([mod, 'S']),
      keyCaps: [mod, 'S'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.saveAll,
      title: strings.saveAll,
      description: strings.saveAllHint,
      keys: hint([mod, alt, 'S']),
      keyCaps: [mod, alt, 'S'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.beautifyJson,
      title: strings.beautifyJson,
      description: strings.beautifyHint,
      keys: hint([mod, 'B']),
      keyCaps: [mod, 'B'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.completeBody,
      title: strings.completeBody,
      description: strings.completeHint,
      keys: hint([if (useMeta) alt else ctrl, 'Space']),
      keyCaps: [if (useMeta) alt else ctrl, 'Space'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.leaveCodeEditor,
      title: strings.leaveCodeEditor,
      description: strings.leaveCodeEditorHint,
      keys: 'F6',
      keyCaps: const ['F6'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.focusUrl,
      title: strings.focusUrl,
      description: strings.focusHint,
      keys: hint([mod, 'L']),
      keyCaps: [mod, 'L'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.commandPalette,
      title: strings.paletteTitle,
      description: strings.paletteHint,
      keys: hint([mod, 'K']),
      keyCaps: [mod, 'K'],
      section: strings.request,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.envSwitcher,
      title: strings.switchEnv,
      description: strings.switchEnvHint,
      keys: hint([mod, 'E']),
      keyCaps: [mod, 'E'],
      section: strings.request,
    ),
    // TABS
    ShortcutCatalogEntry(
      action: AppShortcutAction.newTab,
      title: strings.newTab,
      description: strings.newTabHint,
      keys: hint([mod, 'N']),
      keyCaps: [mod, 'N'],
      section: strings.tabs,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.closeTab,
      title: strings.closeTab,
      description: strings.closeTabHint,
      keys: hint([mod, 'W']),
      keyCaps: [mod, 'W'],
      section: strings.tabs,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.reopenClosedTab,
      title: strings.reopenTab,
      description: strings.reopenHint,
      keys: hint([mod, shift, 'T']),
      keyCaps: [mod, shift, 'T'],
      section: strings.tabs,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.nextTab,
      title: strings.nextTab,
      description: strings.nextTabHint,
      keys: hint([ctrl, 'Tab']),
      keyCaps: [ctrl, 'Tab'],
      section: strings.tabs,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.prevTab,
      title: strings.previousTab,
      description: strings.previousTabHint,
      keys: hint([ctrl, shift, 'Tab']),
      keyCaps: [ctrl, shift, 'Tab'],
      section: strings.tabs,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.jumpToTab,
      title: strings.jumpTab,
      description: strings.jumpTabHint,
      keys: hint([mod, '1–9']),
      keyCaps: [mod, '1–9'],
      section: strings.tabs,
    ),
    // PANELS
    ShortcutCatalogEntry(
      action: AppShortcutAction.newPanel,
      title: strings.newPanel,
      description: strings.newPanelHint,
      keys: hint([mod, shift, 'N']),
      keyCaps: [mod, shift, 'N'],
      section: strings.panels,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.nextPanel,
      title: strings.nextPanel,
      description: strings.nextPanelHint,
      keys: hint([mod, shift, ']']),
      keyCaps: [mod, shift, ']'],
      section: strings.panels,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.prevPanel,
      title: strings.previousPanel,
      description: strings.previousPanelHint,
      keys: hint([mod, shift, '[']),
      keyCaps: [mod, shift, '['],
      section: strings.panels,
    ),
    ShortcutCatalogEntry(
      action: AppShortcutAction.jumpToPanel,
      title: strings.jumpPanel,
      description: strings.jumpPanelHint,
      keys: hint([mod, shift, '1–9']),
      keyCaps: [mod, shift, '1–9'],
      section: strings.panels,
    ),
    // HELP
    ShortcutCatalogEntry(
      action: AppShortcutAction.shortcutsHelp,
      title: strings.keyboardShortcuts,
      description: strings.shortcutsHint,
      keys: hint([mod, '/']),
      keyCaps: [mod, '/'],
      section: strings.help,
    ),
  ];
}

/// Compact per-platform hint for [action] — '⌘⇧T' when [useMeta], else
/// 'Ctrl+Shift+T'. For tooltip suffixes ("Send — ⌘↩") and menu labels.
String shortcutHint(AppShortcutAction action, {required bool useMeta}) =>
    shortcutCatalog(useMeta: useMeta)
        .firstWhere((e) => e.action == action)
        .keys;
