import 'dart:async';

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:logging/logging.dart';
import 'package:shared/shared.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_it/watch_it.dart';

final _log = Logger('HearingStatsService');

/// Records, persists, and prunes hearing statistics for constraint evaluation.
///
/// Backed by a single replicated CouchDB document `playlog-<deviceUuid>`,
/// structured by item ID. The document is loaded into memory on [init] and
/// written back on a 60 s timer and on app lifecycle exit.
///
/// On startup, events older than 31 days are aggregated into a separate
/// `playlog_archive-<deviceUuid>` document with per-item monthly buckets,
/// then pruned from the play log.
class HearingStatsService extends ChangeNotifier {
  static const int _pruneOlderThanDays = 31;
  static const Duration _persistInterval = Duration(seconds: 60);

  /// In-memory refresh ticker. Faster than [_persistInterval] so UI views
  /// that derive from stats (e.g. the app-bar allowance indicator) update
  /// while playback is in flight, without doing a CouchDB write on every
  /// tick. The refreshed event is the same one the persist timer will
  /// later write.
  ///
  /// Fires the dedicated [liveTicker] (not the main change notifier) so the
  /// player page and directory view aren't dragged into a full re-evaluation
  /// on every tick — the only consumer that needs the live update is the
  /// app-bar allowance indicator.
  static const Duration _refreshInterval = Duration(seconds: 5);

  /// Dedicated notifier fired by the in-flight 5 s refresh tick. UI that
  /// must tick down live during playback (the app-bar allowance indicator)
  /// listens here in addition to the main change notifier.
  ///
  /// Kept separate so the player page's allowance-timer reschedule and the
  /// directory grid's full rebuild don't run on every tick — they only react
  /// to real stats changes (record events, external sync, constraint config
  /// changes) on the main channel.
  final ChangeNotifier liveTicker = _PublicNotifier();

  /// SharedPreferences key for the minimum-play threshold.
  /// Must appear in the SharedPreferences allowList in main.dart.
  static const String kMinPlaySeconds = 'min_play_seconds';
  static const int defaultMinPlaySeconds = 15;

  /// In-memory view for fast constraint evaluation.
  /// Built from the playlog document on [init].
  final Map<String, HearingStats> _statsById = {};

  String? _deviceUuid;

  /// Owns persistence, rev-currency, own-write detection and the change-stream
  /// subscription for the `playlog-<uuid>` document. Created in [init].
  /// [_statsById] is the in-memory source of truth for fast constraint
  /// evaluation; each persist builds a [PlayLog] snapshot of it inside the
  /// writer's build closure (rev-safe and coalesced) — no second copy of the
  /// document is held here. [_onPlayLogExternalChange] reloads [_statsById] when
  /// the document changes underneath us (companion purge, admin wipe, another
  /// device).
  SaveDocWriter? _writer;

  /// What the play log document held when it was last seen: loaded, written by
  /// us or changed by someone else. Comparing against it tells a purge by
  /// someone else from a change of ours that is not written yet.
  Map<String, PlayLogItem> _stored = const {};

  // ── Active session state ──────────────────────────────────────────────────

  String? _activeItemId;
  String _activeItemTitle = '';
  String _activeEventStartedAt = '';
  int _totalItemDurationMs = 0;
  int _accumulatedPlayMs = 0;
  Duration _lastKnownPosition = Duration.zero;
  int _lastKnownTrackIndex = 0;
  bool _sessionCompleted = false;
  bool _dirty = false;
  Timer? _persistTimer;
  Timer? _refreshTimer;
  bool _disposed = false;

  /// True if any contiguous segment in the current session has crossed the
  /// minimum-play threshold. Drives new-flag clearing and position-save
  /// decisions independently of the latest (possibly short) segment.
  bool _sessionHadValidSegment = false;

  // ── Global constraint ─────────────────────────────────────────────────────

  /// The global hearing constraint from the companion app's
  /// `global-constraints` CouchDB document. `null` means no global limit.
  HearingConstraint? _globalConstraint;
  StreamSubscription<dynamic>? _globalConstraintsSub;

  /// The active global constraint, or `null` if none is configured.
  HearingConstraint? get globalConstraint => _globalConstraint;

  // ── Holiday calendar ──────────────────────────────────────────────────────

  /// The companion's `holiday-calendar` document. `null` means no holidays
  /// are known, so only the weekdays of a rule count.
  HolidayCalendar? _holidayCalendar;
  StreamSubscription<dynamic>? _holidayCalendarSub;

