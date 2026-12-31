/// Mid-playback enforcement of the hearing rules for one playback session.
library;

import 'dart:async';

import 'package:logging/logging.dart';

import 'hearing_stats_service.dart';

final _log = Logger('AllowanceEnforcer');

/// Stops playback when the remaining allowance runs out, and re-evaluates it
/// whenever [HearingStatsService] reports a change on its **main** channel:
/// global constraint, holiday calendar, external play log changes and the
/// periodic persist (rules that flip by the clock). It deliberately does not
/// listen to [HearingStatsService.liveTicker].
///
/// Once playback was stopped it stays stopped: the page may remain mounted for
/// a while (screen off), and stopping changes the stats, which reports back
/// here. Closing twice would pop the folder below the page as well.
class AllowanceEnforcer {
  final HearingStatsService stats;

  /// Remaining allowance in ms, `null` for no time limit.
  final int? Function() remainingAllowanceMs;

  /// Whether audio is running in a session that can still be stopped.
  final bool Function() isPlaying;

  /// Whether the kid may finish although the allowance is used up (grace).
  final bool Function() mayFinish;

  /// Ends the session and closes the player. Called at most once.
  final void Function() closePlayer;

  /// Stops audio that was started again after [closePlayer].
  final void Function() stopAudio;

  Timer? _timer;
  bool _expired = false;
  bool _disposed = false;

  AllowanceEnforcer({
    required this.stats,
    required this.remainingAllowanceMs,
    required this.isPlaying,
    required this.mayFinish,
    required this.closePlayer,
    required this.stopAudio,
  }) {
    stats.addListener(reevaluate);
  }

  /// Computes the remaining allowance and arms the timer for it.
  void schedule() {
    cancel();
    if (_disposed) return;
    if (_expired) {
      if (isPlaying()) stopAudio();
      return;
    }
    final allowanceMs = remainingAllowanceMs();
    if (allowanceMs == null) return;
    if (allowanceMs <= 0) {
      // Already exceeded — check grace period immediately.
      _onExpired();
      return;
    }
    _log.info('Allowance timer: ${allowanceMs}ms remaining');
    _timer = Timer(Duration(milliseconds: allowanceMs), _onExpired);
  }

  /// [schedule], but only while playing: a pause cancels the timer and the
  /// resume schedules it anew.
  void reevaluate() {
    if (!_disposed && isPlaying()) schedule();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    _disposed = true;
    stats.removeListener(reevaluate);
    cancel();
  }

  void _onExpired() {
    if (_disposed || _expired || mayFinish()) return;
    _expired = true;
    cancel();
    closePlayer();
  }
}
