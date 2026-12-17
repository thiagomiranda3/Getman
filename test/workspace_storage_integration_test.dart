// Exercise native persistence with the same restart scenario as Chromium.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;

import '../integration_test/web/workspace_storage_contract.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'nested trash, saved filters and request metadata survive two restarts',
    () async {
      final dir = await Directory.systemTemp.createTemp('getman_workspace');
      addTearDown(() async {
        await di.reset();
        await dir.delete(recursive: true);
      });
      await checkWorkspaceStorage(() async {
        await di.init(storageDirectoryOverride: dir.path);
      });
    },
  );
}
