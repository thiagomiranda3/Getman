// Body and GraphQL completions must match the row the user can see and
// keep the underlying request's caret in reach even in a short split pane.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/logic/graphql_completion.dart';
import 'package:getman/features/tabs/domain/repositories/body_field_dictionary_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/widgets/body_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

final List<String> _names = List.generate(
  25,
  (i) => 'item${i.toString().padLeft(2, '0')}',
);

class _Dictionary implements BodyFieldDictionaryRepository {
  @override
  List<BodyFieldEntry> get entries => [
    for (final name in _names) BodyFieldEntry(name: name, usageCount: 1),
  ];

  @override
  Future<void> recordUsage(Map<String, int> increments) async {}
}

final _schema = GraphIndex((
  roots: {'Query': 'query'},
  types: {
    'Query': [
      for (final name in _names)
        (
          name: name,
          type: 'String',
          target: 'String',
          args: const <String, String>{},
          defaults: const <String>{},
          doc: '',
        ),
    ],
  },
));

class _Fixture {
  new(this.tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
      controller.dispose();
      hidden.dispose();
      variables.dispose();
      await dictionary.close();
    });
  }
  final WidgetTester tester;
  final CodeLineEditingController controller = createJsonCodeController();
  final dictionary = BodyFieldDictionaryCubit(_Dictionary());
  final hidden = ValueNotifier<bool>(false);
  final variables = ValueNotifier<LayeredVariableContext>(
    LayeredVariableContext.empty,
  );
  final ThemeData theme = brutalistTheme(Brightness.light);
  CodeEditor get editor => tester.widget<CodeEditor>(find.byType(CodeEditor));
  FocusNode get focus => editor.focusNode!;
  ScrollPosition get scroll =>
      Scrollable.of(tester.element(find.text('item00'))).position;

  Future<void> show({
    double width = 420,
    double height = 380,
    bool token = false,
    bool graph = false,
    bool long = false,
    ScrollController? outer,
  }) async {
    final source = graph
        ? '{it}'
        : long
        ? '{\n"it": 0,\n${'"pad": 0,\n' * 100}"end": 1\n}'
        : '{"it": 42}';
    controller.text = token ? '{"x":"{{item}}"}' : source;
    Widget body = SizedBox(
      width: width,
      height: height,
      child: ValueListenableBuilder(
        valueListenable: variables,
        builder: (context, fields, child) => BodyCodeEditor(
          controller: controller,
          dictionary: dictionary,
          graph: graph ? _schema : null,
          fieldsEnabled: !graph,
          variableContext: fields,
        ),
      ),
    );
    if (outer != null) {
      body = SizedBox(
        height: 150,
        child: SingleChildScrollView(
          controller: outer,
          child: Column(children: [body, const SizedBox(height: 500)]),
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ValueListenableBuilder(
              valueListenable: hidden,
              child: body,
              builder: (context, away, child) => Offstage(
                offstage: away,
                child: TickerMode(enabled: !away, child: child!),
              ),
            ),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    controller.selection = CodeLineSelection.collapsed(
      index: long ? 1 : 0,
      offset: token
          ? 12
          : graph || long
          ? 3
          : 4,
    );
    await tester.pump();
    await open();
  }

  Future<void> open({bool paint = true}) async {
    final key = useMetaShortcuts
        ? LogicalKeyboardKey.altLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(key);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(key);
    if (paint) await tester.pump();
  }

  Rect get caret {
    final line = tester.widget<DefaultCodeLineNumber>(
      find.byType(DefaultCodeLineNumber),
    );
    final selection = controller.selection;
    final paragraph = line.notifier.value!.paragraphs.firstWhere(
      (p) => p.index == selection.extentIndex,
    );
    final start =
        tester.getTopRight(find.byType(DefaultCodeChunkIndicator)) +
        paragraph.offset +
        paragraph.getOffset(TextPosition(offset: selection.extentOffset))!;
    return Rect.fromLTWH(start.dx, start.dy, 1, paragraph.preferredLineHeight);
  }

  void visible(String name, {bool selected = true}) {
    final label = find.text(name);
    expect(label.hitTestable(), findsOneWidget);
    final semantics = tester.widgetList<Semantics>(
      find.ancestor(of: label, matching: find.byType(Semantics)),
    );
    expect(semantics.any((item) => item.properties.selected == true), selected);
    final row = tester.getRect(
      find.ancestor(of: label, matching: find.byType(InkWell)).first,
    );
    final list = tester.getRect(
      find.ancestor(of: label, matching: find.byType(ListView)).first,
    );
    expect(row.top, greaterThanOrEqualTo(list.top - 0.01));
    expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.01));
    expect(focus.hasPrimaryFocus, isTrue);
  }
}

