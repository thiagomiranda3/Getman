// Theme registry: maps a themeId to its ThemeDescriptor (id, display name,
// AppThemeBuilder) in the `appThemes` map. resolveTheme(themeId) returns the
// builder, invoked as builder(brightness, {isCompact, reduceEffects}); an
// unknown id falls back to defaultThemeId (classic). resolveThemeData caches
// built ThemeData by (resolved id, brightness, isCompact, reduceEffects)
// since builders are pure functions of those inputs — this avoids re-running
// an expensive builder on every BLoC rebuild.
//
// Gotcha: adding a theme means a new lib/core/theme/themes/<name>/ dir plus a
// ThemeDescriptor entry here and an id constant in theme_ids.dart — read
// docs/THEME_AUTHORING.md first, since a theme is motion + components, not
// just colors.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:getman/core/theme/extensions/app_layout.dart';
import 'package:getman/core/theme/extensions/app_palette.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/theme/themes/axiom/axiom_theme.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/circuit_board/circuit_board_theme.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/theme/themes/dracula/dracula_theme.dart';
import 'package:getman/core/theme/themes/editorial/editorial_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/theme/themes/interstellar/interstellar_theme.dart';
import 'package:getman/core/theme/themes/lofi/lofi_theme.dart';
import 'package:getman/core/theme/themes/matrix/matrix_theme.dart';
import 'package:getman/core/theme/themes/ocean/ocean_theme.dart';
import 'package:getman/core/theme/themes/outrun/outrun_theme.dart';
import 'package:getman/core/theme/themes/pip_boy/pip_boy_theme.dart';
import 'package:getman/core/theme/themes/pixel_quest/pixel_quest_theme.dart';
import 'package:getman/core/theme/themes/rpg/rpg_theme.dart';
import 'package:getman/core/theme/themes/sakura/sakura_theme.dart';
import 'package:getman/core/theme/themes/vhs/vhs_theme.dart';
import 'package:getman/core/theme/themes/windows_95/windows_95_theme.dart';
import 'package:getman/core/ui/material.dart';

typedef AppThemeBuilder = ThemeData Function(
  Brightness brightness, {
  bool isCompact,
  bool reduceEffects,
});

/// Everything a theme registration needs: identity (persisted in settings),
/// a display name for the UI picker, and the actual builder.
class ThemeDescriptor {
  const new({
    required this.id,
    required this.displayName,
    required this.builder,
  });
  final String id;
  final String displayName;
  final AppThemeBuilder builder;
}

const String defaultThemeId = kClassicThemeId;

