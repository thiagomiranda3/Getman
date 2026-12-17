// User-visible persistence across app restarts with the actual storage worker.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';

Future<void> _save(PatrolTester $, String name) async {
  await $(const ValueKey('save_request_button')).tap();
  await enterPromptText($, name);
  await $('SAVE').tap();
}

Future<void> _menu(PatrolTester $, String action) async {
  await $(find.byIcon(Icons.more_vert).hitTestable().first).tap();
  await $(find.text(action).hitTestable().last).tap();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest(
    'tags and smart filters survive delete, restart and restore',
    ($) async {
      final profile = await bootGetman($);
      await enterUrl($, 'https://shop.test/invoices');
      await _save($, 'List invoices');
      await _menu($, 'Tags');
      await enterPromptText($, 'Finance, API, FINANCE');
      await $('SAVE').tap();
      await $(find.byTooltip('Universal search')).tap();
      await $(const ValueKey('workspace_search'))
          .enterText('tag:finance method:GET');
      await $(find.byTooltip('Tags')).waitUntilVisible();
      await $(find.byTooltip('Save smart collection')).tap();
      await enterPromptText($, 'Finance reads');
      await $('SAVE').tap();
      await $('Finance reads').waitUntilVisible();
      await $(find.byTooltip('Tags')).waitUntilVisible();
      await $('CLOSE').tap();
      final collections = di.sl<CollectionsBloc>();
      final id = collections.state.collections.single.id;
      expect(collections.state.library.tags[id], {'finance', 'api'});
      await _menu($, 'DELETE');
      expect(collections.state.collections, isEmpty);
      await collections.flushPendingSaves();
      await di.sl<TabsBloc>().flushPendingSaves();
      await restartGetman($, profile);
      await runCommand($, 'Trash');
      await $(find.byTooltip('Restore')).tap();
      expect(find.text('Trash is empty').hitTestable(), findsOneWidget);
      await $(find.widgetWithText(ChoiceChip, 'Smart collections')).tap();
      await $('Finance reads').tap();
      await $(find.byTooltip('Tags')).waitUntilVisible();
      final restored = di.sl<CollectionsBloc>().state;
      expect(restored.collections.single.id, id);
      expect(restored.library.tags[id], {'finance', 'api'});
      await $(find.text('List invoices').hitTestable().last).tap();
      expect(activeUrl($), 'https://shop.test/invoices');
    },
  );

  patrolWidgetTest(
    'cancel keeps trash and confirmed purge persists across restart',
    ($) async {
      final profile = await bootGetman($);
      await _save($, 'Remove me');
      await _menu($, 'DELETE');
      await runCommand($, 'Trash');
      final purge = find.byTooltip('Delete permanently');
      await $(purge).tap();
      await $('CANCEL').tap();
      expect(find.byTooltip('Restore').hitTestable(), findsOneWidget);
      await $(purge).tap();
      await $(find.widgetWithText(TextButton, 'Delete permanently')).tap();
      expect(find.text('Trash is empty').hitTestable(), findsOneWidget);
      await $('CLOSE').tap();
      await di.sl<CollectionsBloc>().flushPendingSaves();
      await restartGetman($, profile);
      await runCommand($, 'Trash');
      expect(find.text('Trash is empty').hitTestable(), findsOneWidget);
      expect(di.sl<CollectionsBloc>().state.collections, isEmpty);
    },
  );

  patrolWidgetTest(
    'language follows an explicit choice across restart and can change live',
    ($) async {
      final profile = await bootGetman($);
      await openSettings($);
      const dropdown = ValueKey('language_dropdown');
      await $(dropdown).tap();
      await $('Português').tap();
      expect(find.text('IDIOMA').hitTestable(), findsOneWidget);
      await $('FECHAR').tap();
      expect(find.text('ENVIAR').hitTestable(), findsOneWidget);
      await restartGetman($, profile);
      expect(find.text('ENVIAR').hitTestable(), findsOneWidget);
      await openSettings($);
      await $(dropdown).tap();
      await $('Español').tap();
      expect(find.text('CONFIGURACIÓN').hitTestable(), findsOneWidget);
      await $('CERRAR').tap();
      expect(find.text('COLECCIONES').hitTestable(), findsOneWidget);
    },
  );
}
