// What HearingStatsService keeps when the play log changes underneath it
// while the kid is listening.

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'support.dart';

final _id = PlayLog.docIdFor('uuid-1');

final _yesterday = DateTime.now()
    .subtract(const Duration(days: 1))
    .toIso8601String()
    .substring(0, 19);

PlayLogItem _heardYesterday(String title) => PlayLogItem(
  title: title,
  events: [
    PlayLogEvent(
      startedAt: _yesterday,
      durationMs: 1800000,
      playCountFraction: 0.5,
    ),
  ],
);

PlayLog _log(Map<String, PlayLogItem> items) =>
    PlayLog(id: _id, deviceId: 'uuid-1', items: items);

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
    docs.docs[_id] = _log({
      'item': _heardYesterday('Item'),
      'other': _heardYesterday('Other'),
    }).copyWith(rev: '1-x');
    await stats.init('uuid-1');
  });

  tearDown(() async {
    stats.dispose();
    di<DocStore>().dispose();
    await di.reset();
    await dbs.dispose();
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  void start() => stats.recordPlayStart(
    'item',
    totalItemDurationMs: 3600000,
    itemTitle: 'Item',
  );

  /// Plays the running segment up to [toSeconds].
  void listen(int toSeconds, {int fromSeconds = 0}) {
    for (var s = fromSeconds + 1; s <= toSeconds; s++) {
      stats.onPositionUpdate(Duration(seconds: s), 0, true);
    }
  }

  Future<void> persist() async {
    stats.persistActiveSession();
    await settle();
  }

  Future<void> change(PlayLog? doc) async {
    docs.changeExternally(_id, doc);
    await settle();
  }

  List<int> durations(String itemId) => [
    for (final e in stats.statsFor(itemId)?.playEvents ?? const <PlayEvent>[])
      e.durationMs,
  ];

  List<int> stored(String itemId) => [
    for (final e
        in (docs.docs[_id] as PlayLog?)?.items[itemId]?.events ??
            const <PlayLogEvent>[])
      e.durationMs,
  ];

  test('the unwritten running event survives, older events stay', () async {
    start();
    listen(600);

    // The companion purged 'other'.
    await change(_log({'item': _heardYesterday('Item')}));

    expect(durations('item'), [1800000, 600000]);
    expect(stats.statsFor('other'), isNull);
    await persist();
    expect(stored('item'), [1800000, 600000]);
    expect(stored('other'), isEmpty);
  });

  test('the running event goes on counting after the change', () async {
    start();
    listen(60);
    await change(_log({'item': _heardYesterday('Item')}));
    listen(90, fromSeconds: 60);
    await persist();

    expect(stored('item'), [1800000, 90000]);
  });

  test('a finished segment that is not written yet survives', () async {
    start();
    listen(20);
    stats.recordSeek('item');
    listen(30);

    await change(_log({'item': _heardYesterday('Item')}));

    expect(durations('item'), [1800000, 20000, 30000]);
  });

  test('a stopped session whose write was refused survives', () async {
    docs.refusePuts = true;
    start();
    listen(20);
    await stats.recordPlayStop('item');
    await settle();
    docs.refusePuts = false;

    await change(_log({'item': _heardYesterday('Item')}));

    expect(durations('item'), [1800000, 20000]);
    await persist();
    expect(stored('item'), [1800000, 20000]);
  });

  test('a document holding the written events gives no duplicates', () async {
    start();
    listen(20);
    stats.recordSeek('item');
    listen(30);
    await persist();
    final written = docs.docs[_id] as PlayLog;
    listen(40, fromSeconds: 30);

    await change(written);

    expect(durations('item'), [1800000, 20000, 40000]);
  });

  test('a wiped document keeps only what is being heard', () async {
    start();
    listen(20);
    await persist();

    await change(null);

    expect(durations('item'), [20000]);
    expect(stats.statsFor('other'), isNull);
  });

  test('deleting the played item keeps only what is being heard', () async {
    start();
    listen(20);
    await persist();

    await change(_log({'other': _heardYesterday('Other')}));

    expect(durations('item'), [20000]);
    expect(durations('other'), [1800000]);
  });

  test('a purge of a written session is honoured', () async {
    start();
    listen(20);
    await stats.recordPlayStop('item');
    await settle();

    await change(_log({'other': _heardYesterday('Other')}));

    expect(stats.statsFor('item'), isNull);
  });

  test('a discarded segment does not come back', () async {
    start();
    listen(5);
    await persist();
    final written = docs.docs[_id] as PlayLog;
    stats.recordSeek('item');
    listen(5);

    await change(written);

    expect(durations('item'), [1800000, 5000]);
  });
}