  /// The evaluator to use for **every** constraint evaluation in the player.
  /// An evaluator built without the calendar would silently ignore holidays.
  ConstraintEvaluator get evaluator =>
      ConstraintEvaluator(holidayCalendar: _holidayCalendar);

  // ── Initialisation ─────────────────────────────────────────────────────────

  /// Initialise the service by loading the playlog document from CouchDB
  /// and running the archival/pruning pass.
  ///
  /// Called after login when [DartCouchDb] is available. Runs again after a
  /// failed attempt and for a new login.
  ///
  /// Throws when the play log or the global constraint cannot be read: rules
  /// that are unknown must not count as "no rule".
  Future<void> init(String deviceUuid) async {
    // Detach from what an earlier run bound.
    _writer?.onExternalChange = null;
    _writer?.onSaved = null;
    _writer = null;
    unawaited(_globalConstraintsSub?.cancel());
    _globalConstraintsSub = null;
    unawaited(_holidayCalendarSub?.cancel());
    _holidayCalendarSub = null;

    _deviceUuid = deviceUuid;
    _log.info('Initialising HearingStatsService for device $deviceUuid');

    // The rules first: nothing may fail after the archiving below, because a
    // retry would archive the same events again from the writer's cached load.
    await _initGlobalConstraints();
    await _initHolidayCalendar();

    final docId = PlayLog.docIdFor(deviceUuid);
    final writer = di<DocStore>().writer(docId);
    // React to external changes (companion purge, admin wipe, another device);
    // own writes are handled rev-aware inside the writer and never call back.
    writer.onExternalChange = _onPlayLogExternalChange;
    writer.onSaved = (saved) {
      if (saved is PlayLog) _stored = saved.items;
    };
    final loaded = await writer.start();
    _writer = writer;
    // Populate the in-memory eval cache from the loaded document.
    final playLog = loaded is PlayLog
        ? loaded
        : PlayLog(id: docId, deviceId: deviceUuid);
    _loadFromPlayLog(playLog);
    _log.info('Loaded playlog: ${playLog.items.length} item(s)');

    // Archive old events into playlog_archive document.
    await _archiveAndPrune();

    _notifyDeferred();
  }

  /// Build the in-memory stats map from the playlog document.
  void _loadFromPlayLog(PlayLog playLog) {
    _stored = playLog.items;
    _statsById.clear();
    for (final entry in playLog.items.entries) {
      _statsById[entry.key] = HearingStats(
        itemId: entry.key,
        title: entry.value.title,
        playEvents: _eventsOf(entry.value),
      );
    }
  }

  List<PlayEvent> _eventsOf(PlayLogItem? item) => [
    for (final e in item?.events ?? const <PlayLogEvent>[])
      PlayEvent(
        startedAt: e.startedAt,
        durationMs: e.durationMs,
        playCountFraction: e.playCountFraction,
      ),
  ];

  /// Returns the in-memory stats for [itemId], or null if none exist.
  HearingStats? statsFor(String itemId) => _statsById[itemId];

  /// Returns aggregated [HearingStats] across **all** items, for use with
  /// the global hearing constraint. Returns `null` when no play events exist
  /// (fail-open, consistent with EC-08).
  HearingStats? globalStats() {
    final allEvents = _statsById.values.expand((s) => s.playEvents).toList();
    if (allEvents.isEmpty) return null;
    return HearingStats(itemId: '_global', playEvents: allEvents);
  }

  /// Whether the current session has had at least one contiguous play segment
  /// that crossed the configured minimum-play threshold.
  ///
  /// "Session" = from [recordPlayStart] until [recordPlayStop] /
  /// [recordPlayCompletion]. A user-initiated seek or track skip (via
  /// [recordSeek]) ends one segment and starts another. Pauses do NOT end a
  /// segment — natural pause/resume continues accumulating.
  ///
  /// True if either the current in-progress segment has already crossed the
  /// threshold, or any previously-finalized segment did. Used by callers
  /// (e.g. new-flag clearing) to decide whether the kid has listened "for
  /// real" rather than scanning through.
  bool meetsMinimumPlayThreshold() =>
      _sessionHadValidSegment || _currentSegmentMeetsThreshold();

