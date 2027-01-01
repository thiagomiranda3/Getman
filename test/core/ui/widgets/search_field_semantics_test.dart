// The hint and the typed query must not become part of a search field's
// accessible name, including a sidebar field restored with a saved filter.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/command_palette/presentation/widgets/command_palette.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/open_tabs_dropdown.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;
class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;
class _Environments extends Mock implements EnvironmentsBloc;
class _History extends Mock implements HistoryBloc;
class _Settings extends Mock implements SettingsBloc;

const _input = TextEditingValue(
  text: 'api/v2',
  selection: TextSelection(baseOffset: 1, extentOffset: 4),
);

void _expectInput(
  WidgetTester tester,
  String label,
  String value, {
  String? instruction,
}) {
  final field = find.byType(EditableText).hitTestable();
  final node = tester.getSemantics(field);
  expect(node, isSemantics(isTextField: true, label: label, value: value));
  expect(node.hint, instruction ?? '');
  if (value.isNotEmpty) {
    expect(
      tester.widget<EditableText>(field).controller.selection,
      _input.selection,
    );
  }
}

Future<void> _edit(
  WidgetTester tester,
  String label, {
  String? instruction,
}) async {
  final field = find.byType(TextField);
  final bounds = tester.getRect(field);
  final hint = tester.widget<Text>(find.text(instruction ?? label));
  final context = tester.element(field);
  if (instruction == null) {
    expect(hint.style?.fontSize, context.appLayout.fontSizeSmall);
    expect(hint.style?.fontWeight, context.appTypography.displayWeight);
  }
  _expectInput(tester, label, '', instruction: instruction);
  await tester.showKeyboard(field);
  final focus = FocusManager.instance.primaryFocus;
  tester.testTextInput.updateEditingValue(_input);
  await tester.pump();
  expect(tester.getSemantics(find.byType(EditableText)).label, label);
  await tester.pumpAndSettle();
  _expectInput(tester, label, _input.text);
  expect(FocusManager.instance.primaryFocus, same(focus));
  expect(tester.getRect(field), bounds);
}

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    final strings = lookupAppLocalizations(locale);
    Future<void> show(WidgetTester tester, Widget child) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: resolveThemeData(
            'brutalist',
            Brightness.light,
            isCompact: false,
          ),
          home: Scaffold(body: child),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final collections in [true, false]) {
      final hint = collections
          ? strings.searchCollections
          : strings.searchHistory;
      testWidgets(
        '$locale $hint survives editing, drawer recreation and clearing',
        (tester) async {
          final session = SidebarListSession();
          Future<void> open() async {
            final controller = SidebarSearchController(
              (_) {},
              session: session,
            );
            addTearDown(controller.dispose);
            await show(
              tester,
              SidebarSearchField(
                controller: controller,
                fieldKey: const ValueKey('filter'),
                hint: hint,
                onOpenSearch: collections ? () {} : null,
                openSearchTooltip: collections ? strings.workUniversal : null,
              ),
            );
          }

          await open();
          await _edit(tester, hint);
          await tester.pumpWidget(const SizedBox.shrink());
          await open();
          _expectInput(tester, hint, _input.text);
          expect(
            tester
                .widget<EditableText>(find.byType(EditableText))
                .focusNode
                .hasFocus,
            isFalse,
          );
          final clear = find.byIcon(Icons.close);
          expect(tester.getSemantics(clear), isSemantics(hasTapAction: true));
          await tester.tap(clear);
          await tester.pumpAndSettle();
          _expectInput(tester, hint, '');
          if (collections) {
            expect(
              tester.getSemantics(find.byIcon(Icons.manage_search)),
              isSemantics(hasTapAction: true),
            );
            expect(find.byTooltip(strings.workUniversal), findsOneWidget);
          }
        },
      );
    }

    testWidgets('$locale command search keeps the action hint separate', (
      tester,
    ) async {
      final collections = _Collections();
      final environments = _Environments();
      final history = _History();
      when(() => collections.state).thenReturn(CollectionsState());
      when(() => environments.state).thenReturn(const EnvironmentsState());
      when(() => history.state).thenReturn(const HistoryState());
      await show(
        tester,
        CommandPalette(
          tabsBloc: _Tabs(),
          collectionsBloc: collections,
          environmentsBloc: environments,
          settingsBloc: _Settings(),
          historyBloc: history,
        ),
      );
      await _edit(
        tester,
        strings.paletteTitle,
        instruction: strings.paletteSearch,
      );
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      _expectInput(
        tester,
        strings.paletteTitle,
        '',
        instruction: strings.paletteSearch,
      );
    });

    testWidgets('$locale open tab search keeps its name and reopens empty', (
      tester,
    ) async {
      final tabs = _Tabs();
      final collections = _Collections();
      when(() => tabs.state).thenReturn(const TabsState());
      when(() => collections.state).thenReturn(CollectionsState());
      await show(
        tester,
        RepositoryProvider<TabDirtyChecker>.value(
          value: const TabDirtyChecker(),
          child: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<CollectionsBloc>.value(value: collections),
            ],
            child: const Align(
              alignment: Alignment.topRight,
              child: OpenTabsDropdown(),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.byKey(const ValueKey('open_tabs_button')));
        await tester.pumpAndSettle();
      }

      await open();
      await _edit(tester, strings.searchTabs);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await open();
      _expectInput(tester, strings.searchTabs, '');
    });
  }
}
