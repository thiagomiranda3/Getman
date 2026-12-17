// The AppPalette theme extension: method/status/variable/diff colors plus
// codeBackground and the methodColor(...)/statusColor(int)/statusAccent(int)
// lookups widgets use instead of hardcoding Colors.*. onColor(background)
// picks black or white for the higher-WCAG-contrast text on a colored chip.
import 'package:getman/core/ui/material.dart';

class AppPalette extends ThemeExtension<AppPalette> {
  const new({
    required this.methodColors,
    required this.methodFallback,
    required this.statusSuccess,
    required this.statusWarning,
    required this.statusError,
    required this.statusAccentSuccess,
    required this.statusAccentWarning,
    required this.statusAccentError,
    required this.codeBackground,
    required this.variableResolved,
    required this.variableUnresolved,
    required this.selectorActive,
    required this.findMatchHighlight,
    required this.findMatchActiveHighlight,
    required this.diffAddedBackground,
    required this.diffAddedForeground,
    required this.diffRemovedBackground,
    required this.diffRemovedForeground,
  });
  final Map<String, Color> methodColors;
  final Color methodFallback;
  final Color statusSuccess;
  final Color statusWarning;
  final Color statusError;
  final Color statusAccentSuccess;
  final Color statusAccentWarning;
  final Color statusAccentError;
  final Color codeBackground;
  final Color variableResolved;
  final Color variableUnresolved;

  /// Background for the active segment of a selector/toggle (body-type chips,
  /// response Pretty/Raw toggle). Each theme maps it to its signature accent.
  /// Pair with [onColor] for contrast text.
  final Color selectorActive;

  /// Background tint behind a find/filter match in the windowed plain-text
  /// find view (large responses). Derived from the same accent as
  /// [selectorActive], at low alpha, in every theme.
  final Color findMatchHighlight;

  /// Stronger background tint behind the *current* find match — the one the
  /// n/N counter points at. Same hue as [findMatchHighlight], higher alpha.
  final Color findMatchActiveHighlight;

  /// Subtle tint behind a line that is present only on the diff target (added).
  final Color diffAddedBackground;

  /// Foreground for an added line's text + its `+` gutter glyph.
  final Color diffAddedForeground;

  /// Subtle tint behind a line removed from the current response.
  final Color diffRemovedBackground;

  /// Foreground for a removed line's text + its `-` gutter glyph.
  final Color diffRemovedForeground;

  Color methodColor(String method) =>
      methodColors[method.toUpperCase()] ?? methodFallback;

  Color statusColor(int code) {
    // < 100 is not a real HTTP status: 0 is the transport-failure sentinel
    // (a NetworkFailure with no response — see tabs_repository_impl), which
    // must read as an error, not fall into the 1xx/3xx warning bucket.
    if (code < 100) return statusError;
    if (code >= 200 && code < 300) return statusSuccess;
    if (code >= 400) return statusError;
    return statusWarning;
  }

  Color statusAccent(int code) {
    // Mirrors statusColor: < 100 (transport-failure sentinel 0) → error.
    if (code < 100) return statusAccentError;
    if (code >= 200 && code < 300) return statusAccentSuccess;
    if (code >= 400) return statusAccentError;
    return statusAccentWarning;
  }

  /// Non-text focus indicators need contrast against the actual panel.
  /// Light accents (e.g. yellow on white) fall back to the surface ink.
  static Color focusInk(ColorScheme colors) {
    final a = colors.primary.computeLuminance() + 0.05;
    final b = colors.surface.computeLuminance() + 0.05;
    return a >= 3 * b || b >= 3 * a ? colors.primary : colors.onSurface;
  }

  /// Black or white — whichever yields the higher WCAG contrast on
  /// [background].
  /// (Flutter's estimateBrightnessForColor is threshold-based and picks the
  /// wrong one for some mid-tone colors; this direct comparison is optimal and
  /// guarantees >= ~4.58:1 for any background.) For text/icons on method- and
  /// status-colored chips instead of hardcoding white. (a11y)
  Color onColor(Color background) {
    final lum = background.computeLuminance();
    final contrastWithWhite = 1.05 / (lum + 0.05);
    final contrastWithBlack = (lum + 0.05) / 0.05;
    return contrastWithWhite >= contrastWithBlack ? Colors.white : Colors.black;
  }