void main() {
  for (final graph in [false, true]) {
    testWidgets('a short editor keeps the caret clear, graph=$graph', (
      tester,
    ) async {
      final f = _Fixture(tester);
      await f.show(height: 106, graph: graph);
      f.visible('item00');
      final menu = tester.getRect(find.byType(ListView));
      expect(
        menu.overlaps(f.caret),
        isFalse,
        reason: 'menu $menu, caret ${f.caret}',
      );
      final editor = tester.getRect(find.byType(CodeEditor));
      expect(menu.bottom, lessThanOrEqualTo(editor.bottom));
      expect(menu.right, lessThanOrEqualTo(editor.right));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      f.visible('item24');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(f.controller.text, graph ? '{item24}' : '{"item24": 42}');
    });
  }
  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.tab,
  ]) {
    testWidgets(
      'first ${key.debugName} reveals the selection, repeat never accepts',
      (tester) async {
        final f = _Fixture(tester);
        await f.show();
        final scroll = f.scroll;
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pump();
        f.visible('item24', selected: false);
        expect(find.text('item00').hitTestable(), findsNothing);
        await tester.sendKeyDownEvent(key);
        try {
          await tester.pump();
          expect(f.controller.text, '{"it": 42}');
          f.visible('item00');
          await tester.sendKeyRepeatEvent(key);
          await tester.pump();
          expect(f.controller.text, '{"it": 42}');
        } finally {
          await tester.sendKeyUpEvent(key);
        }
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(f.controller.text, '{"item00": 42}');
      },
    );
  }

  testWidgets('the keyboard and text scale keep the last option reachable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(350, 500);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final f = _Fixture(tester);
    await f.show(width: 168, graph: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    f.visible('item24');
    tester.view.viewInsets = const FakeViewPadding(bottom: 345);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pump();
    f.visible('item24');
    expect(tester.getRect(find.text('item24')).bottom, lessThanOrEqualTo(155));
    final label = tester.renderObject<RenderParagraph>(find.text('item24'));
    expect(label.didExceedMaxLines, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(f.controller.text, '{item24}');
  });

  testWidgets('exploring and tapping a suggestion never blurs the editor', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show();
    final scroll = f.scroll;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.text('item00')),
        scrollDelta: Offset(0, scroll.maxScrollExtent),
      ),
    );
    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('item24')),
      kind: PointerDeviceKind.mouse,
    );
    try {
      await tester.pump();
      f.visible('item24', selected: false);
    } finally {
      await gesture.up();
    }
    await tester.pump();
    expect(f.controller.text, '{"item24": 42}');
  });

  testWidgets('the caret leaving the document viewport hides the menu', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show(long: true);
    f.visible('item00');
    final document = f.editor.scrollController!.verticalScroller;
    document.jumpTo(document.position.maxScrollExtent);
    await tester.pump();
    expect(find.text('item00').hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(f.controller.text, isNot(contains('item00')));
  });

  testWidgets('no usable menu height leaves Enter with the editor', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 450);
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    addTearDown(tester.view.reset);
    final f = _Fixture(tester);
    await f.show();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(f.controller.text, isNot(contains('item00')));
    expect(f.controller.text, contains('\n'));
  });

  testWidgets('keyboard insets apply even if the short pane never resizes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 550);
    addTearDown(tester.view.reset);
    final f = _Fixture(tester);
    await f.show(height: 58);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    f.visible('item24');
    final pane = tester.getRect(find.byType(CodeEditor));
    tester.view.viewInsets = const FakeViewPadding(bottom: 350);
    await tester.pump();
    expect(tester.getRect(find.byType(CodeEditor)), pane);
    f.visible('item24');
    expect(tester.getRect(find.text('item24')).bottom, lessThanOrEqualTo(200));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(f.controller.text, '{"item24": 42}');
  });

  testWidgets('a menu above the bottom line survives scrolling away and back', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show(long: true, height: 140);
    final source = f.controller.text.replaceFirst('"end"', '"it"');
    f.controller.text = source;
    f.controller.selection = CodeLineSelection.collapsed(
      index: f.controller.lineCount - 2,
      offset: 3,
    );
    f.controller.makeCursorVisible();
    await tester.pump();
    await f.open();
    f.visible('item00');
    expect(
      tester.getRect(find.byType(ListView)).bottom,
      lessThanOrEqualTo(f.caret.top),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    f.visible('item24');
    final document = f.editor.scrollController!.verticalScroller;
    final position = document.offset;
    document.jumpTo(0);
    await tester.pump();
    expect(find.text('item24').hitTestable(), findsNothing);
    document.jumpTo(position);
    await tester.pump();
    f.visible('item24');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(f.controller.text, endsWith('"item24": 1\n}'));
  });

  testWidgets('Escape cancels a queued refresh before the next frame', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show();
    f.controller.replaceSelection('e');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(find.text('item00'), findsNothing);
    expect(f.controller.text, '{"ite": 42}');
    expect(f.focus.hasPrimaryFocus, isTrue);
  });

  testWidgets('a new menu needs a painted option before Enter can use it', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await f.open(paint: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(f.controller.text, '{"it": 42}');
    f.visible('item00');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(f.controller.text, '{"item00": 42}');
  });

  testWidgets('a held pointer cannot select a replacement suggestion', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show();
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('item00')),
    );
    try {
      f.controller.replaceSelection('em2');
      await tester.pump();
      await tester.pump();
      f.visible('item20');
    } finally {
      await gesture.up();
    }
    await tester.pump();
    expect(f.controller.text, '{"item2": 42}');
    await tester.tap(find.text('item20'));
    await tester.pump();
    expect(f.controller.text, '{"item20": 42}');
  });

  testWidgets('scrolling a GraphQL pane offscreen never accepts its menu', (
    tester,
  ) async {
    final outer = ScrollController();
    addTearDown(outer.dispose);
    final f = _Fixture(tester);
    await f.show(graph: true, outer: outer, height: 120);
    f.visible('item00');
    outer.jumpTo(160);
    await tester.pump();
    expect(find.text('item00').hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(f.controller.text, isNot(contains('item00')));
  });

  testWidgets('a returning GraphQL pane shows the same keyboard choice', (
    tester,
  ) async {
    final outer = ScrollController();
    addTearDown(outer.dispose);
    final f = _Fixture(tester);
    await f.show(graph: true, outer: outer, height: 120);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    f.visible('item24');
    outer.jumpTo(160);
    await tester.pump();
    expect(find.text('item24'), findsNothing);
    outer.jumpTo(0);
    await tester.pump();
    f.visible('item24');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(f.controller.text, '{item24}');
  });

  testWidgets('leaving a tab clears a gesture and prevents a stale insertion', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show();
    final tap = await tester.startGesture(
      tester.getCenter(find.text('item00')),
    );
    f.hidden.value = true;
    await tester.pump();
    expect(
      find.text('item00', skipOffstage: false).hitTestable(),
      findsNothing,
    );
    f.hidden.value = false;
    await tester.pump();
    await tap.up();
    expect(f.controller.text, '{"it": 42}');
    expect(find.text('item00').hitTestable(), findsNothing);
    await f.open();
    f.visible('item00');
  });

  testWidgets('Escape stays dismissed when variable sources refresh', (
    tester,
  ) async {
    final f = _Fixture(tester);
    f.variables.value = const LayeredVariableContext(
      environmentVariables: {'item00': 'first'},
    );
    await f.show(token: true);
    f.visible('item00');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    f.variables.value = const LayeredVariableContext(
      environmentVariables: {'item24': 'second'},
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('item24'), findsNothing);
    expect(f.controller.text, '{"x":"{{item}}"}');
    await f.open();
    f.visible('item24');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(f.controller.text, '{"x":"{{item24}}"}');
  });

  testWidgets('a same-text restore with a new caret retires the old target', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show();
    f.controller.text = f.controller.text;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(f.controller.text, isNot(contains('item00')));
  });

  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  testWidgets('mobile physical Enter acts on current choices only', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show(graph: true, height: 116);
    f.visible('item00');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    f.visible('item24');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(f.controller.text, '{item24}');
    expect(f.controller.selection.extentOffset, 7);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(f.controller.text, contains('\n'));
  }, variant: mobile);

  testWidgets('mobile composition takes Enter back from completion', (
    tester,
  ) async {
    final f = _Fixture(tester);
    await f.show(graph: true);
    f.visible('item00');
    const composing = TextRange(start: 1, end: 3);
    f.controller.composing = composing;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(f.controller.text, '{it}');
    expect(f.controller.composing, composing);
    expect(find.text('item00'), findsNothing);
    f.controller.composing = TextRange.empty;
    await f.open();
    f.visible('item00');
  }, variant: mobile);
}