  /// Whether the **current** (in-progress) play segment has crossed the
  /// minimum-play threshold. Unlike [meetsMinimumPlayThreshold] this only
  /// looks at the segment running right now, not the session as a whole.
  ///
  /// Used by audiobook position saving so the saved position always reflects
  /// a spot where the kid actually listened past the threshold — not a spot
  /// they briefly skimmed after seeking away from a valid segment.
  bool currentSegmentMeetsThreshold() => _currentSegmentMeetsThreshold();

  // ── Recording ──────────────────────────────────────────────────────────────

  /// Call when playback starts for [itemId]. Creates a new [PlayEvent] with
  /// `completed = false` and starts the periodic persist timer.
  ///
  /// [totalItemDurationMs] is the sum of all track durations for the item,
  /// used to compute [PlayEvent.playCountFraction].
  ///
  /// [itemTitle] is stored at item level so the play log remains readable
  /// even after the MediaItem is deleted or renamed.
  ///
  /// P-02: This must only be called AFTER the constraint check passes.
  void recordPlayStart(
    String itemId, {
    required int totalItemDurationMs,
    required String itemTitle,
  }) {
    // Finalise any previous session that was not properly stopped.
    if (_activeItemId != null && _activeItemId != itemId) {
      _log.info(
        'Finalising stale session for $_activeItemId '
        'before starting $itemId',
      );
      _finaliseSession();
    }

    _activeItemId = itemId;
    _activeItemTitle = itemTitle;
    _activeEventStartedAt = _formatLocalDateTime(DateTime.now());
    _totalItemDurationMs = totalItemDurationMs;
    _accumulatedPlayMs = 0;
    _lastKnownPosition = Duration.zero;
    _lastKnownTrackIndex = 0;
    _sessionCompleted = false;
    _sessionHadValidSegment = false;
    _dirty = true;

    _log.info(
      'Play start: "$itemTitle" ($itemId), '
      'totalDuration=${totalItemDurationMs}ms',
    );

    // Create the initial event.
    final event = PlayEvent(startedAt: _activeEventStartedAt);

    final existing = _statsById[itemId];
    if (existing != null) {
      _statsById[itemId] = existing.copyWith(
        title: itemTitle,
        playEvents: [...existing.playEvents, event],
      );
    } else {
      _statsById[itemId] = HearingStats(
        itemId: itemId,
        title: itemTitle,
        playEvents: [event],
      );
    }

    // Update title if the item was renamed.
    _refreshTitle(itemId, itemTitle);

    // No immediate persist: nothing has been heard yet. The state is dirty and
    // is written by the periodic timer, pause, stop/completion or lifecycle.
    _notifyDeferred();

    // Start periodic persist timer (safety net for crash/kill).
    _persistTimer?.cancel();
    _persistTimer = Timer.periodic(_persistInterval, (_) => onPersistTick());

    // Start in-memory refresh ticker so allowance-indicator UIs reflect
    // current playback without waiting for the slower persist cycle.
    // Fires only [liveTicker], not the main channel — see field docs.
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(_refreshInterval, (_) {
      final id = _activeItemId;
      if (id == null) return;
      _updateActiveEvent(id);
      SchedulerBinding.instance.addPostFrameCallback((_) {
        (liveTicker as _PublicNotifier).fire();
      });
    });
  }

  /// Called from MediaPlayerPage when the audio player reports a new position.
  /// Accumulates actual playback duration (not wall-clock time).
  ///
  /// [position] is the current position within the current track.
  /// [trackIndex] is the index of the currently playing track.
  /// [isPlaying] must be true for the delta to count.
  /// [isBuffering] must be false for the delta to count — just_audio's
  /// positionStream interpolation timer continues ticking during seeks
  /// (buffering state), so we reset the baseline instead of accumulating.
  void onPositionUpdate(
    Duration position,
    int trackIndex,
    bool isPlaying, {
    bool isBuffering = false,
  }) {
    if (_activeItemId == null || _sessionCompleted) return;

    if (!isPlaying || isBuffering) {
      // Update baseline so we don't count pause/seek time as a delta.
      _lastKnownPosition = position;
      _lastKnownTrackIndex = trackIndex;
      return;
    }

    if (trackIndex != _lastKnownTrackIndex) {
      // Track changed — reset baseline to avoid negative/huge deltas.
      _log.fine('Track changed: $_lastKnownTrackIndex → $trackIndex');
      _lastKnownPosition = Duration.zero;
      _lastKnownTrackIndex = trackIndex;
    }

    final deltaMs = position.inMilliseconds - _lastKnownPosition.inMilliseconds;
    if (deltaMs > 0 && deltaMs < 5000) {
      // Only accumulate reasonable deltas (< 5s accounts for stream interval).
      // Larger jumps indicate seeks and should not be counted as play time.
      _accumulatedPlayMs += deltaMs;
      _dirty = true;
    }

    _lastKnownPosition = position;
  }

