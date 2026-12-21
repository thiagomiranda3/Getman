// Matrix combines a two-tone terminal with digital rain. Only the scaffold
// and workspace panels let the rain through. Popups and editors stay opaque.
import 'package:getman/core/theme/app_switch_theme.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/matrix/matrix_components.dart';
import 'package:getman/core/theme/themes/matrix/matrix_decorations.dart';
import 'package:getman/core/theme/themes/matrix/matrix_motion.dart';
import 'package:getman/core/theme/themes/matrix/matrix_palette.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData matrixTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) {
  final colors = MatrixPalette(dark: brightness == Brightness.dark);
  final palette = colors.palette;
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
  const shape = AppShape(
    panelRadius: 2,
    buttonRadius: 7,
    inputRadius: 2,
    dialogRadius: 4,
    sheetRadius: 4,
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
  final action = TextStyle(
    fontFamily: mono,
    fontSize: layout.fontSizeTitle,
    fontWeight: typography.displayWeight,
    letterSpacing: .4,
  );
  final padding = EdgeInsets.symmetric(
    horizontal: layout.buttonPaddingHorizontal,
    vertical: layout.buttonPaddingVertical,
  );
  final cut = Radius.circular(shape.buttonRadius);
  final button = BeveledRectangleBorder(
    borderRadius: BorderRadius.only(topRight: cut, bottomLeft: cut),
  );
  final edge = BorderSide(color: colors.line, width: layout.borderThin);
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(shape.inputRadius),
    borderSide: edge,
  );
  final scheme = ColorScheme.fromSeed(
    seedColor: colors.green,
    brightness: brightness,
    primary: colors.green,
    onPrimary: palette.onColor(colors.green),
    secondary: colors.cyan,
    onSecondary: palette.onColor(colors.cyan),
    error: colors.red,
    onError: palette.onColor(colors.red),
    surface: colors.surface,
    onSurface: colors.ink,
    onSurfaceVariant: colors.muted,
    surfaceTint: Colors.transparent,
    outline: colors.line,
    outlineVariant: colors.line,
  );
  return ThemeData(
    colorScheme: scheme,
    primaryColor: colors.green,
    scaffoldBackgroundColor: colors.background.withValues(
      alpha: colors.dark ? .42 : .54,
    ),
    canvasColor: colors.surface,
    cardColor: colors.surface,
    dividerColor: colors.line,
    hoverColor: colors.green.withValues(alpha: .09),
    splashColor: colors.green.withValues(alpha: .14),
    textTheme: text,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.green,
      selectionColor: colors.green.withValues(alpha: .24),
    ),
    switchTheme: accentSwitchTheme(
      thumbWhenOn: scheme.onPrimary,
      trackWhenOn: colors.green,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: colors.green,
      unselectedLabelColor: colors.muted,
      labelStyle: action.copyWith(fontSize: layout.fontSizeNormal),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: colors.green.withValues(alpha: .09),
        border: Border(
          bottom: BorderSide(color: colors.green, width: layout.borderThick),
        ),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: colors.green,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        shape: button,
        padding: padding,
        textStyle: action,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.green,
        side: BorderSide(color: colors.green),
        shape: button,
        padding: padding,
        textStyle: action,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: colors.green,
        shape: button,
        textStyle: action,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.code,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: BorderSide(color: colors.green),
      ),
      hintStyle: TextStyle(color: colors.muted),
      labelStyle: TextStyle(color: colors.muted),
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
        color: colors.green,
        fontSize: layout.fontSizeSubtitle,
      ),
      contentTextStyle: TextStyle(
        fontFamily: text.bodyMedium?.fontFamily,
        color: colors.ink,
        fontSize: layout.fontSizeTitle,
      ),
    ),
    listTileTheme: ListTileThemeData(
      selectedTileColor: colors.green.withValues(alpha: .1),
      selectedColor: colors.green,
      titleTextStyle: TextStyle(
        fontFamily: text.bodyMedium?.fontFamily,
        color: colors.ink,
        fontWeight: typography.titleWeight,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: text.bodySmall?.fontFamily,
        color: colors.muted,
      ),
    ),
    extensions: [
      layout,
      shape,
      palette,
      typography,
      matrixDecoration(reduceEffects: reduceEffects),
      matrixMotion(reduceEffects: reduceEffects),
      AppCopy(emptyResponse: (strings) => strings.sendForResponse),
      matrixComponents(reduceEffects: reduceEffects),
    ],
  );
}
