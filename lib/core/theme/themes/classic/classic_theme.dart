// Builds the CLASSIC ThemeData: the calm, native/Postman-style default theme
// (muted-indigo accent, tight paddings, thin borders, no ambient motion). The
// default theme for fresh installs. Attaches Getman's eight theme extensions
// (layout/palette/shape/typography/decoration/motion/copy/components) via
// ThemeData.copyWith; uses calmMotion (identity) and tonal method tags.
//
// Gotcha: listTileTheme pins titleTextStyle/subtitleTextStyle to inherit:true
// (leaving leadingAndTrailingTextStyle unset) — this is the convention every
// theme follows so a ListTile mounted mid theme-switch never lerps mismatched
// `inherit` values and crashes (see the AURIS text-lerp fix for the failure
// mode this avoids).

import 'package:getman/core/theme/app_switch_theme.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/themes/classic/classic_components.dart';
import 'package:getman/core/theme/themes/classic/classic_decorations.dart';
import 'package:getman/core/theme/themes/classic/classic_palette.dart';
import 'package:getman/core/theme/themes/shared/calm_motion.dart';
import 'package:getman/core/theme/themes/shared/subtle_press.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData classicTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) {
  final isDark = brightness == Brightness.dark;
  final scaffold = isDark
      ? ClassicPalette.scaffoldDark
      : ClassicPalette.scaffoldLight;
  final surface = isDark
      ? ClassicPalette.surfaceDark
      : ClassicPalette.surfaceLight;
  final ink = isDark ? ClassicPalette.inkDark : ClassicPalette.inkLight;
  final inkSoft = isDark
      ? ClassicPalette.inkSoftDark
      : ClassicPalette.inkSoftLight;
  final border = isDark
      ? ClassicPalette.borderDark
      : ClassicPalette.borderLight;
  final accent = isDark
      ? ClassicPalette.accentDark
      : ClassicPalette.accentLight;
  final code = isDark
      ? ClassicPalette.codeBackgroundDark
      : ClassicPalette.codeBackgroundLight;

  // Density: start from the shared layout and dial padding/borders down so the
  // theme reads calm and tight (no "huge paddings", no thick borders).
  final layoutBase = isCompact ? AppLayout.compact : AppLayout.normal;
  final layout = layoutBase.copyWith(
    pagePadding: isCompact ? 10 : 16,
    sectionSpacing: isCompact ? 10 : 16,
    buttonPaddingHorizontal: isCompact ? 14 : 16,
    buttonPaddingVertical: isCompact ? 8 : 10,
    inputPadding: isCompact ? 10 : 12,
    headerPaddingVertical: isCompact ? 10 : 12,
    iconSize: isCompact ? 18 : 20,
    tabFontSize: isCompact ? 11 : 12,
    fontSizeSmall: 11,
    badgePaddingHorizontal: isCompact ? 5 : 7,
    badgePaddingVertical: 3,
    headerFontSize: isCompact ? 17 : 18,
    tabBarHeight: isCompact ? 44 : 48,
    cardOffset: 0,
    borderThin: 1,
    borderThick: 1.5,
    borderHeavy: 2,
  );

  const shape = AppShape(
    panelRadius: 10,
    buttonRadius: 8,
    inputRadius: 7,
    dialogRadius: 14,
    sheetRadius: 12,
  );

  final interText = GoogleFonts.interTextTheme();
  final interFamily = GoogleFonts.inter().fontFamily;
  final monoFamily = GoogleFonts.jetBrainsMono().fontFamily!;
  final baseTextTheme = interText.apply(bodyColor: ink, displayColor: ink);

  final typography = AppTypography(
    base: baseTextTheme,
    codeFontFamily: monoFamily,
    displayWeight: FontWeight.w600,
    titleWeight: FontWeight.w600,
    bodyWeight: FontWeight.w400,
  );

  final palette = AppPalette(
    methodColors: isDark
        ? ClassicPalette.darkMethodColors
        : ClassicPalette.methodColors,
    methodFallback: inkSoft,
    statusSuccess: ClassicPalette.statusSuccess,
    statusWarning: ClassicPalette.statusWarning,
    statusError: ClassicPalette.statusError,
    statusAccentSuccess: isDark
        ? ClassicPalette.successDark
        : ClassicPalette.statusAccentSuccess,
    statusAccentWarning: isDark
        ? ClassicPalette.warningDark
        : ClassicPalette.statusAccentWarning,
    statusAccentError: isDark
        ? ClassicPalette.errorDark
        : ClassicPalette.statusAccentError,
    codeBackground: code,
    variableResolved: ClassicPalette.statusAccentSuccess,
    variableUnresolved: ClassicPalette.statusAccentError,
    selectorActive: Color.alphaBlend(accent.withValues(alpha: .15), surface),
    findMatchHighlight: accent.withValues(alpha: 0.3),
    findMatchActiveHighlight: accent.withValues(alpha: 0.65),
    diffAddedForeground: ClassicPalette.statusSuccess,
    diffAddedBackground: ClassicPalette.statusSuccess.withValues(alpha: 0.12),
    diffRemovedForeground: ClassicPalette.statusError,
    diffRemovedBackground: ClassicPalette.statusError.withValues(alpha: 0.12),
  );

  // Legible text/icon color on the accent and on the error color.
  final onAccent = palette.onColor(accent);
  final onError = palette.onColor(ClassicPalette.statusError);

  final decoration = AppDecoration(
    useTabBarTheme: true,
    panelBox: classicPanelBox,
    tabShape: classicTabShape,
    wrapInteractive: ({required child, onTap, scaleDown}) => SubtlePress(
      onTap: onTap,
      scaleDown: scaleDown,
      animate: !reduceEffects,
      child: child,
    ),
    scaffoldBackground: classicScaffoldBackground,
  );

  final labelStyle = TextStyle(
    fontFamily: interFamily,
    fontSize: layout.fontSizeNormal,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    primaryColor: accent,
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: inkSoft),
    ),

    switchTheme: accentSwitchTheme(thumbWhenOn: surface, trackWhenOn: accent),
    scaffoldBackgroundColor: scaffold,
    canvasColor: scaffold,
    cardColor: surface,
    dividerColor: border,
    hoverColor: ink.withValues(alpha: isDark ? 0.06 : 0.04),
    splashColor: ink.withValues(alpha: 0.08),
    colorScheme: (isDark ? const ColorScheme.dark() : const ColorScheme.light())
        .copyWith(
          primary: accent,
          onPrimary: onAccent,
          secondary: inkSoft,
          onSecondary: surface,
          surface: surface,
          onSurface: ink,
          onSurfaceVariant: inkSoft,
          surfaceContainerHighest: scaffold,
          outline: inkSoft,
          outlineVariant: border,
          error: ClassicPalette.statusError,
          onError: onError,
        ),
    textTheme: baseTextTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scaffold,
      foregroundColor: ink,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: baseTextTheme.titleMedium?.copyWith(
        fontSize: layout.fontSizeSubtitle,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      shape: Border(
        bottom: BorderSide(color: border, width: layout.borderThin),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      labelColor: accent,
      unselectedLabelColor: inkSoft,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: accent.withValues(alpha: 0),
        border: Border(
          bottom: BorderSide(color: accent, width: layout.borderHeavy),
        ),
      ),
      labelStyle: labelStyle.copyWith(
        color: accent,
        fontSize: layout.fontSizeSmall,
      ),
      unselectedLabelStyle: labelStyle.copyWith(
        color: inkSoft,
        fontSize: layout.fontSizeSmall,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: onAccent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shape.buttonRadius),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: layout.buttonPaddingHorizontal,
          vertical: layout.buttonPaddingVertical,
        ),
        textStyle: labelStyle.copyWith(color: onAccent),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: border, width: layout.borderThin),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shape.buttonRadius),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: layout.buttonPaddingHorizontal,
          vertical: layout.buttonPaddingVertical,
        ),
        textStyle: labelStyle.copyWith(color: ink),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accent,
        textStyle: labelStyle.copyWith(color: accent),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(shape.inputRadius),
        borderSide: BorderSide(color: border, width: layout.borderThin),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(shape.inputRadius),
        borderSide: BorderSide(color: border, width: layout.borderThin),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(shape.inputRadius),
        borderSide: BorderSide(color: accent, width: layout.borderThick),
      ),
      labelStyle: TextStyle(color: inkSoft),
      hintStyle: TextStyle(color: inkSoft),
      contentPadding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.inputPaddingVertical,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.panelRadius),
        side: BorderSide(color: border, width: layout.borderThin),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.dialogRadius),
        side: BorderSide(color: border, width: layout.borderThin),
      ),
      titleTextStyle: baseTextTheme.titleLarge?.copyWith(
        fontSize: layout.fontSizeSubtitle,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      contentTextStyle: baseTextTheme.bodyMedium?.copyWith(color: ink),
    ),
    listTileTheme: ListTileThemeData(
      selectedTileColor: accent.withValues(alpha: 0.10),
      selectedColor: accent,
      // Pin the ListTile text styles (inherit:true, like the other themes).
      // Without these, ListTile falls back to the geometry-localized
      // `textTheme` styles, which are inherit:false — and a ListTile mounted
      // during a theme switch then lerps the previous theme's inherit:true
      // style against this one, crashing AnimatedDefaultTextStyle with
      // "Failed to interpolate TextStyles with different inherit values".
      titleTextStyle: TextStyle(
        fontFamily: interFamily,
        fontWeight: typography.titleWeight,
        color: ink,
      ),
      subtitleTextStyle: TextStyle(fontFamily: interFamily, color: inkSoft),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.panelRadius),
        side: BorderSide(color: border, width: layout.borderThin),
      ),
    ),
  );

  return base.copyWith(
    extensions: [
      layout,
      palette,
      shape,
      typography,
      decoration,
      calmMotion(reduceEffects: reduceEffects),
      AppCopy(emptyResponse: (strings) => strings.noResponse),
      defaultAppComponents(reduceEffects: reduceEffects)
          .copyWith(methodBadge: classicMethodBadge, surface: classicSurface),
    ],
  );
}
