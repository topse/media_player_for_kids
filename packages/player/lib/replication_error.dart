/// Making replication failures visible (root CLAUDE.md: "surface replication
/// errors, e.g. storage full").
library;

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

/// Whether [progress] reports something the parent has to be told.
///
/// A full disk does not end in [ReplicationState.error]: it is retried as
/// `waitingForNetwork` or `syncing` with the cause in
/// [ReplicationProgress.error]. A [NetworkFailure] there is only the network.
bool isReplicationFailure(ReplicationProgress progress) =>
    progress.state == ReplicationState.error ||
    (progress.error != null && progress.error is! NetworkFailure);

/// The technical detail shown with a failure.
String replicationFailureText(ReplicationProgress progress) =>
    progress.message ?? progress.error?.toString() ?? '';

/// Lays an error banner over [child] while the initial sync of the user
/// database fails. The library's sync screen only says "waiting for network"
/// then.
///
/// Needs the registered [DartCouchDb].
class ReplicationErrorBanner extends StatefulWidget {
  final Widget child;

  const ReplicationErrorBanner({super.key, required this.child});

  @override
  State<ReplicationErrorBanner> createState() => _ReplicationErrorBannerState();
}

class _ReplicationErrorBannerState extends State<ReplicationErrorBanner> {
  OfflineFirstDb? _db;

  /// Detail of the failure on screen, `null` while there is none.
  String? _failure;

  @override
  void initState() {
    super.initState();
    final db = di<DartCouchDb>();
    if (db is! OfflineFirstDb) return;
    _db = db;
    db.replicationController.progress.addListener(_onChange);
    db.initialSyncCompleted.addListener(_onChange);
    _failure = _currentFailure();
  }

  @override
  void dispose() {
    _db?.replicationController.progress.removeListener(_onChange);
    _db?.initialSyncCompleted.removeListener(_onChange);
    super.dispose();
  }

  String? _currentFailure() {
    final db = _db;
    if (db == null || db.initialSyncCompleted.value) return null;
    final progress = db.replicationController.progress.value;
    return isReplicationFailure(progress)
        ? replicationFailureText(progress)
        : null;
  }

  void _onChange() {
    final failure = _currentFailure();
    if (!mounted || failure == _failure) return;
    setState(() => _failure = failure);
  }

  @override
  Widget build(BuildContext context) {
    final failure = _failure;
    final colors = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (failure != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Material(
              color: colors.errorContainer,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    SharedL10n.of(context).deviceProfileSyncError(failure),
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
