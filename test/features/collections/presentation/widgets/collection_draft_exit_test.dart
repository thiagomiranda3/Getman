// An implicit exit can ask about a changed draft. Cancel remains explicit.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_menu.dart';
import 'package:getman/features/collections/presentation/widgets/collection_variables_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/folder_defaults_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

const _wide = Size(1200, 900);
const _phone = Size(390, 844);
const _folder = CollectionNodeEntity(
  id: 'folder',
  name: 'Example',
  description: 'original',
  variables: {'region': 'original'},
  folderDefaults: FolderDefaults(
    headers: {'X-Demo': 'original'},
    auth: {'type': 'bearer', 'token': '{{initial}}'},
    preRequest: '// before',
    postResponse: '// after',
  ),
);

class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc {
  @override
  final state = CollectionsState();

  @override
  bool get isClosed => false;

  @override
  void add(CollectionsEvent event) => fail('Unexpected collection edit');
}

enum _Editor {
  defaults,
  variables,
  description;

  String field([int i = 0]) => switch (this) {
    defaults => 'folder_header_val_$i',
    variables => 'collection_var_val_$i',
    description => 'name_prompt_field',
  };

  Finder input([int i = 0]) => find.descendant(
    of: find.byKey(ValueKey(field(i)), skipOffstage: false),
    matching: find.byType(EditableText, skipOffstage: false),
    skipOffstage: false,
  );

  String? readDraft(WidgetTester tester, [int i = 0]) {
    final visible = input(i);
    return visible.evaluate().isEmpty
        ? null
        : tester.widget<EditableText>(visible).controller.text;
  }
}

enum _Dismiss {
  outside,
  escape,
  systemBack,
  phoneBack;

  Future<void> run(WidgetTester tester) async {
    switch (this) {
      case outside:
        await tester.tapAt(const Offset(8, 8));
      case escape:
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      case systemBack:
        await tester.binding.handlePopRoute();
      case phoneBack:
        await tester.tap(find.byTooltip(english.back).hitTestable());
    }
    await tester.pumpAndSettle();
  }
}

