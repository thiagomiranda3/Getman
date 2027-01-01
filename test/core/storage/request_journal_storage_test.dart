// Same FIFO scenario in a temporary native worker and in browser-test Hive.
import 'dart:io' show Directory;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/tabs/data/repositories/request_journal_impl.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';

void main() {
  test(
    'a checkpoint queued before Clear survives at the journal cap',
    () async {
      String? path;
      if (!kIsWeb) {
        final directory = await Directory.systemTemp.createTemp(
          'getman_journal',
        );
        addTearDown(() => directory.delete(recursive: true));
        path = '${directory.path}/settings.hive';
      }
      var owner = await openStorageConnection(path);
      addTearDown(() => owner.close());
      var journal = BackgroundRequestJournal(owner);
      const config = HttpRequestConfigEntity(id: 'a', url: 'https://a.invalid');
      for (var i = 0; i < maxRequestRevisions; i++) {
        await journal.checkpoint(config, name: 'Entry $i');
      }
      final shown = await journal.revisionSnapshot(config.id);
      expect(shown.items.length, maxRequestRevisions);
      final pending = journal.checkpoint(config, name: 'Later');
      final clear = journal.clearRevisions(shown.receipt);
      await pending;
      expect(await clear, isFalse);
      final after = await journal.revisions(config.id);
      expect(after.length, maxRequestRevisions);
      expect(after.first.name, 'Later');

      final current = await journal.revisionSnapshot(config.id);
      expect(current.receipt, isNot(shown.receipt));
      await owner.close();
      owner = await openStorageConnection(path);
      journal = BackgroundRequestJournal(owner);
      final reopened = await journal.revisionSnapshot(config.id);
      expect(reopened.items, current.items);
      expect(reopened.receipt, isNot(current.receipt));
      expect(await journal.clearRevisions(current.receipt), isFalse);

      // Reading twice and changing a different request keep approval valid.
      final other = config.withId('b');
      await journal.checkpoint(other, name: 'Unrelated');
      final again = await journal.revisionSnapshot(config.id);
      expect(again.receipt, reopened.receipt);
      expect(await journal.clearRevisions(reopened.receipt), isTrue);
      expect(await journal.revisions(config.id), isEmpty);
      expect((await journal.revisions(other.id)).single.name, 'Unrelated');
      expect(await journal.clearRevisions(reopened.receipt), isFalse);
    },
  );
}
