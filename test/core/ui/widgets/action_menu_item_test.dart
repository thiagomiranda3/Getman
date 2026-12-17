// Check that multiline menu labels preserve both spacing and click targets.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final width in [360.0, 1200.0]) {
    testWidgets('menu fits a long translated action at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 720);
      addTearDown(tester.view.reset);
      const label = 'Exportar documentação da coleção selecionada';
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveThemeData('classic', Brightness.light, isCompact: true),
          home: Scaffold(
            body: PopupMenuButton<String>(
              onSelected: (value) => selected = value,
              itemBuilder: (context) => [
                actionMenuItem(
                  context,
                  'export',
                  label,
                  Icons.article_outlined,
                ),
                actionMenuItem(
                  context,
                  'delete',
                  'Excluir',
                  Icons.delete_outline,
                  destructive: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      final text = find.text(label);
      final context = tester.element(text);
      final icon = tester.getRect(find.byIcon(Icons.article_outlined));
      expect(
        tester.getRect(text).left - icon.right,
        context.appLayout.controlSpacing,
      );
      expect(
        tester.getSize(text).height,
        greaterThan(tester.getSize(find.text('Excluir')).height),
      );
      final delete = find.widgetWithText(PopupMenuItem<String>, 'Excluir');
      expect(
        tester.getSize(delete).height,
        greaterThanOrEqualTo(context.touchTargetMin),
      );
      expect(
        tester.widget<Text>(find.text('Excluir')).style?.color,
        Theme.of(context).colorScheme.error,
      );
      await tester.tap(text);
      await tester.pumpAndSettle();
      expect(selected, 'export');
    });
  }
}