const Map<String, ThemeDescriptor> appThemes = {
  kClassicThemeId: ThemeDescriptor(
    id: kClassicThemeId,
    displayName: 'CLASSIC',
    builder: classicTheme,
  ),
  kBrutalistThemeId: ThemeDescriptor(
    id: kBrutalistThemeId,
    displayName: 'BRUTALIST',
    builder: brutalistTheme,
  ),
  kEditorialThemeId: ThemeDescriptor(
    id: kEditorialThemeId,
    displayName: 'EDITORIAL',
    builder: editorialTheme,
  ),
  kRpgThemeId: ThemeDescriptor(
    id: kRpgThemeId,
    displayName: 'ARCANE QUEST',
    builder: rpgTheme,
  ),
  kDraculaThemeId: ThemeDescriptor(
    id: kDraculaThemeId,
    displayName: 'DRACULA',
    builder: draculaTheme,
  ),
  kGlassThemeId: ThemeDescriptor(
    id: kGlassThemeId,
    displayName: 'LIQUID GLASS',
    builder: glassTheme,
  ),
  kAurisThemeId: ThemeDescriptor(
    id: kAurisThemeId,
    displayName: 'AURIS',
    builder: aurisTheme,
  ),
  kMatrixThemeId: ThemeDescriptor(
    id: kMatrixThemeId,
    displayName: 'MATRIX',
    builder: matrixTheme,
  ),
  kOutrunThemeId: ThemeDescriptor(
    id: kOutrunThemeId,
    displayName: 'OUTRUN',
    builder: outrunTheme,
  ),
  kSakuraThemeId: ThemeDescriptor(
    id: kSakuraThemeId,
    displayName: 'SAKURA',
    builder: sakuraTheme,
  ),
  kPixelQuestThemeId: ThemeDescriptor(
    id: kPixelQuestThemeId,
    displayName: 'PIXEL QUEST',
    builder: pixelQuestTheme,
  ),
  kInterstellarThemeId: ThemeDescriptor(
    id: kInterstellarThemeId,
    displayName: 'INTERSTELLAR',
    builder: interstellarTheme,
  ),
  kPipBoyThemeId: ThemeDescriptor(
    id: kPipBoyThemeId,
    displayName: 'PIP-BOY',
    builder: pipBoyTheme,
  ),
  kWindows95ThemeId: ThemeDescriptor(
    id: kWindows95ThemeId,
    displayName: 'WINDOWS 95',
    builder: windows95Theme,
  ),
  kVhsThemeId: ThemeDescriptor(
    id: kVhsThemeId,
    displayName: 'VHS',
    builder: vhsTheme,
  ),
  kOceanThemeId: ThemeDescriptor(
    id: kOceanThemeId,
    displayName: 'OCEAN',
    builder: oceanTheme,
  ),
  kLofiThemeId: ThemeDescriptor(
    id: kLofiThemeId,
    displayName: 'LOFI',
    builder: lofiTheme,
  ),
  kCircuitBoardThemeId: ThemeDescriptor(
    id: kCircuitBoardThemeId,
    displayName: 'CIRCUIT BOARD',
    builder: circuitBoardTheme,
  ),
  kAxiomThemeId: ThemeDescriptor(
    id: kAxiomThemeId,
    displayName: 'AXIOM 3D',
    builder: axiomTheme,
  ),
};

ThemeDescriptor resolveThemeDescriptor(String? themeId) =>
    appThemes[themeId] ?? appThemes[defaultThemeId]!;

AppThemeBuilder resolveTheme(String? themeId) =>
    resolveThemeDescriptor(themeId).builder;

// Cache keyed by (resolved theme id, brightness, isCompact, reduceEffects).
// ThemeData is immutable and theme builders are pure functions of these inputs,
// so entries are safe to share indefinitely.
// Bounded: themes × brightness × compact × reduceEffects (8 entries per theme).
final Map<(String, Brightness, bool, bool), ThemeData> _themeDataCache = {};

/// Resolve and build the [ThemeData] for [themeId], caching by
/// (resolved theme id, brightness, isCompact, reduceEffects) so repeated calls
/// during BLoC rebuilds never re-run the expensive theme builder.
ThemeData resolveThemeData(
  String? themeId,
  Brightness brightness, {
  required bool isCompact,
  bool reduceEffects = false,
}) {
  // Resolve the id first so an unknown id shares a cache entry with the
  // fallback theme rather than creating a separate (never-reused) entry.
  final resolvedId = resolveThemeDescriptor(themeId).id;
  final key = (resolvedId, brightness, isCompact, reduceEffects);
  return _themeDataCache.putIfAbsent(key, () {
    final base = resolveTheme(resolvedId)(
      brightness,
      isCompact: isCompact,
      reduceEffects: reduceEffects,
    );
    final theme = _readableText(base);
    // Use the theme's primary action shape and padding for both Material
    // constructors. Preserve a theme's own filled style if it defines one.
    return theme.copyWith(
      textTheme: kIsWeb ? _withWebSymbols(theme.textTheme) : null,
      textButtonTheme: _readableTextButtons(theme),
      filledButtonTheme: theme.filledButtonTheme.style != null
          ? theme.filledButtonTheme
          : FilledButtonThemeData(style: theme.elevatedButtonTheme.style),
    );
  });
}