  Color methodOn(String method) => onColor(methodColor(method));
  Color statusOn(int code) => onColor(statusColor(code));

  @override
  AppPalette copyWith({
    Map<String, Color>? methodColors,
    Color? methodFallback,
    Color? statusSuccess,
    Color? statusWarning,
    Color? statusError,
    Color? statusAccentSuccess,
    Color? statusAccentWarning,
    Color? statusAccentError,
    Color? codeBackground,
    Color? variableResolved,
    Color? variableUnresolved,
    Color? selectorActive,
    Color? findMatchHighlight,
    Color? findMatchActiveHighlight,
    Color? diffAddedBackground,
    Color? diffAddedForeground,
    Color? diffRemovedBackground,
    Color? diffRemovedForeground,
  }) {
    return AppPalette(
      methodColors: methodColors ?? this.methodColors,
      methodFallback: methodFallback ?? this.methodFallback,
      statusSuccess: statusSuccess ?? this.statusSuccess,
      statusWarning: statusWarning ?? this.statusWarning,
      statusError: statusError ?? this.statusError,
      statusAccentSuccess: statusAccentSuccess ?? this.statusAccentSuccess,
      statusAccentWarning: statusAccentWarning ?? this.statusAccentWarning,
      statusAccentError: statusAccentError ?? this.statusAccentError,
      codeBackground: codeBackground ?? this.codeBackground,
      variableResolved: variableResolved ?? this.variableResolved,
      variableUnresolved: variableUnresolved ?? this.variableUnresolved,
      selectorActive: selectorActive ?? this.selectorActive,
      findMatchHighlight: findMatchHighlight ?? this.findMatchHighlight,
      findMatchActiveHighlight:
          findMatchActiveHighlight ?? this.findMatchActiveHighlight,
      diffAddedBackground: diffAddedBackground ?? this.diffAddedBackground,
      diffAddedForeground: diffAddedForeground ?? this.diffAddedForeground,
      diffRemovedBackground:
          diffRemovedBackground ?? this.diffRemovedBackground,
      diffRemovedForeground:
          diffRemovedForeground ?? this.diffRemovedForeground,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      methodColors: other.methodColors,
      methodFallback: Color.lerp(methodFallback, other.methodFallback, t)!,
      statusSuccess: Color.lerp(statusSuccess, other.statusSuccess, t)!,
      statusWarning: Color.lerp(statusWarning, other.statusWarning, t)!,
      statusError: Color.lerp(statusError, other.statusError, t)!,
      statusAccentSuccess: Color.lerp(
        statusAccentSuccess,
        other.statusAccentSuccess,
        t,
      )!,
      statusAccentWarning: Color.lerp(
        statusAccentWarning,
        other.statusAccentWarning,
        t,
      )!,
      statusAccentError: Color.lerp(
        statusAccentError,
        other.statusAccentError,
        t,
      )!,
      codeBackground: Color.lerp(codeBackground, other.codeBackground, t)!,
      variableResolved: Color.lerp(
        variableResolved,
        other.variableResolved,
        t,
      )!,
      variableUnresolved: Color.lerp(
        variableUnresolved,
        other.variableUnresolved,
        t,
      )!,
      selectorActive: Color.lerp(selectorActive, other.selectorActive, t)!,
      findMatchHighlight: Color.lerp(
        findMatchHighlight,
        other.findMatchHighlight,
        t,
      )!,
      findMatchActiveHighlight: Color.lerp(
        findMatchActiveHighlight,
        other.findMatchActiveHighlight,
        t,
      )!,
      diffAddedBackground: Color.lerp(
        diffAddedBackground,
        other.diffAddedBackground,
        t,
      )!,
      diffAddedForeground: Color.lerp(
        diffAddedForeground,
        other.diffAddedForeground,
        t,
      )!,
      diffRemovedBackground: Color.lerp(
        diffRemovedBackground,
        other.diffRemovedBackground,
        t,
      )!,
      diffRemovedForeground: Color.lerp(
        diffRemovedForeground,
        other.diffRemovedForeground,
        t,
      )!,
    );
  }
}
