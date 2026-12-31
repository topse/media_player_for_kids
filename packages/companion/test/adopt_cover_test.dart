// Integration tests for adoptChildCover in cover_image.dart, against a real
// (SQLite-backed) LocalDartCouchDb — no server or Docker needed.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared/shared.dart';

import 'package:media_player_for_kids_companion/cover_image.dart';

/// A valid 1x1 PNG.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Bytes with a JPEG magic number, to tell two covers apart.
final Uint8List _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeMappers);

  late Directory tmp;
  late LocalDartCouchServer server;
  late DartCouchDb db;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('companion_cover_test_');
    server = LocalDartCouchServer(tmp);
    db =
        await server.db('cover_test') ??
        await server.createDatabase('cover_test');
    await db.put(
      MediaFolder(
        id: 'folder',
        sortHint: 3,
        name: 'Folder',
        showItemNumbering: false,
      ),
    );
  });

  tearDown(() async {
    await server.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> attach(
    String docId,
    Uint8List bytes, [
    String contentType = 'image/png',
  ]) async {
    final doc = (await db.get(docId))!;
    await db.saveAttachment(
      docId,
      doc.rev!,
      MediaBase.coverAttachmentName,
      bytes,
      contentType: contentType,
    );
  }

  Future<void> putItem(String id, {List<MediaAttachment> media = const []}) =>
      db.put(
        MediaItem(
          id: id,
          parent: 'folder',
          sortHint: 1,
          name: id,
          media: media,
          repeat: false,
          shuffle: false,
          showTrackCoverRatherThanItemCover: false,
          isAudioBook: false,
          isNew: false,
        ),
      );

  /// An item whose only cover source is its first track.
  Future<void> putItemWithTrack(Uint8List? trackCover) async {
    await db.put(
      MediaTrack(id: 'track', parent: 'item', contentType: 'audio/mpeg'),
    );
    if (trackCover != null) {
      // Track art is always labelled image/jpeg by the import.
      await attach('track', trackCover, 'image/jpeg');
    }
    await putItem(
      'item',
      media: [MediaAttachment(fileName: 'a.mp3', attachmentId: 'track')],
    );
  }

  Future<MediaBase> get(String id) async => await db.get(id) as MediaBase;

  Future<AdoptCoverResult> adopt(String childId, [List<String>? others]) async {
    final child = await get(childId);
    return adoptChildCover(
      db: db,
      folderId: 'folder',
      child: child,
      allDocuments: {
        childId: child,
        for (final id in others ?? <String>[]) id: await get(id),
      },
    );
  }

  Future<void> expectFolderCover(Uint8List bytes, String contentType) async {
    final folder = await get('folder');
    expect(folder.coverImage?.contentType, contentType);
    expect(
      await db.getAttachment('folder', MediaBase.coverAttachmentName),
      bytes,
    );
    expect(folder.name, 'Folder');
    expect(folder.sortHint, 3);
  }

  Future<void> expectUnchanged(
    AdoptCoverResult expected,
    String childId,
  ) async {
    final rev = (await get('folder')).rev;
    expect(await adopt(childId), expected);
    expect((await get('folder')).rev, rev);
  }

  test('copies the own cover of an item', () async {
    await putItem('item');
    await attach('item', _png);

    expect(await adopt('item'), AdoptCoverResult.saved);
    await expectFolderCover(_png, 'image/png');
  });

  test('copies a first-track cover and corrects its content type', () async {
    await putItemWithTrack(_png);

    expect(await adopt('item'), AdoptCoverResult.saved);
    await expectFolderCover(_png, 'image/png');
  });

  test('copies the nested cover of a sub-folder', () async {
    await db.put(
      MediaFolder(
        id: 'sub',
        parent: 'folder',
        sortHint: 1,
        name: 'sub',
        showItemNumbering: false,
      ),
    );
    await db.put(
      MediaItem(
        id: 'nested',
        parent: 'sub',
        sortHint: 1,
        name: 'nested',
        media: const [],
        repeat: false,
        shuffle: false,
        showTrackCoverRatherThanItemCover: false,
        isAudioBook: false,
        isNew: false,
      ),
    );
    await attach('nested', _png);

    expect(await adopt('sub', ['nested']), AdoptCoverResult.saved);
    await expectFolderCover(_png, 'image/png');
  });

  test('item without any cover writes nothing', () async {
    await putItem('item');
    await expectUnchanged(AdoptCoverResult.noCover, 'item');
  });

  test('track without cover data writes nothing', () async {
    await putItemWithTrack(null);
    await expectUnchanged(AdoptCoverResult.noCover, 'item');
  });

  test('non-image bytes write nothing', () async {
    await putItemWithTrack(Uint8List.fromList([1, 2, 3, 4]));
    await expectUnchanged(AdoptCoverResult.unsupported, 'item');
  });

  test('saves although the folder changed after it was loaded', () async {
    await putItem('item');
    await attach('item', _png);
    final stale = await get('folder') as MediaFolder;
    await db.put(stale.copyWith(showItemNumbering: true));

    expect(await adopt('item'), AdoptCoverResult.saved);
    expect((await get('folder') as MediaFolder).showItemNumbering, isTrue);
  });

  test('replaces an existing folder cover', () async {
    await attach('folder', _jpeg, 'image/jpeg');
    await putItem('item');
    await attach('item', _png);

    expect(await adopt('item'), AdoptCoverResult.saved);
    await expectFolderCover(_png, 'image/png');
  });
}
