// Check the user-facing ink after composing a theme's code and panel fills.
// The JSON menu must stay discoverable even without pointer hover.
import 'dart:math';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/body_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

const _tab = HttpRequestTabEntity(
  tabId: 'tab',
  config: HttpRequestConfigEntity(id: 'cfg', bodyType: BodyType.none),
);
const _panel = PanelEntity(
  id: 'panel',
  name: 'Drafts',
  tabs: [_tab],
  activeTabId: 'tab',
);
const _data = <String, Object>{
  'group': {'item': true},
  'key': 'value',
};
const _menu = ValueKey<String>(r'tree_menu_$.group');

double _ratio(Color ink, Color fill) {
  final fg = Color.alphaBlend(ink, fill).computeLuminance() + .05;
  final bg = fill.computeLuminance() + .05;
  return max(fg, bg) / min(fg, bg);
}

Color _menuColor(WidgetTester tester) {
  final icon = find.descendant(
    of: find.byKey(_menu),
    matching: find.byIcon(Icons.more_vert),
  );
  final color = tester.widget<Icon>(icon).color!;
  final opacity = tester
      .widgetList<AnimatedOpacity>(
        find.ancestor(of: icon, matching: find.byType(AnimatedOpacity)),
      )
      .fold(color.a, (value, widget) => value * widget.opacity);
  return color.withValues(alpha: opacity);
}

// Focus rings paint above the row. Do not count the normal field or
// container borders behind it.
Iterable<BorderSide> _rings(WidgetTester tester, Finder target) sync* {
  final boxes = find.ancestor(of: target, matching: find.byType(DecoratedBox));
  for (final box in tester.widgetList<DecoratedBox>(boxes)) {
    if (box.position != DecorationPosition.foreground) continue;
    if (box.decoration case BoxDecoration(border: Border(:final top))) {
      yield top;
    }
  }
}

