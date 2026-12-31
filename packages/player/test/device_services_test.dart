import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:player/device_profile_gate.dart';
import 'package:player/play_position_service.dart';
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

  test('a failed first load is repeated for both services', () async {
    docs.failingGets = 1;
    await expectLater(initDeviceServices('uuid-1'), throwsStateError);
    expect(di.isRegistered<PlayPositionService>(), isFalse);
    expect(stats.initialised, 0);

    await initDeviceServices('uuid-1');

    expect(di.isRegistered<PlayPositionService>(), isTrue);
    expect(stats.initialised, 1);
  });

  test('a failed hearing stats init is not skipped by a retry', () async {
    stats.failures = 1;
    await expectLater(initDeviceServices('uuid-1'), throwsStateError);
    expect(di.isRegistered<PlayPositionService>(), isFalse);

    await initDeviceServices('uuid-1');

    expect(stats.initialised, 1);
  });
}
