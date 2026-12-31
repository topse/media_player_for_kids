import 'dart:ui' as ui;

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter/services.dart';
import 'package:shared/shared.dart';

/// Content type of [bytes] by magic number, for the formats a cover may be
/// stored in as-is. `null` for anything else (e.g. BMP).
String? _sniffImageContentType(Uint8List bytes) {
  bool startsWith(List<int> sig, [int offset = 0]) {
    if (bytes.length < offset + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[offset + i] != sig[i]) return false;
    }
    return true;
  }

  if (startsWith(const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (startsWith(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (startsWith(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif'; // GIF8
  if (startsWith(const [0x52, 0x49, 0x46, 0x46]) && // RIFF....WEBP
      startsWith(const [0x57, 0x45, 0x42, 0x50], 8)) {
    return 'image/webp';
  }
  return null;
}

/// Re-encodes any image Flutter can decode (notably the BMP that `pasteboard`
/// returns on Windows) as PNG. Returns `null` if [bytes] is not an image.
Future<Uint8List?> _toPng(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

/// Turns [bytes] into something that may be stored as a cover: PNG/JPEG/GIF/WebP
/// are kept as-is, anything else Flutter can decode (e.g. BMP) is re-encoded as
/// PNG. The content type is always derived from the bytes, never from a file
/// name or a stored label. `null` if [bytes] is not an image.
Future<({Uint8List bytes, String contentType})?> normalizeCoverImage(
  Uint8List? bytes,
) async {
  if (bytes == null || bytes.isEmpty) return null;
  final contentType = _sniffImageContentType(bytes);
  if (contentType != null) return (bytes: bytes, contentType: contentType);
  final png = await _toPng(bytes);
  if (png != null) return (bytes: png, contentType: 'image/png');
  return null;
}

enum AdoptCoverResult { saved, noCover, unsupported }

/// Copies the cover resolved for [child] (own cover, first-track cover, or a
/// sub-folder's inherited one) onto the folder [folderId]. A copy rather than a
/// reference, so it survives moving or deleting the child. Nothing is written
/// unless the result is [AdoptCoverResult.saved]; database errors propagate.
Future<AdoptCoverResult> adoptChildCover({
  required DartCouchDb db,
  required String folderId,
  required MediaBase child,
  required Map<String, MediaBase> allDocuments,
}) async {
  final ref = child.resolveCoverImageAttachmentId(allDocuments);
  if (ref == null) return AdoptCoverResult.noCover;
  // A first-track reference does not guarantee that the track has a cover.
  final bytes = await db.getAttachment(ref.documentId, ref.attachmentId);
  if (bytes == null || bytes.isEmpty) return AdoptCoverResult.noCover;
  final image = await normalizeCoverImage(bytes);
  if (image == null) return AdoptCoverResult.unsupported;

  // Read the rev just before writing; the caller's copy may be stale.
  final folder = await db.get(folderId);
  if (folder == null) throw StateError('Folder $folderId no longer exists');
  await db.saveAttachment(
    folderId,
    folder.rev!,
    MediaBase.coverAttachmentName,
    image.bytes,
    contentType: image.contentType,
  );
  return AdoptCoverResult.saved;
}