Future<void> _open(
  WidgetTester tester,
  _Editor editor, {
  bool phone = false,
  bool auth = false,
  CollectionNodeEntity node = _folder,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = phone ? _phone : _wide;
  addTearDown(tester.view.reset);
  final bloc = _Collections();
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
      home: BlocProvider<CollectionsBloc>.value(
        value: bloc,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                switch (editor) {
                  case _Editor.defaults:
                    unawaited(showFolderDefaults(context, node));
                  case _Editor.variables:
                    unawaited(CollectionVariablesDialog.show(context, node));
                  case _Editor.description:
                    showNodeDescriptionDialog(context, node);
                }
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  if (editor == _Editor.defaults && !auth) {
    await _section(tester, english.headers);
  }
}

Future<void> _section(WidgetTester tester, String label) async {
  final target = find.widgetWithText(Tab, label);
  await tester.ensureVisible(target);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Finder get _confirm => find.byType(ConfirmDialog);
Future<void> _resume(WidgetTester tester) async {
  expect(_confirm, findsOneWidget);
  final keep = find.text(english.keepEditing).hitTestable();
  expect(Focus.of(tester.element(keep)).hasPrimaryFocus, isTrue);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
  expect(_confirm, findsNothing);
}

Future<void> _edit(WidgetTester tester, _Editor editor, [int i = 0]) async {
  await tester.enterText(editor.input(i).hitTestable(), 'draft');
  await tester.pump();
  expect(editor.readDraft(tester, i), 'draft');
}

void main() {
  testWidgets('Windows and legacy script line endings start clean', (
    tester,
  ) async {
    final node = _folder.copyWith(
      folderDefaults: _folder.folderDefaults.copyWith(
        preRequest: '// one\r\n// two\r\n',
        postResponse: '// one\r// two',
      ),
    );
    await _open(tester, _Editor.defaults, node: node);
    await _Dismiss.outside.run(tester);
    expect(_confirm, findsNothing);
    expect(find.text('open').hitTestable(), findsOneWidget);
  });
  testWidgets('reverting the auth draft avoids a prompt', (tester) async {
    await _open(tester, _Editor.defaults, auth: true);
    final token = find.byKey(const ValueKey('auth_field_TOKEN')).hitTestable();
    await tester.enterText(token, '{{changed}}');
    await tester.pump();
    await tester.enterText(token, '{{initial}}');
    await tester.pump();
    await _Dismiss.outside.run(tester);
    expect(_confirm, findsNothing);
    expect(find.text('open').hitTestable(), findsOneWidget);
  });
  testWidgets('a blank row left after clearing a new name needs no prompt', (
    tester,
  ) async {
    await _open(tester, _Editor.variables);
    final key = find.byKey(const ValueKey('collection_var_key_1'));
    await tester.enterText(key, 'extra');
    await tester.pump();
    await tester.enterText(key, '');
    await tester.pump();
    await _Dismiss.outside.run(tester);
    expect(_confirm, findsNothing);
    expect(find.text('open').hitTestable(), findsOneWidget);
  });
  testWidgets('Undo restores a clean variable draft', (tester) async {
    await _open(tester, _Editor.variables);
    await tester.tap(find.byIcon(Icons.delete_outline).hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.undo).hitTestable());
    await tester.pumpAndSettle();
    await _Dismiss.outside.run(tester);
    expect(_confirm, findsNothing);
    expect(find.text('open').hitTestable(), findsOneWidget);
  });
  testWidgets(
    'a prompt survives resize with larger text and still offers both choices',
    (tester) async {
      const editor = _Editor.description;
      await _open(tester, editor);
      await _edit(tester, editor);
      await _Dismiss.systemBack.run(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(360, 700);
      await tester.pumpAndSettle();
      expect(find.text(english.discard).hitTestable(), findsOneWidget);
      await tester.tap(find.text(english.keepEditing).hitTestable());
      await tester.pumpAndSettle();
      expect(editor.readDraft(tester), 'draft');
      expect(_confirm, findsNothing);
    },
  );
  testWidgets(
    'a rapid repeated exit opens one prompt and keeps the selection',
    (tester) async {
      const editor = _Editor.description;
      await _open(tester, editor);
      await _edit(tester, editor);
      final field = tester.widget<EditableText>(editor.input());
      const selection = TextSelection(baseOffset: 1, extentOffset: 3);
      field.controller.selection = selection;
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _resume(tester);
      expect(field.focusNode.hasPrimaryFocus, isTrue);
      expect(field.controller.selection, selection);
      await _Dismiss.escape.run(tester);
      await _Dismiss.outside.run(tester);
      expect(_confirm, findsNothing);
      expect(editor.readDraft(tester), 'draft');
    },
  );
  testWidgets('Escape first closes suggestions, preserving the auth draft', (
    tester,
  ) async {
    await _open(tester, _Editor.defaults, auth: true);
    final token = find.byKey(const ValueKey('auth_field_TOKEN')).hitTestable();
    await tester.enterText(token, r'{{$gu');
    await tester.pumpAndSettle();
    expect(find.textContaining(r'$guid'), findsWidgets);
    await _Dismiss.escape.run(tester);
    expect(find.textContaining(r'$guid'), findsNothing);
    expect(_confirm, findsNothing);
    expect(token, findsOneWidget);
    await _Dismiss.escape.run(tester);
    await _resume(tester);
    expect(tester.widget<TextField>(token).controller!.text, r'{{$gu');
  });
  testWidgets('Escape in script Find returns to the script', (tester) async {
    await _open(tester, _Editor.defaults);
    await _section(tester, english.preRequest);
    final editor = tester.widget<CodeEditor>(
      find.byType(CodeEditor).hitTestable(),
    );
    editor.controller!.text = '// draft';
    await tester.pump();
    await tester.tap(find.byType(CodeEditor).hitTestable());
    await tester.pump();
    final original = FocusManager.instance.primaryFocus;
    editor.findController!.findMode();
    await tester.pumpAndSettle();
    expect(editor.findController!.findInputFocusNode.hasPrimaryFocus, isTrue);
    expect(find.byType(CodeFindPanel).hitTestable(), findsOneWidget);
    await _Dismiss.escape.run(tester);
    expect(editor.findController!.value, isNull);
    expect(_confirm, findsNothing);
    expect(original!.hasPrimaryFocus, isTrue);
    expect(find.byType(JsonCodeEditor).hitTestable(), findsOneWidget);
    expect(editor.controller!.text, '// draft');
  });
  testWidgets('variable locks and duplicate names stay in the dialog', (
    tester,
  ) async {
    await _open(tester, _Editor.variables);
    await tester.tap(find.byIcon(Icons.lock_open_outlined).first);
    await tester.pumpAndSettle();
    await _Dismiss.outside.run(tester);
    await _resume(tester);
    await tester.tap(find.byIcon(Icons.lock_outline).first);
    await tester.enterText(
      find.byKey(const ValueKey('collection_var_key_1')),
      'region',
    );
    await tester.pump();
    await _Dismiss.outside.run(tester);
    await _resume(tester);
    expect(find.textContaining('unique name'), findsWidgets);
  });
  for (final code in ['pt', 'es']) {
    testWidgets('discard is explicit in $code after clearing a note', (
      tester,
    ) async {
      final locale = Locale(code);
      final labels = lookupAppLocalizations(locale);
      await _open(tester, _Editor.description, locale: locale);
      await tester.enterText(_Editor.description.input(), '');
      await tester.pump();
      await _Dismiss.outside.run(tester);
      expect(find.text(labels.unsaved), findsOneWidget);
      expect(find.text(labels.keepEditing), findsOneWidget);
      expect(find.text(labels.discardDraftQuestion), findsOneWidget);
      await tester.tap(find.text(labels.discard).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('open').hitTestable(), findsOneWidget);
      expect(_confirm, findsNothing);
    });
  }
  for (final section in [english.preRequest, english.postResponse]) {
    testWidgets('keeps $section edits across resize and Back', (tester) async {
      await _open(tester, _Editor.defaults);
      await _section(tester, section);
      final script =
          tester
              .widget<JsonCodeEditor>(find.byType(JsonCodeEditor).hitTestable())
              .controller
            ..text = '// draft';
      await tester.pump();
      tester.view.physicalSize = _phone;
      await tester.pumpAndSettle();
      expect(script.text, '// draft');
      await _Dismiss.phoneBack.run(tester);
      expect(
        find
            .byType(JsonCodeEditor, skipOffstage: false)
            .evaluate()
            .map((el) => (el.widget as JsonCodeEditor).controller.text),
        contains('// draft'),
      );
      await _resume(tester);
    });
  }
  for (final editor in _Editor.values) {
    group(editor.name, () {
      testWidgets('Escape lets composition finish in place', (tester) async {
        await _open(tester, editor);
        await tester.showKeyboard(editor.input().hitTestable());
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '文字',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 0, end: 2),
          ),
        );
        await tester.pump();
        await _Dismiss.escape.run(tester);
        expect(_confirm, findsNothing);
        expect(editor.readDraft(tester), '文字');
      });
      testWidgets('empty editors need no confirmation', (tester) async {
        await _open(
          tester,
          editor,
          node: const CollectionNodeEntity(id: 'f', name: 'Example'),
        );
        await _Dismiss.systemBack.run(tester);
        expect(_confirm, findsNothing);
        expect(find.text('open').hitTestable(), findsOneWidget);
      });
      if (editor != _Editor.description) {
        testWidgets('keeps an incomplete row through resize and Escape', (
          tester,
        ) async {
          await _open(tester, editor);
          await _edit(tester, editor, 1);
          tester.view.physicalSize = _phone;
          await tester.pumpAndSettle();
          expect(editor.readDraft(tester, 1), 'draft');
          tester.view.physicalSize = _wide;
          await tester.pumpAndSettle();
          await _Dismiss.escape.run(tester);
          await _resume(tester);
          expect(editor.readDraft(tester, 1), 'draft');
        });
      }
      for (final dismissal in _Dismiss.values) {
        testWidgets('keeps a draft on ${dismissal.name}', (tester) async {
          await _open(tester, editor, phone: dismissal == _Dismiss.phoneBack);
          await _edit(tester, editor);
          await dismissal.run(tester);
          await _resume(tester);
          expect(editor.readDraft(tester), 'draft');
        });
      }
      testWidgets('cancel explicitly discards the draft', (tester) async {
        await _open(tester, editor);
        await _edit(tester, editor);
        await tester.tap(find.text(english.cancel).hitTestable());
        await tester.pumpAndSettle();
        expect(_confirm, findsNothing);
        expect(editor.readDraft(tester), isNull);
      });
      testWidgets('a restored original closes immediately', (tester) async {
        await _open(tester, editor);
        await _edit(tester, editor);
        await tester.enterText(editor.input().hitTestable(), 'original');
        await tester.pump();
        await _Dismiss.escape.run(tester);
        expect(_confirm, findsNothing);
        expect(editor.readDraft(tester), isNull);
      });
      testWidgets('outside click closes an untouched editor', (tester) async {
        await _open(tester, editor);
        await _Dismiss.outside.run(tester);
        expect(_confirm, findsNothing);
        expect(editor.readDraft(tester), isNull);
      });
    });
  }
}
