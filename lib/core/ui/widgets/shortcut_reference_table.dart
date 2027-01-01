// Shared read-only keyboard-shortcut reference table: one row per
// shortcutCatalog() entry, grouped under its section heading (description
// left, bordered key caps right), platform-aware via useMetaShortcuts. THE
// single rendering source for the settings SHORTCUTS tab and the
// Cmd/Ctrl+/ KEYBOARD SHORTCUTS dialog — change rendering here, never fork
// it. Browser-reserved actions point to controls in the app without
// changing the key bindings, including when running as an installed app.

import 'package:flutter/foundation.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

/// Renders every [shortcutCatalog] entry, grouped by section, as a row:
/// title + description on the left, the key combo as bordered key caps on
/// the right. [useMeta] overrides the platform convention (for
/// tests/previews); null follows the app-wide [useMetaShortcuts] predicate.
class ShortcutReferenceTable extends StatelessWidget {
  const new({this.useMeta, super.key});

  final bool? useMeta;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final labelSize = MediaQuery.textScalerOf(context)
        .scale(layout.fontSizeNormal);
    final stackKeys =
        context.layoutMode == LayoutMode.compactPhone ||
        labelSize > layout.fontSizeTitle;
    final strings = context.l10n;
    final children = <Widget>[
      if (kIsWeb)
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.inputPadding,
            vertical: layout.inputPaddingVertical,
          ),
          child: Text(
            strings.browserShortcuts,
            style: TextStyle(fontSize: layout.fontSizeNormal),
          ),
        ),
    ];
    String? section;
    for (final entry in shortcutCatalog(
      localizations: strings,
      useMeta: useMeta ?? useMetaShortcuts,
    )) {
      if (entry.section != section) {
        section = entry.section;
        children.add(_ShortcutSection(label: section));
      }
      final control = kIsWeb ? _browserControl(entry.action, strings) : null;
      children.add(
        _ShortcutRow(
          title: entry.title,
          description: control ?? entry.description,
          keys: control == null ? entry.keyCaps : const [],
          stackKeys: stackKeys,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

// A browser can open or close a real window before Flutter sees the key.
String? _browserControl(AppShortcutAction action, AppLocalizations strings) =>
    switch (action) {
      AppShortcutAction.newTab => strings.browserNewTab,
      AppShortcutAction.closeTab => strings.browserCloseTab,
      AppShortcutAction.reopenClosedTab => strings.browserReopenTab,
      AppShortcutAction.focusUrl => strings.browserFocusUrl,
      AppShortcutAction.newPanel => strings.browserNewPanel,
      _ => null,
    };

class _ShortcutSection extends StatelessWidget {
  const new({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        layout.inputPadding,
        layout.tabSpacing,
        layout.inputPadding,
        layout.inputPaddingVertical,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: layout.fontSizeNormal,
          fontWeight: context.appTypography.displayWeight,
          color:
              Theme.of(context).textButtonTheme.style?.foregroundColor
                  ?.resolve({}) ??
              Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const new({
    required this.title,
    required this.description,
    required this.keys,
    required this.stackKeys,
  });

  final String title;
  final String description;
  final List<String> keys;
  final bool stackKeys;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final descriptionBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: layout.fontSizeTitle,
            fontWeight: context.appTypography.titleWeight,
          ),
        ),
        SizedBox(height: layout.inputPaddingVertical),
        Text(
          description,
          style: TextStyle(
            fontSize: layout.fontSizeNormal,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final combo = ShortcutKeyCombo(keys: keys);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.tabSpacing,
      ),
      child: keys.isEmpty
          ? descriptionBlock
          : stackKeys
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: layout.tabSpacing,
              children: [descriptionBlock, combo],
            )
          : Row(
              spacing: layout.tabSpacing,
              children: [
                Expanded(child: descriptionBlock),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: layout.settingsDialogWidth / 2,
                  ),
                  child: combo,
                ),
              ],
            ),
    );
  }
}

/// Renders a keyboard combo as a row of individual [_KeyCap]s (right-aligned,
/// wrapping on narrow widths).
class ShortcutKeyCombo extends StatelessWidget {
  const new({required this.keys, super.key});

  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Wrap(
      spacing: layout.inputPaddingVertical,
      runSpacing: layout.inputPaddingVertical,
      alignment: WrapAlignment.end,
      children: [for (final key in keys) _KeyCap(label: key)],
    );
  }
}

/// A single bordered "key cap" glyph (e.g. `⌘`, `Ctrl`, `N`).
class _KeyCap extends StatelessWidget {
  const new({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        border: Border.all(
          color: Theme.of(context).dividerColor,
          width: layout.borderThin,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: context.appTypography.codeFontFamily,
          fontSize: layout.fontSizeNormal,
          fontWeight: context.appTypography.titleWeight,
        ),
      ),
    );
  }
}
