/// Loading the audio files of a media item.
library;

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logging/logging.dart';
import 'package:shared/models/datatypes.dart' as models;

import 'audio_player_service.dart';

final _log = Logger('track_loader');

/// The playable tracks of [item], or `null` when one of its audio files is
/// missing, damaged or cannot be read for another reason.
///
/// A track is never left out: saved audiobook positions count tracks.
Future<List<AudioTrack>?> loadTracks(
  DartCouchDb db,
  models.MediaItem item,
) async {
  final tracks = <AudioTrack>[];
  for (final media in item.media) {
    try {
      final file = await db.getAttachmentAsReadonlyFile(
        media.attachmentId,
        models.MediaTrack.audioAttachmentName,
      );
      if (file == null) {
        _log.severe(
          'No audio file for track "${media.title}" '
          '(${media.attachmentId}) of ${item.id}',
        );
        return null;
      }
      tracks.add(
        AudioTrack(
          id: media.attachmentId,
          source: AudioSource.file(file),
          title: media.title,
          album: media.album,
          artist: media.artist,
          lufs: media.lufs,
        ),
      );
    } catch (e, st) {
      _log.severe(
        'Audio file of track "${media.title}" (${media.attachmentId}) of '
        '${item.id} not readable',
        e,
        st,
      );
      return null;
    }
  }
  return tracks;
}
