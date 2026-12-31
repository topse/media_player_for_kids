// The audio import without any UI: prepares files in parallel (recode and
// loudness scan) and stores them one after another in input order.
//
// The MediaItem document is written last, as the commit point of its import.
// Until then only unreferenced MediaTrack docs exist, so cancelling or failing
// never leaves a half-filled item behind, and rolling back an item is just
// deleting its tracks (the login repair in db_repair.dart is the safety net).

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:metatagger/metatagger.dart';
import 'package:shared/shared.dart';
import 'package:uuid/uuid.dart';

import 'import_cancel_token.dart';
import 'loudness_scanner.dart';

final Logger _log = Logger('import_pipeline');

/// Supported audio/video file extensions for import.
const audioExtensions = {'mp3', 'ogg', 'wav', 'm4a', 'mp4', 'flac'};

/// File extensions that are considered uncompressed or lightly compressed.
const uncompressedExtensions = {'wav', 'flac', 'aiff', 'wma'};

/// Maps a file path extension to a MIME type string.
/// Returns 'application/octet-stream' for unknown extensions.
String getContentTypeFromExtension(String path) {
  final ext = path.split('.').last.toLowerCase();
  switch (ext) {
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'flac':
      return 'audio/flac';
    case 'aac':
      return 'audio/aac';
    case 'm4a':
      return 'audio/mp4';
    case 'ogg':
      return 'audio/ogg';
    case 'mp4':
      return 'video/mp4';
    default:
      return 'application/octet-stream';
  }
}

/// Checks if a file is uncompressed or lightly compressed.
bool isUncompressedFile(String path) {
  final ext = path.split('.').last.toLowerCase();
  return uncompressedExtensions.contains(ext);
}

String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;

/// The files that go into one MediaItem.
class ImportJob {
  final String itemId;
  final List<String> paths;

  /// Writes the item document referencing [media]. Only called if at least one
  /// file was stored.
  final Future<void> Function(List<MediaAttachment> media) commit;

  ImportJob({required this.itemId, required this.paths, required this.commit});
}

/// Result of preparing one file. Holds only paths and numbers, so that many of
/// them can wait for their upload without costing memory.
class PreparedFile {
  /// The file to upload: the original or the recoded temp file.
  final String path;
  final bool isCompressed;
  final AudioAnalysis? analysis;

  /// Set if the file must not be imported.
  final Object? error;

  const PreparedFile({
    required this.path,
    this.isCompressed = false,
    this.analysis,
    this.error,
  });
}

typedef PrepareFile =
    Future<PreparedFile> Function(
      String path,
      String tempPath,
      bool compress,
      ImportCancelToken cancel,
    );

/// What the import is currently waiting for.
enum ImportPhase { preparing, compressing, analyzing, storing }

class ImportProgress {
  final int totalFiles;
  final int preparedFiles;
  final int storedFiles;
  final int importedFiles;
  final ImportPhase phase;
  final String fileName;

  const ImportProgress({
    required this.totalFiles,
    this.preparedFiles = 0,
    this.storedFiles = 0,
    this.importedFiles = 0,
    this.phase = ImportPhase.preparing,
    this.fileName = '',
  });

  /// Preparing and storing count half each, otherwise the bar would stand
  /// still during the first scans.
  double get fraction {
    if (totalFiles == 0) return 0;
    return (preparedFiles + storedFiles) / (2 * totalFiles);
  }
}

/// A file that was not imported. [isStorageError] tells a failure of the
/// database from a file that is unusable in itself.
typedef ImportFailure = ({String fileName, Object error, bool isStorageError});

/// Tracks of an item were gone when it was about to be committed, e.g. deleted
/// by the login repair of a second companion, which takes them for orphans.
class MissingTracksException implements Exception {
  final int count;
  const MissingTracksException(this.count);

  @override
  String toString() => 'MissingTracksException: $count tracks are gone';
}

class ImportResult {
  final int committedItems;
  final int importedFiles;
  final List<ImportFailure> failures;
  final bool cancelled;

  const ImportResult({
    required this.committedItems,
    required this.importedFiles,
    required this.failures,
    required this.cancelled,
  });

  bool get hasStorageError => failures.any((f) => f.isStorageError);
}

