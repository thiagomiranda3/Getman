// Smart Paste rules and URL defaults shared by Send and code generation.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/oauth2_config.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/core/utils/smart_paste.dart';

void main() {
  const request = HttpRequestConfigEntity(
    id: 'id',
    method: 'PUT',
    url: 'host/path?k=1&old=a#frag',
    headers: {'ACCEPT': 'x', 'authorization': 'old'},
    disabledHeaderKeys: {'ACCEPT'},
  );
  test('implicit schemes preserve paths, explicit schemes and templates', () {
    for (final pair in {
      ' example.org?a=1#item ': 'https://example.org?a=1#item',
      'example.org:80': 'http://example.org:80',
      'localhost:443/path': 'https://localhost:443/path',
      'localhost:8080/path': 'http://localhost:8080/path',
      '127.1.2.3': 'http://127.1.2.3',
      '192.168.2.1': 'http://192.168.2.1',
      '172.31.4.5': 'http://172.31.4.5',
      '172.32.4.5': 'https://172.32.4.5',
      '10.1.1.1:8888': 'http://10.1.1.1:8888',
      '[::1]:8080': 'http://[::1]:8080',
      'localhost.example.org': 'https://localhost.example.org',
      '//example.com': 'https://example.com',
      '{{base}}/users': '{{base}}/users',
      'https://localhost': 'https://localhost',
      'http://example.org': 'http://example.org',
      '/local': '/local',
    }.entries) {
      expect(withHttpScheme(pair.key), pair.value, reason: pair.key);
    }
  });
  test('OAuth settings round trip, generated code omits credentials', () {
    const auth = AuthConfig(
      type: AuthType.oauth2,
      oauth2: OAuth2Config(
        pkce: true,
        clientId: 'demo',
        clientSecret: 'private',
        tokenUrl: 'https://auth.example',
      ),
    );
    expect(AuthConfig.fromMap(auth.toMap()), auth);
    final code = CodeGenService.generate(
      request.copyWith(auth: auth.toMap(), headers: {}),
      CodeGenTarget.curl,
    );
    expect(code, contains('Bearer {{oauth2_access_token}}'));
    expect(code, contains('https://host/path'));
    expect(code, isNot(contains('private')));
  });
  test('queries preserve repeated keys, fragment and other pairs', () {
    final edited = SmartPaste.parse('k=2&k=3')!.apply(request)!;
    expect(edited.url, 'host/path?old=a&k=2&k=3#frag');
  });
  test('headers replace case insensitively and enable pasted rows', () {
    final headers = SmartPaste.parse(
      'Accept: text/plain\r\nX-Key: a:b',
    )!.apply(request)!;
    expect(headers.enabledHeaders, {
      'Accept': 'text/plain',
      'X-Key': 'a:b',
      'authorization': 'old',
    });
    expect(headers.disabledHeaderKeys, isEmpty);
  });
  test('Bearer and JWT target auth without shadowing it', () {
    for (final value in ['Bearer token', 'eyJhIjoxfQ.eyJiIjoyfQ.sig']) {
      final next = SmartPaste.parse(value)!.apply(request)!;
      expect(next.authConfig.type, AuthType.bearer);
      expect(next.headers, isNot(contains('authorization')));
    }
  });
  test('JSON changes the body and keeps the request method', () {
    final next = SmartPaste.parse(
      '[{"id":1}]',
    )!.apply(request.withBodyType(BodyType.binary))!;
    expect(next.bodyType, BodyType.raw);
    expect(next.body, '[{"id":1}]');
    expect(next.method, 'PUT');
    expect(next.url, request.url);
  });
  test('env, specs, URLs and cURL are distinct', () {
    expect(
      SmartPaste.parse(
        '# config\nexport TOKEN="x=y"\nbase=example.org',
      )!.values,
      {'TOKEN': 'x=y', 'base': 'example.org'},
    );
    expect(SmartPaste.parse('openapi: 3.1.0\npaths: {}')!.kind, PasteKind.spec);
    expect(
      SmartPaste.parse('{"swagger":"2.0","paths":{}}')!.kind,
      PasteKind.spec,
    );
    expect(SmartPaste.parse('curl https://example.com')!.kind, PasteKind.curl);
    for (final url in [
      'localhost:8080',
      '{{host}}/path',
      '[::1]:80',
      'example.org?a=b',
      'https://example.com',
    ]) {
      expect(SmartPaste.parse(url)!.kind, PasteKind.url, reason: url);
    }
    expect(SmartPaste.parse('partial'), isNull);
  });
}