void main() {
  for (final contrast in [false, true]) {
    testWidgets('tree keyboard and hover feedback (high contrast=$contrast)', (
      tester,
    ) async {
      final theme = resolveThemeData(
        kBrutalistThemeId,
        Brightness.light,
        isCompact: true,
        reduceEffects: true,
      );
      final palette = theme.extension<AppPalette>()!;
      final code = Color.alphaBlend(
        palette.codeBackground,
        theme.colorScheme.surface,
      );
      Future<void> draw({bool pending = false}) => tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                disableAnimations: true,
                highContrast: contrast,
                textScaler: const TextScaler.linear(1.5),
              ),
              child: JsonTreeView(data: _data, pending: pending),
            ),
          ),
        ),
      );
      await draw();
      await tester.pump();
      final group = find.text('group');
      final button = find.byKey(_menu);
      final icon = find.descendant(
        of: button,
        matching: find.byIcon(Icons.more_vert),
      );
      final rect = tester.getRect(button);
      final target = tester.getRect(group);
      final quiet = _menuColor(tester);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(target.center);
      await tester.pump();
      final active = _menuColor(tester);
      expect(_ratio(active, code), greaterThanOrEqualTo(4.5));
      expect(active == quiet, contrast);
      await pointer.removePointer();
      await tester.pump();
      expect(_menuColor(tester), quiet);
      expect(_rings(tester, group), isEmpty);

      Focus.of(tester.element(group)).requestFocus();
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(group)).hasPrimaryFocus, isTrue);
      final rowBorder = _rings(tester, group).single;
      final layout = theme.extension<AppLayout>()!;
      expect(
        rowBorder.width,
        contrast ? layout.borderHeavy : layout.borderThick,
      );
      expect(_ratio(rowBorder.color, code), greaterThanOrEqualTo(3));
      expect(tester.getRect(group), target);
      expect(_rings(tester, icon), hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(icon)).hasPrimaryFocus, isTrue);
      expect(_menuColor(tester), active);
      expect(_rings(tester, group), isEmpty);
      expect(_rings(tester, icon), hasLength(1));
      expect(tester.getRect(button), rect);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Copy path'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Copy path'), findsNothing);

      await draw(pending: true);
      await tester.pump();
      for (final key in ['tree_expand_all', 'tree_collapse_all']) {
        final wholeTree = find.byKey(ValueKey(key));
        final disabled = tester.widget<IconButton>(wholeTree);
        expect(disabled.onPressed, isNull);
        expect(disabled.disabledColor, isNot(disabled.color));
        expect(_ratio(disabled.disabledColor!, code), greaterThanOrEqualTo(3));
        expect(disabled.style!.side!.resolve({WidgetState.disabled}), isNull);
      }
    });
  }

  for (final compact in [false, true]) {
    for (final mode in Brightness.values) {
      testWidgets('request labels and tree actions in $mode compact=$compact', (
        tester,
      ) async {
        final tabs = _Tabs();
        when(() => tabs.state).thenReturn(
          const TabsState(
            panels: [_panel],
            activePanelId: 'panel',
            tabs: [_tab],
          ),
        );
        final body = CodeLineEditingController();
        final variables = CodeLineEditingController();
        addTearDown(body.dispose);
        addTearDown(variables.dispose);
        final errors = <String, List<String>>{};
        for (final id in appThemes.keys) {
          final theme = resolveThemeData(
            id,
            mode,
            isCompact: compact,
            reduceEffects: compact,
          );
          final palette = theme.extension<AppPalette>()!;
          final scheme = theme.colorScheme;
          final surface = Color.alphaBlend(
            scheme.surface,
            theme.dialogTheme.backgroundColor ?? theme.scaffoldBackgroundColor,
          );
          final code = Color.alphaBlend(palette.codeBackground, surface);
          await tester.pumpWidget(
            BlocProvider<TabsBloc>.value(
              value: tabs,
              child: MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                home: Scaffold(
                  backgroundColor: surface,
                  body: Column(
                    children: [
                      const Align(
                        alignment: Alignment.topLeft,
                        child: PanelSelector(),
                      ),
                      Expanded(
                        child: BodyTabView(
                          tabId: 'tab',
                          controller: body,
                          variablesController: variables,
                        ),
                      ),
                      const Expanded(child: JsonTreeView(data: _data)),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          void check(String role, Color ink, Color fill, [double min = 4.5]) {
            final ratio = _ratio(ink, fill);
            if (ratio < min) {
              (errors[role] ??= []).add('$id ${ratio.toStringAsFixed(2)}');
            }
          }

          Color label(String text) =>
              tester.widget<Text>(find.text(text)).style!.color!;
          check('tree key', label('group'), code);
          check('group size', label('{ 1 }'), code);
          check('scalar', label('"value"'), code);
          check('menu', _menuColor(tester), code, 3);
          for (final key in ['tree_expand_all', 'tree_collapse_all']) {
            final button = tester.widget<IconButton>(find.byKey(ValueKey(key)));
            check('enabled action', button.color!, code, 3);
            check('disabled action', button.disabledColor!, code, 3);
            final edge = button.style!.side!.resolve({WidgetState.focused});
            check('action focus', edge!.color, code, 3);
          }
          check('empty body', label('THIS REQUEST HAS NO BODY'), surface);
          check(
            'selected type',
            label('NONE'),
            Color.alphaBlend(palette.selectorActive, surface),
          );
          check('other type', label('RAW'), surface);

          final selector = find.byKey(const ValueKey('panel_selector_button'));
          await tester.tap(selector);
          await tester.pumpAndSettle();
          final panel = find.byKey(const ValueKey('panel_row_panel'));
          final count = find.descendant(of: panel, matching: find.text('1'));
          final style = tester.widget<Text>(count).style!;
          Color panelIcon(IconData icon) => tester
              .widget<Icon>(
                find.descendant(of: panel, matching: find.byIcon(icon)),
              )
              .color!;
          final context = tester.element(count);
          final box = context.appDecoration.panelBox(
            context,
            color: theme.cardColor.a < 1
                ? theme.dialogTheme.backgroundColor
                : null,
          );
          final card = Color.alphaBlend(box.color ?? scheme.surface, surface);
          check('panel count', style.color!, card);
          check('active panel', panelIcon(Icons.check), card, 3);
          check('reorder panel', panelIcon(Icons.drag_handle), card, 3);
          final rect = tester.getRect(panel);
          Focus.of(context).requestFocus();
          await tester.pumpAndSettle();
          final ring = _rings(tester, count).single;
          check('panel focus', ring.color, card, 3);
          expect(tester.getRect(panel), rect);
          final edit = tester.widget<IconButton>(
            find.byKey(const ValueKey('panel_rename_panel')),
          );
          final editRing = edit.style!.side!.resolve({WidgetState.focused});
          check('rename focus', editRing!.color, card, 3);
          await tester.tapAt(const Offset(760, 560));
          await tester.pumpAndSettle();
          expect(panel, findsNothing);
        }
        expect(errors, isEmpty);
      });
    }
  }
}
