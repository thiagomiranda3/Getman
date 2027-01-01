// Exercise the actual bloc with overlapping edits, cancellation, historical
// responses and a changing environment. No transport or user storage.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements TabsRepository;
class _Send extends Mock implements SendRequestUseCase;

const _tab = HttpRequestTabEntity(
  tabId: 't',
  config: HttpRequestConfigEntity(id: 'a', url: 'https://example.test'),
);
const _panel = PanelEntity(
  id: 'p',
  name: 'main',
  tabs: [_tab],
  activeTabId: 't',
);
const _response = HttpResponseEntity(
  statusCode: 200,
  body: 'ok',
  headers: {},
  durationMs: 2,
);

void main() {
  late _Send send;
  late TabsBloc bloc;
  late Completer<HttpResponseEntity> pending;
  HttpRequestTabEntity live() => bloc.state.activeTab!;

  setUpAll(() {
    registerFallbackValue(_tab);
    registerFallbackValue(_tab.config);
    registerFallbackValue(_panel);
  });
  setUp(() async {
    final repo = _Repository();
    when(repo.getPanels).thenAnswer((_) async => [_panel]);
    when(repo.getActivePanelId).thenAnswer((_) async => _panel.id);
    when(() => repo.putTab(any())).thenAnswer((_) async {});
    when(() => repo.putPanel(any())).thenAnswer((_) async {});
    when(() => repo.savePanelMeta(any(), any())).thenAnswer((_) async {});
    pending = Completer<HttpResponseEntity>();
    send = _Send();
    when(
      () => send(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => pending.future);
    bloc = TabsBloc(repository: repo, sendRequestUseCase: send)
      ..add(const LoadTabs());
    await pumpEventQueue();
  });
  tearDown(() => bloc.close());

  test(
    'input events retain the addressed tab, send and later replacement',
    () async {
      bloc.add(const SendRequest(tabId: 't'));
      await pumpEventQueue();
      const fields = [MultipartFieldEntity(name: 'tag', value: 'a')];
      const auth = {'type': 'bearer', 'token': '{{token}}'};
      bloc
        ..add(
          const EditTabText(
            't',
            TabTextField.url,
            'https://sample.invalid/path',
          ),
        )
        ..add(const EditTabBodyType('t', BodyType.urlencoded))
        ..add(const EditTabForm('t', fields))
        ..add(const AddTab())
        ..add(const EditTabAuth('t', auth))
        ..add(const EditTabText('t', TabTextField.method, 'POST'))
        ..add(const EditTabForm('absent', fields));
      await pumpEventQueue();
      final untouched = live();
      expect(untouched.tabId, isNot('t'));
      expect(untouched.config.formFields, isEmpty);
      pending.complete(_response);
      await pumpEventQueue();
      final edited = bloc.state.findTab('t')!;
      expect(edited.config.url, 'https://sample.invalid/path');
      expect(edited.config.bodyType, BodyType.urlencoded);
      expect(edited.config.formFields, fields);
      expect(edited.config.auth, auth);
      expect(edited.config.method, 'POST');
      expect(edited.response, _response);
      expect(edited.responseHistory, hasLength(1));
      expect(edited.requestRevision, 5);
      expect(live(), untouched);
      const next = HttpRequestConfigEntity(
        id: 'other',
        url: 'https://replace.invalid/',
      );
      bloc
        ..add(const EditTabForm('t', [MultipartFieldEntity(name: 'more')]))
        ..add(UpdateTab(edited.copyWith(config: next)));
      await pumpEventQueue();
      expect(bloc.state.findTab('t')!.config, next);
      expect(live(), untouched);
    },
  );

  test(
    'same mode leaves explicit headers and the current visit alone',
    () async {
      final config = live().config.copyWith(headers: const {});
      bloc.add(UpdateTab(live().copyWith(config: config)));
      await pumpEventQueue();
      final owner = bloc.state.activeDraft;
      bloc.add(EditTabBodyType('t', config.bodyType));
      await pumpEventQueue();
      expect(live().config.headers, isEmpty);
      expect(bloc.state.activeDraft, owner);
    },
  );

  test(
    'a delayed edit must not erase a response or leave a completed send busy',
    () async {
      bloc.add(const SendRequest(tabId: 't'));
      await pumpEventQueue();
      final captured = live();
      expect(captured.isSending, isTrue);
      pending.complete(_response);
      await pumpEventQueue();
      bloc.add(
        UpdateTab(
          captured.copyWith(config: captured.config.copyWith(body: 'edited')),
        ),
      );
      await pumpEventQueue();
      expect(live().config.body, 'edited');
      expect(live().isSending, isFalse);
      expect(live().response, _response);
      expect(live().responseHistory, hasLength(1));
    },
  );

  for (final cancel in [true, false]) {
    test(
      'large edits stay on the sending tab across a switch, cancel=$cancel',
      () async {
        bloc.add(const SendRequest(tabId: 't'));
        await pumpEventQueue();
        expect(live().isSending, isTrue);
        final body = List.filled(8192, '  {"label":1}').join(',\n');
        final variables = '{"ids":[${'0,' * 32768}1]}';
        bloc
          ..add(EditTabText('t', TabTextField.body, '[$body]'))
          ..add(
            const EditTabText(
              't',
              TabTextField.url,
              'https://example.test/latest',
            ),
          )
          ..add(const AddTab())
          ..add(EditTabText('t', TabTextField.graphqlVariables, variables));
        if (cancel) bloc.add(const CancelRequest('t'));
        await pumpEventQueue();
        final other = live().tabId;
        expect(other, isNot('t'));
        pending.complete(_response.copyWithBody(body));
        await pumpEventQueue();
        expect(live().tabId, other);
        expect(live().config.body, isEmpty);
        expect(live().config.graphqlVariables, isEmpty);
        expect(live().response, isNull);
        bloc.add(const ActivateTab('t'));
        await pumpEventQueue();
        expect(live().config.url, 'https://example.test/latest');
        expect(live().config.body, '[$body]');
        expect(live().config.graphqlVariables, variables);
        expect(live().isSending, isFalse);
        if (cancel) {
          expect(live().scriptExecutionResult?.cancelled, isTrue);
          expect(live().response, isNull);
          expect(live().responseHistory, isEmpty);
        } else {
          expect(live().response?.body, body);
          expect(live().editedSinceResponse, isTrue);
          expect(live().responseHistory, hasLength(1));
        }
      },
    );
  }

  test('a late cancel preserves the completed response', () async {
    bloc.add(const SendRequest(tabId: 't'));
    pending.complete(_response);
    await pumpEventQueue();
    bloc.add(const CancelRequest('t'));
    await pumpEventQueue();
    expect(live().scriptExecutionResult?.cancelled, isNot(isTrue));
    expect(live().response, _response);
  });

  test('edits during a send are visible even when history is off', () async {
    final variables = ScriptVariableSnapshot(
      environmentId: 'env1',
      environmentName: 'Test',
      environmentVariables: const {'key': 'private value'},
    );
    bloc.add(
      SendRequest(tabId: 't', variables: variables, responseHistoryLimit: 0),
    );
    await pumpEventQueue();
    final tab = live();
    bloc.add(
      UpdateTab(tab.copyWith(config: tab.config.copyWith(url: 'changed'))),
    );
    await pumpEventQueue();
    pending.complete(_response);
    await pumpEventQueue();
    expect(live().responseHistory, isEmpty);
    expect(live().editedSinceResponse, isTrue);
    expect(live().responseOrigin, (
      revision: 0,
      environmentId: 'env1',
      environmentName: 'Test',
    ));
    expect(live().responseOrigin.toString(), isNot(contains('private value')));
    expect(live().config.url, 'changed');
  });

  test(
    'equal results from different environments retain distinct origins',
    () async {
      bloc.add(
        SendRequest(
          tabId: 't',
          variables: ScriptVariableSnapshot(
            environmentId: 'env1',
            environmentName: 'First',
          ),
        ),
      );
      pending.complete(_response);
      await pumpEventQueue();
      final first = live().responseHistory.single;
      final old = live();
      bloc
        ..add(UpdateTab(old.copyWith(config: old.config.copyWith(url: 'new'))))
        ..add(
          UpdateTab(old.copyWith(config: old.config.copyWith(url: 'newer'))),
        );
      await pumpEventQueue();
      expect(live().requestRevision, 2);
      expect(live().editedSinceResponse, isTrue);
      bloc.add(
        SendRequest(
          tabId: 't',
          variables: ScriptVariableSnapshot(
            environmentId: 'env2',
            environmentName: 'Second',
          ),
        ),
      );
      await pumpEventQueue();
      final latest = live().responseHistory.first;
      expect(live().editedSinceResponse, isFalse);
      expect(live().responseOrigin?.environmentName, 'Second');
      final beforeSelection = live();
      bloc
        ..add(ViewResponseHistoryEntry(tabId: 't', entryId: first.id))
        ..add(UpdateTab(beforeSelection));
      await pumpEventQueue();
      expect(live().viewingOlderResponse, isTrue);
      expect(live().responseOrigin?.environmentName, 'First');
      expect(live().editedSinceResponse, isTrue);
      bloc.add(ViewResponseHistoryEntry(tabId: 't', entryId: latest.id));
      await pumpEventQueue();
      expect(live().viewingOlderResponse, isFalse);
      expect(live().responseOrigin?.environmentName, 'Second');
      expect(live().editedSinceResponse, isFalse);
    },
  );

  for (final cancel in [true, false]) {
    test(
      'a blank header key cannot revive a stopped send, cancel=$cancel',
      () async {
        bloc.add(const SendRequest(tabId: 't'));
        await pumpEventQueue();
        final inFlight = live();
        expect(inFlight.isSending, isTrue);
        // A value-only draft in the trailing blank row emits the unchanged
        // header map. _HeaderEdits._write snapshots the tab before BLoC drains.
        final draft = inFlight.copyWith(
          config: inFlight.config.copyWith(
            headers: {...inFlight.config.headers},
          ),
        );
        if (cancel) {
          bloc.add(const CancelRequest('t'));
        } else {
          pending.complete(_response);
        }
        bloc.add(UpdateTab(draft));
        await pumpEventQueue();
        if (cancel) pending.complete(_response);
        await pumpEventQueue();
        final done = live();
        expect(done.isSending, isFalse);
        if (cancel) {
          expect(done.scriptExecutionResult?.cancelled, isTrue);
          expect(done.response, isNull);
        } else {
          expect(done.response, _response);
        }
      },
    );
  }

  test('a cancelled repeat preserves the selected result and origin', () async {
    bloc.add(const SendRequest(tabId: 't'));
    pending.complete(_response);
    await pumpEventQueue();
    final first = live();
    pending = Completer<HttpResponseEntity>();
    bloc.add(const SendRequest(tabId: 't'));
    await pumpEventQueue();
    bloc.add(const CancelRequest('t'));
    await pumpEventQueue();
    pending.complete(_response.copyWithBody('late'));
    await pumpEventQueue();
    expect(live().scriptExecutionResult?.cancelled, isTrue);
    expect(live().response, first.response);
    expect(live().responseOrigin, first.responseOrigin);
    expect(live().responseHistory, first.responseHistory);
  });
}
