import 'dart:async';
import 'dart:io';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:player/hearing_stats_service.dart';
import 'package:shared/shared.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_it/watch_it.dart';

/// In-memory stand-in for the two getters the code under test uses.
class FakePrefs implements SharedPreferencesWithCache {
  final Map<String, Object> values = {};

  @override
  String? getString(String key) => values[key] as String?;

  @override
  int? getInt(String key) => values[key] as int?;

  @override
  bool? getBool(String key) => values[key] as bool?;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Fails the next [failures] calls of [init].
class FlakyStats extends HearingStatsService {
  int failures = 0;
  int initialised = 0;

  @override
  Future<void> init(String deviceUuid) async {
    if (failures > 0) {
      failures--;
      throw StateError('init failed');
    }
    await super.init(deviceUuid);
    initialised++;
  }
}

/// A [DocDb] in memory whose reads and writes can be made to fail.
class FakeDocDb implements DocDb {
  final Map<String, CouchDocumentBase> docs = {};
  int failingGets = 0;
  bool refusePuts = false;

  /// Documents whose writes are refused.
  final Set<String> refusedIds = {};

  /// Documents whose reads fail.
  final Set<String> unreadableIds = {};
  int puts = 0;
  final Map<String, StreamController<CouchDocumentBase?>> _watchers = {};

  /// Another writer (the companion) stores [doc], or deletes it when null.
  void changeExternally(String docId, CouchDocumentBase? doc) {
    if (doc == null) {
      docs.remove(docId);
    } else {
      docs[docId] = doc.copyWith(rev: '${++puts}-external');
    }
    _watchers[docId]?.add(docs[docId]);
  }

  /// While set, reads wait for it.
  Completer<void>? gate;

  @override
  Future<CouchDocumentBase?> get(String docId) async {
    await gate?.future;
    if (failingGets > 0) {
      failingGets--;
      throw StateError('read failed');
    }
    if (unreadableIds.contains(docId)) throw StateError('read failed');
    return docs[docId];
  }

  @override
  Future<CouchDocumentBase> put(CouchDocumentBase doc) async {
    puts++;
    if (refusePuts || refusedIds.contains(doc.id)) {
      // A verdict: the writer gives the write up at once, without retries.
      throw CouchDbException(CouchDbStatusCodes.forbidden, 'refused');
    }
    return docs[doc.id!] = doc.copyWith(rev: '$puts-x');
  }

  @override
  Stream<CouchDocumentBase?> watch(String docId) =>
      (_watchers[docId] ??= StreamController.broadcast()).stream;
}

/// Real local databases in a temporary directory.
class TestDbs {
  final Directory _dir = Directory.systemTemp.createTempSync('player_test_');
  late final LocalDartCouchServer server = LocalDartCouchServer(_dir);

  Future<DartCouchDb> open(String name) async =>
      await server.db(name) ?? await server.createDatabase(name);

  Future<void> dispose() async {
    await server.dispose();
    if (_dir.existsSync()) _dir.deleteSync(recursive: true);
  }
}

/// Registers prefs with a complete device profile and a [FlakyStats].
FlakyStats registerBasics() {
  initializeMappers();
  final prefs = FakePrefs()..values['device_uuid'] = 'uuid-1';
  di.registerSingleton<SharedPreferencesWithCache>(prefs);
  final stats = FlakyStats();
  di.registerSingleton<HearingStatsService>(stats);
  return stats;
}
