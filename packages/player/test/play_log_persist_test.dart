import 'dart:async';

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestDbs dbs;
  late FlakyStats stats;
  late FakeDocDb docs;

  setUp(() async {
    stats = registerBasics();
    dbs = TestDbs();
    docs = FakeDocDb();
    di.registerSingleton<DartCouchDb>(await dbs.open('one'));
    di.registerSingleton<DocStore>(DocStore(docs));
  });

  tearDown(() async {
    di<DocStore>().dispose();
    await di.reset();
    await dbs.dispose();
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  void listen(int millis) {
    for (var ms = 1000; ms <= millis; ms += 1000) {
      stats.onPositionUpdate(Duration(milliseconds: ms), 0, true);
    }
  }

  test('a refused write raises no uncaught error and stays dirty', () async {
    final uncaught = <Object>[];
    await runZonedGuarded(() async {
      await stats.init('uuid-1');
      docs.refusePuts = true;
      stats.recordPlayStart(
        'item',
        totalItemDurationMs: 60000,
        itemTitle: 'Item',
      );
      listen(20000);

      stats.persistActiveSession();
      await settle();
      final attempts = docs.puts;
      expect(attempts, greaterThan(0));

      // Nothing was heard since: only a state still dirty is written again.
      stats.persistActiveSession();
      await settle();
      expect(docs.puts, greaterThan(attempts));

      await stats.recordPlayStop('item');
      await settle();
    }, (error, _) => uncaught.add(error));

    expect(uncaught, isEmpty);
    expect(stats.statsFor('item')!.playEvents, hasLength(1));
  });

  test('a write given up after the stop is tried again', () async {
    await stats.init('uuid-1');
    docs.refusePuts = true;
    stats.recordPlayStart(
      'item',
      totalItemDurationMs: 60000,
      itemTitle: 'Item',
    );
    listen(20000);
    await stats.recordPlayStop('item');
    await settle();

    docs.refusePuts = false;
    stats.persistActiveSession();
    await settle();

    final log = docs.docs[PlayLog.docIdFor('uuid-1')] as PlayLog?;
    expect(log?.items['item']?.events.single.durationMs, 20000);
  });

  test('recordPlayCompletion returns normally when the write fails', () async {
    await stats.init('uuid-1');
    docs.refusePuts = true;
    stats.recordPlayStart(
      'item',
      totalItemDurationMs: 2000,
      itemTitle: 'Item',
    );
    listen(2000);

    await expectLater(stats.recordPlayCompletion('item'), completes);
  });

  test('init goes on when the pruned play log cannot be written', () async {
    final id = PlayLog.docIdFor('uuid-1');
    docs.docs[id] = PlayLog(
      id: id,
      deviceId: 'uuid-1',
      rev: '1-x',
      items: {
        'item': PlayLogItem(
          title: 'Item',
          events: [
            PlayLogEvent(
              startedAt: '2020-01-01T10:00:00',
              durationMs: 1000,
              playCountFraction: 1,
            ),
          ],
        ),
      },
    );
    docs.refusedIds.add(id);

    await expectLater(stats.init('uuid-1'), completes);
  });

  group('archiving', () {
    final id = PlayLog.docIdFor('uuid-1');
    final archiveId = PlayLogArchive.docIdFor('uuid-1');
    final old = PlayLogEvent(
      startedAt: '2020-01-01T10:00:00',
      durationMs: 1000,
      playCountFraction: 1,
    );

    setUp(() {
      docs.docs[id] = PlayLog(
        id: id,
        deviceId: 'uuid-1',
        rev: '1-x',
        items: {
          'item': PlayLogItem(title: 'Item', events: [old]),
        },
      );
    });

    /// A new app start on the same database.
    Future<void> restart() async {
      di<DocStore>().dispose();
      await di.unregister<DocStore>();
      di.registerSingleton<DocStore>(DocStore(docs));
      await stats.init('uuid-1');
      await settle();
    }

    Future<void> expectKeptThenArchivedOnce() async {
      await settle();
      expect(stats.statsFor('item')!.playEvents, hasLength(1));
      expect((docs.docs[id] as PlayLog).items['item']!.events, hasLength(1));

      docs.refusedIds.clear();
      docs.unreadableIds.clear();
      await restart();
      await restart();

      final archive = docs.docs[archiveId] as PlayLogArchive;
      expect(archive.items['item']!.totalPlayCount, 1);
      expect((docs.docs[id] as PlayLog).items, isEmpty);
    }

    test('a refused archive write loses nothing', () async {
      docs.refusedIds.add(archiveId);
      await expectLater(stats.init('uuid-1'), completes);
      await expectKeptThenArchivedOnce();
    });

    test('an unreadable archive loses nothing', () async {
      docs.unreadableIds.add(archiveId);
      await expectLater(stats.init('uuid-1'), completes);
      await expectKeptThenArchivedOnce();
    });

    test('kept events are written back with later changes', () async {
      docs.refusedIds.add(archiveId);
      await stats.init('uuid-1');
      stats.recordPlayStart(
        'item',
        totalItemDurationMs: 2000,
        itemTitle: 'Item',
      );
      await stats.recordPlayCompletion('item');

      expect((docs.docs[id] as PlayLog).items['item']!.events, hasLength(2));
    });
  });
}
