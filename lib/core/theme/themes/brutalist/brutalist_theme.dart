// Builds the Brutalist ThemeData: hard offset ink-shadows, thick borders,
// uppercase display type, yellow/purple accents. Attaches Getman's eight theme
// extensions (layout/palette/shape/typography/decoration/motion/copy/
// components) via ThemeData.copyWith, registered in theme_registry.dart.
//
// Gotcha: a handful of Material component text sizes (app bar title, dialog
// title/content, elevated/outlined/text button text) are deliberately wired
// to `layout.fontSize*` (compact-mode-responsive) rather than left as the
// pre-refactor const literals — each site is marked with an inline
// "Intentionally responsive via AppLayout" comment. Don't const them back
// without a design discussion.

import 'package:getman/core/theme/app_switch_theme.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_ambient.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_components.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_decorations.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_motion.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_palette.dart';
import 'package:getman/core/theme/themes/shared/subtle_press.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData brutalistTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) {
  final isDark = brightness == Brightness.dark;
  final background = isDark
      ? BrutalistPalette.backgroundDark
      : BrutalistPalette.backgroundLight;
  final surface = isDark
      ? BrutalistPalette.surfaceDark
      : BrutalistPalette.surfaceLight;
  final text = isDark ? BrutalistPalette.textDark : BrutalistPalette.textLight;
  final border = isDark
      ? BrutalistPalette.borderDark
      : BrutalistPalette.borderLight;
  final currentPrimary = isDark
      ? BrutalistPalette.primaryDark
      : BrutalistPalette.primary;
  final currentSecondary = isDark
      ? BrutalistPalette.secondaryDark
      : BrutalistPalette.secondary;

  final layout = isCompact ? AppLayout.compact : AppLayout.normal;
  const shape = AppShape(
    panelRadius: 4,
    buttonRadius: 4,
    inputRadius: 4,
    dialogRadius: 8,
    sheetRadius: 12,
  );

  final lexend = GoogleFonts.lexendTextTheme();
  final baseTextTheme = lexend
      .apply(bodyColor: text, displayColor: text)
      .copyWith(
        bodyMedium: lexend.bodyMedium?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: text,
        ),
        bodySmall: lexend.bodySmall?.copyWith(fontSize: 12, color: text),
        titleMedium: lexend.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          color: text,
        ),
        titleLarge: lexend.titleLarge?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w900,
          letterSpacing: -0.5,
          color: text,
        ),
      );

  final typography = AppTypography(
    base: baseTextTheme,
    codeFontFamily: GoogleFonts.jetBrainsMono().fontFamily!,
    displayWeight: FontWeight.w900,
    titleWeight: FontWeight.w700,
    bodyWeight: FontWeight.w500,
  );

  final palette = AppPalette(
    methodColors: BrutalistPalette.methodColors,
    methodFallback: BrutalistPalette.methodFallback,
    statusSuccess: Colors.green.shade700,
    statusWarning: Colors.orange.shade700,
    statusError: Colors.red.shade700,
    statusAccentSuccess: Colors.greenAccent,
    statusAccentWarning: Colors.orangeAccent,
    statusAccentError: Colors.redAccent,
    codeBackground: isDark ? BrutalistPalette.backgroundDark : Colors.white,
    variableResolved: isDark
        ? BrutalistPalette.variableResolvedDark
        : BrutalistPalette.variableResolved,
    variableUnresolved: isDark
        ? BrutalistPalette.variableUnresolvedDark
        : BrutalistPalette.variableUnresolved,
    selectorActive: isDark
        ? BrutalistPalette.secondaryDark
        : BrutalistPalette.secondary,
    findMatchHighlight:
        (isDark ? BrutalistPalette.secondaryDark : BrutalistPalette.secondary)
            .withValues(alpha: 0.3),
    findMatchActiveHighlight:
        (isDark ? BrutalistPalette.secondaryDark : BrutalistPalette.secondary)
            .withValues(alpha: 0.65),
    diffAddedForeground: Colors.green.shade700,
    diffAddedBackground: Colors.green.shade700.withValues(alpha: 0.14),
    diffRemovedForeground: Colors.red.shade700,
    diffRemovedBackground: Colors.red.shade700.withValues(alpha: 0.14),
  );

  final decoration = AppDecoration(
    panelBox: brutalistPanelBox,
    tabShape: brutalistTabShape,
    wrapInteractive: ({required child, onTap, scaleDown}) => SubtlePress(
      onTap: onTap,
      scaleDown: scaleDown,
      animate: !reduceEffects,
      child: child,
    ),
    scaffoldBackground: reduceEffects
        ? brutalistStaticScaffoldBackground
        : brutalistScaffoldBackgroundAnimated,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    primaryColor: currentPrimary,
    switchTheme: accentSwitchTheme(
      thumbWhenOn: currentSecondary,
      trackWhenOn: currentPrimary,
    ),
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    dividerColor: border,
    hoverColor: currentPrimary.withValues(alpha: 0.1),
    splashColor: currentPrimary.withValues(alpha: 0.2),
    colorScheme: isDark
        ? ColorScheme.dark(
            primary: currentPrimary,
            secondary: currentSecondary,
            surface: BrutalistPalette.surfaceDark,
            onSecondary: Colors.white,
            onSurface: BrutalistPalette.textDark,
          )
        : ColorScheme.light(
            primary: currentPrimary,
            secondary: currentSecondary,
            onPrimary: BrutalistPalette.textLight,
            onSecondary: Colors.white,
          ),
    textTheme: baseTextTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      elevation: 0,
      centerTitle: false,
      // Intentional change from reference's const 18: now responsive via AppLayout.fontSizeSubtitle (18/14).
      titleTextStyle: TextStyle(
        fontFamily: baseTextTheme.titleMedium?.fontFamily,
        fontSize: layout.fontSizeSubtitle,
        color: text,
        fontWeight: FontWeight.w900,
      ),
      shape: Border(
        bottom: BorderSide(color: border, width: layout.borderThin),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      labelColor: BrutalistPalette.textLight,
      unselectedLabelColor: text,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: currentPrimary,
        border: Border(
          top: BorderSide(color: border, width: layout.borderThin),
          left: BorderSide(color: border, width: layout.borderThin),
          right: BorderSide(color: border, width: layout.borderThin),
        ),
      ),
      labelStyle: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style:
          ElevatedButton.styleFrom(
            backgroundColor: currentPrimary,
            foregroundColor: BrutalistPalette.textLight,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(shape.buttonRadius),
              side: BorderSide(color: border, width: layout.borderThin),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: layout.buttonPaddingHorizontal,
              vertical: layout.buttonPaddingVertical,
            ),
            // Intentionally responsive via AppLayout (was const 14
            // pre-refactor).
            textStyle: TextStyle(
              fontFamily: baseTextTheme.labelLarge?.fontFamily,
              fontSize: layout.fontSizeTitle,
              fontWeight: FontWeight.w900,
              color: BrutalistPalette.textLight,
            ),
          ).copyWith(
            overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.hovered)) {
                return Colors.white.withValues(alpha: 0.2);
              }
              if (states.contains(WidgetState.pressed)) {
                return Colors.black.withValues(alpha: 0.1);
              }
              return null;
            }),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        side: BorderSide(color: border, width: layout.borderThin),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shape.buttonRadius),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: layout.buttonPaddingHorizontal,
          vertical: layout.buttonPaddingVertical,
        ),
        // Intentionally responsive via AppLayout (was const 14 pre-refactor).
        textStyle: TextStyle(
          fontFamily: baseTextTheme.labelLarge?.fontFamily,
          fontSize: layout.fontSizeTitle,
          fontWeight: FontWeight.w900,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: currentSecondary,
        // Intentionally responsive via AppLayout (was const 14 pre-refactor).
        textStyle: TextStyle(
          fontFamily: baseTextTheme.labelLarge?.fontFamily,
          fontSize: layout.fontSizeTitle,
          fontWeight: FontWeight.w900,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(
        borderSide: BorderSide(color: border, width: layout.borderThin),
        borderRadius: BorderRadius.circular(shape.inputRadius),
      ),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(color: border, width: layout.borderThin),
        borderRadius: BorderRadius.circular(shape.inputRadius),
      ),
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(
          color: currentSecondary,
          width: layout.borderThin,
        ),
        borderRadius: BorderRadius.circular(shape.inputRadius),
      ),
      labelStyle: TextStyle(color: text, fontWeight: FontWeight.bold),
      hintStyle: TextStyle(color: text.withValues(alpha: 0.5)),
      contentPadding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.inputPadding,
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
      backgroundColor: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.dialogRadius),
        side: BorderSide(color: border, width: layout.borderThin),
      ),
      // Intentionally responsive via AppLayout (was const 18 pre-refactor).
      titleTextStyle: TextStyle(
        fontFamily: baseTextTheme.titleMedium?.fontFamily,
        color: text,
        fontSize: layout.fontSizeSubtitle,
        fontWeight: FontWeight.w900,
      ),
      // Intentionally responsive via AppLayout (was const 14 pre-refactor).
      contentTextStyle: TextStyle(
        fontFamily: baseTextTheme.bodyMedium?.fontFamily,
        color: text,
        fontSize: layout.fontSizeTitle,
      ),
    ),
    listTileTheme: ListTileThemeData(
      selectedTileColor: currentPrimary,
      selectedColor: BrutalistPalette.textLight,
      titleTextStyle: TextStyle(
        fontFamily: baseTextTheme.bodyMedium?.fontFamily,
        fontWeight: FontWeight.bold,
        color: text,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: baseTextTheme.bodySmall?.fontFamily,
        color: text.withValues(alpha: 0.7),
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
      brutalistMotion(reduceEffects: reduceEffects),
      AppCopy(emptyResponse: (strings) => strings.hitSend),
      brutalistComponents(reduceEffects: reduceEffects),
    ],
  );
}
