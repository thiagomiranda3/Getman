// Widget tests for AddTabButton: tapping dispatches AddTab to TabsBloc.

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/add_tab_button.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

Widget _host(TabsBloc bloc) {
  return MaterialApp(
    theme: brutalistTheme(Brightness.light),
    home: Scaffold(
      body: BlocProvider<TabsBloc>.value(
        value: bloc,
        child: const AddTabButton(),
      ),
    ),
  );
}

void main() {
  setUpAll(() => registerFallbackValue(_FakeTabsEvent()));

  late MockTabsBloc bloc;

  setUp(() {
    bloc = MockTabsBloc();
    when(() => bloc.state).thenReturn(const TabsState());
  });

  testWidgets('renders the add icon', (tester) async {
    await tester.pumpWidget(_host(bloc));
    expect(find.byKey(const ValueKey('add_tab_button')), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
  });

  testWidgets('tap dispatches AddTab to TabsBloc', (tester) async {
    await tester.pumpWidget(_host(bloc));

    await tester.tap(find.byKey(const ValueKey('add_tab_button')));
    await tester.pump(const Duration(milliseconds: 50));

    verify(() => bloc.add(any(that: isA<AddTab>()))).called(1);
  });

  testWidgets('narrow strips label the action without desktop keys', (
    tester,
  ) async {
    tester.view.physicalSize =
        const Size(600, 480) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_host(bloc));
    expect(find.byTooltip('New tab'), findsOneWidget);
  });

  testWidgets('tooltip carries the native new-tab shortcut hint', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    await tester.pumpWidget(_host(bloc));
    // Reset within the body: the testWidgets invariant check runs before
    // addTearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;

    final hint = shortcutHint(AppShortcutAction.newTab, useMeta: true);
    expect(
      find.byTooltip(kIsWeb ? 'New tab' : 'New Tab — $hint'),
      findsOneWidget,
    );
  });
}
