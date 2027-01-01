// Public behavior of the request tools, using local fixtures only.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/logic/graphql_schema.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';
import 'package:getman/features/tabs/domain/logic/response_analysis.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';

void main() {
  test('bulk token rename preserves unmatched spans and Unicode', () {
    const text = '🚀{{other}}/{{ host }}{{host}}/á{{HOST}}';
    const expected = '🚀{{other}}/{{domain}}{{domain}}/á{{HOST}}';
    expect(renameToken(text * 4096, 'host', 'domain'), expected * 4096);
    expect(renameToken(text, 'missing', 'new'), same(text));
  });

  const c = HttpRequestConfigEntity(
    id: 'a',
    url: 'https://host.test/a?q=0#f',
    body: '{}',
  );
  test(
    'partial merge preserves identity, query order and unselected edits',
    () {
      final source = c
          .copyWith(
            url: 'https://new.test/b?k=1&k=2',
            body: 'new',
            headers: {'X': 'value'},
          )
          .withId('copy');
      expect(changedParts(c, source), {
        RequestPart.address,
        RequestPart.params,
        RequestPart.body,
        RequestPart.headers,
      });
      final merged = mergeRequest(c, source, {
        RequestPart.body,
        RequestPart.params,
      });
      expect(
        merged,
        c.copyWith(url: 'https://host.test/a?k=1&k=2#f', body: 'new'),
      );
      expect(
        mergeRequest(c, source, RequestPart.values.toSet()),
        source.withId('a'),
      );
    },
  );
  test('rename handles whitespace and does not touch literal names', () {
    final source = c.copyWith(
      url: '{{ host }}/host/{{host}}',
      headers: {'X': '{{hostname}}'},
      auth: {'token': '{{host}}'},
    );
    final next = renameReferences(source, 'host', 'base');
    expect(next.url, '{{base}}/host/{{base}}');
    expect(next.headers, source.headers);
    expect(next.auth['token'], '{{base}}');
    expect(references(requestStrings(next)), {'base', 'hostname'});
  });
  test('transforms track their source, preserving Unicode and colons', () {
    final source = c.copyWith(
      url: r'https://example.test/{{$url:team:a}}?q={{$base64:team:a}}',
      headers: const {'X': r'{{ $url: team:a }}', 'Y': '{{team:a}}'},
    );
    expect(references(requestStrings(source)), {'team:a'});
    final next = renameReferences(source, 'team:a', 'órg:label');
    expect(
      next.url,
      r'https://example.test/{{$url:órg:label}}?q={{$base64:órg:label}}',
    );
    expect(next.headers, {'X': r'{{$url:órg:label}}', 'Y': '{{órg:label}}'});
    expect(references(requestStrings(next)), {'órg:label'});
  });

  for (final prefix in [r'$url:', r'$base64:']) {
    test(
      'exact $prefix names take precedence and collisions reject the edit',
      () {
        final exact = '${prefix}team:a';
        final token = '{{$exact}}';
        final vars = {exact: 'literal', 'team:a': 'original'};
        expect(references([token], variables: vars), {exact});
        expect(renameToken(token, 'team:a', 'other', variables: vars), token);
        expect(
          renameToken(token, exact, 'other', variables: vars),
          '{{other}}',
        );
        expect(
          () => renameToken(
            token,
            'team:a',
            'other',
            variables: {'${prefix}other': 'literal'},
          ),
          throwsFormatException,
        );
        expect(
          () => renameToken(token, 'x', exact, variables: {'x': 'v'}),
          throwsFormatException,
        );
        expect(
          () => renameToken('{{x}}', 'x', 'team:a', variables: vars),
          throwsFormatException,
        );
      },
    );
  }

  test('preflight catches malformed JSON and duplicate active headers', () {
    final source = c.copyWith(
      headers: {
        'Content-Type': 'application/json',
        'X': '{{missing}}',
        'x': 'ok',
        'B': '{{ignored}}',
      },
      disabledHeaderKeys: {'B'},
      body: '{',
    );
    final issues = checkRequest((request: source, variables: {}));
    expect(issues[CheckIssue.variable], {'missing'});
    expect(issues.keys, containsAll([CheckIssue.json, CheckIssue.header]));
    expect(checkRequest((request: c, variables: {})), isEmpty);
  });
  test('snippets merge header names without case duplicates', () {
    final updated = insertSnippet(c, (
      kind: SnippetKind.headers,
      text: 'accept: text/plain\nX: a:b',
    ), replace: false);
    expect(updated.headers, {
      'Content-Type': 'application/json',
      'accept': 'text/plain',
      'X': 'a:b',
    });
    expect(() => snippetHeaders('no colon'), throwsFormatException);
  });
  test('HAR omits authentication by default and skips unsupported methods', () {
    final text = jsonEncode({
      'log': {
        'entries': [
          for (final method in ['POST', 'OTHER'])
            {
              'request': {
                'method': method,
                'url': c.url,
                'headers': [
                  {'name': 'Authorization', 'value': 'secret'},
                ],
                'postData': {'text': 'ok'},
              },
            },
        ],
      },
    });
    final parsed = readRequests((text: text, har: true, sensitive: false));
    expect(parsed.skipped, 1);
    expect(parsed.items.single.config.body, 'ok');
    expect(parsed.items.single.config.headers, isEmpty);
    expect(
      readRequests((text: text, har: true, sensitive: true))
          .items
          .single
          .config
          .headers['Authorization'],
      'secret',
    );
  });
  test('HTTP files preserve names, templates and multiline bodies', () {
    const text =
        '@host = api.test\n### One\nGET https://{{host}}/one HTTP/1.1\n### Two\nPOST https://api.test/two\nX: {{id}}\n\nabc\ndef\n### Three\nPOST https://api.test\n\n< ./file';
    final parsed = readRequests((text: text, har: false, sensitive: false));
    expect(parsed.skipped, 1);
    expect(parsed.items.first.config.url, 'https://api.test/one');
    final round = readRequests((
      text: writeHttp(parsed.items),
      har: false,
      sensitive: false,
    ));
    expect(round.items.last.name, 'Two');
    expect(round.items.last.config.body, 'abc\ndef');
    expect(round.items.last.config.headers, {'X': '{{id}}'});
  });
  test('GraphQL resolves nested types and generates a typed operation', () {
    final doc = jsonEncode({
      'data': {
        '__schema': {
          'queryType': {'name': 'Root'},
          'types': [
            {
              'name': 'Root',
              'fields': [
                {
                  'name': 'user',
                  'type': {'name': 'User'},
                  'args': [
                    {
                      'name': 'id',
                      'type': {
                        'kind': 'NON_NULL',
                        'ofType': {'name': 'ID'},
                      },
                    },
                  ],
                },
              ],
            },
            {
              'name': 'User',
              'fields': [
                {
                  'name': 'name',
                  'description': 'Full name',
                  'type': {'name': 'String'},
                },
              ],
            },
          ],
        },
      },
    });
    final schema = parseSchema(doc);
    final query = graphOperation(schema.roots['Root']!, [
      schema.types['Root']!.first,
      schema.types['User']!.first,
    ], schema);
    expect(query, contains(r'$id: ID!'));
    expect(query, contains(r'user(id: $id) { name }'));
  });
  const response = HttpResponseEntity(
    statusCode: 200,
    body: '{"links":{"prev":"?page=1","next":"//other.test"}}',
    durationMs: 100,
    headers: {'Link': '</a?page=3>; rel="next"'},
  );
  test('pagination resolves links and rejects cross-origin URLs', () {
    final links = pageLinks((
      url: 'https://host.test/a?page=2',
      response: response,
    ));
    expect(links[PageDirection.next], 'https://host.test/a?page=3');
    expect(links[PageDirection.previous], 'https://host.test/a?page=1');
    const other = HttpResponseEntity(
      statusCode: 200,
      body: '{"next":"//other.test"}',
      durationMs: 1,
      headers: {},
    );
    expect(pageLinks((url: c.url, response: other)), isEmpty);
    expect(
      pageLinks((
        url: c.url,
        response: other.copyWithBody('{"page":2,"totalPages":4}'),
      ))[PageDirection.next],
      contains('page=3'),
    );
  });
  test(
    'omitted response samples keep measured bytes and unknown values distinct',
    () {
      ResponseHistoryEntry sample(int at, String length, {Uint8List? bytes}) =>
          ResponseHistoryEntry(
            id: '$at',
            capturedAt: at,
            response: HttpResponseEntity(
              statusCode: 201,
              durationMs: at,
              body: kHistoryBodyNotKeptPlaceholder,
              headers: {'content-length': length},
              bodyBytes: bytes,
            ),
          );
      final rows = responseSamples([
        sample(4, '103', bytes: Uint8List(42)),
        sample(3, '0'),
        sample(2, '-1'),
        sample(1, 'unknown'),
      ]);
      expect(rows.map((s) => s.time), [1, 2, 3, 4]);
      expect(rows.map((s) => s.bytes), [null, null, 0, 42]);
    },
  );
  test('response samples use UTF-8 size and ascending times', () {
    final list = responseSamples([
      // A failed send must not lower the HTTP mean with a synthetic 0 ms.
      const ResponseHistoryEntry(
        id: 'local',
        capturedAt: 3,
        response: HttpResponseEntity(
          statusCode: 0,
          durationMs: 0,
          headers: {},
          body: 'NETWORK_UNREACHABLE',
        ),
      ),
      for (final n in [2, 1])
        ResponseHistoryEntry(
          id: '$n',
          response: response.copyWithBody('á'),
          capturedAt: n,
        ),
    ]);
    expect(list.map((s) => s.at), [1, 2]);
    expect(list.first.bytes, 2);
  });
}
