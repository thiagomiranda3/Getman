// Count JSON values visited while projecting an already-filtered TREE.
// No thresholds depend on the machine or on frame timing.
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_filter.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:getman/l10n/l10n.dart';

class _ReadList extends ListBase<Object?> {
  new(this.source);
  final List<Object?> source;
  int reads = 0;

  @override
  int get length => source.length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  Object? operator [](int index) {
    reads++;
    return source[index];
  }

  @override
  void operator []=(int index, Object? value) =>
      throw UnsupportedError('read-only');
}

class _ReadMap extends MapBase<String, Object?> {
  new(this.source);
  final Map<String, Object?> source;
  int reads = 0;

  @override
  int get length => source.length;

  @override
  Object? operator [](Object? key) {
    reads++;
    return source[key];
  }

  @override
  Iterable<String> get keys => source.keys;

  @override
  void clear() => throw UnsupportedError('read-only');

  @override
  void operator []=(String key, Object? value) =>
      throw UnsupportedError('read-only');

  @override
  Object? remove(Object? key) => throw UnsupportedError('read-only');
}

void main() {
  testWidgets('a theme change reuses flattened data', (tester) async {
    final data = _ReadList(List.generate(2000, (index) => index));
    Widget app(Brightness brightness) => MaterialApp(
      theme: brutalistTheme(brightness),
      themeAnimationDuration: Duration.zero,
      home: Scaffold(body: JsonTreeView(data: data)),
    );
    await tester.pumpWidget(app(Brightness.light));
    expect(data.reads, greaterThanOrEqualTo(data.length));
    data.reads = 0;
    await tester.pumpWidget(app(Brightness.dark));
    await tester.pump();
    expect(data.reads, 0);
  });

  testWidgets('changing the language updates a cached depth marker', (
    tester,
  ) async {
    Widget app(String language) => MaterialApp(
      theme: brutalistTheme(Brightness.light),
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(
        body: JsonTreeView(
          data: {
            'root': {'key': 42},
          },
          maxDepth: 1,
        ),
      ),
    );
    await tester.pumpWidget(app('en'));
    expect(find.text(english.deepOne), findsOneWidget);
    await tester.pumpWidget(app('pt'));
    await tester.pump();
    expect(
      find.text(lookupAppLocalizations(const Locale('pt')).deepOne),
      findsOneWidget,
    );
  });

  test('wide filtered array reads only revealed values in source order', () {
    final source = <Object?>[for (var i = 0; i < 8000; i++) i, 'needle'];
    source[5] = {'hit': 'needle'};
    source[235] = 'needle';
    final filter = filterJsonTree(data: {'wide': source}, query: 'needle');
    final watched = _ReadList(source);
    final rows = flattenVisibleJsonTree(
      data: {'wide': watched},
      expanded: filter.ancestorPaths,
      filter: filter,
    );
    expect(rows.map((row) => row.label), [
      'wide',
      '[5]',
      'hit',
      '[235]',
      '[8000]',
    ]);
    expect(watched.reads, 3);
  });

  test('wide filtered object preserves irregular keys and source order', () {
    final source = <String, Object?>{
      'root': {'hit': 'needle'},
      'root.hit': 'needle',
      for (var i = 0; i < 5000; i++) 'key$i': i,
      '': 'needle',
      'odd "]': 'needle',
    };
    final filter = filterJsonTree(data: source, query: 'needle');
    final watched = _ReadMap(source);
    final rows = flattenVisibleJsonTree(
      data: watched,
      expanded: filter.ancestorPaths,
      filter: filter,
    );
    expect(rows.map((row) => row.label), [
      'root',
      'hit',
      'root.hit',
      '',
      'odd "]',
    ]);
    expect(watched.reads, 4);
  });

  test(
    'only canonical paths match and children of a matched branch stay visible',
    () {
      final source = <String, Object?>{
        'nested': {'leaf': 'needle'},
        'nested.leaf': 'different',
        'name[0]': {'a quote "': 'needle'},
        'array': [
          for (var i = 0; i < 100; i++)
            if (i == 95) {'inner': 'needle'} else i,
        ],
        'needle': [for (var i = 0; i < 35; i++) i],
        for (var i = 0; i < 90; i++) 'filler$i': i,
      };
      final filter = filterJsonTree(data: source, query: 'needle');
      final rows = flattenVisibleJsonTree(
        data: source,
        expanded: {...filter.ancestorPaths, r'$.needle'},
        filter: filter,
      );
      expect(rows.map((r) => r.label), [
        'nested',
        'leaf',
        'name[0]',
        'a quote "',
        'array',
        '[95]',
        'inner',
        'needle',
        for (var i = 0; i < 35; i++) '[$i]',
      ]);
    },
  );
}
