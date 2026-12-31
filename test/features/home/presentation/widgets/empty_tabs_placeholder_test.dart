// Widget tests for EmptyTabsPlaceholder: renders the exact copy and
// "NEW REQUEST" button dispatches AddTab.

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/empty_tabs_placeholder.dart';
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
        child: const EmptyTabsPlaceholder(),
      ),
    ),
  );
}

void main() {
  setUpAll(() => registerFallbackValue(_FakeTabsEvent()));

  late MockTabsBloc bloc;

  setUp(() {
    bloc = MockTabsBloc();
    when(() => bloc.canReopenClosedTab).thenReturn(false);
    when(() => bloc.state).thenReturn(const TabsState());
  });

  testWidgets('an unread tab workspace offers retry instead of new work', (
    tester,
  ) async {
    when(() => bloc.state).thenReturn(const TabsState(saveFailed: true));
    when(() => bloc.canReopenClosedTab).thenReturn(true);
    await tester.pumpWidget(_host(bloc));

    expect(find.text('Could not open your tabs'), findsOneWidget);
    expect(find.text('No open tabs'), findsNothing);
    expect(find.text('Reopen closed tab'), findsNothing);
    expect(find.byIcon(Icons.add), findsNothing);
    await tester.tap(find.text('Retry'));
    verify(() => bloc.add(const LoadTabs())).called(1);
    verifyNever(() => bloc.add(const AddTab()));
  });

  testWidgets('offers to reopen the last closed tab', (tester) async {
    when(() => bloc.canReopenClosedTab).thenReturn(true);
    await tester.pumpWidget(_host(bloc));
    await tester.tap(find.text('Reopen closed tab'));
    verify(() => bloc.add(const ReopenClosedTab())).called(1);
  });

  testWidgets('renders No open tabs headline', (tester) async {
    await tester.pumpWidget(_host(bloc));
    expect(find.text('No open tabs'), findsOneWidget);
  });

  testWidgets('renders the keyboard hint', (tester) async {
    await tester.pumpWidget(_host(bloc));
    expect(find.text('Press Ctrl+N to create a new request.'), findsOneWidget);
  });

  testWidgets('NEW REQUEST button dispatches AddTab', (tester) async {
    await tester.pumpWidget(_host(bloc));

    await tester.tap(find.text('NEW REQUEST'));
    await tester.pump(const Duration(milliseconds: 50));

    verify(() => bloc.add(any(that: isA<AddTab>()))).called(1);
  });
}
