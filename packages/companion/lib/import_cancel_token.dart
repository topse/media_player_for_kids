import 'dart:io';

/// Thrown by cancellable import work once its [ImportCancelToken] was
/// cancelled.
class ImportCancelledException implements Exception {
  @override
  String toString() => 'ImportCancelledException';
}

/// Cooperative cancellation for one import run. External processes (ffmpeg)
/// register their pid here so that [cancel] can kill them instead of waiting
/// for them to finish.
class ImportCancelToken {
  final bool Function(int pid) _kill;
  final Set<int> _pids = {};
  bool _cancelled = false;

  ImportCancelToken({bool Function(int pid)? kill})
    : _kill = kill ?? Process.killPid;

  bool get isCancelled => _cancelled;

  /// Idempotent. Kills all currently registered processes.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final pid in _pids) {
      _kill(pid);
    }
    _pids.clear();
  }

  void throwIfCancelled() {
    if (_cancelled) throw ImportCancelledException();
  }

  /// A process that reports its pid after [cancel] is killed at once.
  void registerPid(int pid) {
    if (_cancelled) {
      _kill(pid);
    } else {
      _pids.add(pid);
    }
  }

  void unregisterPid(int pid) => _pids.remove(pid);
}
