// Single row undo must not replace the rest of the current request.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/param_row_composer.dart';
import 'package:getman/features/tabs/domain/logic/request_row_deletion.dart';

List<ParamRow> _rows(HttpRequestConfigEntity request) =>
    ParamRowComposer.compose(
      params: request.params,
      parked: request.disabledParams,
    );

void _checkUndo(
  RequestRowDeletion removed,
  HttpRequestConfigEntity expected, {
  HttpRequestConfigEntity? edited,
}) {
  final current = edited ?? removed.config;
  final different = current.withId('other');
  expect(removed.undo.restore(different), same(different));
  final restored = removed.undo.restore(current);
  expect(restored, expected);
  expect(removed.undo.restore(restored), same(restored));
}

void main() {
  const request = HttpRequestConfigEntity(
    id: 'request',
    url:
        'https://gallery.invalid/?left=a+b&&%74ag=%2f%2B&flag&empty=&=orphan'
        '&tag=%2F%2b&raw={{two words}}#frag?more',
    headers: {'First': 'a', 'X-Note': 'example', 'Last': 'z'},
    disabledHeaderKeys: {'X-Note', 'Last'},
    body: 'body',
  );

  group('deleteRequestParam', () {
    test('a display index selects one literal segment', () {
      final deletion = deleteRequestParam(request, 1)!;
      expect(
        deletion.config.url,
        'https://gallery.invalid/?left=a+b&&flag&empty=&=orphan'
        '&tag=%2F%2b&raw={{two words}}#frag?more',
      );
      _checkUndo(deletion, request);
      final second = deleteRequestParam(request, 4)!;
      expect(second.config.url, request.url.replaceFirst('&tag=%2F%2b', ''));
      _checkUndo(second, request);
    });

    test('all positions, empty values and flags retain exact spelling', () {
      for (final query in [
        'only',
        'only&',
        '&only',
        'a=1&b&c=&d=a=b',
        '&=hidden&first=1&&second=2&&',
        '&&only&&=',
        'a=%zz&b={{with space}}&c=🌿',
        'tag=green+tea&tag=green%20tea&tag=green+tea',
      ]) {
        final source = request.copyWith(
          url: 'https://gallery.invalid/?$query#?x=y#tail',
        );
        final rows = _rows(source);
        for (var index = 0; index < rows.length; index++) {
          final deletion = deleteRequestParam(source, index)!;
          expect(_rows(deletion.config), [...rows]..removeAt(index));
          _checkUndo(deletion, source);
        }
      }
    });

    test('deleting the only pair preserves a ? in the fragment', () {
      final source = request.copyWith(
        url: 'https://gallery.invalid/?flag#?more',
      );
      final deletion = deleteRequestParam(source, 0)!;
      expect(deletion.config.url, 'https://gallery.invalid/#?more');
      for (final delimiter in ['', '?']) {
        final current = deletion.config.copyWith(
          url: 'https://next.invalid/b$delimiter#?new',
        );
        _checkUndo(
          deletion,
          current.copyWith(url: 'https://next.invalid/b?flag#?new'),
          edited: current,
        );
      }
    });

    test(
      'finds a moved neighbor after changes to the URL, fields and response',
      () {
        final source = request.copyWith(
          url: 'https://gallery.invalid/?a=1&%74ag=%2f&b=2#old',
        );
        final deletion = deleteRequestParam(source, 1)!;
        final current = deletion.config.copyWith(
          url: 'https://next.invalid/b?first&=ignored&a=new+b&b=3&&tail=#new',
          method: 'PATCH',
          body: 'edited',
          headers: {'X-New': 'v'},
          disabledHeaderKeys: {'X-New'},
          responseBody: 'recent',
          statusCode: 202,
        );
        _checkUndo(
          deletion,
          current.copyWith(
            url: 'https://next.invalid/b?first&=ignored&a=new+b&%74ag=%2f&b=3&&tail=#new',
          ),
          edited: current,
        );
      },
    );

    test(
      'active and parked copies with the same name and value stay distinct',
      () {
        const parked = ParkedParamEntity(
          key: 'item',
          value: 'a b',
          rowIndex: 1,
        );
        final source = request.copyWith(
          url: 'https://gallery.invalid/?item=a+b&last',
          disabledParams: const [parked],
        );
        final disabled = deleteRequestParam(source, 1)!;
        expect(disabled.config.url, source.url);
        expect(disabled.config.disabledParams, isEmpty);
        _checkUndo(disabled, source);

        final active = deleteRequestParam(source, 0)!;
        expect(active.config.url, 'https://gallery.invalid/?last');
        expect(active.config.disabledParams, [parked.copyWith(rowIndex: 0)]);
        _checkUndo(active, source);
      },
    );

    test('tied, unsorted and clamped parked anchors round-trip exactly', () {
      final source = request.copyWith(
        url: 'https://gallery.invalid/?a=1&b=2&c&x=3',
        disabledParams: const [
          ParkedParamEntity(key: 'end', value: 'last', rowIndex: 99),
          ParkedParamEntity(key: 'x', value: '3', rowIndex: 1),
          ParkedParamEntity(key: 'y', value: '4', rowIndex: 1),
          ParkedParamEntity(key: 'x', value: '3', rowIndex: 2),
          ParkedParamEntity(key: 'a', value: '1', rowIndex: 0),
        ],
      );
      final rows = _rows(source);
      for (var index = 0; index < rows.length; index++) {
        final deletion = deleteRequestParam(source, index)!;
        expect(_rows(deletion.config), [...rows]..removeAt(index));
        _checkUndo(deletion, source);
      }
    });

    test('restoring a disabled row preserves later edits and parked rows', () {
      const parked = ParkedParamEntity(key: 'tag', value: 'two', rowIndex: 1);
      final source = request.copyWith(
        url: 'https://gallery.invalid/?a=1&b=2',
        disabledParams: const [parked],
      );
      final deletion = deleteRequestParam(source, 1)!;
      const first = ParkedParamEntity(key: 'first', value: 'new', rowIndex: 0);
      final current = deletion.config.copyWith(
        url: 'https://other.invalid/path?a=%2f&b=two+words#later',
        disabledParams: const [first],
      );
      _checkUndo(
        deletion,
        current.copyWith(disabledParams: [first, parked.copyWith(rowIndex: 2)]),
        edited: current,
      );
    });

    test('a later clamped anchor stays intact when inserting a live row', () {
      final source = request.copyWith(url: 'https://gallery.invalid/?a&flag&z');
      final deletion = deleteRequestParam(source, 1)!;
      final current = deletion.config.copyWith(
        disabledParams: const [
          ParkedParamEntity(key: 'end', value: 'tail', rowIndex: 99),
        ],
      );
      _checkUndo(deletion, current.copyWith(url: source.url), edited: current);
    });

    test(
      'equivalent manual restoration or native URL undo is already complete',
      () {
        final source = request.copyWith(
          url: 'https://gallery.invalid/?q=a+b&q=a+b',
        );
        final deletion = deleteRequestParam(source, 0)!;
        final manual = deletion.config.copyWith(
          url: 'https://gallery.invalid/?q=a+b&q=a%20b#manual',
        );
        expect(deletion.undo.restore(manual), same(manual));
        expect(deletion.undo.restore(source), same(source));
      },
    );

    test('keeps edits to an identical sibling and restores just one copy', () {
      final source = request.copyWith(
        url: 'https://gallery.invalid/?tag=a&tag=a',
      );
      final deletion = deleteRequestParam(source, 0)!;
      final current = deletion.config.copyWith(
        url: 'https://gallery.invalid/?tag=b',
      );
      _checkUndo(
        deletion,
        current.copyWith(url: 'https://gallery.invalid/?tag=a&tag=b'),
        edited: current,
      );
    });

    test('a later distinct value for a query key is a sibling', () {
      final source = request.copyWith(
        url: 'https://gallery.invalid/?a=1&tag=a&b=2',
      );
      final deletion = deleteRequestParam(source, 1)!;
      final current = deletion.config.copyWith(
        url: 'https://gallery.invalid/?a=1&b=2&tag=b',
      );
      _checkUndo(
        deletion,
        current.copyWith(url: 'https://gallery.invalid/?a=1&tag=a&b=2&tag=b'),
        edited: current,
      );
    });

    test('editing one of two identical neighbors does not move the gap', () {
      final source = request.copyWith(
        url: 'https://gallery.invalid/?a=1&flag&tag=a&tag=a',
      );
      final deletion = deleteRequestParam(source, 1)!;
      final current = deletion.config.copyWith(
        url: 'https://gallery.invalid/?new&a=2&tag=b&tag=a',
      );
      _checkUndo(
        deletion,
        current.copyWith(
          url: 'https://gallery.invalid/?new&a=2&flag&tag=b&tag=a',
        ),
        edited: current,
      );
    });

    test('a key decoded to empty cannot offset a later visible row', () {
      final source = request.copyWith(
        url: 'https://gallery.invalid/?%EF%BB%BF=skip&first=1&flag&last',
      );
      final deletion = deleteRequestParam(
        source,
        source.params.indexWhere((p) => p.key == 'flag'),
      )!;
      expect(
        deletion.config.url,
        'https://gallery.invalid/?%EF%BB%BF=skip&first=1&last',
      );
      _checkUndo(deletion, source);
    });

    test('invalid indices cannot remove other data', () {
      expect(deleteRequestParam(request, -1), isNull);
      expect(deleteRequestParam(request, request.params.length), isNull);
      expect(
        deleteRequestParam(
          request.copyWith(url: 'https://gallery.invalid/#?k=1'),
          0,
        ),
        isNull,
      );
    });
  });

  group('deleteRequestHeader', () {
    test('restores just one ordered entry and its exact enabled state', () {
      for (final key in request.headers.keys) {
        final deletion = deleteRequestHeader(request, key)!;
        expect(deletion.config.headers, isNot(contains(key)));
        expect(deletion.config.disabledHeaderKeys, isNot(contains(key)));
        _checkUndo(deletion, request);
      }
    });

    test(
      'keeps later values, masks, URL and body on insertion between neighbors',
      () {
        final deletion = deleteRequestHeader(request, 'X-Note')!;
        final current = deletion.config.copyWith(
          url: 'https://other.invalid/path?q=a+b#frag',
          headers: {
            'Prefix': 'x',
            'First': 'updated',
            'Last': 'later',
            'End': '',
          },
          disabledHeaderKeys: {'First', 'End'},
          body: 'changed',
        );
        _checkUndo(
          deletion,
          current.copyWith(
            headers: {
              'Prefix': 'x',
              'First': 'updated',
              'X-Note': 'example',
              'Last': 'later',
              'End': '',
            },
            disabledHeaderKeys: {'First', 'X-Note', 'End'},
          ),
          edited: current,
        );
      },
    );

    test(
      'a recreated header always wins, regardless of case or enabled state',
      () {
        final deletion = deleteRequestHeader(request, 'X-Note')!;
        for (final key in ['X-Note', 'x-note', 'X-NOTE']) {
          final current = deletion.config.copyWith(
            headers: {...deletion.config.headers, key: 'later'},
            disabledHeaderKeys: {if (key == 'X-NOTE') key},
          );
          expect(deletion.undo.restore(current), same(current));
        }
      },
    );

    test('an existing case variant is distinct from a recreated header', () {
      final source = request.copyWith(
        headers: {'X-Note': 'first', 'x-note': 'other'},
        disabledHeaderKeys: {'X-Note'},
      );
      for (final key in source.headers.keys) {
        final deletion = deleteRequestHeader(source, key)!;
        _checkUndo(deletion, source);
        final alias = deletion.config.headers.keys.single;
        final changed = deletion.config.copyWith(headers: {alias: 'changed'});
        expect(deletion.undo.restore(changed), same(changed));
        final toggled = deletion.config.copyWith(
          disabledHeaderKeys: {
            if (!deletion.config.disabledHeaderKeys.contains(alias)) alias,
          },
        );
        expect(deletion.undo.restore(toggled), same(toggled));
      }
    });

    test('an existing nameless header can be removed and restored', () {
      final source = request.copyWith(
        headers: {'First': '1', '': 'imported', 'Last': '2'},
        disabledHeaderKeys: {'', 'Last'},
      );
      final deletion = deleteRequestHeader(source, '');
      expect(deletion, isNotNull);
      expect(deletion!.config.headers, {'First': '1', 'Last': '2'});
      expect(deletion.config.disabledHeaderKeys, {'Last'});
      _checkUndo(deletion, source);
      expect(deleteRequestHeader(deletion.config, ''), isNull);
      final next = deletion.config.copyWith(
        headers: {...deletion.config.headers, '': 'newer'},
      );
      expect(deletion.undo.restore(next), same(next));
    });

    test('deletion uses exact spelling even while typing spaces', () {
      final source = request.copyWith(
        headers: {'X-Note': 'first', ' X-Note ': 'last'},
        disabledHeaderKeys: {' X-Note '},
      );
      final deletion = deleteRequestHeader(source, ' X-Note ')!;
      expect(deletion.config.enabledHeaders, {'X-Note': 'first'});
      _checkUndo(deletion, source);
      expect(deleteRequestHeader(source, 'x-note'), isNull);
      expect(deleteRequestHeader(source, ''), isNull);
    });
  });
}
