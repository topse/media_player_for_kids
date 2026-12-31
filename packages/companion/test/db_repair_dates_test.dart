// The date rule cleanup of repairDatabase, against a real (SQLite-backed)
// LocalDartCouchDb.

import 'dart:io';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared/shared.dart';

import 'package:media_player_for_kids_companion/db_repair.dart';

void main() {
  setUpAll(initializeMappers);

  late Directory tmp;
  late LocalDartCouchServer server;
  late DartCouchDb db;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('companion_repair_test_');
    server = LocalDartCouchServer(tmp);
    db =
        await server.db('repair_test') ??
        await server.createDatabase('repair_test');
  });

  tearDown(() async {
    await server.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  final now = DateTime.now();
  final past = now.subtract(const Duration(days: 30)).toIso8601String();
  final future = now.add(const Duration(days: 30)).toIso8601String();

  Future<MediaBase> repaired({String? from, String? to}) async {
    await db.put(
      MediaFolder(
        id: 'folder',
        sortHint: 0,
        name: 'Weihnachten',
        showItemNumbering: false,
        fromDateTime: from,
        toDateTime: to,
      ),
    );
    await repairDatabase(db);
    return await db.get('folder') as MediaBase;
  }

  test('a passed "from" is removed, a future "to" stays', () async {
    final folder = await repaired(from: past, to: future);
    expect(folder.fromDateTime, isNull);
    expect(folder.toDateTime, future);
  });

  test('a passed "to" stays, it keeps the content hidden', () async {
    final folder = await repaired(from: past, to: past);
    expect(folder.fromDateTime, isNull);
    expect(folder.toDateTime, past);
  });

  test('a future "from" stays', () async {
    final folder = await repaired(from: future);
    expect(folder.fromDateTime, future);
  });
}
