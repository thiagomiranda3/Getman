// Builds the Liquid Glass ThemeData (see the function doc below); attaches
// Getman's eight theme extensions via ThemeData.copyWith.

import 'package:flutter/foundation.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_components.dart';
import 'package:getman/core/theme/themes/glass/glass_decorations.dart';
import 'package:getman/core/theme/themes/glass/glass_motion.dart';
import 'package:getman/core/theme/themes/glass/glass_palette.dart';
import 'package:getman/core/theme/themes/shared/subtle_press.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Regular Liquid Glass for navigation and overlays. Documents have a
/// separate, solid neutral canvas in both appearances.
ThemeData glassTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) {
  final isDark = brightness == Brightness.dark;
  final accent = isDark ? GlassPalette.accentDark : GlassPalette.accentLight;
  final panel = isDark ? GlassPalette.panelDark : GlassPalette.panelLight;
  final dialogBg = isDark ? GlassPalette.dialogDark : GlassPalette.dialogLight;
  final border = isDark ? GlassPalette.borderDark : GlassPalette.borderLight;
  final text = isDark ? GlassPalette.textDark : GlassPalette.textLight;
  final textSoft = isDark
      ? GlassPalette.textSoftDark
      : GlassPalette.textSoftLight;
  final codeBackground = isDark
      ? GlassPalette.codeBackgroundDark
      : GlassPalette.codeBackgroundLight;

  final layout = (isCompact ? AppLayout.compact : AppLayout.normal).copyWith(
    pagePadding: isCompact ? 10 : 16,
    sectionSpacing: isCompact ? 6 : 10,
    cardOffset: 0,
    borderThin: .75,
    borderThick: 1,
    borderHeavy: 1.5,
    badgePaddingHorizontal: isCompact ? 5 : 7,
    buttonPaddingHorizontal: isCompact ? 12 : 18,
    buttonPaddingVertical: isCompact ? 7 : 10,
    inputPadding: isCompact ? 10 : 12,
    iconSize: isCompact ? 18 : 20,
    addIconSize: isCompact ? 18 : 20,
    tabBarHeight: isCompact ? 46 : 54,
    tabFontSize: isCompact ? 11 : 12,
    headerFontSize: isCompact ? 16 : 19,
    headerPaddingVertical: isCompact ? 8 : 12,
    splitterLineSize: 2,
    splitterGrabSize: 28,
  );
  final shape = AppShape(
    panelRadius: isCompact ? 12 : 16,
    buttonRadius: isCompact ? 9 : 12,
    inputRadius: isCompact ? 8 : 10,
    dialogRadius: 28,
    sheetRadius: isCompact ? 20 : 25,
  );
  final native =
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final inter = native
      ? ThemeData(brightness: brightness).textTheme
      : GoogleFonts.interTextTheme();
  final baseTextTheme = inter
      .apply(bodyColor: text, displayColor: text)
      .copyWith(
        bodyMedium: inter.bodyMedium?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          color: text,
        ),
        bodySmall: inter.bodySmall?.copyWith(fontSize: 12, color: text),
        titleMedium: inter.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: text,
        ),
        titleLarge: inter.titleLarge?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: text,
        ),
      );

  final typography = AppTypography(
    base: baseTextTheme,
    codeFontFamily: GoogleFonts.jetBrainsMono().fontFamily!,
    displayWeight: FontWeight.w700,
    titleWeight: FontWeight.w600,
    bodyWeight: FontWeight.w400,
  );

  final methods = isDark ? GlassPalette.darkMethods : GlassPalette.methodColors;
  final success = methods['GET']!;
  final warning = methods['PUT']!;
  final failure = methods['DELETE']!;
  final palette = AppPalette(
    methodColors: methods,
    methodFallback: GlassPalette.methodFallback,
    statusSuccess: success,
    statusWarning: warning,
    statusError: failure,
    statusAccentSuccess: success,
    statusAccentWarning: warning,
    statusAccentError: failure,
    codeBackground: codeBackground,
    variableResolved: success,
    variableUnresolved: failure,
    selectorActive: accent,
    findMatchHighlight: accent.withValues(alpha: 0.3),
    findMatchActiveHighlight: accent.withValues(alpha: 0.65),
    diffAddedForeground: success,
    diffAddedBackground: success.withValues(alpha: 0.16),
    diffRemovedForeground: failure,
    diffRemovedBackground: failure.withValues(alpha: 0.16),
  );

  final actionBlue = isDark ? const Color(0xFF006CE1) : accent;
  final onAccent = palette.onColor(accent);

  final decoration = AppDecoration(
    panelBox: glassPanelBox,
    tabShape: glassTabShape,
    useTabBarTheme: true,
    navigationSurface: (context, role, child) =>
        glassNavigation(context, role, child, reduced: reduceEffects),
    wrapInteractive: ({required child, onTap, scaleDown}) => SubtlePress(
      animate: !reduceEffects,
      onTap: onTap,
      scaleDown: scaleDown,
      child: child,
    ),
    scaffoldBackground: reduceEffects
        ? glassStaticScaffoldBackground
        : glassScaffoldBackground,
  );
  final effectiveDecoration = reduceEffects
      ? decoration
      : decoration.copyWith(
          frost: glassFrost,
          dialogSurface: glassDialogSurface,
        );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    primaryColor: accent,
    // Transparent so GlassWallpaper (scaffoldBackground) is the visible base
    // behind the floating navigation.
    scaffoldBackgroundColor: Colors.transparent,
    drawerTheme: DrawerThemeData(
      backgroundColor: reduceEffects ? panel : Colors.transparent,
      elevation: 0,
    ),
    canvasColor: panel,
    cardColor: panel,
    dividerColor: border,
    hoverColor: accent.withValues(alpha: 0.1),
    splashFactory: NoSplash.splashFactory,
    highlightColor: accent.withValues(alpha: .08),
    iconTheme: IconThemeData(color: text, size: layout.iconSize),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: text,
        hoverColor: text.withValues(alpha: .08),
        highlightColor: accent.withValues(alpha: .15),
      ),
    ),
    colorScheme:
        (isDark
                ? ColorScheme.dark(primary: accent, secondary: accent)
                : ColorScheme.light(primary: accent, secondary: accent))
            .copyWith(
              onPrimary: onAccent,
              onSecondary: onAccent,
              surface: panel,
              onSurface: text,
              onSurfaceVariant: textSoft,
              outline: border,
              outlineVariant: border,
              surfaceTint: Colors.transparent,
              error: failure,
              onError: palette.onColor(failure),
            ),
    textTheme: baseTextTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: baseTextTheme.titleMedium?.fontFamily,
        fontSize: layout.fontSizeSubtitle,
        color: text,
        fontWeight: FontWeight.w700,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      labelColor: text,
      unselectedLabelColor: textSoft,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: glassSegment(isDark, shape),
      labelStyle: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: layout.fontSizeNormal,
        letterSpacing: -.1,
      ),
      unselectedLabelStyle: TextStyle(
        fontWeight: FontWeight.w500,
        fontSize: layout.fontSizeNormal,
        letterSpacing: -.1,
      ),
    ),
    // Use contrasting ink on the accent track and surface ink when off.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? onAccent : text,
      ),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return accent;
        return isDark
            ? Colors.white.withValues(alpha: 0.20)
            : Colors.black.withValues(alpha: 0.20);
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return border;
      }),
      trackOutlineWidth: WidgetStatePropertyAll(layout.borderThin),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: actionBlue,
        foregroundColor: palette.onColor(actionBlue),
        elevation: 1,
        shadowColor: actionBlue.withValues(alpha: .45),
        shape: const StadiumBorder(
          side: BorderSide(color: Color(0x40FFFFFF), width: .75),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: layout.buttonPaddingHorizontal,
          vertical: layout.buttonPaddingVertical,
        ),
        textStyle: baseTextTheme.labelLarge?.copyWith(
          fontSize: layout.fontSizeTitle,
          fontWeight: FontWeight.w700,
        ),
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
        textStyle: baseTextTheme.labelLarge?.copyWith(
          fontSize: layout.fontSizeTitle,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accent,
        textStyle: baseTextTheme.labelLarge?.copyWith(
          fontSize: layout.fontSizeTitle,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: text.withValues(alpha: isDark ? .075 : .05),
      border: OutlineInputBorder(
        borderSide: BorderSide(color: border, width: layout.borderThin),
        borderRadius: BorderRadius.circular(shape.inputRadius),
      ),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(color: border, width: layout.borderThin),
        borderRadius: BorderRadius.circular(shape.inputRadius),
      ),
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(color: accent, width: layout.borderThin),
        borderRadius: BorderRadius.circular(shape.inputRadius),
      ),
      labelStyle: TextStyle(color: textSoft, fontWeight: FontWeight.w600),
      hintStyle: TextStyle(color: textSoft),
      contentPadding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.inputPaddingVertical,
      ),
    ),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.panelRadius),
        side: BorderSide(color: border, width: layout.borderThin),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dialogBg,
      barrierColor: Colors.black.withValues(alpha: isDark ? .28 : .18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shape.dialogRadius),
        side: BorderSide(color: border, width: layout.borderThin),
      ),
      titleTextStyle: TextStyle(
        fontFamily: baseTextTheme.titleMedium?.fontFamily,
        color: text,
        fontSize: layout.fontSizeSubtitle,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(
        fontFamily: baseTextTheme.bodyMedium?.fontFamily,
        color: text,
        fontSize: layout.fontSizeTitle,
      ),
    ),
    listTileTheme: ListTileThemeData(
      selectedTileColor: accent.withValues(alpha: .13),
      selectedColor: text,
      titleTextStyle: baseTextTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: baseTextTheme.bodySmall?.copyWith(color: textSoft),
    ),
  );

  return base.copyWith(
    extensions: [
      layout,
      palette,
      shape,
      typography,
      effectiveDecoration,
      glassMotion(reduceEffects: reduceEffects),
      AppCopy(emptyResponse: (strings) => strings.sendForResponse),
      glassComponents(reduceEffects: reduceEffects),
    ],
  );
}
