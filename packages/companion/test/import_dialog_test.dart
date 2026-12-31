// Widget tests for the import progress dialog. They run the real pipeline
// against a LocalDartCouchDb; ffmpeg is replaced by a fake [PrepareFile] that
// the test lets finish.

import 'dart:async';
import 'dart:io';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'package:media_player_for_kids_companion/audio_import_util.dart';

void main() {
  setUpAll(initializeMappers);

  late Directory tmp;
  late LocalDartCouchServer server;
  late Completer<void> gate;
  late List<String> committed;
  Future<ImportResult?>? running;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('companion_dialog_test_');
    gate = Completer<void>();
    committed = [];
    running = null;
  });

  tearDown(() async {
    await di.reset();
    await server.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// Lets real IO and the widget tree advance until [done].
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done(), isTrue);
  }

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: SharedL10n.localizationsDelegates,
    supportedLocales: SharedL10n.supportedLocales,
    locale: const Locale('de'),
    home: Scaffold(body: home),
  );

  /// Starts an import of one item from a widget below the app's navigator and
  /// waits for the dialog.
  Future<void> startImport(
    WidgetTester tester, {
    List<String> otherFiles = const [],
    Future<void> Function(List<MediaAttachment> media)? commit,
  }) async {
    server = LocalDartCouchServer(tmp);
    di.registerSingleton<DartCouchDb>(await server.createDatabase('dialog'));
    final path = (File('${tmp.path}/a.mp3')..writeAsBytesSync([1])).path;

    late BuildContext caller;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            caller = context;
            return const SizedBox();
          },
        ),
      ),
    );
    running = runImportWithDialog(
      caller,
      [
        ImportJob(
          itemId: 'item',
          paths: [path, for (final name in otherFiles) '${tmp.path}/$name'],
          commit:
              commit ?? (media) async => committed.add(media.single.fileName),
        ),
      ],
      tempBase: tmp,
      prepare: (path, tempPath, compress, cancel) async {
        await gate.future;
        return PreparedFile(path: path);
      },
    );
    await pumpUntil(
      tester,
      () => find.byType(AlertDialog).evaluate().isNotEmpty,
    );
  }

  Future<ImportResult> finish(WidgetTester tester) async {
    gate.complete();
    ImportResult? result;
    unawaited(running!.then((r) => result = r));
    await pumpUntil(
      tester,
      () => result != null && find.byType(AlertDialog).evaluate().isEmpty,
    );
    return result!;
  }

  testWidgets('closes after the import', (tester) async {
    await tester.runAsync(() async {
      await startImport(tester);

      final result = await finish(tester);

      expect(result.committedItems, 1);
      expect(committed, ['a.mp3']);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  testWidgets('names at most three failed files and the first reason', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await startImport(
        tester,
        otherFiles: ['1.txt', '2.txt', '3.txt', '4.txt', '5.txt'],
      );

      await finish(tester);

      expect(
        find.text(
          'Nicht importiert: 1.txt, 2.txt, 3.txt und 2 weitere\n'
          'Grund: Nicht unterstützter Dateityp',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('a storage error outranks unusable files', (tester) async {
    await tester.runAsync(() async {
      File('${tmp.path}/b.mp3').writeAsBytesSync([1]);
      await startImport(
        tester,
        otherFiles: ['1.txt', 'b.mp3'],
        commit: (media) async => throw StateError('server gone'),
      );

      final result = await finish(tester);

      expect(result.hasStorageError, isTrue);
      expect(
        find.text(
          'Nicht importiert: a.mp3, b.mp3\n'
          'Grund: Bad state: server gone\n'
          'Außerdem 1 weitere Datei aus anderem Grund',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('cancel disables the button and closes', (tester) async {
    await tester.runAsync(() async {
      await startImport(tester);

      await tester.tap(find.text('Abbrechen'));
      await tester.pump();
      expect(find.text('Import wird abgebrochen…'), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byType(TextButton)).onPressed,
        isNull,
      );
      final result = await finish(tester);

      expect(result.cancelled, isTrue);
      expect(committed, isEmpty);
      expect(
        find.text('Import abgebrochen. Vollständig importierte Einträge: 0'),
        findsOneWidget,
      );
    });
  });

  testWidgets('finishes and closes when the calling widget is gone', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await startImport(tester);

      await tester.pumpWidget(app(const Text('elsewhere')));
      final result = await finish(tester);

      expect(result.committedItems, 1);
      expect(committed, ['a.mp3']);
      expect(tester.takeException(), isNull);
    });
  });
}
