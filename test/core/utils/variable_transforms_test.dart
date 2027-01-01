// Transforms preserve exact names, unknown references and secret annotations.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/core/utils/variable_autocomplete_query.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/core/utils/variable_suggestions.dart';

void main() {
  const vars = {
    'key:1': 'ç +/?',
    'alias': '{{key:1}}',
    'broken': '{{unknown}}',
  };
  test(
    'transforms use UTF-8, explicit names win, missing inputs stay literal',
    () {
      expect(
        EnvironmentResolver.resolve(r'{{$url:alias}}', vars),
        '%C3%A7%20%2B%2F%3F',
      );
      expect(
        EnvironmentResolver.resolve(r'{{$base64:key:1}}', vars),
        base64Encode(utf8.encode('ç +/?')),
      );
      expect(
        EnvironmentResolver.resolve(r'{{$url:alias}}', {
          ...vars,
          r'$url:alias': 'exact',
        }),
        'exact',
      );
      for (final token in [
        r'{{$url:missing}}',
        r'{{$base64:broken}}',
        '{{other:key}}',
      ]) {
        expect(EnvironmentResolver.resolve(token, vars), token);
      }
    },
  );
  test('large and malformed UTF-16 values keep Dart encoding semantics', () {
    for (final value in [
      '',
      ' \t\n!?+/é 日本語 🐾' * 5000,
      String.fromCharCodes(List.generate(65536, (i) => i)),
      '\ud830',
      'edge\udc00',
    ]) {
      final variables = {'chunk': value, 'source': '{{chunk}}'};
      final expected = [
        base64Encode(utf8.encode(value)),
        Uri.encodeComponent(value),
      ].join('|');
      final resolved = EnvironmentResolver.resolve(
        r'{{$base64:source}}|{{$url:source}}' * 2,
        variables,
      );
      expect(resolved == expected * 2, isTrue);
    }
  });

  test('repeated transformation resolves a fresh dynamic for each token', () {
    const template = r'{{$base64:alias}}|{{$base64:alias}}';
    const variables = {'alias': r'{{$guid}}'};
    final values = [
      for (var i = 0; i < 2; i++)
        ...EnvironmentResolver.resolve(template, variables).split('|'),
    ];
    expect(values.toSet(), hasLength(4));
    for (final value in values) {
      expect(utf8.decode(base64Decode(value)), hasLength(36));
    }
  });

  test('work estimates stop at the same depth as resolution', () {
    final variables = {
      for (var i = 0; i < 10; i++) 'key$i': '{{key${i + 1}}}',
      'key10': 'x' * 65536,
    };
    expect(EnvironmentResolver.resolve('{{key0}}', variables), '{{key10}}');
    expect(
      EnvironmentResolver.reachesTextBudget(
        ['{{key0}}'],
        variables,
        limit: 65536,
      ),
      isFalse,
    );
    expect(
      EnvironmentResolver.reachesTextBudget(
        ['{{key1}}'],
        variables,
        limit: 65536,
      ),
      isTrue,
    );
  });

  test('picker tracks a secret through an alias and offers encoded forms', () {
    const ctx = LayeredVariableContext(
      environmentVariables: vars,
      environmentSecrets: {'key:1'},
    );
    const text = r'{{$base64:ali';
    final query = detectActiveVariableQuery(text, text.length)!;
    final suggestions = buildVariableSuggestions(
      query: query.query,
      userVariableNames: vars.keys,
      classify: ctx.classify,
    );
    expect(suggestions.single.name, r'$base64:alias');
    expect(suggestions.single.classification.kind, VariableValueKind.secret);
    expect(suggestions.single.classification.value, isNull);
    expect(ctx.classify(r'$url:broken').kind, VariableValueKind.unresolved);
  });
}