/// Recodes (if wanted) and analyzes one file. A failed recode falls back to the
/// original, a failed analysis leaves [PreparedFile.analysis] null.
Future<PreparedFile> prepareFile(
  String path,
  String tempPath,
  bool compress,
  ImportCancelToken cancel,
) async {
  final filename = _fileName(path);
  var fileToUse = path;

  if (compress && isUncompressedFile(path)) {
    if (await compressAudioFile(path, tempPath, cancel: cancel) != null) {
      fileToUse = tempPath;
      _log.info('Compressed $filename to $tempPath');
    } else {
      _log.warning('Failed to compress $filename, using original');
    }
  }

  AudioAnalysis? analysis;
  try {
    analysis = await analyzeAudio(fileToUse, cancel: cancel);
    if (analysis != null) _log.info('$filename: $analysis');
  } on ImportCancelledException {
    rethrow;
  } catch (e) {
    _log.warning('Failed to analyze loudness for $filename: $e');
  }

  return PreparedFile(
    path: fileToUse,
    isCompressed: fileToUse != path,
    analysis: analysis,
  );
}

const _tempDirPrefix = 'mpfk_import_';

/// Deletes temp directories of earlier runs whose app was closed mid-import.
/// The age limit spares a run of a second companion instance.
Future<void> _deleteStaleTempDirs(Directory base, DateTime now) async {
  final limit = now.subtract(const Duration(days: 1));
  try {
    final entities = base.list(followLinks: false).handleError((Object e) {
      _log.warning('Cannot list an entry of ${base.path}: $e');
    });
    await for (final entity in entities) {
      if (entity is! Directory) continue;
      final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (!name.startsWith(_tempDirPrefix)) continue;
      try {
        if ((await entity.stat()).modified.isBefore(limit)) {
          await _deleteQuietly(entity);
        }
      } catch (e) {
        _log.warning('Cannot check ${entity.path}: $e');
      }
    }
  } catch (e) {
    _log.warning('Cannot clean up ${base.path}: $e');
  }
}

