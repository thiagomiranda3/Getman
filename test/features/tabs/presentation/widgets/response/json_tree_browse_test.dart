// Response TREE navigation between the manual document and a filtered view.
// The first available frame matters, including when worker results are late.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';

Widget _host(
  Object data, {
  String? source,
  bool hidden = false,
  bool pending = false,
}) => MaterialApp(
  theme: brutalistTheme(Brightness.light),
  home: Scaffold(
    body: Offstage(
      offstage: hidden,
      child: TickerMode(
        enabled: !hidden,
        child: JsonTreeView(data: data, source: source, pending: pending),
      ),
    ),
  ),
);

final Finder _field = find.byKey(const ValueKey('tree_filter_field'));
Finder _row(String label) =>
    find.descendant(of: find.byType(ListView), matching: find.text(label));

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

Future<void> _wait(WidgetTester tester, String label) async {
  for (var i = 0; i < 120; i++) {
    await tester.pump();
    if (_row(label).hitTestable().evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
  }
  expect(_row(label).hitTestable(), findsOneWidget);
}

void main() {
  testWidgets('collapse all closes auto-revealed ancestors', (tester) async {
    const fixture = {
      'root': {
        'nested': {'target': 42},
      },
      'other': {'another': 42},
    };
    await tester.pumpWidget(_host(fixture));
    await tester.enterText(_field, '42');
    await tester.pump();
    await tester.tap(_row('nested'));
    await tester.pump();
    expect(_row('target'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tree_collapse_all')));
    await tester.pump();
    expect(_row('root').hitTestable(), findsOneWidget);
    expect(_row('nested'), findsNothing);
    expect(_row('another'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tree_expand_all')));
    await tester.pump();
    expect(_row('target').hitTestable(), findsOneWidget);
    expect(_row('another').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'a new search starts at its first result and Escape restores reading',
    (tester) async {
      final data = {
        for (var i = 0; i < 280; i++) 'row$i': i.isEven ? 'even' : 'odd',
      };
      await tester.pumpWidget(_host(data));
      final step =
          tester.getTopLeft(_row('row1')).dy -
          tester.getTopLeft(_row('row0')).dy;
      final offset = step * 70 + step / 3;
      _position(tester).jumpTo(offset);
      await tester.pump();
      final origin = tester.getTopLeft(_row('row74').hitTestable());
      await tester.enterText(_field, 'even');
      await tester.pump();
      expect(_row('row0').hitTestable(), findsOneWidget);
      _position(tester).jumpTo(20 * step);
      await tester.pump();
      await tester.enterText(_field, 'odd');
      await tester.pump();
      expect(_row('row1').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_position(tester).pixels, offset);
      expect(tester.getTopLeft(_row('row74').hitTestable()), origin);
    },
  );

  testWidgets(
    'clearing a short result restores the previous reading position',
    (tester) async {
      final data = {for (var i = 0; i < 180; i++) 'row$i': i};
      await tester.pumpWidget(_host(data));
      _position(tester).jumpTo(1124.5);
      await tester.pump();
      await tester.enterText(_field, 'row179');
      await tester.pump();
      expect(_row('row179').hitTestable(), findsOneWidget);
      await tester.enterText(_field, '');
      await tester.pump();
      expect(_position(tester).pixels, 1124.5);
    },
  );

  testWidgets(
    'a delayed query immediately retires previous hits and their actions',
    (tester) async {
      final data = {
        'old': 'alpha',
        'other': 'alpha',
        'new': 'beta',
        'pad': 'x' * kTreeInlineDecodeLimit,
      };
      await tester.pumpWidget(_host(data, source: jsonEncode(data)));
      await tester.enterText(_field, 'alpha');
      await _wait(tester, 'old');
      expect(_row('other').hitTestable(), findsOneWidget);
      expect(
        tester.widget<TextField>(_field).decoration!.suffixText,
        '2 MATCHES',
      );
      await tester.enterText(_field, 'beta');
      await tester.pump();
      expect(_row('old'), findsNothing);
      expect(find.byKey(const ValueKey(r'tree_menu_$.old')), findsNothing);
      expect(
        tester.widget<TextField>(_field).decoration!.suffixText,
        anyOf(isNull, '1 MATCH'),
      );
      await _wait(tester, 'new');
      expect(_row('old'), findsNothing);
    },
  );

  testWidgets('a partial scroll before the first row survives a search', (
    tester,
  ) async {
    final data = {for (var i = 0; i < 110; i++) 'row$i': i};
    await tester.pumpWidget(_host(data));
    _position(tester).jumpTo(1);
    await tester.pump();
    await tester.enterText(_field, 'row91');
    await tester.pump();
    await tester.enterText(_field, '');
    await tester.pump();
    expect(_position(tester).pixels, 1);
  });

  testWidgets('return to a surviving row after a hidden refresh', (
    tester,
  ) async {
    final data = {for (var i = 0; i < 180; i++) 'row$i': i};
    final next = {for (var i = 0; i < 8; i++) 'inserted$i': i, ...data}
      ..remove('row60');
    await tester.pumpWidget(_host(data));
    final step =
        tester.getTopLeft(_row('row1')).dy - tester.getTopLeft(_row('row0')).dy;
    _position(tester).jumpTo(step * 60 + step / 3);
    await tester.pump();
    final before = tester.getTopLeft(_row('row63').hitTestable());
    await tester.enterText(_field, 'row170');
    await tester.pump();
    await tester.pumpWidget(_host(data, hidden: true, pending: true));
    await tester.pumpWidget(_host(next, hidden: true));
    await tester.pumpWidget(_host(next));
    expect(_row('row170').hitTestable(), findsOneWidget);
    await tester.enterText(_field, '');
    await tester.pump();
    expect(tester.getTopLeft(_row('row63').hitTestable()), before);
  });

  testWidgets('a removed reading position does not return with reused paths', (
    tester,
  ) async {
    final data = {for (var i = 0; i < 180; i++) 'row$i': i};
    await tester.pumpWidget(_host(data));
    _position(tester).jumpTo(1040);
    await tester.pump();
    await tester.enterText(_field, 'row170');
    await tester.pump();
    await tester.pumpWidget(_host(const {'isolated': 'row170'}));
    await tester.pumpWidget(_host(data));
    await tester.enterText(_field, '');
    await tester.pump();
    expect(_position(tester).pixels, 0);
  });

  testWidgets('a skipped filter result cannot revive a retired anchor', (
    tester,
  ) async {
    final first = {
      for (var i = 0; i < 180; i++) 'row$i': i,
      'pad': 'x' * kTreeInlineDecodeLimit,
    };
    final source = jsonEncode(first);
    final middle = {'elsewhere': 'row', 'pad': 'x' * kTreeInlineDecodeLimit};
    await tester.pumpWidget(_host(first, source: source));
    await tester.enterText(_field, 'row');
    await _wait(tester, 'row0');
    _position(tester).jumpTo(1120);
    await tester.pump();
    await tester.pumpWidget(_host(middle, source: jsonEncode(middle)));
    await tester.pumpWidget(_host(first, source: source));
    await _wait(tester, 'row0');
    expect(_position(tester).pixels, 0);
  });

  testWidgets('the latest query and document win, including offstage', (
    tester,
  ) async {
    final data = {
      'old': 'alpha',
      'earlier': 'beta',
      'pad': 'x' * kTreeInlineDecodeLimit,
    };
    final next = {
      'latest': 'beta',
      'extra': 'alpha',
      'pad': 'x' * kTreeInlineDecodeLimit,
    };
    final source = jsonEncode(data);
    final replacement = jsonEncode(next);
    await tester.pumpWidget(_host(data, source: source));
    final controller = tester.widget<TextField>(_field).controller!
      ..text = 'alpha'
      ..text = 'earlier'
      ..text = 'beta';
    await tester.pumpWidget(
      _host(data, source: source, pending: true, hidden: true),
    );
    expect(find.byType(ListView, skipOffstage: false), findsNothing);
    await tester.pumpWidget(_host(next, source: replacement, hidden: true));
    await tester.pumpWidget(_host(next, source: replacement));
    expect(_row('earlier'), findsNothing);
    await _wait(tester, 'latest');
    expect(controller.text, 'beta');
    expect(_row('earlier'), findsNothing);
    expect(_row('extra'), findsNothing);
  });

  testWidgets('a cancelled worker cannot undo manual scrolling after clear', (
    tester,
  ) async {
    final data = {
      for (var i = 0; i < 250; i++) 'row$i': i,
      'pad': 'x' * kTreeInlineDecodeLimit,
    };
    await tester.pumpWidget(_host(data, source: jsonEncode(data)));
    _position(tester).jumpTo(810);
    await tester.pump();
    final controller = tester.widget<TextField>(_field).controller!
      ..text = 'row189'
      ..clear();
    await tester.pump();
    expect(_position(tester).pixels, 810);
    _position(tester).jumpTo(2100);
    await tester.pump();
    // A new, serialized search completing guarantees the old worker has
    // finished. Clearing this time must restore the more recent position.
    controller.text = 'row196';
    await _wait(tester, 'row196');
    controller.clear();
    await tester.pump();
    expect(_position(tester).pixels, 2100);
    expect(controller.text, isEmpty);
  });
}
