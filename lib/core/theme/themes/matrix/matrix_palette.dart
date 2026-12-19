// Phosphor on black and the inverse, deep green ink on mint paper.
// Method hues double as semantic accents on both panels and code surfaces.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class MatrixPalette {
  const new({required this.dark});

  final bool dark;
  Color get background =>
      dark ? const Color(0xFF000402) : const Color(0xFFE1F6EB);
  Color get surface => dark ? const Color(0xFF06130D) : const Color(0xFFFAFFFC);
  Color get code => dark ? const Color(0xFF010905) : const Color(0xFFF0FBF5);
  Color get ink => dark ? const Color(0xFFDCFBE6) : const Color(0xFF052E20);
  Color get muted => dark ? const Color(0xFF94BDA5) : const Color(0xFF3B6151);
  Color get line => dark ? const Color(0xFF23563A) : const Color(0xFF92BFAA);
  Color get green => dark ? const Color(0xFF39FF79) : const Color(0xFF006337);
  Color get cyan => dark ? const Color(0xFF58EAD7) : const Color(0xFF00666B);
  Color get amber => dark ? const Color(0xFFFFCA69) : const Color(0xFF884700);
  Color get red => dark ? const Color(0xFFFF858D) : const Color(0xFFAB183B);

  AppPalette get palette => AppPalette(
    methodColors: {
      'GET': green,
      'POST': cyan,
      'PUT': amber,
      'DELETE': red,
      'PATCH': dark ? const Color(0xFFB9EE77) : const Color(0xFF496700),
    },
    methodFallback: muted,
    statusSuccess: green,
    statusWarning: amber,
    statusError: red,
    statusAccentSuccess: green,
    statusAccentWarning: amber,
    statusAccentError: red,
    codeBackground: code,
    variableResolved: cyan,
    variableUnresolved: red,
    selectorActive: green,
    findMatchHighlight: amber.withValues(alpha: .22),
    findMatchActiveHighlight: amber.withValues(alpha: .48),
    diffAddedBackground: green.withValues(alpha: .12),
    diffAddedForeground: green,
    diffRemovedBackground: red.withValues(alpha: .12),
    diffRemovedForeground: red,
  );
}