// Google Fonts loads local theme files asynchronously. Browser text layout
// starts earlier, including measurements for hidden shortcut hints. Keep
// the theme's own choices first and supply the small missing glyph sets
// before the renderer falls back to downloading a supplemental font.
TextTheme _withWebSymbols(TextTheme text) {
  final body = text.bodyMedium;
  return text.copyWith(
    bodyMedium: body?.copyWith(
      fontFamilyFallback: [
        ...?body.fontFamilyFallback,
        'GetmanShortcuts',
        'GetmanMarks',
      ],
    ),
  );
}

// Accent colors designed for filled controls (notably gold on parchment)
// can disappear when used as text. Keep the hue and mix in surface ink
// only as far as needed. Resolve once per cached theme, never per frame.
TextButtonThemeData _readableTextButtons(ThemeData theme) {
  final buttons = theme.textButtonTheme;
  final style = buttons.style;
  final accent = style?.foregroundColor?.resolve({});
  if (style == null || accent == null) return buttons;
  final scheme = theme.colorScheme;
  final background = theme.dialogTheme.backgroundColor ?? scheme.surface;
  final surface = Color.alphaBlend(background, scheme.surface);
  final color = AppPalette.readableInk(accent, surface, scheme.onSurface);
  if (color == accent) return buttons;
  return TextButtonThemeData(
    style: style.copyWith(
      foregroundColor: TextButton.styleFrom(foregroundColor: color)
          .foregroundColor,
    ),
  );
}

// A hue used for a solid badge can be too dark as text on a dark panel.
// Conversely, bright tokens wash out on parchment and light surfaces.
// Resolve these roles separately at theme creation, including translucent
// tints behind the diff lines and the input hints.
ThemeData _readableText(ThemeData theme) {
  final scheme = theme.colorScheme;
  final palette = theme.extension<AppPalette>()!;
  final surface = Color.alphaBlend(
    scheme.surface,
    theme.dialogTheme.backgroundColor ?? theme.scaffoldBackgroundColor,
  );
  final field = theme.inputDecorationTheme;
  final input = Color.alphaBlend(field.fillColor ?? surface, surface);
  final code = Color.alphaBlend(palette.codeBackground, surface);
  final hint = field.hintStyle;
  final focus = field.focusedBorder;
  final selection = theme.textSelectionTheme;
  final tiles = theme.listTileTheme;
  final tile = Color.alphaBlend(
    tiles.selectedTileColor ?? Colors.transparent,
    surface,
  );
  final label = field.labelStyle;
  Color ink(Color color, Color background) =>
      AppPalette.readableInk(color, background, scheme.onSurface);
  final error = ink(scheme.error, surface);
  final adjusted = palette.copyWith(
    statusTextColors: (
      success: ink(palette.statusSuccess, surface),
      warning: ink(palette.statusWarning, surface),
      error: ink(palette.statusError, surface),
    ),
    variableResolved: ink(ink(palette.variableResolved, input), code),
    variableUnresolved: ink(ink(palette.variableUnresolved, input), code),
    diffAddedForeground: ink(
      palette.diffAddedForeground,
      Color.alphaBlend(palette.diffAddedBackground, code),
    ),
    diffRemovedForeground: ink(
      palette.diffRemovedForeground,
      Color.alphaBlend(palette.diffRemovedBackground, code),
    ),
  );
  return theme.copyWith(
    colorScheme: scheme.copyWith(
      error: error,
      onError: palette.onColor(error),
      onSurfaceVariant: ink(scheme.onSurfaceVariant, surface),
    ),
    listTileTheme: tiles.copyWith(
      selectedColor: ink(tiles.selectedColor ?? scheme.primary, tile),
    ),
    switchTheme: _readableSwitches(theme, surface),
    checkboxTheme: _readableChecks(theme, surface),
    textSelectionTheme: selection.copyWith(
      cursorColor: _controlInk(
        selection.cursorColor ?? scheme.primary,
        input,
        scheme.onSurface,
      ),
    ),
    inputDecorationTheme: field.copyWith(
      focusedBorder: focus?.copyWith(
        borderSide: focus.borderSide.copyWith(
          color: _controlInk(focus.borderSide.color, input, scheme.onSurface),
        ),
      ),
      hintStyle: hint?.color == null
          ? hint
          : hint!.copyWith(color: ink(hint.color!, input)),
      labelStyle: label?.color == null
          ? label
          : label!.copyWith(color: ink(label.color!, input)),
    ),
    extensions: [
      for (final extension in theme.extensions.values)
        if (extension is! AppPalette) extension,
      adjusted,
    ],
  );
}

