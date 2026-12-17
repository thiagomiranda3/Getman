// Recent values are scoped to one endpoint and never suggest arbitrary keys.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/domain/recent_values.dart';

void main() {
  const url = 'https://test.invalid/users';
  const history = [
    HttpRequestConfigEntity(
      id: '1',
      url: '$url?page=2&page=1&token=hidden',
      headers: {'Accept': 'text/plain', 'Authorization': 'secret'},
    ),
    HttpRequestConfigEntity(
      id: '2',
      url: '$url?page=1&page={{secret}}',
      headers: {'Accept': 'application/json'},
      disabledHeaderKeys: {'Accept'},
    ),
    HttpRequestConfigEntity(id: '3', url: 'https://other.invalid/users?page=3'),
  ];
  List<String> read(String key, {bool header = false}) => RecentValues.lookup(
    history: history,
    url: '$url?sort=asc',
    key: key,
    header: header,
  );
  test('newest unique literal values only, same endpoint', () {
    expect(read('page'), ['2', '1']);
    expect(read('accept', header: true), ['text/plain']);
  });
  test('credentials and unknown fields are ineligible', () {
    expect(read('token'), isEmpty);
    expect(read('Authorization', header: true), isEmpty);
    expect(RecentValues.supports('x-api-key', header: true), isFalse);
  });
}
