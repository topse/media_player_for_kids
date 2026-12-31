import 'dart:typed_data';

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

/// Counts attachment loads; returns no data, so no image has to be decoded.
class _FakeDb extends Fake implements DartCouchDb {
  int loads = 0;

  @override
  Future<Uint8List?> getAttachment(
    String docId,
    String attachmentName, {
    String? rev,
  }) async {
    loads++;
    return null;
  }
}

MediaItem _item(String digest) => MediaItem(
  id: 'item',
  sortHint: 1,
  name: 'item',
  media: const [],
  repeat: false,
  shuffle: false,
  showTrackCoverRatherThanItemCover: false,
  isAudioBook: false,
  isNew: false,
  attachments: {
    MediaBase.coverAttachmentName: AttachmentInfo(
      contentType: 'image/png',
      revpos: 1,
      digest: digest,
    ),
  },
);

void main() {
  setUpAll(initializeMappers);

  late _FakeDb db;

  setUp(() {
    db = _FakeDb();
    di.registerSingleton<DartCouchDb>(db);
  });

  tearDown(() => di.reset());

  testWidgets('reloads only when the cover content changes', (tester) async {
    Future<void> pump(MediaItem item) async {
      await tester.pumpWidget(MaterialApp(home: MediaBaseIcon(media: item)));
      await tester.pump();
    }

    await pump(_item('md5-first'));
    expect(db.loads, 1);

    await pump(_item('md5-first'));
    expect(db.loads, 1);

    await pump(_item('md5-second'));
    expect(db.loads, 2);
  });
}
