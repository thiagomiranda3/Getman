// Unit tests for UnresolvedVariableCollector: every scanned source (URL,
// ENABLED header keys+values, raw/graphql bodies + graphql variables,
// form-field name+value for urlencoded/multipart, auth values), the
// never-scanned rows (parked params, disabled headers — they never ship),
// the always-flagged enabled header KEYS (send never resolves keys),
// body-type gating, resolved/dynamic exclusion, and cross-source dedup with
// first-occurrence order.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/unresolved_variable_collector.dart';

void main() {
  List<String> collect(
    HttpRequestConfigEntity config, [
    Map<String, String> vars = const {},
  ]) => UnresolvedVariableCollector.collect(config: config, variables: vars);

  test('large body reduction agrees with the wire scanner', () async {
    const vars = {'known': 'yes'};
    final config = HttpRequestConfigEntity(
      id: 'large',
      url: '{{host}}',
      headers: const {'{{known}}': '{{header}}'},
      bodyType: BodyType.graphql,
      body: r'{{}}{{{known}}{{ 🚀 }} {{bad{{first}} {{$guid}} {{ }}' * 2500,
      graphqlVariables: '{{first}} {{other}} {{second}}' * 3000,
      auth: const {'token': '{{auth}}'},
    );
    expect(UnresolvedVariableCollector.needsWorker(config), isTrue);
    expect(
      UnresolvedVariableCollector.needsWorker(
        config.copyWith(bodyType: BodyType.binary),
      ),
      isFalse,
    );
    final many = config.copyWith(
      body: List.generate(9000, (i) => '{{$i}}').join(),
    );
    for (final request in [config, many]) {
      expect(
        await UnresolvedVariableCollector.collectLarge(
          config: request,
          variables: vars,
        ),
        collect(request, vars),
      );
    }
  });

  group('large warning documents', () {
    final body = 'payload {{field}}' * 5000;
    final args = 'query {{query}}' * 5000;
    final request = HttpRequestConfigEntity(
      id: 'editor',
      bodyType: BodyType.graphql,
      body: body,
      graphqlVariables: args,
      url: '{{host}}',
    );
    test(
      'reuse the body and variables independently, never the names in scope',
      () async {
        final jobs = <String>[];
        final docs = VariableWarningDocuments(
          extract: (text) async {
            jobs.add(text);
            if (text == body) return '{{field}}';
            if (text == args) return '{{query}}';
            return '{{different}}';
          },
        );
        Future<List<String>> names(
          HttpRequestConfigEntity config, [
          Map<String, String> vars = const {},
        ]) => UnresolvedVariableCollector.collectLarge(
          config: config,
          variables: vars,
          documents: docs,
        );
        expect(await names(request), ['host', 'field', 'query']);
        expect(
          await names(
            request.copyWith(
              url: '{{url}}',
              headers: const {'{{field}}': '{{header}}'},
            ),
            {'query': 'yes', 'field': 'yes'},
          ),
          ['field', 'url', 'header'],
        );
        expect(jobs, [body, args]);
        expect(
          await names(
            request.copyWith(graphqlVariables: 'other {{different}}' * 5000),
          ),
          ['host', 'field', 'different'],
        );
        expect(jobs.length, 3);
        expect(await names(request.copyWith(bodyType: BodyType.raw)), [
          'host',
          'field',
        ]);
        expect(jobs.length, 3);
        expect(await names(request.copyWith(bodyType: BodyType.binary)), [
          'host',
        ]);
        expect(await names(request), ['host', 'field', 'query']);
        expect(jobs.length, 5);
        expect(await names(request.withId('another')), [
          'host',
          'field',
          'query',
        ]);
        expect(jobs.length, 7);
      },
    );

    test('share pending work without replacing newer input', () async {
      final first = Completer<String?>();
      var started = 0;
      final docs = VariableWarningDocuments(
        extract: (text) {
          started++;
          return text == body ? first.future : Future.syncValue('{{next}}');
        },
      );
      Future<List<String>> names(String url, String source) =>
          UnresolvedVariableCollector.collectLarge(
            config: request.copyWith(
              url: url,
              bodyType: BodyType.raw,
              body: source,
            ),
            variables: const {},
            documents: docs,
          );
      final a = names('{{old}}', body);
      final b = names('{{edited}}', body);
      expect(started, 1);
      final next = '{{next}}' * 10000;
      expect(await names('{{last}}', next), ['last', 'next']);
      first.complete('{{field}}');
      expect(await a, ['old', 'field']);
      expect(await b, ['edited', 'field']);
      expect(await names('', next), ['next']);
      expect(started, 2);
    });

    test('a failed extraction leaves no cached error', () async {
      var started = 0;
      final docs = VariableWarningDocuments(
        extract: (text) {
          started++;
          if (started == 1) throw StateError('worker startup');
          if (started == 2) return Future.error(StateError('worker stopped'));
          return Future.syncValue('{{field}}');
        },
      );
      Future<List<String>> scan() => UnresolvedVariableCollector.collectLarge(
        config: request.copyWith(bodyType: BodyType.raw),
        variables: const {},
        documents: docs,
      );
      await expectLater(scan(), throwsStateError);
      await expectLater(scan(), throwsStateError);
      expect(await scan(), ['host', 'field']);
      expect(await scan(), ['host', 'field']);
      expect(started, 3);
    });

    test('unavailable worker falls back and can be retried', () async {
      var started = 0;
      final docs = VariableWarningDocuments(
        extract: (text) async {
          started++;
          return started == 1 ? null : '{{field}}';
        },
      );
      final config = request.copyWith(bodyType: BodyType.raw);
      for (var i = 0; i < 3; i++) {
        expect(
          await UnresolvedVariableCollector.collectLarge(
            config: config,
            variables: const {},
            documents: docs,
          ),
          ['host', 'field'],
        );
      }
      expect(started, 2);
    });
  });

  test('scans the URL', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          url: '{{base}}/users?page={{page}}',
        ),
      ),
      ['base', 'page'],
    );
  });

  test('resolved names and dynamic built-ins are excluded', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          url: r'{{base}}/{{$guid}}/{{missing}}',
        ),
        {'base': 'https://api.dev'},
      ),
      ['missing'],
    );
  });

  test('scans header keys AND values', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          headers: {'X-{{hk}}': 'Bearer {{tok}}'},
        ),
      ),
      ['hk', 'tok'],
    );
  });

  test('IGNORES parked disabled params — they never hit the wire', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          disabledParams: [
            ParkedParamEntity(key: '{{pk}}', value: '{{pv}}', rowIndex: 0),
          ],
        ),
      ),
      isEmpty,
    );
  });

  test('IGNORES disabled header rows — send drops them before resolving', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          headers: {'X-Off': '{{off}}'},
          disabledHeaderKeys: {'X-Off'},
        ),
      ),
      isEmpty,
    );
  });

  test('flags a {{var}} in an enabled header KEY even when it is defined — '
      'send never resolves keys, so it ships literally', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          headers: {'{{auth-header}}': 'v'},
        ),
        {'auth-header': 'X-Api-Key'},
      ),
      ['auth-header'],
    );
  });

  test('scans a raw body; skips none/urlencoded/multipart/binary bodies', () {
    const body = '{"account": "{{bvar}}"}';
    expect(collect(const HttpRequestConfigEntity(id: 'c', body: body)), [
      'bvar',
    ], reason: 'default bodyType is raw');
    for (final type in [
      BodyType.none,
      BodyType.urlencoded,
      BodyType.multipart,
      BodyType.binary,
    ]) {
      expect(
        collect(HttpRequestConfigEntity(id: 'c', body: body, bodyType: type)),
        isEmpty,
        reason: '$type body must not be scanned',
      );
    }
  });

  test('graphql scans body AND graphqlVariables', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          bodyType: BodyType.graphql,
          body: 'query { user(id: "{{uid}}") { name } }',
          graphqlVariables: '{"tenant": "{{tenant}}"}',
        ),
      ),
      ['uid', 'tenant'],
    );
  });

  test('scans auth map values', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          auth: {'type': 'bearer', 'token': '{{tok}}'},
        ),
      ),
      ['tok'],
    );
  });

  test('scans form-field names for urlencoded/multipart bodies', () {
    for (final type in [BodyType.urlencoded, BodyType.multipart]) {
      expect(
        collect(
          HttpRequestConfigEntity(
            id: 'c',
            bodyType: type,
            formFields: const [MultipartFieldEntity(name: '{{fname}}')],
          ),
        ),
        ['fname'],
        reason: '$type form-field names must be scanned',
      );
    }
  });

  test('scans form-field values for urlencoded/multipart bodies', () {
    for (final type in [BodyType.urlencoded, BodyType.multipart]) {
      expect(
        collect(
          HttpRequestConfigEntity(
            id: 'c',
            bodyType: type,
            formFields: const [
              MultipartFieldEntity(name: 'key', value: '{{fval}}'),
            ],
          ),
        ),
        ['fval'],
        reason: '$type form-field values must be scanned',
      );
    }
  });

  test('form-field vars dedupe with other sources, first-occurrence order', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          url: '{{shared}}/x',
          bodyType: BodyType.multipart,
          formFields: [
            MultipartFieldEntity(name: '{{shared}}', value: '{{fonly}}'),
          ],
        ),
      ),
      ['shared', 'fonly'],
    );
  });

  test("a binary body's bodyFilePath is never scanned (not a formField)", () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          bodyType: BodyType.binary,
          bodyFilePath: '{{path}}/file.bin',
        ),
      ),
      isEmpty,
      reason: 'binary bodyFilePath is never resolved, so never scanned',
    );
  });

  test('dedupes across sources, first-occurrence order', () {
    expect(
      collect(
        const HttpRequestConfigEntity(
          id: 'c',
          url: '{{base}}/{{tok}}',
          headers: {'Authorization': 'Bearer {{tok}}'},
          auth: {'token': '{{tok}}'},
        ),
      ),
      ['base', 'tok'],
    );
  });

  test('a clean config yields an empty list', () {
    expect(
      collect(const HttpRequestConfigEntity(id: 'c', url: 'https://plain.dev')),
      isEmpty,
    );
  });
}
