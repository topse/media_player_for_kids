import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:player/device_profile_gate.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'support.dart';

/// A database without any rule documents.
class _EmptyDb implements DartCouchDb {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #get) {
      return Future<CouchDocumentBase?>.value();
    }
    if (invocation.memberName == #useDoc) {
      return const Stream<CouchDocumentBase?>.empty();
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  testWidgets('a failed start of the services can be retried', (tester) async {
    final stats = registerBasics()..failures = 1;
    di.registerSingleton<DartCouchDb>(_EmptyDb());
    di.registerSingleton<DocStore>(DocStore(FakeDocDb()));
    addTearDown(() async {
      stats.dispose();
      di<DocStore>().dispose();
      await di.reset();
    });

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('de'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: SharedL10n.supportedLocales,
        home: ProfileSyncGate(child: Text('ready')),
      ),
    );
    // The spinner never settles, so pump a few frames.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('ready'), findsNothing);

    await tester.tap(find.text('Erneut versuchen'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('ready'), findsOneWidget);
    expect(stats.initialised, 1);
  });
}
