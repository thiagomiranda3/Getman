// Raw Color constants for the CLASSIC theme (see class doc below).

import 'package:getman/core/ui/material.dart';

/// Calm, conventional palette for the CLASSIC theme — neutral grays with a
/// single muted-indigo accent. Verb colors account for the tint
/// behind each label in light and dark modes.
class ClassicPalette {
  new _();

  static const Color scaffoldLight = Color(0xFFF5F6FA);
  static const Color scaffoldDark = Color(0xFF14161D);

  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceDark = Color(0xFF1E212B);

  static const Color inkLight = Color(0xFF20263A);
  static const Color inkDark = Color(0xFFF0F2FA);

  static const Color inkSoftLight = Color(0xFF596279);
  static const Color inkSoftDark = Color(0xFFADB6CC);

  static const Color borderLight = Color(0xFFDCE0EB);
  static const Color borderDark = Color(0xFF34394A);

  static const Color accentLight = Color(0xFF5245CE);
  static const Color accentDark = Color(0xFFA89BFF);

  static const Color codeBackgroundLight = Color(0xFFFAFBFE);
  static const Color codeBackgroundDark = Color(0xFF181B24);

  static const Map<String, Color> methodColors = {
    'GET': Color(0xFF096745),
    'POST': Color(0xFF884508),
    'PUT': Color(0xFF204FB4),
    'PATCH': Color(0xFF006172),
    'DELETE': Color(0xFFB0253C),
  };

  static const Color successDark = Color(0xFF6ADBB0);
  static const Color warningDark = Color(0xFFFFBE77);
  static const Color errorDark = Color(0xFFFF94A5);

  static const Map<String, Color> darkMethodColors = {
    'GET': successDark,
    'POST': warningDark,
    'PUT': Color(0xFF92B8FF),
    'PATCH': Color(0xFF69D5EC),
    'DELETE': errorDark,
  };

  static const Color statusSuccess = Color(0xFF096745);
  static const Color statusWarning = Color(0xFF884508);
  static const Color statusError = Color(0xFFB0253C);

  static const Color statusAccentSuccess = Color(0xFF1A7F37);
  static const Color statusAccentWarning = Color(0xFFB45309);
  static const Color statusAccentError = Color(0xFFB91C1C);
}
