import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/draft_exit_guard.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';

void main() {
  testWidgets('shows a floating, theme-styled snackbar with the message', (
    tester,
  ) async {
    final theme = brutalistTheme(Brightness.light);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showAppSnackBar(context, 'REQUEST UPDATED!'),
              child: const Text('GO'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('GO'));
    await tester.pump();

    expect(find.text('REQUEST UPDATED!'), findsOneWidget);
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.behavior, SnackBarBehavior.floating);
    expect(snackBar.backgroundColor, theme.primaryColor);
  });

  testWidgets('accepts a background override', (tester) async {
    final theme = brutalistTheme(Brightness.light);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showAppSnackBar(
                context,
                'copied',
                backgroundColor: theme.colorScheme.secondary,
              ),
              child: const Text('GO'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('GO'));
    await tester.pump();

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.backgroundColor, theme.colorScheme.secondary);
  });

  testWidgets('renders a themed action and fires the callback', (tester) async {
    final theme = brutalistTheme(Brightness.light);
    var undone = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showAppSnackBar(
                context,
                'Request deleted',
                actionLabel: 'UNDO',
                onAction: () => undone = true,
              ),
              child: const Text('GO'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('GO'));
    await tester.pumpAndSettle();

    final action = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    expect(action.textColor, theme.colorScheme.onPrimary);

    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    // SnackBarAction dismisses the snackbar after firing.
    expect(find.text('Request deleted'), findsNothing);
  });

  testWidgets('renders no action when actionLabel/onAction are omitted', (
    tester,
  ) async {
    final theme = brutalistTheme(Brightness.light);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showAppSnackBar(context, 'plain'),
              child: const Text('GO'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('GO'));
    await tester.pump();

    expect(find.byType(SnackBarAction), findsNothing);
  });

  testWidgets(
    // FIX I1: ScaffoldMessenger queues by default — two quick deletes would
    // otherwise show two 5s snackbars serially, keeping the first UNDO live
    // well past the point the spec says "earlier deletes are accepted
    // loss". Only the latest action-carrying snackbar may be undoable.
    'two rapid action snackbars: the second REPLACES the first instantly '
    '(only the latest UNDO exists)',
    (tester) async {
      final theme = brutalistTheme(Brightness.light);
      var firstUndone = false;
      var secondUndone = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showAppSnackBar(
                      context,
                      'First deleted',
                      actionLabel: 'UNDO',
                      onAction: () => firstUndone = true,
                    ),
                    child: const Text('FIRST'),
                  ),
                  ElevatedButton(
                    onPressed: () => showAppSnackBar(
                      context,
                      'Second deleted',
                      actionLabel: 'UNDO',
                      onAction: () => secondUndone = true,
                    ),
                    child: const Text('SECOND'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('FIRST'));
      await tester.pump();
      await tester.tap(find.text('SECOND'));
      await tester.pump();

      expect(
        find.text('First deleted'),
        findsNothing,
        reason: 'the first snackbar must be gone, not queued behind',
      );
      expect(find.text('Second deleted'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.pumpAndSettle();
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      expect(secondUndone, isTrue);
      expect(firstUndone, isFalse);
    },
  );

  testWidgets('showAppSnackBarVia also renders the action', (tester) async {
    final theme = brutalistTheme(Brightness.light);
    var undone = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                final messenger = ScaffoldMessenger.of(context);
                showAppSnackBarVia(
                  messenger,
                  'Example deleted',
                  actionLabel: 'UNDO',
                  onAction: () => undone = true,
                );
              },
              child: const Text('GO'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('GO'));
    await tester.pumpAndSettle();

    expect(find.text('Example deleted'), findsOneWidget);
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
  });

  Future<BuildContext> host(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: const Scaffold(body: Text('workspace')),
      ),
    );
    return tester.element(find.text('workspace'));
  }

  void undo(BuildContext context) {
    showAppSnackBar(
      context,
      'Deleted',
      duration: const Duration(seconds: 5),
      actionLabel: 'UNDO',
      onAction: () {},
    );
  }

  testWidgets('undo honors its five-second window', (tester) async {
    final context = await host(tester);
    undo(context);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('UNDO').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('accessible navigation keeps undo until dismissed', (
    tester,
  ) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final context = await host(tester);
    undo(context);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('UNDO').hitTestable(), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('an error interrupted by undo resurfaces after dismissal', (
    tester,
  ) async {
    final context = await host(tester);
    showAppSnackBar(context, 'Save failed');
    await tester.pump();
    undo(context);
    await tester.pump();
    expect(find.text('UNDO'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(find.text('Save failed'), findsOneWidget);
  });

  testWidgets('only the latest routine confirmation is visible', (
    tester,
  ) async {
    final context = await host(tester);
    final messenger = ScaffoldMessenger.of(context);
    for (var i = 0; i < 10; i++) {
      showAppSnackBarVia(messenger, 'copied $i', routine: true);
    }
    await tester.pump();
    expect(find.text('copied 9'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('routine confirmations cannot displace undo or failures', (
    tester,
  ) async {
    final context = await host(tester);
    showAppSnackBar(context, 'copy', routine: true);
    undo(context);
    for (var i = 0; i < 10; i++) {
      showAppSnackBar(context, 'copied $i', routine: true);
      showAppSnackBar(context, 'Save failed');
    }
    showAppSnackBar(context, 'Import failed');
    await tester.pump();
    expect(find.text('UNDO'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    showAppSnackBar(context, 'copied', routine: true);
    await tester.pump();
    expect(find.text('Save failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Import failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a stale or repeated activation cannot act on another deletion', (
    tester,
  ) async {
    final context = await host(tester);
    final calls = <int>[];
    void remove(int id) => showAppSnackBar(
      context,
      'Deleted',
      actionLabel: 'UNDO',
      onAction: () => calls.add(id),
    );
    remove(1);
    await tester.pumpAndSettle();
    final old = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    remove(2);
    // A stale activation can still come from the previous frame.
    old.onPressed();
    await tester.pumpAndSettle();
    final live = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    live.onPressed();
    live.onPressed();
    expect(calls, [2]);
  });

  for (final dismiss in [false, true]) {
    testWidgets('Undo leaves typing alone and accepts '
        '${dismiss ? 'Escape' : 'Enter'} after Tab', (tester) async {
      final field = FocusNode();
      addTearDown(field.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(body: TextField(focusNode: field)),
        ),
      );
      final editor = find.byType(TextField);
      await tester.enterText(editor, 'draft');
      await tester.pump();
      var invoked = 0;
      showAppSnackBar(
        tester.element(editor),
        'Deleted',
        actionLabel: 'UNDO',
        onAction: () => invoked++,
      );
      await tester.pumpAndSettle();
      expect(field.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(Focus.of(tester.element(find.text('UNDO'))).hasFocus, isTrue);
      await tester.sendKeyEvent(
        dismiss ? LogicalKeyboardKey.escape : LogicalKeyboardKey.enter,
      );
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(invoked, dismiss ? 0 : 1);
      expect(find.text('draft'), findsOneWidget);
      expect(field.hasPrimaryFocus, isTrue);
    });
  }

  testWidgets('Escape on dialog Undo should not ask to discard the draft', (
    tester,
  ) async {
    final context = await host(tester);
    final dialog = showResponsiveDialog<void>(
      context,
      builder: (_) => ScaffoldMessenger(
        child: DraftExitGuard(
          hasChanges: () => true,
          child: const DialogFeedbackSurface(
            respectPopScope: true,
            child: ResponsiveDialogScaffold(
              title: Text('Dialog'),
              content: TextField(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = find.byType(TextField);
    await tester.enterText(editor, 'draft');
    undo(tester.element(editor));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('UNDO'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ConfirmDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('draft').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ConfirmDialog), findsOneWidget);
    await tester.tap(find.text('DISCARD'));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('a release on an outgoing Undo cannot consume its replacement', (
    tester,
  ) async {
    final context = await host(tester);
    var restored = 0;
    void remove(int n) => showAppSnackBar(
      context,
      'Item $n',
      actionLabel: 'UNDO',
      onAction: () => restored = n,
    );
    remove(1);
    await tester.pumpAndSettle();
    final held = await tester.startGesture(tester.getCenter(find.text('UNDO')));
    remove(2);
    await held.up();
    await tester.pumpAndSettle();
    expect(restored, 0);
    expect(find.text('Item 2').hitTestable(), findsOneWidget);
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(restored, 2);
  });

  testWidgets('Escape dismisses Retry even if a deletion interrupts its exit', (
    tester,
  ) async {
    final context = await host(tester);
    showAppSnackBarVia(
      ScaffoldMessenger.of(context),
      'Restore failed',
      retry: true,
      actionLabel: 'Retry',
      onAction: () => fail('dismissal must not retry'),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('Retry'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    undo(context);
    await tester.pumpAndSettle();
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('accessible navigation keeps queued Retry reachable '
      'until explicit dismissal', (tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final context = await host(tester);
    undo(context);
    showAppSnackBarVia(
      ScaffoldMessenger.of(context),
      'Restore failed',
      retry: true,
      actionLabel: 'Retry',
      onAction: () => fail('dismissal must not retry'),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('UNDO').hitTestable(), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('Retry').hitTestable(), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('same-label retries keep their individual targets and cannot '
      'reappear after activation', (tester) async {
    final context = await host(tester);
    final messenger = ScaffoldMessenger.of(context);
    final attempts = <int>[];
    void retry(int n) => showAppSnackBarVia(
      messenger,
      'Restore failed',
      retry: true,
      actionLabel: 'Retry',
      onAction: () => attempts.add(n),
    );
    undo(context);
    retry(1);
    retry(2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    undo(context);
    await tester.pumpAndSettle();
    expect(attempts, [1]);
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, [1, 2]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a completed task may outlive its messenger', (tester) async {
    final context = await host(tester);
    final messenger = ScaffoldMessenger.of(context);
    await tester.pumpWidget(const SizedBox.shrink());
    showAppSnackBarVia(messenger, 'finished');
    expect(tester.takeException(), isNull);
  });
}
