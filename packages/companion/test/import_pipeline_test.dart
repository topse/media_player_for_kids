// Tests for the import pipeline: ordering, worker limit, commit and rollback,
// temp files and cancellation.
//
// They run against a real (SQLite-backed) LocalDartCouchDb. ffmpeg is replaced
// by a fake [PrepareFile].

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared/shared.dart';

import 'package:media_player_for_kids_companion/import_cancel_token.dart';
import 'package:media_player_for_kids_companion/import_pipeline.dart';
import 'package:media_player_for_kids_companion/media_folder_detail.dart';

void main() {
  setUpAll(initializeMappers);

  late Directory tmp;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late ImportCancelToken cancel;

  /// Temp directory of the run, as seen by the fake [prepare].
  String? runTempDir;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('companion_import_test_');
    server = LocalDartCouchServer(tmp);
    db = await server.db('import_test') ??
        await server.createDatabase('import_test');
    cancel = ImportCancelToken();
    runTempDir = null;
  });

  tearDown(() async {
    await server.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  String audioFile(String name, [List<int> bytes = const [1, 2, 3]]) =>
      (File('${tmp.path}/$name')..writeAsBytesSync(bytes)).path;

  /// Behaves like a recode: writes the temp file and hands it on.
  Future<PreparedFile> prepare(
    String path,
    String tempPath,
    bool compress,
    ImportCancelToken cancel,
  ) async {
    runTempDir = File(tempPath).parent.path;
    File(tempPath).writeAsBytesSync([4, 5, 6]);
    return PreparedFile(path: tempPath, isCompressed: true);
  }

  MediaItem newItem(String id) => buildImportItem(
    id: id,
    name: id,
    parent: null,
    sortHint: 1,
    selection: (
      mode: 'each',
      fromDateTime: null,
      toDateTime: null,
      isAudioBook: false,
      isNew: false,
      hidden: false,
    ),
  );

  ImportJob job(String id, List<String> paths) => ImportJob(
    itemId: id,
    paths: paths,
    commit: (media) => db.put(newItem(id).copyWith(media: media)),
  );

  Future<MediaItem?> item(String id) async => await db.get(id) as MediaItem?;

  Future<List<String>> trackIds() async {
    final all = await db.allDocs(includeDocs: true);
    return [
      for (final row in all.rows)
        if (row.doc is MediaTrack) row.doc!.id!,
    ];
  }

  Future<List<String>> referencedIds(List<String> itemIds) async => [
    for (final id in itemIds)
      for (final m in (await item(id))?.media ?? <MediaAttachment>[])
        m.attachmentId,
  ];

  void expectTempDirGone() {
    expect(runTempDir, isNotNull);
    expect(Directory(runTempDir!).existsSync(), isFalse);
  }

  test('keeps the input order when preparing finishes in reverse', () async {
    final paths = [for (var i = 0; i < 3; i++) audioFile('$i.mp3')];
    final gates = {for (final p in paths) p: Completer<void>()};

    final running = runImport(
      db: db,
      jobs: [job('a', paths)],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      workers: 3,
      prepare: (path, tempPath, compress, cancel) async {
        await gates[path]!.future;
        return prepare(path, tempPath, compress, cancel);
      },
    );
    for (final p in paths.reversed) {
      gates[p]!.complete();
      await Future<void>.delayed(Duration.zero);
    }
    final result = await running;

    expect(result.importedFiles, 3);
    expect(
      (await item('a'))!.media.map((m) => m.fileName),
      ['0.mp3', '1.mp3', '2.mp3'],
    );
    expectTempDirGone();
  });

  test('never prepares more than workers files, across jobs', () async {
    var active = 0;
    var peak = 0;
    final result = await runImport(
      db: db,
      jobs: [for (var i = 0; i < 6; i++) job('i$i', [audioFile('$i.mp3')])],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      workers: 2,
      prepare: (path, tempPath, compress, cancel) async {
        if (++active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        active--;
        return prepare(path, tempPath, compress, cancel);
      },
    );

    expect(result.committedItems, 6);
    expect(peak, 2);
  });

  test('cancel rolls back only the current item', () async {
    final result = await runImport(
      db: db,
      jobs: [
        job('one', [audioFile('a.mp3')]),
        job('two', [audioFile('b.mp3'), audioFile('c.mp3')]),
        job('three', [audioFile('d.mp3')]),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
      // After the first track of item two is stored.
      onProgress: (p) {
        if (p.storedFiles == 2) cancel.cancel();
      },
    );

    expect(result.cancelled, isTrue);
    expect(result.committedItems, 1);
    expect(result.failures, isEmpty);
    expect((await item('one'))!.media, hasLength(1));
    expect(await item('two'), isNull);
    expect(await item('three'), isNull);
    expect(await trackIds(), await referencedIds(['one']));
    expectTempDirGone();
  });

  test('cancel while appending leaves the existing item untouched', () async {
    await runImport(
      db: db,
      jobs: [job('a', [audioFile('old.mp3')])],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );
    final before = (await item('a'))!;

    final result = await runImport(
      db: db,
      jobs: [
        ImportJob(
          itemId: 'a',
          paths: [audioFile('x.mp3'), audioFile('y.mp3')],
          commit: (media) async => fail('must not commit'),
        ),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
      onProgress: (p) {
        if (p.storedFiles == 1) cancel.cancel();
      },
    );

    final after = (await item('a'))!;
    expect(result.cancelled, isTrue);
    expect(after.rev, before.rev);
    expect(after.media.map((m) => m.fileName), ['old.mp3']);
    expect(await trackIds(), await referencedIds(['a']));
  });

  test('a failing file is reported and the others are imported', () async {
    final result = await runImport(
      db: db,
      jobs: [
        job('mixed', [
          audioFile('ok.mp3'),
          audioFile('empty.mp3', const []),
          audioFile('notes.txt'),
        ]),
        job('bad', [audioFile('empty2.mp3', const [])]),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      // Hands on the original, so that empty files stay empty.
      prepare: (path, tempPath, compress, cancel) async {
        runTempDir = File(tempPath).parent.path;
        return PreparedFile(path: path);
      },
    );

    expect(result.committedItems, 1);
    expect(result.importedFiles, 1);
    expect(result.failures.map((f) => f.fileName), [
      'empty.mp3',
      'notes.txt',
      'empty2.mp3',
    ]);
    expect((await item('mixed'))!.media.map((m) => m.fileName), ['ok.mp3']);
    expect(await item('bad'), isNull);
    expect(await trackIds(), await referencedIds(['mixed']));
    expectTempDirGone();
  });

  test('a failing commit removes the tracks of that item only', () async {
    final result = await runImport(
      db: db,
      jobs: [
        ImportJob(
          itemId: 'broken',
          paths: [audioFile('a.mp3')],
          commit: (media) async => throw StateError('commit failed'),
        ),
        job('fine', [audioFile('b.mp3')]),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );

    expect(result.committedItems, 1);
    expect(result.failures.map((f) => f.fileName), ['a.mp3']);
    expect(await item('broken'), isNull);
    expect(await trackIds(), await referencedIds(['fine']));
    expectTempDirGone();
  });

  // As the login repair of a second companion does it.
  test('a track deleted before the commit rolls back the whole item', () async {
    final result = await runImport(
      db: db,
      jobs: [
        ImportJob(
          itemId: 'a',
          paths: [audioFile('a.mp3'), audioFile('b.mp3')],
          commit: (media) async => fail('must not commit'),
        ),
        job('fine', [audioFile('c.mp3')]),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      workers: 1,
      prepare: (path, tempPath, compress, cancel) async {
        if (path.endsWith('b.mp3')) {
          while ((await trackIds()).isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          final track = await db.get((await trackIds()).single);
          await db.remove(track!.id!, track.rev!);
        }
        return prepare(path, tempPath, compress, cancel);
      },
    );

    expect(result.failures.map((f) => f.fileName), ['a.mp3', 'b.mp3']);
    expect(result.failures.first.error, isA<MissingTracksException>());
    expect(result.hasStorageError, isTrue);
    expect(result.committedItems, 1);
    expect(await item('a'), isNull);
    expect(await trackIds(), await referencedIds(['fine']));
  });

  test('a failing track check rolls back the whole item', () async {
    final result = await runImport(
      db: FaultyDb(db, fails: (op, name) => op == 'allDocs'),
      jobs: [
        job('a', [audioFile('a.mp3')]),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );

    expect(result.failures.single.isStorageError, isTrue);
    expect(await item('a'), isNull);
    expect(await trackIds(), isEmpty);
  });

  test('a commit that was written despite its error is kept', () async {
    final result = await runImport(
      db: db,
      jobs: [
        ImportJob(
          itemId: 'a',
          paths: [audioFile('a.mp3')],
          commit: (media) async {
            await job('a', const []).commit(media);
            throw StateError('response lost');
          },
        ),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );

    expect(result.committedItems, 1);
    expect(result.importedFiles, 1);
    expect(result.failures, isEmpty);
    expect(await trackIds(), await referencedIds(['a']));
  });

  // Each case: the failing operation on the second track of the first item,
  // and whether its write happened before the error (lost response).
  for (final (operation, attachment) in [
    ('put', null),
    ('saveAttachment', MediaTrack.audioAttachmentName),
  ]) {
    for (final lostResponse in [false, true]) {
      final how = lostResponse ? 'lost response of' : 'failing';

      test('a $how track $operation rolls back the whole item', () async {
        var calls = 0;
        final faulty = FaultyDb(
          db,
          lostResponse: lostResponse,
          fails: (op, name) =>
              op == operation && name == attachment && ++calls == 2,
        );
        var last = const ImportProgress(totalFiles: 0);

        final result = await runImport(
          db: faulty,
          jobs: [
            job('broken', [
              audioFile('a.mp3'),
              audioFile('b.mp3'),
              audioFile('c.mp3'),
            ]),
            job('fine', [audioFile('d.mp3')]),
          ],
          compress: false,
          cancel: cancel,
          tempBase: tmp,
          prepare: prepare,
          onProgress: (p) => last = p,
        );

        expect(result.committedItems, 1);
        expect(result.importedFiles, 1);
        expect(result.failures.map((f) => f.fileName), [
          'a.mp3',
          'b.mp3',
          'c.mp3',
        ]);
        expect(await item('broken'), isNull);
        expect((await item('fine'))!.media.single.fileName, 'd.mp3');
        expect(await trackIds(), await referencedIds(['fine']));
        expect((last.storedFiles, last.preparedFiles, last.importedFiles),
            (4, 4, 1));
        expectTempDirGone();
      });
    }
  }

  test('a failing cover upload rolls back the whole item', () async {
    final result = await runImport(
      db: FaultyDb(
        db,
        fails: (op, name) => name == MediaTrack.coverAttachmentName,
      ),
      jobs: [
        job('a', [audioFile('covered.mp3', mp3WithCover())]),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );

    expect(result.failures.map((f) => f.fileName), ['covered.mp3']);
    expect(await item('a'), isNull);
    expect(await trackIds(), isEmpty);
  });

  test('a failing upload while appending leaves the item untouched', () async {
    await runImport(
      db: db,
      jobs: [job('a', [audioFile('old.mp3')])],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );
    final before = (await item('a'))!;
    var calls = 0;

    final result = await runImport(
      db: FaultyDb(
        db,
        fails: (op, name) => op == 'saveAttachment' && ++calls == 2,
      ),
      jobs: [
        ImportJob(
          itemId: 'a',
          paths: [audioFile('x.mp3'), audioFile('y.mp3')],
          commit: (media) async => fail('must not commit'),
        ),
      ],
      compress: false,
      cancel: cancel,
      tempBase: tmp,
      prepare: prepare,
    );

    expect(result.failures.map((f) => f.fileName), ['x.mp3', 'y.mp3']);
    expect((await item('a'))!.rev, before.rev);
    expect(await trackIds(), await referencedIds(['a']));
  });

  test('deletes only leftover temp directories older than a day', () async {
    final base = Directory('${tmp.path}/base')..createSync();
    Directory('${base.path}/mpfk_import_old').createSync();
    File('${base.path}/mpfk_import_old/0.m4a').writeAsBytesSync([1]);
    Directory('${base.path}/other').createSync();
    File('${base.path}/mpfk_import_file').writeAsBytesSync([1]);
    List<String> names() => [
      for (final e in base.listSync())
        e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
    ]..sort();

    Future<void> run(DateTime Function() clock) => runImport(
      db: db,
      jobs: const [],
      compress: false,
      cancel: cancel,
      tempBase: base,
      clock: clock,
    );

    await run(DateTime.now);
    expect(names(), ['mpfk_import_file', 'mpfk_import_old', 'other']);

    await run(() => DateTime.now().add(const Duration(days: 2)));
    expect(names(), ['mpfk_import_file', 'other']);
  });

  test('buildImportItem carries all options of the dialog', () {
    final built = buildImportItem(
      id: 'x',
      name: 'n',
      parent: 'p',
      sortHint: 7,
      selection: (
        mode: 'single',
        fromDateTime: '2026-01-01T00:00:00',
        toDateTime: '2026-02-01T00:00:00',
        isAudioBook: true,
        isNew: true,
        hidden: true,
      ),
    );

    expect(built.fromDateTime, '2026-01-01T00:00:00');
    expect(built.toDateTime, '2026-02-01T00:00:00');
    expect(built.isAudioBook, isTrue);
    expect(built.isNew, isTrue);
    expect(built.hidden, isTrue);
    expect((built.id, built.name, built.parent, built.sortHint),
        ('x', 'n', 'p', 7));
  });

  test('token kills registered processes exactly once', () {
    final killed = <int>[];
    final token = ImportCancelToken(
      kill: (pid) {
        killed.add(pid);
        return true;
      },
    );
    token
      ..registerPid(1)
      ..registerPid(2)
      ..unregisterPid(1)
      ..cancel();
    expect(killed, [2]);

    token.registerPid(3);
    expect(killed, [2, 3]);

    token.cancel();
    expect(killed, [2, 3]);
    expect(token.throwIfCancelled, throwsA(isA<ImportCancelledException>()));
  });
}

/// An ID3v2.3 tag holding only an album art frame.
List<int> mp3WithCover() {
  final body = [0, ...'image/jpeg'.codeUnits, 0, 3, 0, 0xFF, 0xD8, 0xFF, 0xD9];
  final frame = ['APIC'.codeUnits, [0, 0, 0, body.length], [0, 0], body]
      .expand((part) => part)
      .toList();
  return [...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, frame.length, ...frame];
}

/// Forwards to [inner] and throws for the calls picked by [fails], either
/// instead of the write or, with [lostResponse], after it.
class FaultyDb implements DartCouchDb {
  final DartCouchDb inner;
  final bool lostResponse;
  final bool Function(String operation, String? attachmentName) fails;

  FaultyDb(this.inner, {required this.fails, this.lostResponse = false});

  Future<T> _call<T>(
    String operation,
    String? attachmentName,
    Future<T> Function() run,
  ) async {
    if (!fails(operation, attachmentName)) return run();
    if (lostResponse) await run();
    throw StateError('injected $operation error');
  }

  @override
  Future<CouchDocumentBase> put(CouchDocumentBase doc) =>
      _call('put', null, () => inner.put(doc));

  @override
  Future<String> saveAttachment(
    String docId,
    String? rev,
    String attachmentName,
    Uint8List data, {
    String contentType = 'application/octet-stream',
  }) => _call(
    'saveAttachment',
    attachmentName,
    () => inner.saveAttachment(
      docId,
      rev!,
      attachmentName,
      data,
      contentType: contentType,
    ),
  );

  @override
  Future<CouchDocumentBase?> get(
    String docid, {
    String? rev,
    bool revs = false,
    bool revsInfo = false,
    bool attachments = false,
    bool conflicts = false,
    bool deletedConflicts = false,
    bool meta = false,
  }) => inner.get(docid);

  @override
  Future<String> remove(String docid, String rev) => inner.remove(docid, rev);

  @override
  Future<ViewResult> allDocs({
    bool includeDocs = false,
    bool attachments = false,
    String? startkey,
    String? endkey,
    bool inclusiveEnd = true,
    int? limit,
    int? skip,
    bool descending = false,
    String? key,
    List<String>? keys,
  }) => _call(
    'allDocs',
    null,
    () => inner.allDocs(includeDocs: includeDocs, keys: keys),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
