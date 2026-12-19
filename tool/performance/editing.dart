// AOT microbenchmark for synchronous editor operations on synthetic inputs.
// Compare medians in fresh processes, never assert wall time in unit tests.
import 'dart:convert';
import 'dart:io';

import 'package:getman/core/utils/fuzzy_matcher.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';

void main() {
  const folders = 200;
  const leaves = 250;
  final inputs = <CollectionNodeEntity>[
    for (var f = 0; f < folders; f++)
      CollectionNodeEntity(
        id: 'folder-$f',
        name: 'Folder $f',
        children: [
          for (var i = 0; i < leaves; i++)
            CollectionNodeEntity(
              id: '$f-$i',
              name: 'Request $f/$i',
              isFolder: false,
            ),
        ],
      ),
  ];
  var tree = CollectionsTreeHelper.sort(inputs);
  final template = '{"value":"{{host}}"}\n' * 4096;
  final index = FuzzyIndex(
    inputs.expand((f) => f.children),
    (item) => item.name,
  );
  final samples = <String, List<int>>{};
  void measure(String name, bool Function() run) {
    final watch = Stopwatch()..start();
    if (!run()) throw StateError(name);
    watch.stop();
    (samples[name] ??= []).add(watch.elapsedMicroseconds);
  }

  for (var i = 0; i < 21; i++) {
    measure('edit_us', () {
      tree = CollectionsTreeHelper.sort(
        CollectionsTreeHelper.renameInTree(tree, '99-249', 'A$i'),
      );
      return tree.firstWhere((f) => f.id == 'folder-99').children.first.name ==
          'A$i';
    });
    measure('rename_us', () {
      final result = renameToken(template, 'host', 'domain');
      return result.length == template.length + 2 * 4096;
    });
    measure('rank_us', () => index.search('req').length == folders * leaves);
  }
  stdout.writeln(jsonEncode(samples));
}
