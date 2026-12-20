// Liquid Glass document and control colors.
import 'package:getman/core/ui/material.dart';

// Semantic colors for opaque documents, neutral controls and the fallback
// canvas shown while the optical shader loads.
class GlassPalette {
  new _();

  static const Color accentLight = Color(0xFF0065D5);
  static const Color accentDark = Color(0xFF66B6FF);
  static const Color panelLight = Color(0xFFFEFEFF);
  static const Color panelDark = Color(0xFF222328);
  static const Color dialogLight = Color(0xFFF8FAFF);
  static const Color dialogDark = Color(0xFF26272C);
  static const Color borderLight = Color(0x23121D38);
  static const Color borderDark = Color(0x29FFFFFF);
  static const Color textLight = Color(0xFF16171B);
  static const Color textSoftLight = Color(0xFF454952);
  static const Color textDark = Color(0xFFF5F5F7);
  static const Color textSoftDark = Color(0xFFC6CAD4);
  static const Color codeBackgroundLight = panelLight;
  static const Color codeBackgroundDark = panelDark;
  static const Color wallpaperBaseLight = Color(0xFFF1F4FA);
  static const Color wallpaperBaseDark = Color(0xFF141519);

  // ── Method colors (Apple system; light appearance) ────────────
  static const Map<String, Color> methodColors = {
    'GET': Color(0xFF08723E), // green
    'POST': Color(0xFF0064CB), // blue
    'PUT': Color(0xFF8F4800), // orange
    'PATCH': Color(0xFF8739A6), // purple
    'DELETE': Color(0xFFB42A29), // red
  };
  static const Map<String, Color> darkMethods = {
    'GET': Color(0xFF6CDE92),
    'POST': accentDark,
    'PUT': Color(0xFFFFBD67),
    'PATCH': Color(0xFFD0A1FF),
    'DELETE': Color(0xFFFF9288),
  };
  static const Color methodFallback = Color(0xFF8E8E93); // system gray
}
