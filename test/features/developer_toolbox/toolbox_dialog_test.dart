// Verify narrow layout and clipboard behavior in the toolbox.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/developer_toolbox/data/local_toolbox_repository.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';

void main() {
  testWidgets('context menu keeps its header aligned to the tool picker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData('classic', Brightness.light, isCompact: false),
        home: const DeveloperToolboxDialog(
          run: RunDeveloperTool(LocalToolboxRepository()),
          initial: DeveloperTool.base64,
          selection: 'R2V0bWFu',
          anchor: Offset(580, 400),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final picker = tester.getRect(find.byKey(const ValueKey('toolbox_picker')));
    expect(
      tester.getRect(find.byIcon(Icons.handyman_outlined)).left,
      closeTo(picker.left, 1),
    );
    expect(
      tester.getRect(find.byType(CloseButton)).right,
      closeTo(picker.right, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow toolbox copies the whole value behind a short preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String;
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData('classic', Brightness.light, isCompact: false),
        home: const DeveloperToolboxDialog(
          run: RunDeveloperTool(LocalToolboxRepository()),
          initial: DeveloperTool.url,
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('toolbox_input')),
      'a' * 4100,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    final preview = tester.widget<SelectableText>(
      find.byKey(const ValueKey('toolbox_result_result')),
    );
    expect(preview.data, hasLength(4096));
    final button = find.byKey(const ValueKey('toolbox_copy_result'));
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(copied, 'a' * 4100);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
  });
}