/// Imports all [jobs]. At most [workers] files (default: half the CPU cores)
/// are prepared at the same time, across all jobs; storing is sequential.
/// Cancelling rolls back only the job that is currently being stored.
///
/// An unusable file (unsupported, empty, unreadable) is skipped. A file that
/// cannot be stored in [db] fails its whole job, so that no item with missing
/// tracks appears.
///
/// Temp files go into a new directory below [tempBase] (default: the system
/// temp directory); leftovers of earlier runs there are deleted first.
Future<ImportResult> runImport({
  required DartCouchDb db,
  required List<ImportJob> jobs,
  required bool compress,
  required ImportCancelToken cancel,
  void Function(ImportProgress)? onProgress,
  PrepareFile prepare = prepareFile,
  int? workers,
  Directory? tempBase,
  DateTime Function() clock = DateTime.now,
}) async {
  final paths = [for (final job in jobs) ...job.paths];
  final workerCount = max(1, workers ?? Platform.numberOfProcessors ~/ 2);
  final base = tempBase ?? Directory.systemTemp;
  await _deleteStaleTempDirs(base, clock());
  final tempDir = await base.createTemp(_tempDirPrefix);
  String tempPath(int index) => '${tempDir.path}/$index.m4a';

  var preparedCount = 0;
  var storedCount = 0;
  var importedCount = 0;
  var phase = ImportPhase.preparing;
  var currentFile = '';
  void report() => onProgress?.call(
    ImportProgress(
      totalFiles: paths.length,
      preparedFiles: preparedCount,
      storedFiles: storedCount,
      importedFiles: importedCount,
      phase: phase,
      fileName: currentFile,
    ),
  );

  // These completers never complete with an error: a file that nobody awaits
  // yet would raise an unhandled async error.
  final prepared = [for (final _ in paths) Completer<PreparedFile>()];
  var nextToPrepare = 0;
  Future<void> worker() async {
    while (nextToPrepare < paths.length) {
      final index = nextToPrepare++;
      final path = paths[index];
      final contentType = getContentTypeFromExtension(path);
      PreparedFile result;
      try {
        cancel.throwIfCancelled();
        if (!contentType.startsWith('audio/') &&
            !contentType.startsWith('video/')) {
          throw UnsupportedError('Unsupported file type: $contentType');
        }
        result = await prepare(path, tempPath(index), compress, cancel);
      } catch (e) {
        result = PreparedFile(path: path, error: e);
      }
      prepared[index].complete(result);
      preparedCount++;
      report();
    }
  }

  final failures = <ImportFailure>[];
  var committedItems = 0;
  var importedFiles = 0;
  var cancelled = false;
  final running = <Future<void>>[];

  try {
    for (var i = 0; i < min(workerCount, paths.length); i++) {
      running.add(worker());
    }

    var index = 0;
    for (final job in jobs) {
      final trackIds = <String>[];
      final media = <MediaAttachment>[];
      var commitAttempted = false;
      final unusable = <String>{};
      Object? storeError;
      try {
        for (final path in job.paths) {
          final fileIndex = index++;
          final filename = _fileName(path);
          cancel.throwIfCancelled();

          currentFile = filename;
          if (!prepared[fileIndex].isCompleted) {
            phase = compress && isUncompressedFile(path)
                ? ImportPhase.compressing
                : ImportPhase.analyzing;
            report();
          }
          final file = await prepared[fileIndex].future;
          cancel.throwIfCancelled();

          // Once storing failed, the remaining files of this item only pass
          // through for the counters and the temp cleanup.
          if (storeError == null) {
            phase = ImportPhase.storing;
            report();
            Uint8List? bytes;
            try {
              if (file.error != null) throw file.error!;
              bytes = await File(file.path).readAsBytes();
              if (bytes.isEmpty) throw StateError('File is empty');
            } catch (e) {
              // An error caused by cancelling is not a failure of the file.
              cancel.throwIfCancelled();
              _log.warning('Skipping $filename: $e');
              unusable.add(path);
              failures.add((
                fileName: filename,
                error: e,
                isStorageError: false,
              ));
              bytes = null;
            }
            if (bytes != null) {
              final trackId = const Uuid().v4();
              // Recorded before the put, so that a rollback also covers a put
              // whose response got lost.
              trackIds.add(trackId);
              try {
                media.add(
                  await _storeTrack(
                    db: db,
                    itemId: job.itemId,
                    trackId: trackId,
                    originalPath: path,
                    prepared: file,
                    bytes: bytes,
                    cancel: cancel,
                  ),
                );
                importedCount++;
              } catch (e) {
                cancel.throwIfCancelled();
                _log.warning('Failed to store $filename: $e');
                storeError = e;
              }
            }
          }
          if (file.path == tempPath(fileIndex)) {
            await _deleteQuietly(File(file.path));
          }
          storedCount++;
          report();
        }

        if (storeError != null) throw storeError;
        if (media.isEmpty) continue;
        await _requireTracks(db, [for (final m in media) m.attachmentId]);
        cancel.throwIfCancelled();
        commitAttempted = true;
        await job.commit(media);
        committedItems++;
        importedFiles += media.length;
      } on ImportCancelledException {
        cancelled = true;
        await _rollback(db, job.itemId, trackIds, commitAttempted: false);
        break;
      } catch (e) {
        _log.warning('Failed to import item ${job.itemId}: $e');
        if (await _rollback(
          db,
          job.itemId,
          trackIds,
          commitAttempted: commitAttempted,
        )) {
          committedItems++;
          importedFiles += media.length;
        } else {
          importedCount -= media.length;
          failures.addAll([
            for (final path in job.paths)
              if (!unusable.contains(path))
                (fileName: _fileName(path), error: e, isStorageError: true),
          ]);
        }
      }
    }
  } finally {
    // Windows keeps files locked until ffmpeg has exited, so all workers must
    // be done before the temp directory can go.
    await Future.wait(running);
    await _deleteQuietly(tempDir);
  }

  return ImportResult(
    committedItems: committedItems,
    importedFiles: importedFiles,
    failures: failures,
    cancelled: cancelled,
  );
}

