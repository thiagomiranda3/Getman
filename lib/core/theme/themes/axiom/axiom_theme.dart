// AXIOM 3D. Cool enamel and machined edges frame a suspended instrument.
// The projected model lives in the empty pane, never behind response text.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/themes/axiom/axiom_block.dart';
import 'package:getman/core/theme/themes/axiom/axiom_motion.dart';
import 'package:getman/core/theme/themes/axiom/axiom_scene.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData axiomTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) {
  final dark = brightness == Brightness.dark;
  final colors = dark
      ? const SceneColors(
          surface: Color(0xFF101935),
          ink: Color(0xFFE4F5FF),
          primary: Color(0xFF64F2FF),
          accent: Color(0xFFFFB25C),
        )
      : const SceneColors(
          surface: Color(0xFFF2F6FF),
          ink: Color(0xFF0F2343),
          primary: Color(0xFF0055A1),
          accent: Color(0xFF984508),
        );
  final base = sceneTheme(
    brightness,
    isCompact: isCompact,
    reduceEffects: reduceEffects,
    colors: colors,
    art: const AxiomScene(),
    button: BeveledRectangleBorder(borderRadius: BorderRadius.circular(8)),
    radius: 6,
    lettering: GoogleFonts.ibmPlexMono(),
  );
  final decoration = base.extension<AppDecoration>()!;
  final components = base.extension<AppComponents>()!;
  final motion = base.extension<AppMotion>()!;
  final rim = Color.lerp(colors.surface, colors.primary, dark ? .26 : .29)!;
  final shadow = dark ? const Color(0x9A02060F) : const Color(0x33234263);
  final edge = dark ? const Color(0xFF030B1B) : const Color(0xFFABC2DC);
  final depth = [
    BoxShadow(color: edge, offset: const Offset(0, 3)),
    BoxShadow(color: shadow, offset: const Offset(0, 8), blurRadius: 16),
  ];
  final finish = decoration.copyWith(
    responseArt: (context, size) =>
        AxiomInstrument(available: size, reduced: reduceEffects),
    menuSurface: (child, {item = false}) => reduceEffects
        ? child
        : item
        ? AxiomCommand(child: child)
        : AxiomHinge(
            child: AxiomBlock(layer: AxiomLayer.menu, child: child),
          ),
    panelBox: (context, {color, borderWidth, offset, borderRadius}) =>
        BoxDecoration(
          color: color ?? colors.surface,
          borderRadius:
              borderRadius ??
              BorderRadius.circular(context.appShape.panelRadius),
          border: Border.all(
            color: rim,
            width: borderWidth ?? context.appLayout.borderThin,
          ),
          boxShadow: offset == 0 ? null : depth,
        ),
    navigationSurface: (context, role, child) {
      if (role == NavigationSurface.segments) return child;
      final layout = context.appLayout;
      final toolbar = role == NavigationSurface.toolbar;
      final sidebar = role == NavigationSurface.sidebar;
      return AxiomBlock(
        layer: sidebar ? AxiomLayer.sidebar : AxiomLayer.rail,
        child: Container(
          height: role == NavigationSurface.requests
              ? layout.tabBarHeight
              : null,
          padding: toolbar ? EdgeInsets.all(layout.inputPaddingVertical) : null,
          child: child,
        ),
      );
    },
    dialogSurface: (context, {required child, required borderRadius}) {
      final card = Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: rim),
          borderRadius: borderRadius,
          boxShadow: depth,
        ),
        child: child,
      );
      // Only a floating route unfolds. Embedded tool panes and fullscreen
      // pages must retain their final geometry from the very first frame.
      if (reduceEffects || ModalRoute.of(context) is! PopupRoute<Object?>) {
        return card;
      }
      return AxiomHinge(dialog: true, child: card);
    },
  );
  return base.copyWith(
    dividerColor: rim,
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surface,
      shadowColor: shadow,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: rim),
      ),
    ),
    extensions: [
      for (final e in base.extensions.values)
        if (e is! AppMotion && e is! AppDecoration && e is! AppComponents) e,
      components.copyWith(
        surface: (context, {required child, title, code, accent = false}) {
          return AxiomBlock(
            layer: AxiomLayer.editor,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null || code != null)
                  Padding(
                    padding: EdgeInsets.all(context.appLayout.tabSpacing),
                    child: Text(
                      [?title, ?code].join('  '),
                      style: base.tabBarTheme.labelStyle?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                  ),
                Expanded(child: child),
              ],
            ),
          );
        },
      ),
      finish,
      if (reduceEffects) const AppMotion() else axiomMotion(motion),
    ],
  );
}
