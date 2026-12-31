// Matrix component contracts, compact metadata and live panel layout.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/realtime/presentation/widgets/realtime_panel.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

class _Tabs extends Mock implements TabsBloc;

class _Realtime extends Mock implements RealtimeBloc;

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('MATRIX $brightness keeps controls and readouts legible', (
      tester,
    ) async {
      expect(resolveThemeDescriptor(kMatrixThemeId).displayName, 'MATRIX');
      final theme = resolveThemeData(
        kMatrixThemeId,
        brightness,
        isCompact: true,
      );
      final scheme = theme.colorScheme;
      final ratio =
          (scheme.primary.computeLuminance() + .05) /
          (scheme.surface.computeLuminance() + .05);
      expect(
        brightness == Brightness.dark ? ratio : 1 / ratio,
        greaterThan(4.5),
      );
      expect(
        theme.filledButtonTheme.style!.shape!.resolve({}),
        isA<BeveledRectangleBorder>(),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                height: 140,
                child: Builder(
                  builder: (context) {
                    final slots = context.appComponents;
                    return slots.surface(
                      context,
                      title: 'HTTP',
                      code: '1.1',
                      accent: true,
                      child: Wrap(
                        children: [
                          slots.methodBadge(
                            context,
                            method: 'GET',
                            small: true,
                          ),
                          slots.statusBadge(context, statusCode: 200),
                          slots.metric(
                            context,
                            label: 'TIME',
                            value: '7',
                            unit: 'ms',
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('> HTTP  1.1'), findsOneWidget);
      expect(find.text('GET'), findsOneWidget);
      expect(find.text('200'), findsOneWidget);
      expect(find.text('TIME 7 ms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pending response switches between a moving and a still cursor', (
    tester,
  ) async {
    final tabs = _Tabs();
    when(() => tabs.state).thenReturn(
      const TabsState(
        tabs: [
          HttpRequestTabEntity(
            tabId: 't',
            config: HttpRequestConfigEntity(id: 't'),
            isSending: true,
          ),
        ],
      ),
    );
    when(() => tabs.stream).thenAnswer((_) => const Stream<TabsState>.empty());
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    for (final reduced in [false, true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: resolveThemeData(
            kMatrixThemeId,
            Brightness.dark,
            isCompact: true,
            reduceEffects: reduced,
          ),
          home: Scaffold(
            body: BlocProvider<TabsBloc>.value(
              value: tabs,
              child: ResponseSection(
                tabId: 't',
                responseController: controller,
                showMetadata: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('awaiting response…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.hasScheduledFrame, !reduced);
    }
  });

  testWidgets('WebSocket log and composer fit in a compact Matrix panel', (
    tester,
  ) async {
    final tabs = _Tabs();
    final realtime = _Realtime();
    when(() => tabs.state).thenReturn(
      const TabsState(
        tabs: [
          HttpRequestTabEntity(
            tabId: 't',
            config: HttpRequestConfigEntity(
              id: 't',
              kind: RequestKind.webSocket,
            ),
          ),
        ],
      ),
    );
    when(() => realtime.state).thenReturn(
      RealtimeState(
        sessions: {
          't': RealtimeSession(
            connected: true,
            frames: [RealtimeFrame.incoming('hello')],
          ),
        },
      ),
    );
    when(() => realtime.stream)
        .thenAnswer((_) => const Stream<RealtimeState>.empty());
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          kMatrixThemeId,
          Brightness.light,
          isCompact: true,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 240,
            child: MultiBlocProvider(
              providers: [
                RepositoryProvider<TabsBloc>.value(value: tabs),
                BlocProvider<RealtimeBloc>.value(value: realtime),
              ],
              child: const RealtimePanel(tabId: 't'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('SEND').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