  /// Call when the user initiates a seek or track skip. Ends the current
  /// segment and starts a fresh one with `startedAt = now`.
  ///
  /// Threshold semantics: the minimum-play threshold is checked **per
  /// segment**. A short play (e.g. 10 s with a 15 s threshold) followed by
  /// a seek discards that segment's event entirely. The kid effectively gets
  /// a clean start for the new position — no "credit" carries over.
  ///
  /// Pauses do NOT call this; pause/resume keeps the same segment.
  ///
  /// No-op if [itemId] is not the active session.
  void recordSeek(String itemId) {
    if (_activeItemId != itemId || _sessionCompleted) return;

    if (_currentSegmentMeetsThreshold()) {
      _log.info(
        'Seek: finalising segment as event '
        '(${_accumulatedPlayMs}ms)',
      );
      _updateActiveEvent(itemId);
      _sessionHadValidSegment = true;
    } else {
      _log.info(
        'Seek: discarding short segment '
        '(${_accumulatedPlayMs}ms) for $itemId',
      );
      _discardActiveEvent(itemId);
    }

    // Start a new segment with a fresh event entry.
    _activeEventStartedAt = _formatLocalDateTime(DateTime.now());
    _accumulatedPlayMs = 0;
    _lastKnownPosition = Duration.zero;

    final newEvent = PlayEvent(startedAt: _activeEventStartedAt);
    final stats = _statsById[itemId];
    if (stats != null) {
      _statsById[itemId] = stats.copyWith(
        playEvents: [...stats.playEvents, newEvent],
      );
    } else {
      _statsById[itemId] = HearingStats(
        itemId: itemId,
        title: _activeItemTitle,
        playEvents: [newEvent],
      );
    }

    // Not persisted here: the finalised segment stays in memory and is written
    // by the next pause / stop / completion / lifecycle persist or the timer.
    _dirty = true;
    _notifyDeferred();
  }

  /// Call when the playlist ends naturally. Finalises the active event and persists.
  Future<void> recordPlayCompletion(String itemId) async {
    if (_activeItemId != itemId) return;
    _sessionCompleted = true;
    _persistTimer?.cancel();
    _persistTimer = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;

    // Natural completion always counts as a valid segment regardless of
    // accumulated duration (e.g. a short item heard to the end).
    _updateActiveEvent(itemId);
    _sessionHadValidSegment = true;
    _dirty = true;

    final fraction = _totalItemDurationMs > 0
        ? (_accumulatedPlayMs / _totalItemDurationMs).clamp(0.0, 1.0)
        : 0.0;
    _log.info(
      'Play completed: "$_activeItemTitle" ($itemId), '
      'duration=${_accumulatedPlayMs}ms, fraction=${fraction.toStringAsFixed(2)}',
    );

    _notifyDeferred();
    await _persistPlayLog();

    // The write may take long when it is retried; by then another session may
    // be active, which must stay tracked.
    if (_activeItemId == itemId && _sessionCompleted) _activeItemId = null;
  }

  /// Call on dispose / stop without natural completion. Idempotent.
  Future<void> recordPlayStop(String itemId) async {
    if (_activeItemId != itemId) return;
    if (_sessionCompleted) {
      // Already finalised by recordPlayCompletion.
      _activeItemId = null;
      return;
    }

    final fraction = _totalItemDurationMs > 0
        ? (_accumulatedPlayMs / _totalItemDurationMs).clamp(0.0, 1.0)
        : 0.0;
    _log.info(
      'Play stopped: "$_activeItemTitle" ($itemId), '
      'duration=${_accumulatedPlayMs}ms, fraction=${fraction.toStringAsFixed(2)}',
    );

    _finaliseSession();
  }

  /// The periodic persist. It also reports on the main channel: rules can
  /// flip by the clock alone, and running playback re-evaluates on that.
  @visibleForTesting
  void onPersistTick() {
    if (_persistIfDirty()) _notifyDeferred();
  }

  /// Persist if dirty, also without an active session: a write given up after
  /// [recordPlayStop] is tried again here.
  /// Call on app lifecycle changes (pause/inactive) as a safety net.
  void persistActiveSession() {
    _persistIfDirty();
  }

