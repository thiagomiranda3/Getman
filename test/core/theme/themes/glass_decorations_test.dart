import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_decorations.dart';
import 'package:getman/core/theme/themes/glass/glass_material.dart'
    show GlassMaterial;
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('glassFrost wraps its child in a BackdropFilter', (tester) async {
    const child = SizedBox(key: ValueKey('panel'));
    await tester.pumpWidget(
      MaterialApp(
        theme: glassTheme(Brightness.dark),
        home: Builder(builder: (ctx) => glassFrost(ctx, child: child)),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byKey(const ValueKey('panel')), findsOneWidget);
  });

  testWidgets('glassPanelBox is translucent (alpha < 1)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: glassTheme(Brightness.dark),
        home: Builder(
          builder: (ctx) {
            final box = ctx.appDecoration.panelBox(ctx);
            expect((box.color!.a) < 1.0, isTrue);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  });

  testWidgets('only top-level navigation has lenses, segments stay flat', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: glassTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            final frame = context.appDecoration.navigationSurface!;
            return Column(
              children: [
                for (final role in NavigationSurface.values)
                  frame(context, role, Text(role.name)),
              ],
            );
          },
        ),
      ),
    );
    expect(find.byType(GlassMaterial), findsNWidgets(3));
    expect(
      find.ancestor(
        of: find.text('segments'),
        matching: find.byType(GlassMaterial),
      ),
      findsNothing,
    );
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets(
    'high contrast removes backdrop filters and keeps overlays opaque',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: glassTheme(Brightness.dark),
          home: MediaQuery(
            data: const MediaQueryData(highContrast: true),
            child: Builder(
              builder: (ctx) => glassFrost(ctx, child: const Text('menu')),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final fill = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(GlassMaterial),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect((fill.decoration as BoxDecoration).color?.a, 1);
    },
  );

  testWidgets(
    'lens shader loads and contact animation respects reduced motion',
    (tester) async {
      final program = await tester.runAsync(
        () => ui.FragmentProgram.fromAsset('assets/liquid_glass.frag'),
      );
      expect(program, isNotNull);
      for (final reduced in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: glassTheme(Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(800, 600),
                disableAnimations: reduced,
              ),
              child: GlassWallpaper(
                animate: true,
                child: Builder(
                  builder: (ctx) => Center(
                    child: ctx.appDecoration.navigationSurface!(
                      ctx,
                      NavigationSurface.toolbar,
                      const Text('address'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final contact = await tester.startGesture(
          tester.getCenter(find.text('address')),
        );
        await tester.pump(const Duration(milliseconds: 30));
        expect(
          tester.binding.transientCallbackCount,
          reduced ? equals(0) : greaterThan(0),
        );
        await contact.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('GlassWallpaper survives a full->reduced->full round trip', (
    tester,
  ) async {
    Widget host({required bool animate}) => MaterialApp(
      theme: glassTheme(Brightness.dark),
      home: GlassWallpaper(animate: animate, child: const SizedBox()),
    );
    // The real toggle path: boots animated, then the setting flips twice.
    await tester.pumpWidget(host(animate: true));
    await tester.pumpWidget(host(animate: false));
    await tester.pumpWidget(host(animate: true));
    await tester.pump();
    expect(tester.takeException(), isNull);
    // End stopped so no repeating timer is pending at teardown.
    await tester.pumpWidget(host(animate: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
