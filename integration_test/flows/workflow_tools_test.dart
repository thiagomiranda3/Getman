// Live editor journeys use loopback requests and real keyboard commands.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest('scheme inference, inspection, timing and page preview', (
    $,
  ) async {
    final server = await MockServer.start(json: {'next': '?page=2'});
    addTearDown(server.close);
    await bootGetman($);
    final raw = server.url('/orders?page=1').substring('http://'.length);
    await sendTo($, raw);
    await waitForStatus($, 200);
    expect(server.received.single.uri.query, 'page=1');
    expect(activeUrl($), raw);
    await $(find.byTooltip('Request Inspector')).tap();
    expect(
      find.text('GET ${server.url('/orders?page=1')}', findRichText: true),
      findsOneWidget,
    );
    await $('CLOSE').tap();
    await $(find.byTooltip('Timing waterfall')).tap();
    expect(find.text('Request until headers').hitTestable(), findsOneWidget);
    expect(find.text('Read body').hitTestable(), findsOneWidget);
    await $('CLOSE').tap();
    await $(find.byTooltip('Pagination navigator')).tap();
    await $('Next page').tap();
    // Pagination preserves the user's URL template. Only transport infers HTTP.
    expect(activeUrl($), raw.replaceFirst('page=1', 'page=2'));
    expect(tabCount($), 2);
    expect(server.received, hasLength(1));
    await tapSend($);
    await waitForStatus($, 200);
    expect(server.received.last.uri.query, 'page=2');
    expect(server.received, hasLength(2));
  });

  patrolWidgetTest(
    'preflight cancellation blocks HTTP then a corrected URL succeeds',
    ($) async {
      final server = await MockServer.start();
      addTearDown(server.close);
      await bootGetman($);
      await sendTo($, server.url('/users/{{missingUser}}'));
      await $('Unresolved variables').waitUntilVisible();
      expect(server.received, isEmpty);
      await $('CANCEL').tap();
      expect(activeUrl($), endsWith('{{missingUser}}'));
      expect(server.received, isEmpty);
      await sendTo($, server.url('/users/42'));
      await waitForStatus($, 200);
      expect(server.received.single.uri.path, '/users/42');
    },
  );

  patrolWidgetTest(
    'response baseline detects a real change and insights count both sends',
    ($) async {
      var count = 0;
      final server = await MockServer.start(
        responder: (r) {
          r.response
            ..statusCode = ++count == 1 ? 200 : 201
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'revision': count}));
        },
      );
      addTearDown(server.close);
      await bootGetman($);
      await sendTo($, server.url('/orders'));
      await waitForStatus($, 200);
      await $(const ValueKey('response_baseline')).tap();
      await $('Set as baseline').tap();
      await $('Set as baseline').tap();
      await $(find.byTooltip('Matches baseline')).waitUntilVisible();
      final first = di.sl<TabsBloc>().state.tabs.single;
      expect(first.response?.timingUs, hasLength(2));
      final saved = await di.sl<RequestJournal>().baseline(first.config.id);
      // The network-only filename hint is deliberately absent from Hive.
      // Compare every persisted column and the effective viewer type.
      final received = first.response!;
      expect(received.media, isNotNull);
      expect(
        saved,
        HttpResponseEntity(
          statusCode: received.statusCode,
          body: received.body,
          headers: received.headers,
          durationMs: received.durationMs,
          timingUs: received.timingUs,
        ),
      );
      expect(saved!.mediaForDisplay(), received.mediaForDisplay());
      await tapSend($);
      await waitForStatus($, 201);
      await $(find.byTooltip('Changes detected')).waitUntilVisible();
      await requestTool($, 'Response insights');
      await $('STATUS 201 · 1/2').waitUntilVisible();
      expect(find.text('STATUS 200 · 1/2').hitTestable(), findsOneWidget);
      expect(server.received, hasLength(2));
    },
  );

  patrolWidgetTest(
    'pinned tab survives bulk close and reopened tab retains its URL',
    ($) async {
      await bootGetman($);
      await enterUrl($, 'https://pinned.test');
      await runCommand($, 'Pin tab');
      expect(di.sl<TabsBloc>().state.tabs.single.isPinned, isTrue);
      await newTab($);
      await enterUrl($, 'https://closed.test');
      await newTab($);
      await openTabMenu($, 2);
      await $('CLOSE OTHERS').tap();
      await $('CLOSE ANYWAY').tap();
      expect(tabCount($), 2);
      await sendShortcut($, LogicalKeyboardKey.keyT, meta: true, shift: true);
      expect(tabCount($), 3);
      expect(activeUrl($), 'https://closed.test');
      await sendShortcut($, LogicalKeyboardKey.digit1, meta: true);
      expect(activeUrl($), 'https://pinned.test');
    },
  );

  patrolWidgetTest(
    'split divider commits on release and the editors stay independent',
    ($) async {
      await bootGetman($);
      await newTab($);
      await runCommand($, 'Split view');
      final handle = find.byKey(const ValueKey('tab_splitter')).hitTestable();
      final settings = di.sl<SettingsBloc>();
      final origin = $.tester.getCenter(handle);
      final drag = await $.tester.startGesture(origin);
      await drag.moveBy(const Offset(40, 0));
      await $.tester.pump();
      await drag.moveBy(const Offset(110, 0));
      await $.tester.pump();
      expect($.tester.getCenter(handle).dx, greaterThan(origin.dx));
      expect(settings.state.settings.tabSplitRatio, 0.5);
      await drag.up();
      await $.tester.pump();
      expect(settings.state.settings.tabSplitRatio, greaterThan(0.5));
      expect(settings.state.settings.splitRatio, 0.5);
      await $(find.text('HEADERS').hitTestable().last).tap();
      expect(
        find.byKey(const ValueKey('header_key_0')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('param_key_0')).hitTestable(),
        findsOneWidget,
      );
      await resizeWindow($, const Size(960, 900));
      expect(find.text('SEND').hitTestable(), findsNWidgets(2));
      await $(find.byTooltip('Exit split view')).tap();
      expect(find.text('SEND').hitTestable(), findsOneWidget);
      expect(tabCount($), 2);
    },
  );

  patrolWidgetTest(
    'a folded group can be reactivated from the quick switcher in Zen mode',
    ($) async {
      await bootGetman($);
      await enterUrl($, 'https://group.test');
      await requestTool($, 'Tab groups');
      await $('New group').tap();
      await enterPromptText($, 'Orders');
      await $('SAVE').tap();
      await newTab($);
      await $('Orders · 1').tap();
      expect(tabCount($), 1);
      expect(di.sl<TabsBloc>().state.tabs, hasLength(2));
      await requestTool($, 'Zen mode');
      expect(find.byTooltip('Request tools'), findsNothing);
      await sendShortcut($, LogicalKeyboardKey.tab, control: true);
      expect(activeUrl($), 'https://group.test');
      await $('Exit Zen mode').tap();
      expect(find.byTooltip('Request tools').hitTestable(), findsOneWidget);
      expect(tabCount($), 2);
    },
  );

  patrolWidgetTest(
    'a duplicated Playground sends once without persisting the copy',
    ($) async {
      final server = await MockServer.start(json: {'ok': true});
      addTearDown(server.close);
      await bootGetman($);
      final tabs = di.sl<TabsBloc>();
      final original = tabs.state.tabs.single;
      await runCommand($, 'Request Playground');
      final scratch = tabs.state.tabs.last;
      final url = server.url('/temporary-copy');
      await enterUrl($, url);
      await runCommand($, 'DUPLICATE');
      final copy = tabs.state.tabs.last;
      expect(copy.tabId, isNot(scratch.tabId));
      expect(copy.playground?.tabId, original.tabId);
      expect(activeUrl($), url);
      await tapSend($);
      await waitForStatus($, 200);
      expect(server.received.single.uri.path, '/temporary-copy');
      await tabs.flushPendingSaves();
      expect(await di.sl<HistoryRepository>().watchHistory().first, isEmpty);
      final stored = await di.sl<TabsRepository>().getPanels();
      expect(stored.single.tabs.single.tabId, original.tabId);
      expect(await di.sl<RequestJournal>().revisions(copy.config.id), isEmpty);
      await $(find.byTooltip('Apply to original')).tap();
      await $(find.widgetWithText(TextButton, 'Apply to original')).tap();
      expect(tabs.state.activeTab?.tabId, original.tabId);
      expect(activeUrl($), url);
      expect(tabs.state.tabs.last.tabId, scratch.tabId);
      expect(tabs.canReopenClosedTab, isFalse);
      expect(server.received, hasLength(1));
    },
  );

  patrolWidgetTest(
    'Playground apply and Time Machine restore preserve the original tab',
    ($) async {
      await bootGetman($);
      await enterUrl($, 'https://orders.test/before');
      final tabs = di.sl<TabsBloc>();
      final original = tabs.state.tabs.single;
      await runCommand($, 'Request Playground');
      await enterUrl($, 'https://orders.test/after');
      expect(tabs.state.tabs.first.config.url, 'https://orders.test/before');
      await $(find.byTooltip('Apply to original')).tap();
      await $(find.widgetWithText(TextButton, 'Apply to original')).tap();
      expect(activeUrl($), 'https://orders.test/after');
      expect(tabs.state.tabs.single.tabId, original.tabId);
      await runCommand($, 'Request Time Machine');
      await $(find.byTooltip('Restore version').first).tap();
      await $(find.widgetWithText(TextButton, 'Restore version')).tap();
      expect(tabs.state.tabs.single.config, original.config);
      expect(activeUrl($), original.config.url);
    },
  );

  patrolWidgetTest(
    'toolbox round trip and a fresh invocation clear transient input',
    ($) async {
      await bootGetman($);
      await runCommand($, 'Base64');
      const input = ValueKey('toolbox_input');
      await $(input).enterText('Getman');
      await $('R2V0bWFu').waitUntilVisible();
      await $(find.byTooltip('Use result as input')).tap();
      await $('Getman').waitUntilVisible();
      await $('CLOSE').tap();
      await runCommand($, 'Base64');
      expect(
        $.tester.widget<TextField>(find.byKey(input)).controller!.text,
        isEmpty,
      );
    },
  );

  patrolWidgetTest(
    'OAuth client credentials reach the resource and stay masked',
    ($) async {
      final api = await MockServer.start(
        responder: (request) {
          final token = request.uri.path == '/token';
          request.response
            ..statusCode = token ? 200 : 201
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(
                token
                    ? {
                        'access_token': 'fixture-grant',
                        'token_type': 'Bearer',
                        'expires_in': 3600,
                      }
                    : {'ok': true},
              ),
            );
        },
      );
      addTearDown(api.close);
      await bootGetman($);
      await enterUrl($, api.url('/protected'));
      await openRequestTab($, 'AUTH');
      await $(const ValueKey('auth_type_dropdown')).tap();
      await $('OAuth 2.0').tap();
      for (final entry in {
        'accessTokenUrl': api.url('/token'),
        'clientId': 'fixture-client',
        'clientSecret': 'fixture-secret',
      }.entries) {
        final field = find.byKey(ValueKey('auth_field_${entry.key}'));
        await $.tester.ensureVisible(field);
        await $(field).enterText(entry.value);
      }
      await tapSend($);
      await waitForStatus($, 201);
      expect(api.received.map((r) => r.uri.path), ['/token', '/protected']);
      expect(
        api.received.first.body,
        contains('grant_type=client_credentials'),
      );
      expect(
        api.received.last.headers['authorization'],
        'Bearer fixture-grant',
      );
      await $(find.byTooltip('Request Inspector')).tap();
      expect(find.textContaining('***', findRichText: true), findsWidgets);
      expect(
        find.textContaining('fixture-grant', findRichText: true),
        findsNothing,
      );
    },
  );

  patrolWidgetTest(
    'GraphQL introspection builds a query and waits for explicit send',
    ($) async {
      final api = await MockServer.start(
        json: {
          'data': {
            '__schema': {
              'queryType': {'name': 'Query'},
              'types': [
                {
                  'name': 'Query',
                  'fields': [
                    {
                      'name': 'invoice',
                      'type': {'name': 'Invoice'},
                    },
                  ],
                },
                {
                  'name': 'Invoice',
                  'fields': [
                    {
                      'name': 'total',
                      'type': {'name': 'Int'},
                    },
                  ],
                },
              ],
            },
          },
        },
      );
      addTearDown(api.close);
      await bootGetman($);
      await enterUrl($, api.url('/graphql'));
      await requestTool($, 'GraphQL explorer');
      expect(api.received, isEmpty);
      await $('Load schema').tap(settlePolicy: SettlePolicy.noSettle);
      await $('invoice · Invoice').tap();
      await $('total · Int').tap();
      await $(find.widgetWithText(TextButton, 'Use query')).tap();
      expect(api.received.single.body, contains('__schema'));
      expect(
        di.sl<TabsBloc>().state.tabs.single.config.body,
        contains('invoice { total }'),
      );
      await tapSend($);
      await waitForStatus($, 200);
      expect(api.received, hasLength(2));
      expect(api.received.last.method, 'POST');
      expect(api.received.last.body, contains('invoice { total }'));
    },
  );

  patrolWidgetTest(
    'a snippet creates a reference that can be renamed in Variable explorer',
    ($) async {
      await bootGetman($);
      await requestTool($, 'Snippet library');
      await $('New snippet').tap();
      final fields = find.byType(TextField).hitTestable();
      await $(fields.first).enterText('Customer');
      await $(fields.last).enterText('{"user":"{{userId}}"}');
      await $(find.widgetWithText(FilledButton, 'SAVE')).tap();
      await $('Customer').tap();
      await $(find.text('Replace').hitTestable().first).tap();
      await $(find.widgetWithText(TextButton, 'Replace')).tap();
      final tabs = di.sl<TabsBloc>();
      expect(tabs.state.tabs.single.config.body, contains('{{userId}}'));
      await requestTool($, 'Variable explorer');
      await $('userId').tap();
      await $('RENAME').tap();
      await enterPromptText($, 'customerId');
      await $(find.widgetWithText(TextButton, 'SAVE')).tap();
      await $(find.widgetWithText(TextButton, 'RENAME').hitTestable().last)
          .tap();
      expect(tabs.state.tabs.single.config.body, '{"user":"{{customerId}}"}');
    },
  );

  patrolWidgetTest(
    'recent values reuse a query parameter from the actual send history',
    ($) async {
      final api = await MockServer.start();
      addTearDown(api.close);
      await bootGetman($);
      await sendTo($, api.url('/invoices?page=42'));
      await waitForStatus($, 200);
      await newTab($);
      await enterUrl($, api.url('/invoices?page=1&token=private'));
      final recent = find.byTooltip('Recent values').hitTestable();
      expect(recent, findsOneWidget);
      await $(recent).tap();
      await $(find.text('42').hitTestable().first).tap();
      expect(activeUrl($), api.url('/invoices?page=42&token=private'));
      expect(api.received, hasLength(1));
    },
  );
}