  // ── Internal: session management ───────────────────────────────────────────

  void _finaliseSession() {
    _persistTimer?.cancel();
    _persistTimer = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;

    final itemId = _activeItemId;
    if (itemId == null) return;

    if (_currentSegmentMeetsThreshold()) {
      _updateActiveEvent(itemId);
      _sessionHadValidSegment = true;
    } else {
      _log.info(
        'Final segment too short (${_accumulatedPlayMs}ms) — '
        'discarding event for $itemId',
      );
      _discardActiveEvent(itemId);
    }
    _dirty = true;

    _notifyDeferred();
    _persistPlayLog();

    // _accumulatedPlayMs is deliberately NOT reset here (only recordPlayStart
    // and recordSeek reset it): MediaPlayerPage.dispose() calls recordPlayStop
    // BEFORE its final _saveCurrentPosition(), whose threshold gate re-reads
    // the accumulator of the segment finalised just above.
    _activeItemId = null;
  }

  /// Returns true if the **current segment**'s accumulated play time meets
  /// the minimum threshold.
  ///
  /// A segment runs from the last [recordPlayStart] or [recordSeek] until
  /// the next [recordSeek] or session end. Threshold = [kMinPlaySeconds]
  /// seconds, capped at the item's total duration so items shorter than
  /// the threshold always count.
  bool _currentSegmentMeetsThreshold() {
    final prefs = di<SharedPreferencesWithCache>();
    final minSeconds = prefs.getInt(kMinPlaySeconds) ?? defaultMinPlaySeconds;
    final configuredMs = minSeconds * 1000;

    // If the item is shorter than the threshold it auto-passes — the child
    // must have heard most of it to reach the end at all.
    final thresholdMs =
        (_totalItemDurationMs > 0 && _totalItemDurationMs < configuredMs)
        ? _totalItemDurationMs
        : configuredMs;

    return _accumulatedPlayMs >= thresholdMs;
  }

  /// Removes the most-recently-started (incomplete) event for [itemId].
  /// Used when a session is discarded because it was too short.
  void _discardActiveEvent(String itemId) {
    final stats = _statsById[itemId];
    if (stats == null || stats.playEvents.isEmpty) return;

    final events = List<PlayEvent>.from(stats.playEvents)..removeLast();
    if (events.isEmpty) {
      _statsById.remove(itemId);
    } else {
      _statsById[itemId] = stats.copyWith(playEvents: events);
    }
  }

  bool _persistIfDirty() {
    if (!_dirty) return false;
    final itemId = _activeItemId;
    if (itemId != null) _updateActiveEvent(itemId);
    _persistPlayLog();
    return true;
  }

  void _updateActiveEvent(String itemId) {
    final stats = _statsById[itemId];
    if (stats == null || stats.playEvents.isEmpty) return;

    // Clamp both values to the declared item duration. just_audio's interpolation
    // timer can tick position a few milliseconds past the metadata duration, so
    // raw _accumulatedPlayMs may slightly exceed _totalItemDurationMs. Clamping
    // keeps stored values consistent: fraction stays in [0.0, 1.0] and
    // duration_ms never exceeds the item's declared length.
    final fraction = _totalItemDurationMs > 0
        ? (_accumulatedPlayMs / _totalItemDurationMs).clamp(0.0, 1.0)
        : 0.0;
    final clampedDurationMs = _totalItemDurationMs > 0
        ? _accumulatedPlayMs.clamp(0, _totalItemDurationMs)
        : _accumulatedPlayMs;

    final events = List<PlayEvent>.from(stats.playEvents);
    final last = events.last;
    events[events.length - 1] = PlayEvent(
      startedAt: last.startedAt,
      durationMs: clampedDurationMs,
      playCountFraction: fraction,
    );
    _statsById[itemId] = stats.copyWith(playEvents: events);
  }

  /// Updates the title on the [HearingStats] for [itemId] if it has changed.
  void _refreshTitle(String itemId, String currentTitle) {
    final stats = _statsById[itemId];
    if (stats == null || stats.title == currentTitle) return;

    _log.info('Updated stale title for $itemId → "$currentTitle"');
    _statsById[itemId] = stats.copyWith(title: currentTitle);
    _dirty = true;
  }

  // ── Internal: persistence ──────────────────────────────────────────────────

