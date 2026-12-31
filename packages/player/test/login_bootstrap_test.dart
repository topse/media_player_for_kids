import 'dart:async';

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:player/device_profile_gate.dart';
import 'package:player/login_bootstrap.dart';
import 'package:player/play_position_service.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestDbs dbs;
  late FlakyStats stats;

  setUp(() {
    stats = registerBasics();
    dbs = TestDbs();
  });

  tearDown(() async {
    if (di.isRegistered<DocStore>()) di<DocStore>().dispose();
    await di.reset();
    await dbs.dispose();
  });

  test('a second run with the same database keeps the services', () async {
    final db = await dbs.open('one');
    await bootstrapLogin(() async => db);
    final store = di<DocStore>();
    final positions = di<PlayPositionService>();

    await bootstrapLogin(() async => db);

    expect(di<DocStore>(), same(store));
    expect(di<PlayPositionService>(), same(positions));
    expect(stats.initialised, 1);
  });

  test('another database replaces the services', () async {
    await bootstrapLogin(() => dbs.open('one'));
    final store = di<DocStore>();
    final positions = di<PlayPositionService>();

    final other = await dbs.open('two');
    await bootstrapLogin(() async => other);

    expect(di<DartCouchDb>(), same(other));
    expect(di<DocStore>(), isNot(same(store)));
    expect(di<PlayPositionService>(), isNot(same(positions)));
    expect(stats.initialised, 2);
  });

  test('a retry after a failed run initialises both services', () async {
    final db = await dbs.open('one');
    stats.failures = 1;
    await expectLater(bootstrapLogin(() async => db), throwsStateError);
    expect(di.isRegistered<PlayPositionService>(), isFalse);

    await bootstrapLogin(() async => db);

    expect(di.isRegistered<PlayPositionService>(), isTrue);
    expect(stats.initialised, 1);
  });

  test('overlapping runs register once', () async {
    final db = await dbs.open('one');
    await Future.wait([
      bootstrapLogin(() async => db),
      bootstrapLogin(() async => db),
    ]);
    expect(stats.initialised, 1);
  });

  test('a login during a running start replaces those services', () async {
    final first = await dbs.open('one');
    final docs = FakeDocDb()..gate = Completer<void>();
    di.registerSingleton<DartCouchDb>(first);
    di.registerSingleton<DocStore>(DocStore(docs));
    final other = await dbs.open('two');

    final starting = initDeviceServices('uuid-1');
    final login = bootstrapLogin(() async => other);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    docs.gate!.complete();
    await Future.wait([starting, login]);

    di<PlayPositionService>().saveDone('item', title: 'Item');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await other.get(PlayPosition.docIdFor('uuid-1')), isNotNull);
    expect(docs.puts, 0);
  });

  test('no database throws and leaves nothing registered', () async {
    await bootstrapLogin(() => dbs.open('one'));

    await expectLater(bootstrapLogin(() async => null), throwsStateError);

    expect(di.isRegistered<DartCouchDb>(), isFalse);
    expect(di.isRegistered<DocStore>(), isFalse);
    expect(di.isRegistered<PlayPositionService>(), isFalse);
  });
}
