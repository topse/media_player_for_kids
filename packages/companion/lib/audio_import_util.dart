import 'dart:io';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:material_ui/material_ui.dart';
import 'package:watch_it/watch_it.dart';

import 'package:shared/shared.dart';

import 'import_cancel_token.dart';
import 'import_pipeline.dart';

export 'import_pipeline.dart'
    show
        ImportFailure,
        ImportJob,
        ImportResult,
        MissingTracksException,
        PrepareFile,
        PreparedFile,
        audioExtensions,
        getContentTypeFromExtension;

/// Shows a dialog asking the user if they want to compress uncompressed audio files.
/// Returns true if user chooses to compress, false otherwise.
Future<bool> showCompressionPrompt(BuildContext context, int uncompressedCount) async {
  return await showDialog<bool>(
    context: context,
    barrierDismissible: false, // User must make a choice
    builder: (BuildContext context) {
      final l10n = SharedL10n.of(context);
      final fileText = l10n.audioImportFileCount(uncompressedCount);

      return AlertDialog(
        title: Text(l10n.audioImportCompressTitle),
        content: Text(l10n.audioImportCompressBody(fileText)),
        actions: <Widget>[
          TextButton(
            child: Text(l10n.audioImportKeepOriginals),
            onPressed: () {
              Navigator.of(context).pop(false);
            },
          ),
          ElevatedButton(
            child: Text(l10n.audioImportCompress),
            onPressed: () {
              Navigator.of(context).pop(true);
            },
          ),
        ],
      );
    },
  ) ?? false; // Default to false if dialog somehow returns null
}

/// Runs the import of [jobs] behind a progress dialog with a cancel button.
///
/// Asks once about compressing uncompressed files and reports failed files and
/// cancellation; success messages are up to the caller. The import runs to its
/// end even if the calling widget goes away.
///
/// Returns `null` if [context] is not mounted. [prepare] and [tempBase] are
/// replaced by tests.
Future<ImportResult?> runImportWithDialog(
  BuildContext context,
  List<ImportJob> jobs, {
  PrepareFile prepare = prepareFile,
  Directory? tempBase,
}) async {
  if (!context.mounted) return null;
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final l10n = SharedL10n.of(context);
  final db = di<DartCouchDb>();

  final paths = [for (final job in jobs) ...job.paths];
  final cancel = ImportCancelToken();
  final progress = ValueNotifier(ImportProgress(totalFiles: paths.length));
  final cancelling = ValueNotifier(false);
  final route = DialogRoute<void>(
    context: navigator.context,
    barrierDismissible: false,
    themes: themes,
    builder: (_) => _ImportProgressDialog(
      progress: progress,
      cancelling: cancelling,
      onCancel: () {
        cancelling.value = true;
        cancel.cancel();
      },
    ),
  );

  final uncompressedCount = paths.where(isUncompressedFile).length;
  final compress =
      uncompressedCount > 0 &&
      await showCompressionPrompt(context, uncompressedCount);

  navigator.push(route);

  final ImportResult result;
  try {
    result = await runImport(
      db: db,
      jobs: jobs,
      compress: compress,
      cancel: cancel,
      onProgress: (p) => progress.value = p,
      prepare: prepare,
      tempBase: tempBase,
    );
  } finally {
    // removeRoute rather than pop: closes exactly this dialog.
    if (route.isActive) navigator.removeRoute(route);
    progress.dispose();
    cancelling.dispose();
  }

  if (result.failures.isNotEmpty) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          _failureMessage(l10n, result.failures),
          // A long error text must not fill the window.
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
  if (result.cancelled) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.audioImportCancelled(result.committedItems)),
      ),
    );
  }
  return result;
}

/// Names only a few of the failed files, all with the same reason: that of the
/// first storage error if there is one. The others are only counted; all of
/// them are in the log.
String _failureMessage(SharedL10n l10n, List<ImportFailure> failures) {
  const shown = 3;
  String reasonOf(ImportFailure failure) => switch (failure.error) {
    UnsupportedError() => l10n.audioImportReasonUnsupported,
    MissingTracksException() => l10n.audioImportReasonTracksMissing,
    final error => error.toString(),
  };
  final first = failures.firstWhere(
    (f) => f.isStorageError,
    orElse: () => failures.first,
  );
  final reason = reasonOf(first);
  final named = [
    for (final f in failures)
      if (reasonOf(f) == reason) f.fileName,
  ];
  var names = named.take(shown).join(', ');
  if (named.length > shown) {
    names = l10n.audioImportNamesAndMore(names, named.length - shown);
  }
  final message = l10n.audioImportFailedFiles(names, reason);
  final others = failures.length - named.length;
  if (others == 0) return message;
  return '$message\n${l10n.audioImportOtherFailures(others)}';
}

class _ImportProgressDialog extends StatelessWidget {
  final ValueNotifier<ImportProgress> progress;
  final ValueNotifier<bool> cancelling;
  final VoidCallback onCancel;

  const _ImportProgressDialog({
    required this.progress,
    required this.cancelling,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = SharedL10n.of(context);
    return PopScope(
      canPop: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([progress, cancelling]),
        builder: (context, _) {
          final value = progress.value;
          final percent = (value.fraction * 100).round();
          final message = cancelling.value
              ? l10n.audioImportCancelling
              : switch (value.phase) {
                  ImportPhase.preparing => l10n.audioImportPreparing,
                  ImportPhase.compressing => l10n.audioImportCompressingFile(
                    value.fileName,
                  ),
                  ImportPhase.analyzing => l10n.audioImportAnalyzingFile(
                    value.fileName,
                  ),
                  ImportPhase.storing => l10n.audioImportImportingFile(
                    value.fileName,
                  ),
                };
          return AlertDialog(
            title: Text(l10n.audioImportInProgressTitle),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.audioImportProcessedLine(
                      value.storedFiles,
                      value.totalFiles,
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: value.fraction),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(l10n.audioImportTotalProgress(percent)),
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.audioImportProgressLine(value.importedFiles)),
                  const SizedBox(height: 8),
                  Text(message),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: cancelling.value ? null : onCancel,
                child: Text(l10n.commonCancel),
              ),
            ],
          );
        },
      ),
    );
  }
}