  /// Persists a snapshot of the in-memory [_statsById] through the
  /// [SaveDocWriter].
  ///
  /// Fire-and-forget: the writer coalesces rapid calls into a single rev-safe
  /// put and retries on conflict. Callers that must block until the write has
  /// landed `await` the returned future ([SaveDocWriter.settle]); the rest
  /// ignore it. The build closure constructs a fresh [PlayLog] from the current
  /// [_statsById], stamped with the writer's latest rev — so no second copy of
  /// the document is held, and on a conflict retry it is simply rebuilt from the
  /// (possibly reloaded) stats against the fresh rev. Replaces the old
  /// hand-rolled `_persistChain` + `_rev` tracking.
  ///
  /// The returned future never fails: a write the writer gives up is logged and
  /// leaves the state dirty. Most callers do not await it, and an unhandled
  /// error would put the red error overlay in front of the child.
  Future<void> _persistPlayLog() {
    final uuid = _deviceUuid;
    final writer = _writer;
    if (uuid == null || writer == null) return Future.value();
    writer.save(
      (rev) => PlayLog(
        id: PlayLog.docIdFor(uuid),
        deviceId: uuid,
        items: _buildItems(),
        rev: rev,
      ),
    );
    _dirty = false;
    return writer.settle().onError<Object>((error, stackTrace) {
      _log.severe('Play log not written', error, stackTrace);
      _dirty = true;
    });
  }

  /// Builds the playlog item map from the in-memory stats. Invoked at write
  /// time (inside the persist mutation), so the persisted snapshot reflects the
  /// latest [_statsById] — matching the previous "build from stats on persist"
  /// model.
  Map<String, PlayLogItem> _buildItems() {
    final items = <String, PlayLogItem>{};
    for (final entry in _statsById.entries) {
      final stats = entry.value;
      items[entry.key] = PlayLogItem(
        title: stats.title,
        events: stats.playEvents
            .map(
              (e) => PlayLogEvent(
                startedAt: e.startedAt,
                durationMs: e.durationMs,
                playCountFraction: e.playCountFraction,
              ),
            )
            .toList(),
      );
    }
    return items;
  }

  /// Merges an external change of the playlog document into [_statsById] — a
  /// companion purge after a catalog deletion, an admin wipe (null doc), or
  /// another device writing to it.
  ///
  /// What someone else removed stays removed. Kept are the segment being heard
  /// right now, also when its item or the whole document was removed, and what
  /// is not written yet: replacing the stats instead would hand out the time
  /// just heard again.
  void _onPlayLogExternalChange(CouchDocumentBase? doc) {
    final theirs = doc is PlayLog ? doc.items : const <String, PlayLogItem>{};
    final runningId = _sessionCompleted ? null : _activeItemId;
    if (runningId != null) _updateActiveEvent(runningId);

    final merged = <String, HearingStats>{};
    for (final itemId in {...theirs.keys, ..._statsById.keys}) {
      final ours = [...?_statsById[itemId]?.playEvents];
      final base = _eventsOf(_stored[itemId]);
      final external = _eventsOf(theirs[itemId]);

      // Set aside: it has to stay the last event of its item.
      PlayEvent? running;
      if (itemId == runningId && ours.isNotEmpty) {
        running = ours.removeLast();
        for (final list in [base, external]) {
          final i = list.lastIndexWhere(
            (e) => e.startedAt == running!.startedAt,
          );
          if (i >= 0) list.removeAt(i);
        }
      }

      final events = [..._mergeEvents(base, ours, external), ?running];
      if (events.isEmpty) continue;
      merged[itemId] = HearingStats(
        itemId: itemId,
        title: itemId == _activeItemId
            ? _activeItemTitle
            : theirs[itemId]?.title ?? _statsById[itemId]!.title,
        playEvents: events,
      );
      if (!listEquals(events, _eventsOf(theirs[itemId]))) _dirty = true;
    }

    _stored = theirs;
    _statsById
      ..clear()
      ..addAll(merged);
    _notifyDeferred();
  }