/// Writes one MediaTrack doc with its audio and cover attachments.
///
/// Running uploads are always awaited, never abandoned: an abandoned one could
/// finish after the rollback deleted the track.
Future<MediaAttachment> _storeTrack({
  required DartCouchDb db,
  required String itemId,
  required String trackId,
  required String originalPath,
  required PreparedFile prepared,
  required Uint8List bytes,
  required ImportCancelToken cancel,
}) async {
  final contentType = getContentTypeFromExtension(originalPath);
  // Recoded files are AAC in an MP4 container.
  final storedContentType = prepared.isCompressed ? 'audio/mp4' : contentType;

  final posted = await db.put(
    MediaTrack(id: trackId, parent: itemId, contentType: storedContentType),
  );
  final trackRev = await db.saveAttachment(
    trackId,
    posted.rev!,
    MediaTrack.audioAttachmentName,
    bytes,
    contentType: storedContentType,
  );
  cancel.throwIfCancelled();

  String? title;
  String? artist;
  String? album;
  int? track;
  int? trackTotal;
  int? disc;
  int? discTotal;

  Uint8List? artwork;

  // Tags are read from the original file, recoding may lose them.
  if (contentType.startsWith('audio/')) {
    try {
      final tagger = MetaTagger();
      final tags = await tagger.readCommonTags(originalPath);

      title = tags[CommonTags.title];
      artist = tags[CommonTags.artist];
      album = tags[CommonTags.album];

      final trackStr = tags[CommonTags.track];
      if (trackStr != null) track = int.tryParse(trackStr);
      final trackTotalStr = tags[CommonTags.trackTotal];
      if (trackTotalStr != null) trackTotal = int.tryParse(trackTotalStr);

      final discStr = tags[CommonTags.disc];
      if (discStr != null) disc = int.tryParse(discStr);
      final discTotalStr = tags[CommonTags.discTotal];
      if (discTotalStr != null) discTotal = int.tryParse(discTotalStr);

      try {
        final artTag = await tagger.readTag(originalPath, CommonTags.albumArt);
        if (artTag != null && artTag.type == TagType.binary) {
          artwork = artTag.value as Uint8List;
        }
      } catch (e) {
        debugPrint('Error extracting album art: $e');
      }
    } catch (e) {
      debugPrint('Error extracting metadata: $e');
    }
  }
  // Outside the try blocks: a failed upload is not a tag problem.
  if (artwork != null && artwork.isNotEmpty) {
    await db.saveAttachment(
      trackId,
      trackRev,
      MediaTrack.coverAttachmentName,
      artwork,
      contentType: 'image/jpeg',
    );
  }
  cancel.throwIfCancelled();

  final analysis = prepared.analysis;
  return MediaAttachment(
    fileName: _fileName(originalPath),
    title: title,
    artist: artist,
    album: album,
    track: track,
    trackTotal: trackTotal,
    disc: disc,
    discTotal: discTotal,
    attachmentId: trackId,
    lufs: analysis?.lufs ?? 0.0,
    momentary: analysis?.momentary,
    shortTerm: analysis?.shortTerm,
    lra: analysis?.lra ?? 0.0,
    truePeak: analysis?.truePeak ?? 0.0,
    durationMs: analysis?.durationMs ?? 0,
  );
}

/// Throws [MissingTracksException] unless all [trackIds] still exist. One
/// request for all of them, without loading the documents.
Future<void> _requireTracks(DartCouchDb db, List<String> trackIds) async {
  final result = await db.allDocs(keys: trackIds);
  final found = {
    for (final row in result.rows)
      if (row.error == null &&
          !(row.value is Map && row.value['deleted'] == true))
        row.key,
  };
  final missing = trackIds.where((id) => !found.contains(id)).length;
  if (missing > 0) throw MissingTracksException(missing);
}

/// Deletes the tracks written for an unfinished item. Returns true, deleting
/// nothing, if the commit turns out to have reached the server despite its
/// error.
Future<bool> _rollback(
  DartCouchDb db,
  String itemId,
  List<String> trackIds, {
  required bool commitAttempted,
}) async {
  if (commitAttempted) {
    try {
      final item = await db.get(itemId);
      if (item is MediaItem &&
          item.media.any((m) => trackIds.contains(m.attachmentId))) {
        return true;
      }
    } catch (e) {
      // Without knowing whether the item references the tracks, keeping them is
      // the safe choice: the login repair removes unreferenced ones.
      _log.warning('Cannot check item $itemId, keeping its tracks: $e');
      return false;
    }
  }
  await _deleteTracks(db, trackIds);
  return false;
}

Future<void> _deleteTracks(DartCouchDb db, List<String> trackIds) async {
  for (final id in trackIds) {
    try {
      final doc = await db.get(id);
      if (doc is MediaTrack) await doc.delete(db);
    } catch (e) {
      _log.warning('Failed to delete track $id: $e');
    }
  }
}

Future<void> _deleteQuietly(FileSystemEntity entity) async {
  try {
    if (await entity.exists()) await entity.delete(recursive: true);
  } catch (e) {
    _log.warning('Failed to delete ${entity.path}: $e');
  }
}
