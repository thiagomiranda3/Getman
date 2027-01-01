// Validate the real local conversions without Flutter navigation or storage.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/developer_toolbox/data/local_toolbox_repository.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';

void main() {
  const run = RunDeveloperTool(LocalToolboxRepository());
  test(
    'reversible tools preserve Unicode, reserved characters and spaces',
    () async {
      const original = ' olá 🍎/+?=" \n';
      for (final tool in [
        DeveloperTool.base64,
        DeveloperTool.base64Url,
        DeveloperTool.url,
        DeveloperTool.jsonString,
      ]) {
        final value = (await run(tool, text: original))[ToolOutput.result]!;
        if (tool == DeveloperTool.base64Url) {
          expect(value, isNot(matches('[=+/]')));
        }
        if (tool == DeveloperTool.url) expect(value, contains('%2F%2B%3F%3D'));
        expect(
          (await run(
            tool,
            operation: tool.operations.last,
            text: value,
          ))[ToolOutput.result],
          original,
        );
      }
    },
  );
  test('JSON formatting preserves numeric lexemes and string spaces', () async {
    const json = r'{"a":"\u00ef  x","n":9223372036854775808999}';
    final formatted = (await run(
      DeveloperTool.json,
      text: json,
    ))[ToolOutput.result]!;
    expect(formatted, contains('\n'));
    expect(
      (await run(
        DeveloperTool.json,
        text: formatted,
        operation: ToolOperation.minify,
      ))[ToolOutput.result],
      json,
    );
    await expectLater(
      run(DeveloperTool.json, text: '{bad}'),
      throwsFormatException,
    );
  });
  test('both JSON operations still accept large ordinary inputs', () async {
    const compact = r'{"x":"🍐","x":1e999,"y":"\u0020"}';
    final padded = '${' ' * 65536}$compact';
    final formatted = await run(DeveloperTool.json, text: padded);
    expect(formatted[ToolOutput.result], contains('\n'));
    final minified = await run(
      DeveloperTool.json,
      text: padded,
      operation: ToolOperation.minify,
    );
    expect(minified[ToolOutput.result], compact);
  });
  test('JSON conversion declines deep values after worker fallback', () async {
    final raw = '${' ' * 65536}${'[' * 257}0${']' * 257}';
    for (final operation in DeveloperTool.json.operations) {
      await expectLater(
        run(
          DeveloperTool.json,
          text: raw,
          operation: operation,
        ).then((values) => values[ToolOutput.result]?.length),
        throwsFormatException,
      );
    }
  });
  test('JWT reports separate header, payload and expired timestamp', () async {
    String part(String raw) =>
        base64Url.encode(utf8.encode(raw)).replaceAll('=', '');
    final h = part('{"alg":"HS256"}');
    final p = part('{"sub":"Jane","exp":1}');
    final fields = await run(DeveloperTool.jwt, text: 'Bearer $h.$p.example');
    expect(fields[ToolOutput.header], contains('HS256'));
    expect(fields[ToolOutput.payload], contains('Jane'));
    expect(fields[ToolOutput.expired], '1970-01-01T00:00:01.000Z');
    await expectLater(
      run(DeveloperTool.jwt, text: '$h.bad'),
      throwsFormatException,
    );
    await expectLater(
      run(DeveloperTool.base64, text: '***', operation: ToolOperation.decode),
      throwsFormatException,
    );
  });
  test('seconds, milliseconds and ISO offsets agree', () async {
    for (final time in [
      '1704067200.123',
      '1704067200123',
      '2024-01-01T03:00:00.123+03:00',
    ]) {
      final values = await run(DeveloperTool.timestamp, text: time);
      expect(values[ToolOutput.utc], '2024-01-01T00:00:00.123Z');
      expect(values[ToolOutput.milliseconds], '1704067200123');
      expect(values[ToolOutput.seconds], '1704067200.123');
    }
    await expectLater(
      run(DeveloperTool.timestamp, text: 'no date'),
      throwsFormatException,
    );
  });
  test('known digest vectors and UUID v4 generation', () async {
    final digests = await run(DeveloperTool.hash, text: 'abc');
    expect(digests[ToolOutput.md5], '900150983cd24fb0d6963f7d28e17f72');
    expect(
      digests[ToolOutput.sha1],
      'a9993e364706816aba3e25717850c26c9cd0d89d',
    );
    final mac = await run(
      DeveloperTool.hmac,
      text: 'The quick brown fox jumps over the lazy dog',
      key: 'key',
    );
    expect(
      mac[ToolOutput.sha256],
      'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8',
    );
    expect(mac[ToolOutput.sha512], hasLength(128));
    final id = (await run(DeveloperTool.uuid))[ToolOutput.result]!;
    expect(
      id,
      matches(
        '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-'
        r'[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ),
    );
    expect((await run(DeveloperTool.uuid))[ToolOutput.result], isNot(id));
  });
}
