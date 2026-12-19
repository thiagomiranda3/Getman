// Field-aware GraphQL query editing and isolation of introspection metadata.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/domain/logic/graphql_completion.dart';
import 'package:getman/features/tabs/domain/logic/graphql_schema.dart';
import 'package:getman/features/tabs/presentation/bloc/graph_editor_cubit.dart';

GraphField _field(String name, String type) => (
  name: name,
  type: type,
  target: type,
  doc: '',
  args: const {},
  defaults: const {},
);

void main() {
  final schema = (
    roots: {'Q': 'query', 'M': 'mutation'},
    types: {
      'Q': [_field('user', 'User')],
      'M': [_field('remove', 'User')],
      'User': [_field('id', 'ID'), _field('name', 'String')],
    },
  );
  final index = GraphIndex(schema);

  test('suggests nested fields ignoring aliases and directives', () {
    const text =
        'query Get { alias: user(filter:{key:"a{"}) @skip(if:false) { naS } }';
    final result = index.analyze(text, caret: text.indexOf('naS') + 2);
    expect(result.suggestions.single.name, 'name');
    final target = result.target!;
    expect(
      text.replaceRange(
        target.replaceStart,
        target.replaceEnd,
        target.insertion('name'),
      ),
      contains('{ name }'),
    );
    expect(index.analyze(text).unknown, 'User.naS');
    expect(index.analyze('mutation Run { remove { id } }').unknown, isNull);
    expect(
      index
          .analyze('query { user { id # unknown\n ... on User { name } } }')
          .unknown,
      isNull,
    );
  });

  test(
    'explicit suggestions only in selections, not comments or arguments',
    () {
      GraphAnalysis complete(String text) =>
          index.analyze(text, caret: text.length, explicit: true);
      expect(complete('{ user { ').suggestions, hasLength(2));
      expect(complete('{ user(id: ').suggestions, isEmpty);
      expect(complete('{ user { # a').suggestions, isEmpty);
    },
  );

  test(
    'cache scope invalidates URL, variable and authorization changes',
    () async {
      const c = HttpRequestConfigEntity(id: '1', url: 'https://example.org');
      final cubit = GraphEditorCubit();
      addTearDown(cubit.close);
      final key = GraphEditorCubit.scope(c, {});
      cubit.loaded('1', key, schema);
      expect(cubit.state.lookup('1', key), isNotNull);
      for (final changed in [
        GraphEditorCubit.scope(c.copyWith(url: 'https://api.example.org'), {}),
        GraphEditorCubit.scope(c.copyWith(auth: {'type': 'basic'}), {}),
        GraphEditorCubit.scope(c, {'x': '1'}),
      ]) {
        expect(cubit.state.lookup('1', changed), isNull);
      }
      cubit.forget({'1'});
      expect(cubit.state.lookup('1', key), isNull);
    },
  );

  final inputs = GraphIndex(
    parseSchema('''
    {"data":{"__schema":{"queryType":{"name":"Query"},"types":[
      {"name":"Query","fields":[{"name":"lookup","type":{"name":"String"},
      "args":[
        {"name":"id","type":{"kind":"NON_NULL","ofType":{"name":"ID"}},"defaultValue":null},
        {"name":"limit","type":{"kind":"NON_NULL","ofType":{"name":"Int"}},"defaultValue":"0"},
        {"name":"filter","type":{"name":"Input"}}
      ]}]}]}}}
  '''),
  );
  GraphAnalysis atEnd(String text) => inputs.analyze(text, caret: text.length);
  test(
    'non-null default is optional, advisory checks ignore strings and spreads',
    () {
      expect(schemaQuery, contains('defaultValue'));
      expect(inputs.analyze('{ lookup }').missing, 'lookup(id: ID!)');
      expect(inputs.analyze('{ lookup(id:"x") }').missing, isNull);
      expect(
        inputs.analyze('{ alias:lookup(filter: { id:3 }) }').missing,
        'lookup(id: ID!)',
      );
      expect(
        inputs
            .analyze('{ ...lookup # lookup\n ... on Unknown { lookup } }')
            .missing,
        isNull,
      );
      expect(inputs.analyze('{ lookup(id: "lookup") }').missing, isNull);
      expect(atEnd('{ lookup(id:"test').suggestions, isEmpty);
      expect(atEnd('{ lookup( # id').suggestions, isEmpty);
    },
  );

  test('suggests unused args and compatible variables', () {
    final arg = atEnd('{ lookup(id: 2, li');
    expect(arg.suggestions.single.name, 'limit');
    expect(arg.target!.insertion('limit'), 'limit: ');
    expect(atEnd('{ lookup(id: 2, ').suggestions.map((e) => e.name), [
      'limit',
      'filter',
    ]);
    const query =
        r'query Q($key: ID!, $nullable: ID, $num: Int, $list: [ID!]) { lookup(';
    expect(atEnd('${query}id: \$').suggestions.single.name, r'$key');
    expect(atEnd('${query}limit: ').suggestions.single.name, r'$num');
    expect(
      atEnd('${query}id: 1) } query B { lookup(id: ').suggestions,
      isEmpty,
    );
  });
}
