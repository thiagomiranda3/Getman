// Widget tests for EmptyTabsPlaceholder: renders the exact copy and
// "NEW REQUEST" button dispatches AddTab.

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/empty_tabs_placeholder.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

Widget _host(
  TabsBloc bloc, {
  Locale locale = const Locale('en'),
  double scale = 1,
}) {
  return MaterialApp(
    theme: brutalistTheme(Brightness.light),
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: child!,
    ),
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

  testWidgets(
    'keyboard focus reveals Retry when even the text needs scrolling',
    (tester) async {
      when(() => bloc.state).thenReturn(const TabsState(saveFailed: true));
      tester.view.physicalSize =
          const Size(350, 160) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_host(bloc, scale: 2));
      expect(find.byIcon(Icons.folder_off_outlined), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.text('Retry').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      verify(() => bloc.add(const LoadTabs())).called(1);
    },
  );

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

  testWidgets(
    'native hint uses the actual binding and web avoids browser New Window',
    (tester) async {
      await tester.pumpWidget(_host(bloc));
      final keys = defaultTargetPlatform == TargetPlatform.macOS
          ? '⌘N'
          : 'Ctrl+N';
      expect(
        find.text('Press $keys to create a new request.'),
        kIsWeb ? findsNothing : findsOneWidget,
      );
      if (kIsWeb) expect(find.textContaining('Press '), findsNothing);
      expect(find.text('NEW REQUEST').hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('a phone shows the action without a desktop shortcut', (
    tester,
  ) async {
    tester.view.physicalSize =
        const Size(360, 650) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_host(bloc, locale: const Locale('es')));
    expect(find.textContaining('Pulsa '), findsNothing);
    expect(find.byIcon(Icons.tab_outlined), findsOneWidget);
    await tester.tap(find.text('NUEVA SOLICITUD'));
    verify(() => bloc.add(const AddTab())).called(1);
  });

  testWidgets(
    'in a short pane large text and recovery take priority over art',
    (tester) async {
      when(() => bloc.canReopenClosedTab).thenReturn(true);
      tester.view.physicalSize =
          const Size(480, 220) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        _host(bloc, locale: const Locale('pt'), scale: 2),
      );
      expect(find.text('Nenhuma aba aberta').hitTestable(), findsOneWidget);
      expect(find.text('NOVA REQUISIÇÃO').hitTestable(), findsOneWidget);
      final restore = find.text('Reabrir aba fechada');
      expect(restore.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(restore).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byType(SingleChildScrollView)).bottom,
        ),
      );
      expect(find.byIcon(Icons.tab_outlined), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      verify(() => bloc.add(const ReopenClosedTab())).called(1);
      verifyNever(() => bloc.add(const AddTab()));
    },
  );

  testWidgets('NEW REQUEST button dispatches AddTab', (tester) async {
    await tester.pumpWidget(_host(bloc));

    await tester.tap(find.text('NEW REQUEST'));
    await tester.pump(const Duration(milliseconds: 50));

    verify(() => bloc.add(any(that: isA<AddTab>()))).called(1);
  });
}
