// Material, typography and semantic roles shared by the illustrated themes.
// Each builder supplies its own pair of palettes, controls and canvas art.
import 'package:getman/core/theme/app_switch_theme.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_components.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

class SceneColors {
  const new({
    required this.surface,
    required this.ink,
    required this.primary,
    required this.accent,
  });
  final Color surface;
  final Color ink;
  final Color primary;
  final Color accent;

  AppPalette palette({required bool dark}) {
    final green = dark ? const Color(0xFF75EBAC) : const Color(0xFF00613B);
    final red = dark ? const Color(0xFFFF9998) : const Color(0xFF9D1330);
    final amber = dark ? const Color(0xFFFFD479) : const Color(0xFF763F03);
    return AppPalette(
      methodColors: {
        'GET': primary,
        'POST': accent,
        'PUT': amber,
        'DELETE': red,
        'PATCH': dark ? const Color(0xFFB9EE77) : const Color(0xFF405500),
      },
      methodFallback: ink,
      statusSuccess: green,
      statusWarning: amber,
      statusError: red,
      statusAccentSuccess: green,
      statusAccentWarning: amber,
      statusAccentError: red,
      codeBackground: Color.lerp(
        surface,
        dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        .42,
      )!,
      variableResolved: accent,
      variableUnresolved: red,
      selectorActive: primary,
      findMatchHighlight: amber.withValues(alpha: .22),
      findMatchActiveHighlight: amber.withValues(alpha: .48),
      diffAddedBackground: green.withValues(alpha: .12),
      diffAddedForeground: green,
      diffRemovedBackground: red.withValues(alpha: .12),
      diffRemovedForeground: red,
    );
  }
}

ThemeData sceneTheme(
  Brightness brightness, {
  required bool isCompact,
  required bool reduceEffects,
  required SceneColors colors,
  required SceneArt art,
  required OutlinedBorder button,
  required double radius,
  required TextStyle lettering,
  bool raised = false,
  bool luminous = false,
}) {
  final dark = brightness == Brightness.dark;
  final palette = colors.palette(dark: dark);
  final muted = Color.lerp(colors.ink, colors.surface, .22)!;
  final line = Color.lerp(colors.primary, colors.surface, .58)!;
  final layout = (isCompact ? AppLayout.compact : AppLayout.normal).copyWith(
    pagePadding: isCompact ? 12 : 18,
    sectionSpacing: isCompact ? 10 : 16,
    cardOffset: 0,
    borderThin: 1,
    borderThick: 2,
    badgePaddingHorizontal: isCompact ? 5 : 7,
    buttonPaddingVertical: isCompact ? 8 : 12,
    buttonPaddingHorizontal: isCompact ? 12 : 18,
  );
  final shape = AppShape(
    panelRadius: radius,
    buttonRadius: radius,
    inputRadius: radius * .7,
    dialogRadius: radius,
    sheetRadius: radius,
  );
  final mono = GoogleFonts.jetBrainsMono().fontFamily!;
  final text = GoogleFonts.interTextTheme().apply(
    bodyColor: colors.ink,
    displayColor: colors.ink,
  );
  final typography = AppTypography(
    base: text,
    codeFontFamily: mono,
    displayWeight: FontWeight.w700,
    titleWeight: FontWeight.w600,
    bodyWeight: FontWeight.w400,
  );
  final action = lettering.copyWith(
    fontSize: layout.fontSizeTitle,
    fontWeight: typography.displayWeight,
  );
  final padding = EdgeInsets.symmetric(
    horizontal: layout.buttonPaddingHorizontal,
    vertical: layout.buttonPaddingVertical,
  );
  final edge = BorderSide(color: line, width: layout.borderThin);
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(shape.inputRadius),
    borderSide: edge,
  );
  final scheme = ColorScheme.fromSeed(
    seedColor: colors.primary,
    brightness: brightness,
    primary: colors.primary,
    onPrimary: palette.onColor(colors.primary),
    secondary: colors.accent,
    onSecondary: palette.onColor(colors.accent),
    error: palette.statusError,
    onError: palette.onColor(palette.statusError),
    surface: colors.surface,
    onSurface: colors.ink,
    onSurfaceVariant: muted,
    surfaceTint: Colors.transparent,
    outline: line,
    outlineVariant: line,
  );
  return ThemeData(
    colorScheme: scheme,
    primaryColor: colors.primary,
    scaffoldBackgroundColor: colors.surface.withValues(alpha: dark ? .36 : .44),
    canvasColor: colors.surface,
    cardColor: colors.surface,
    dividerColor: line,
    hoverColor: colors.primary.withValues(alpha: .09),
    splashColor: colors.primary.withValues(alpha: .14),
    textTheme: text,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.primary,
      selectionColor: colors.primary.withValues(alpha: .24),
    ),
    switchTheme: accentSwitchTheme(
      thumbWhenOn: scheme.onPrimary,
      trackWhenOn: colors.primary,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: raised ? scheme.onPrimary : colors.primary,
      unselectedLabelColor: muted,
      labelStyle: action.copyWith(fontSize: layout.fontSizeNormal),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: raised ? colors.primary : colors.primary.withValues(alpha: .09),
        border: Border(
          bottom: BorderSide(color: colors.primary, width: layout.borderThick),
        ),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: raised ? colors.surface : colors.primary,
        foregroundColor: raised ? colors.ink : scheme.onPrimary,
        shadowColor: luminous ? colors.accent : null,
        elevation: luminous ? 5 : 0,
        shape: button,
        padding: padding,
        textStyle: action,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.primary,
        side: BorderSide(color: colors.primary),
        shape: button,
        padding: padding,
        textStyle: action,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: colors.primary,
        shape: button,
        textStyle: action,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: palette.codeBackground,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: BorderSide(color: colors.primary),
      ),
      hintStyle: TextStyle(color: muted),
      labelStyle: TextStyle(color: muted),
      contentPadding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.inputPaddingVertical,
      ),
    ),
    cardTheme: CardThemeData(
      color: colors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.panelRadius),
        side: edge,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.dialogRadius),
        side: edge,
      ),
      titleTextStyle: action.copyWith(
        color: colors.primary,
        fontSize: layout.fontSizeSubtitle,
      ),
      contentTextStyle: TextStyle(
        fontFamily: text.bodyMedium?.fontFamily,
        color: colors.ink,
        fontSize: layout.fontSizeTitle,
      ),
    ),
    listTileTheme: ListTileThemeData(
      selectedTileColor: colors.primary.withValues(alpha: .1),
      selectedColor: colors.primary,
      titleTextStyle: TextStyle(
        fontFamily: text.bodyMedium?.fontFamily,
        color: colors.ink,
        fontWeight: typography.titleWeight,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: text.bodySmall?.fontFamily,
        color: muted,
      ),
    ),
    extensions: [
      layout,
      shape,
      palette,
      typography,
      sceneDecoration(
        art,
        reduceEffects: reduceEffects,
        raised: raised,
        luminous: luminous,
      ),
      sceneMotion(button, reduceEffects: reduceEffects || !art.animated),
      AppCopy(emptyResponse: (strings) => strings.sendForResponse),
      sceneComponents(
        art,
        button,
        reduceEffects: reduceEffects,
        raised: raised,
      ),
    ],
  );
}
