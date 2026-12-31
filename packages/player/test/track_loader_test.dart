import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:player/track_loader.dart';
import 'package:shared/models/datatypes.dart';

/// Answers every attachment request with [files].
class _FilesDb implements DartCouchDb {
  final Map<String, Object?> files;

  _FilesDb(this.files);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #getAttachmentAsReadonlyFile) {
      return super.noSuchMethod(invocation);
    }
    final file = files[invocation.positionalArguments.first];
    return file is Exception
        ? Future<String?>.error(file)
        : Future<String?>.value(file as String?);
  }
}

MediaAttachment _track(String id) => MediaAttachment(
  attachmentId: id,
  fileName: '$id.mp3',
  durationMs: 1000,
  lufs: -14,
  lra: 0,
  truePeak: 0,
);

final _item = MediaItem(
  id: 'item',
  name: 'Item',
  media: [_track('a'), _track('b')],
  sortHint: 1,
  repeat: false,
  shuffle: false,
  showTrackCoverRatherThanItemCover: false,
  isAudioBook: true,
  isNew: false,
);

void main() {
  test('loads all tracks in order', () async {
    final tracks = await loadTracks(
      _FilesDb({'a': '/a.mp3', 'b': '/b.mp3'}),
      _item,
    );
    expect(tracks!.map((t) => t.id), ['a', 'b']);
  });

  test('a damaged attachment gives no tracks', () async {
    final db = _FilesDb({
      'a': '/a.mp3',
      'b': DamagedAttachmentException('b', '1-x', 'audio'),
    });
    expect(await loadTracks(db, _item), isNull);
  });

  test('a missing attachment does not just leave the track out', () async {
    expect(await loadTracks(_FilesDb({'a': '/a.mp3'}), _item), isNull);
  });
}