  /// Three-way merge of the events of one item, identified by their start.
  List<PlayEvent> _mergeEvents(
    List<PlayEvent> base,
    List<PlayEvent> ours,
    List<PlayEvent> theirs,
  ) {
    // The start has a resolution of one second, so count repetitions.
    Map<(String, int), PlayEvent> keyed(List<PlayEvent> events) {
      final seen = <String, int>{};
      return {
        for (final e in events)
          (e.startedAt, seen.update(e.startedAt, (n) => n + 1, ifAbsent: () => 0)):
              e,
      };
    }

    final baseByKey = keyed(base);
    final ourByKey = keyed(ours);
    final theirByKey = keyed(theirs);
    final result = <PlayEvent>[];
    for (final MapEntry(:key, value: their) in theirByKey.entries) {
      final our = ourByKey[key];
      if (our != null) {
        result.add(our != baseByKey[key] ? our : their);
      } else if (!baseByKey.containsKey(key)) {
        result.add(their);
      }
    }
    for (final MapEntry(:key, value: our) in ourByKey.entries) {
      if (!theirByKey.containsKey(key) && our != baseByKey[key]) {
        result.add(our);
      }
    }
    return result;
  }

  // ── Internal: archival ─────────────────────────────────────────────────────

  /// Archives events older than 31 days into the playlog_archive document,
  /// then prunes them from the in-memory stats and the playlog doc.
  ///
  /// Nothing is pruned unless the archive was written: otherwise everything
  /// stays and the next start tries again.
  Future<void> _archiveAndPrune() async {
    final uuid = _deviceUuid;
    if (uuid == null) return;

    final cutoff = DateTime.now().subtract(
      const Duration(days: _pruneOlderThanDays),
    );
    final oldEvents = <String, ({List<PlayEvent> events, String title})>{};

    for (final entry in _statsById.entries) {
      final stats = entry.value;
      final old = [
        for (final e in stats.playEvents)
          if (DateTime.parse(e.startedAt).isBefore(cutoff)) e,
      ];
      if (old.isNotEmpty) {
        oldEvents[entry.key] = (events: old, title: stats.title);
      }
    }

    if (oldEvents.isEmpty) return;

    _log.info('Archiving old events for ${oldEvents.length} item(s)');

    // Read-modify-write the archive rev-safely: load the existing archive,
    // aggregate the old events into it, and put — retrying on conflict (the
    // archive is otherwise only touched at startup, so a one-shot update is the
    // right tool rather than a long-lived writer).
    PlayLogArchive? update(PlayLogArchive? current) {
      final base = current ?? PlayLogArchive(deviceId: uuid);
      final archiveItems = Map<String, PlayLogArchiveItem>.from(base.items);
      for (final entry in oldEvents.entries) {
        final itemId = entry.key;
        final (:events, :title) = entry.value;
        final existing = archiveItems[itemId] ?? const PlayLogArchiveItem();

        int totalPlayCount = existing.totalPlayCount;
        int totalDurationMs = existing.totalDurationMs;
        String firstPlayed = existing.firstPlayed;
        String lastPlayed = existing.lastPlayed;
        // Use the current item title (already up to date via _refreshTitle).
        String archiveTitle = title.isNotEmpty ? title : existing.title;
        final monthly = Map<String, PlayLogMonthlyBucket>.from(
          existing.monthly,
        );

        for (final e in events) {
          totalPlayCount++;
          totalDurationMs += e.durationMs;

          // First/last played.
          if (firstPlayed.isEmpty || e.startedAt.compareTo(firstPlayed) < 0) {
            firstPlayed = e.startedAt;
          }
          if (lastPlayed.isEmpty || e.startedAt.compareTo(lastPlayed) > 0) {
            lastPlayed = e.startedAt;
          }

          // Monthly bucket.
          final dt = DateTime.parse(e.startedAt);
          final monthKey =
              '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
          final bucket = monthly[monthKey] ?? const PlayLogMonthlyBucket();
          monthly[monthKey] = PlayLogMonthlyBucket(
            playCount: bucket.playCount + 1,
            durationMs: bucket.durationMs + e.durationMs,
          );
        }

        archiveItems[itemId] = PlayLogArchiveItem(
          totalPlayCount: totalPlayCount,
          totalDurationMs: totalDurationMs,
          firstPlayed: firstPlayed,
          lastPlayed: lastPlayed,
          title: archiveTitle,
          monthly: monthly,
        );
      }

      return PlayLogArchive(
        id: PlayLogArchive.docIdFor(uuid),
        deviceId: uuid,
        items: archiveItems,
        rev: base.rev,
      );
    }

    // No error leaves this method: init must not fail after the archive was
    // written, see [init].
    try {
      final saved = await di<DocStore>().update<PlayLogArchive>(
        PlayLogArchive.docIdFor(uuid),
        update,
      );
      if (saved == null) {
        _log.severe('Play log archive not written, keeping the old events');
        return;
      }
    } catch (e, st) {
      _log.severe('Play log archive not written, keeping the old events', e, st);
      return;
    }
    _log.info('Archived ${oldEvents.length} item(s) into playlog_archive');

    for (final MapEntry(key: itemId, value: archived) in oldEvents.entries) {
      final stats = _statsById[itemId];
      if (stats == null) continue;
      _statsById[itemId] = stats.copyWith(
        playEvents: [
          for (final e in stats.playEvents)
            if (!archived.events.contains(e)) e,
        ],
      );
    }
    _statsById.removeWhere((_, v) => v.playEvents.isEmpty);

    // Persist pruned playlog.
    _dirty = true;
    await _persistPlayLog();
  }

