import 'dart:async';

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:player/allowance_enforcer.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'support.dart';

/// A database whose reads of the rules fail.
class _UnreadableDb implements DartCouchDb {
  final errors = StreamController<CouchDocumentBase?>();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #get) {
      return Future<CouchDocumentBase?>.error(StateError('unreadable'));
    }
    if (invocation.memberName == #useDoc) return errors.stream;
    return super.noSuchMethod(invocation);
  }
}

/// A database that reads nothing and whose rule stream is controlled.
class _StreamDb implements DartCouchDb {
  final rules = StreamController<CouchDocumentBase?>();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #get) {
      return Future<CouchDocumentBase?>.value();
    }
    if (invocation.memberName == #useDoc) {
      return invocation.positionalArguments.first == GlobalConstraints.docId
          ? rules.stream
          : const Stream<CouchDocumentBase?>.empty();
    }
    return super.noSuchMethod(invocation);
  }
}

GlobalConstraints _limit(int minutes, {String? rev}) => GlobalConstraints(
  id: GlobalConstraints.docId,
  rev: rev,
  hearingConstraint: PlayDurationConstraint(
    maxMinutes: minutes,
    window: const TimeWindow(type: TimeWindowType.perDay),
  ),
);

// Longer than the 300 ms debounce of `useDoc`.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 900));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestDbs dbs;
  late FlakyStats stats;
  late DartCouchDb db;

  setUp(() async {
    stats = registerBasics();
    dbs = TestDbs();
    db = await dbs.open('one');
    di.registerSingleton<DartCouchDb>(db);
    di.registerSingleton<DocStore>(DocStore(FakeDocDb()));
  });

  tearDown(() async {
    stats.dispose();
    di<DocStore>().dispose();
    await di.reset();
    await dbs.dispose();
  });

  group('running playback', () {
    late AllowanceEnforcer enforcer;
    late int evaluations;
    late int closed;
    late bool playing;

    setUp(() async {
      await stats.init('uuid-1');
      evaluations = 0;
      closed = 0;
      playing = true;
      stats.recordPlayStart(
        'item',
        totalItemDurationMs: 3600000,
        itemTitle: 'Item',
      );
      for (var ms = 1000; ms <= 120000; ms += 1000) {
        stats.onPositionUpdate(Duration(milliseconds: ms), 0, true);
      }
      await _settle();
      enforcer = AllowanceEnforcer(
        stats: stats,
        remainingAllowanceMs: () {
          evaluations++;
          return stats.evaluator.effectiveRemainingAllowance(
            item: MediaItem(
              id: 'item',
              name: 'Item',
              media: const [],
              sortHint: 1,
              repeat: false,
              shuffle: false,
              showTrackCoverRatherThanItemCover: false,
              isAudioBook: false,
              isNew: false,
            ),
            allDocuments: const {},
            statsLookup: stats.statsFor,
            globalConstraint: stats.globalConstraint,
            globalStats: stats.globalStats(),
          );
        },
        isPlaying: () => playing,
        mayFinish: () => false,
        closePlayer: () {
          closed++;
          stats.recordPlayStop('item');
        },
        stopAudio: () => playing = false,
      );
    });

    tearDown(() => enforcer.dispose());

    test('a rule added during playback stops it, once', () async {
      enforcer.schedule();
      expect(closed, 0);
      // Make the 2 minutes heard so far part of the stats.
      stats.persistActiveSession();
      await _settle();

      await db.put(_limit(1));
      await _settle();

      expect(closed, 1);
      // Playback started again after the close is stopped, not closed twice.
      playing = true;
      enforcer.schedule();
      expect(playing, isFalse);
      expect(closed, 1);
    });

    test('the periodic persist re-evaluates, the live tick does not', () async {
      final before = evaluations;

      (stats.liveTicker as dynamic).fire();
      await _settle();
      expect(evaluations, before);

      stats.onPersistTick();
      await _settle();
      expect(evaluations, greaterThan(before));
    });

    test('nothing is re-evaluated while paused or after dispose', () async {
      playing = false;
      stats.onPersistTick();
      await _settle();
      expect(evaluations, 0);

      playing = true;
      enforcer.dispose();
      await db.put(_limit(1));
      await _settle();
      expect(evaluations, 0);
    });
  });

  test('an unreadable global constraint fails init', () async {
    await di.unregister<DartCouchDb>();
    di.registerSingleton<DartCouchDb>(_UnreadableDb());

    await expectLater(stats.init('uuid-1'), throwsStateError);
  });

  test('an error of the rule stream keeps the last known rule', () async {
    final streamDb = _StreamDb();
    await di.unregister<DartCouchDb>();
    di.registerSingleton<DartCouchDb>(streamDb);
    final uncaught = <Object>[];

    await runZonedGuarded(() async {
      await stats.init('uuid-1');
      streamDb.rules.add(_limit(5));
      streamDb.rules.addError(StateError('unreadable'));
      await _settle();
    }, (error, _) => uncaught.add(error));

    expect(uncaught, isEmpty);
    expect(stats.globalConstraint, isNotNull);
  });

  test('a new init lets go of the old calendar subscription', () async {
    await stats.init('uuid-1');
    final other = await dbs.open('two');
    await di.unregister<DartCouchDb>();
    di.registerSingleton<DartCouchDb>(other);
    await stats.init('uuid-1');
    var notifications = 0;
    await _settle();
    stats.addListener(() => notifications++);

    await db.put(
      HolidayCalendar(
        id: HolidayCalendar.docId,
        entries: [HolidayEntry(
            name: 'Silvester',
            start: '2026-12-31',
            end: '2026-12-31',
          )],
      ),
    );
    await _settle();

    expect(notifications, 0);
  });
}
