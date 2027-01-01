// Native transfer decisions are independent of disk scheduling. Echo each
// submitted payload to inspect it without copying the graph to another owner.
@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/storage/collection_transfer.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';

Future<Object?> _echo(Object? value) async => value;

void main() {
  const a = CollectionNodeEntity(id: 'a', name: 'A');
  const b = CollectionNodeEntity(id: 'b', name: 'B');

  test('one request edit sends only its root plus unchanged ids', () async {
    final transfer = CollectionTransfer();
    final source = CollectionsTreeHelper.sort([
      for (var i = 0; i < 128; i++)
        CollectionNodeEntity(
          id: 'folder-$i',
          name: 'Folder $i',
          children: [
            for (var j = 0; j < 32; j++)
              CollectionNodeEntity(
                id: 'node-$i-$j',
                name: 'Request $j',
                isFolder: false,
                config: HttpRequestConfigEntity(id: 'config-$i-$j'),
              ),
          ],
        ),
    ]);
    await transfer.read(Future.syncValue(source));
    final leaf = source.last.children.last;
    final changed = CollectionsTreeHelper.sort(
      CollectionsTreeHelper.updateConfigInTree(
        source,
        leaf.id,
        leaf.config!.copyWith(body: 'updated'),
      ),
    );
    final sent = (await transfer.save(changed, _echo))! as CollectionRootDelta;
    expect(sent.changed.single, same(changed.last));
    expect(sent.retained, source.take(127).map((r) => r.id));
    final unchanged =
        (await transfer.save(changed, _echo))! as CollectionRootDelta;
    expect(unchanged.changed, isEmpty);
    expect(unchanged.retained, hasLength(128));

    // A different workspace with reused ids has no matching object identity.
    final replacement = [for (final r in source) r.copyWith(name: 'Other')];
    expect(await transfer.save(replacement, _echo), same(replacement));
    expect(await transfer.save(changed, _echo), same(changed));
    await transfer.save(<CollectionNodeEntity>[], _echo);
    expect(await transfer.save(changed, _echo), same(changed));
  });

  test('unconfirmed saves do not defer or shorten the next command', () async {
    final transfer = CollectionTransfer();
    const first = [a, b];
    final next = [a, b.copyWith(name: 'New')];
    await transfer.save(first, _echo);
    final pending = Completer<Object?>();
    final saving = transfer.save(next, (_) => pending.future);
    Object? sent;
    final queued = transfer.save(first, (payload) async => sent = payload);
    expect(sent, same(first));
    pending.complete();
    await Future.wait([saving, queued]);
    final again = (await transfer.save(first, _echo))! as CollectionRootDelta;
    expect(again.retained, ['a', 'b']);
  });

  test('late reads and late receipts cannot seed a stale baseline', () async {
    final transfer = CollectionTransfer();
    const first = [a, b];
    final read = Completer<Object?>();
    final loading = transfer.read(read.future);
    final replacement = [a.copyWith(name: 'New')];
    await transfer.save(replacement, _echo);
    read.complete(first);
    await loading;
    expect(await transfer.save(first, _echo), same(first));
    final pending = Completer<Object?>();
    final saving = transfer.save(first, (_) => pending.future);
    transfer.invalidate();
    pending.complete();
    await saving;
    expect(await transfer.save(first, _echo), same(first));
  });

  test('duplicates and failed transfers require a full retry', () async {
    final transfer = CollectionTransfer();
    const roots = [a, b];
    final duplicate = [a, a.copyWith(name: 'Duplicate'), b];
    await transfer.save(roots, _echo);
    expect(await transfer.save(duplicate, _echo), same(duplicate));
    expect(await transfer.save(roots, _echo), same(roots));
    await expectLater(
      transfer.save(
        roots,
        (_) async => throw const PersistenceFailure('failed'),
      ),
      throwsA(isA<PersistenceFailure>()),
    );
    expect(await transfer.save(roots, _echo), same(roots));
    await transfer.read(Future.syncValue(duplicate));
    expect(await transfer.save(roots, _echo), same(roots));
  });
}