  // ── Utilities ──────────────────────────────────────────────────────────────

  // ── Global constraint loading ──────────────────────────────────────────────────

  Future<void> _initGlobalConstraints() async {
    final db = di<DartCouchDb>();
    // No catch: a missing document means no rule, a failed read does not.
    final doc = await db.get(GlobalConstraints.docId);
    _globalConstraint = (doc as GlobalConstraints?)?.hearingConstraint;
    _log.info(
      'Loaded global constraint: '
      '${_globalConstraint != null ? "active" : "none"}',
    );

    _globalConstraintsSub = db
        .useDoc(GlobalConstraints.docId)
        .listen(
          (doc) {
            final newConstraint =
                (doc as GlobalConstraints?)?.hearingConstraint;
            if (newConstraint != _globalConstraint) {
              _log.info('Global constraint changed via CouchDB subscription');
              _globalConstraint = newConstraint;
              _notifyDeferred();
            }
          },
          // Keep the last known rule.
          onError: (Object e) =>
              _log.warning('global-constraints stream error: $e'),
        );
  }

  // ── Holiday calendar loading ───────────────────────────────────────────────

  Future<void> _initHolidayCalendar() async {
    final db = di<DartCouchDb>();
    try {
      final doc = await db.get(HolidayCalendar.docId);
      _holidayCalendar = doc is HolidayCalendar ? doc : null;
      _log.info(
        'Holiday calendar: ${_holidayCalendar?.entries.length ?? 0} entries',
      );
    } catch (e) {
      _log.warning('Failed to load holiday-calendar: $e');
    }

    _holidayCalendarSub = db.useDoc(HolidayCalendar.docId).listen(
      (doc) {
        final calendar = doc is HolidayCalendar ? doc : null;
        final changed = !listEquals(
          calendar?.entries ?? const <HolidayEntry>[],
          _holidayCalendar?.entries ?? const <HolidayEntry>[],
        );
        _holidayCalendar = calendar;
        if (changed) {
          _log.info('Holiday calendar changed via CouchDB subscription');
          _notifyDeferred();
        }
      },
      // Keep the last known calendar.
      onError: (Object e) => _log.warning('holiday-calendar stream error: $e'),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _globalConstraintsSub?.cancel();
    _holidayCalendarSub?.cancel();
    // The writer's lifetime is owned by [DocStore]; just detach our callback.
    _writer?.onExternalChange = null;
    _writer?.onSaved = null;
    _persistTimer?.cancel();
    _refreshTimer?.cancel();
    liveTicker.dispose();
    super.dispose();
  }

  /// Notify listeners outside of build/dispose, to avoid calling setState()
  /// there.
  ///
  /// Between frames a microtask does that. Waiting for the next frame would
  /// not: with the screen off there is none, and running playback would not
  /// learn about a rule change.
  void _notifyDeferred() {
    void notify() {
      if (!_disposed) notifyListeners();
    }

    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.idle) {
      scheduleMicrotask(notify);
    } else {
      binding.addPostFrameCallback((_) => notify());
    }
  }

  /// Formats a DateTime as ISO 8601 local datetime string without offset
  /// (e.g. "2026-03-30T14:05:00"), matching EC-09.
  String _formatLocalDateTime(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$y-$m-${d}T$h:$min:$s';
  }
}

/// Thin [ChangeNotifier] whose [notifyListeners] is callable from outside its
/// own class via [fire]. Used so [HearingStatsService] can expose a
/// secondary notifier ([HearingStatsService.liveTicker]) without subclassing.
class _PublicNotifier extends ChangeNotifier {
  void fire() => notifyListeners();
}