// Keep control silhouettes and accent fills. Correct only the edges or
// thumb that would blend into the fill. Resolve colors once per cached theme.
SwitchThemeData _readableSwitches(ThemeData theme, Color panel) {
  final toggle = theme.switchTheme;
  final colors = theme.colorScheme;
  const on = {WidgetState.selected};
  final track = Color.alphaBlend(
    toggle.trackColor?.resolve(on) ?? colors.primary,
    panel,
  );
  final resting = Color.alphaBlend(
    toggle.trackColor?.resolve({}) ?? colors.surfaceContainerHighest,
    panel,
  );
  final active = _controlInk(
    toggle.thumbColor?.resolve(on) ?? colors.onPrimary,
    track,
    theme.extension<AppPalette>()!.onColor(track),
  );
  final inactive = _controlInk(
    toggle.thumbColor?.resolve({}) ?? colors.outline,
    resting,
    colors.onSurface,
  );
  final edge = _controlInk(
    toggle.trackOutlineColor?.resolve({}) ?? colors.outline,
    panel,
    colors.onSurface,
  );
  final activeEdge = _controlInk(track, panel, colors.onSurface);

  return toggle.copyWith(
    thumbColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return toggle.thumbColor?.resolve(states);
      }
      return states.contains(WidgetState.selected) ? active : inactive;
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return toggle.trackOutlineColor?.resolve(states);
      }
      if (!states.contains(WidgetState.selected)) return edge;
      return activeEdge == track
          ? toggle.trackOutlineColor?.resolve(states)
          : activeEdge;
    }),
  );
}

CheckboxThemeData _readableChecks(ThemeData theme, Color panel) {
  final checks = theme.checkboxTheme;
  final colors = theme.colorScheme;
  final fill =
      checks.fillColor?.resolve({WidgetState.selected}) ?? colors.primary;
  final active = _controlInk(fill, panel, colors.onSurface);
  final side = checks.side;
  final idle = side is WidgetStateBorderSide ? side.resolve({}) : side;
  final edge = idle?.copyWith(
    color: _controlInk(idle.color, panel, colors.onSurface),
  );
  if (active == fill && idle == edge) return checks;
  // Flutter's CheckboxThemeData.lerp resolves the default state after its
  // null check. Provide Material's idle outline even on themes without one.
  final width = theme.extension<AppLayout>()!.borderThin;
  final unselected =
      edge ??
      BorderSide(
        color: _controlInk(colors.onSurfaceVariant, panel, colors.onSurface),
        width: width,
      );
  final outline = BorderSide(color: active, width: width);
  return checks.copyWith(
    side: WidgetStateBorderSide.resolveWith((states) {
      if (states.contains(WidgetState.disabled) ||
          states.contains(WidgetState.error)) {
        return side is WidgetStateBorderSide ? side.resolve(states) : null;
      }
      if (!states.contains(WidgetState.selected)) return unselected;
      return active == fill ? null : outline;
    }),
  );
}

Color _controlInk(Color color, Color fill, Color fallback) =>
    AppPalette.readableInk(color, fill, fallback, minimum: 3);
