// How HearingStatsService follows the `holiday-calendar` document, against a
// real (SQLite-backed) LocalDartCouchDb — no server or Docker needed.

import 'dart:io';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter_test/flutter_test.dart';
import 'package:player/hearing_stats_service.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

const _easter = HolidayEntry(
  name: 'Ostern',
  start: '2026-04-06',
  end: '2026-04-07',
);
const _may = HolidayEntry(name: 'Mai', start: '2026-05-01', end: '2026-05-01');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeMappers);

  late Directory tmp;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late HearingStatsService service;
  var notifications = 0;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('player_calendar_test_');
    server = LocalDartCouchServer(tmp);
    db =
        await server.db('calendar_test') ??
        await server.createDatabase('calendar_test');
    di.registerSingleton<DartCouchDb>(db);
    di.registerSingleton<DocStore>(DocStore(CouchDocDb(db)));
    service = HearingStatsService();
    notifications = 0;
  });

  tearDown(() async {
    service.dispose();
    di<DocStore>().dispose();
    await di.reset();
    await server.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// The service notifies after the next frame, and nothing schedules one here.
  void pumpFrame() {
    binding.handleBeginFrame(null);
    binding.handleDrawFrame();
  }

  /// Gives the document stream (debounced) time to deliver.
  Future<void> settle() async {
    await Future<void>.delayed(const Duration(seconds: 1));
    pumpFrame();
  }

  Future<HolidayCalendar> put(List<HolidayEntry> entries) async {
    final current = await db.get(HolidayCalendar.docId) as HolidayCalendar?;
    return await db.put(
      HolidayCalendar(
        id: HolidayCalendar.docId,
        rev: current?.rev,
        entries: entries,
      ),
    ) as HolidayCalendar;
  }

  List<HolidayEntry>? known() => service.evaluator.holidayCalendar?.entries;

  Future<void> start() async {
    await service.init('device');
    await settle();
    service.addListener(() => notifications++);
  }

  test('loads an existing calendar on init', () async {
    await put([_easter]);
    await start();
    expect(known(), [_easter]);
  });

  test('follows creation, change and deletion', () async {
    await start();
    expect(known(), isNull);

    await put([_easter]);
    await settle();
    expect(known(), [_easter]);
    expect(notifications, 1);

    final changed = await put([_easter, _may]);
    await settle();
    expect(known(), [_easter, _may]);
    expect(notifications, 2);

    await db.remove(HolidayCalendar.docId, changed.rev!);
    await settle();
    expect(known(), isNull);
    expect(notifications, 3);
  });

  test('does not notify for a new revision with the same entries', () async {
    await put([_easter]);
    await start();

    await put([_easter]);
    await settle();
    expect(known(), [_easter]);
    expect(notifications, 0);
  });
}
