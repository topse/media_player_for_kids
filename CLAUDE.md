# Media Player for Kids

## Scope of this document

This file (and the per-package `CLAUDE.md`s under `packages/*/`) captures **requirements and decisions** with high priority:

- *What* the system must do — behavior contracts.
- *Why* a particular choice was made — especially decisions that prevent regressions, fix past bugs, or document trade-offs.
- Cross-cutting facts a future contributor cannot reasonably re-derive from reading the code.

It does **not** describe *how* behaviors are implemented. Implementation details — current data structures, method signatures, internal timers, magic numbers, file layout under `lib/` — belong in the code and in code comments next to the relevant lines. If you find yourself documenting a function's internal mechanics here, move it into a docstring on that function instead.

Scope split between files:

- **This file (root)**: cross-package contracts — the constraint DSL, evaluation semantics, the data model that lives in `packages/shared/`, and anything both apps must agree on.
- **`packages/player/CLAUDE.md`**: requirements that apply to the child-facing Android player only.
- **`packages/companion/CLAUDE.md`**: requirements that apply to the parent's desktop companion only.

## Changelogs

`packages/player/CHANGELOG.md` and `packages/companion/CHANGELOG.md` record user-visible changes per release, in German. Keep them short: one headline-style bullet per change, no sub-bullets, no explanations, no implementation details — the why belongs in commits, code comments and this file.

## No timers without a compelling reason

Do not introduce new timers, periodic jobs or polling without a compelling reason. Prefer hooking into existing events (lifecycle changes, pause, seek, page exit, stream/replication events) and reconciling state when such an event arrives. If a timer really seems necessary, name the concrete failure it prevents and get agreement first — never add one as a "while we're at it" extra. This has gone wrong several times: periodic work caused the player's mid-playback lag (see `packages/player/CLAUDE.md`, "Performance contracts"), and a proposed periodic audiobook-position save would have produced a new revision of a replicated document every 30 s while the event-driven save points already covered the need.

## Project Overview

A two-app system for curated children's media playback with parental controls:

- **Player app** (`packages/player/`): Android app for children to browse and play audio content
- **Companion app** (`packages/companion/`): Desktop app for parents to manage content and settings
- **Shared package** (`packages/shared/`): Common models, constraints DSL, and utilities

### Tech Stack

- Flutter / Dart
- CouchDB with offline-first replication (`dart_couch_widgets`)
- `just_audio` + `audio_service` for playback
- `dart_mappable` for JSON serialization
- `watch_it` for dependency injection

## Feature: Hearing Constraints (Hörregeln)

Parental controls that limit when, how often, and how long children can listen to specific media items or folders.

### Constraint DSL

Constraints are a composable tree of nodes stored as JSON on `MediaBase.hearingConstraint`. The discriminator key is `!constraint_type`.

**Node types:**

| Type | Purpose |
|---|---|
| `PlayCountConstraint` | Max N plays per time window |
| `PlayDurationConstraint` | Max N minutes per time window |
| `FolderItemCountConstraint` | Max N distinct children started per window |
| `TimeOfDayConstraint` | Allowed only during HH:mm–HH:mm (supports overnight) |
| `DayOfWeekConstraint` | Allowed only on specified ISO weekdays, optionally also on holidays (`includeHolidays`) |
| `DateRangeConstraint` | Allowed only within a date range |
| `LogicalAndConstraint` | All children must pass (worst-case) |
| `LogicalOrConstraint` | At least one child must pass (best-case) |
| `LogicalNotConstraint` | Inverts inner result (allowed↔blocked, warning stays) |

**Time windows** (`TimeWindowType`): `perDay`, `perWeek`, `perMonth`, `sinceDate`, `rollingHours`

**Play counting is fractional:** `PlayCountConstraint` sums `playCountFraction` over the window — a 10 % listen consumes 0.1 plays, and a session split into several segments by seeks consumes the fraction actually heard, never one count per segment. (There is no per-event count mode; an earlier `CountMode` design was never implemented.)

### Holiday Calendar (Ferien & Feiertage)

One replicated `holiday-calendar` document holds the holidays; the companion is the only writer. Entries are inclusive local calendar days (`yyyy-MM-dd`), so evaluation needs no time zone handling.

- `includeHolidays` is **additive**: a holiday counts like an eighth weekday next to `allowedDays`, it does not replace the actual weekday. (With "replace", every existing "Mo–Fr" rule would silently lock on holidays.) "Less on holidays" is expressed with `LogicalNotConstraint`.
- A missing or empty calendar means **no holidays are known**, i.e. the plain weekday rule — not "allowed", which would grant the holiday budget every day.
- The calendar is injected into `ConstraintEvaluator` by the caller. In the player every evaluation must use the evaluator of `HearingStatsService`; a bare `ConstraintEvaluator()` compiles but ignores holidays.
- Apps older than this feature ignore the flag and can drop it when they rewrite an item, so update the players before using it in rules.

### Evaluation Semantics — Nearest Wins

- `ConstraintEvaluator` is purely synchronous — all data injected by caller
- `evaluateWithAncestors()` uses **nearest-wins** semantics: walks from item upward, evaluates the **first** (nearest) node with a `hearingConstraint`, and returns that result
  - If the item has its own constraint → only that is evaluated
  - Otherwise the nearest ancestor folder with a constraint is used
  - If no constraint exists in the entire chain → allowed
- **Folder-level pool.** When the nearest-wins holder is a folder, evaluation aggregates play events across **all descendant items** of that folder — direct children and, transitively, everything nested inside sub-folders. Folder constraints are a shared budget across the whole subtree, not a per-item limit — this also applies when the folder itself is passed as the "item" (e.g. for indicators while the kid is browsing inside it). (Pooling only direct children was a bug: a constraint on a folder whose direct children are sub-folders — which never carry play events themselves — left the pool permanently empty, so the count never advanced, the app-bar indicator sat at 0 %, and playback was never blocked.)
- `findNearestConstraintHolder()` static helper returns which node owns the effective constraint (used by companion UI for "inherited from" indicators)
- Fail-open: null stats → `allowed`, unknown constraint type → `allowed`

**Remaining allowance semantics for logical operators** (critical — past bug source):
- `_allowanceAnd`: if **any** child evaluates to `blocked` (including non-time-based nodes like `DayOfWeekConstraint`), return `0` — the AND branch is gated off and contributes no time
- `_allowanceOr`: only count **passing** (non-blocked) branches; a blocked branch is skipped entirely; if ALL branches are blocked return `0`; a passing branch without a time limit makes the whole OR unlimited (`null`), e.g. OR(Monday, 10 min/day) has no limit on Mondays
- Without this, a blocked `DayOfWeekConstraint` returns `null` from `_allowance` (not time-based) and is silently ignored, causing its sibling `PlayDurationConstraint` to bleed through as if the branch were active — e.g. OR(AND(Mon-Fri, 1min), AND(Sat-Sun, 3min)) on Monday would incorrectly give 3 min allowance instead of 1 min

### Play Event Tracking

Each contiguous play segment that survives the minimum-play threshold records a `PlayEvent` with:
- `startedAt`: ISO 8601 local datetime
- `durationMs`: Actual playback milliseconds (position-based, not wall-clock)
- `playCountFraction`: Fraction of total item heard (0.0 to 1.0)

The item `title` (MediaItem name at recording time, survives deletion/rename) is stored once per item on the play-log entry, not per event. There is no per-event "completed" flag — natural playlist completion matters only at recording time: a completing segment is never discarded, regardless of duration.

**Minimum play threshold (cross-cutting contract):** The play log only stores `PlayEvent` records for **contiguous play segments** that meet the admin-configured minimum threshold; shorter segments are discarded. Per-item, per-folder, and global constraints all read from the same filtered event stream, so they share the same threshold semantics. Natural completions are never discarded regardless of duration. The per-segment rule, skip-resets-segment behavior, and worked examples are described in [packages/player/CLAUDE.md](packages/player/CLAUDE.md) (the player is the only writer).

**Storage layout (data-model decision):** play stats are stored as a single replicated `playlog-<deviceUuid>` document per device, structured by `itemId`. Events older than 31 days are aggregated into `playlog_archive-<deviceUuid>` (per-item monthly buckets) so the live playlog never grows unbounded. Events are pruned from the playlog only after the archive write succeeded. An external change of the playlog (e.g. a companion purge) must never discard the running or not yet written segments. Both documents are consumed by the companion for statistics.

**Audiobook resume positions** use the same per-device pattern: a replicated `playposition-<deviceUuid>` document keyed by `itemId`, with each entry carrying the item `title` plus either a resume `position` (track + seconds) or a `done` marker. Replicated (not `_local/...`) so the companion can purge entries when items are deleted (see Catalog deletion below) and so positions survive a reinstall via replication. The player is the only writer.

**Catalog deletion (companion-only contract):** when the companion deletes media items, it must remove any matching entries from every `playposition-<deviceUuid>` document immediately. Additionally, the companion's startup `repairDatabase` sweep drops orphaned entries from `playlog-<uuid>` and `playposition-<uuid>` (catches out-of-band deletions, e.g. via Fauxton, and races where the immediate purge didn't reach a device). `playlog_archive-<uuid>` is intentionally *not* swept: archive items carry their own preserved `title` and represent the long-term listening record, which should remain meaningful after the original item is gone. The live PlayLog/PlayLogItem `title` field primarily survives renames in flight.

### Constraint Enforcement (contracts)

Enforcement happens at three levels — all are required behavior the player implements:

- **Hard gate at play start.** A blocked item must not load audio, must not record stats, and must close the player. `FolderItemCountConstraint` gates only this start: the title already playing used its own slot and must not be cut off by it, also when combined with other rules.
- **Mid-playback enforcement with grace period.** Once allowance is exhausted mid-playback, the kid may finish the current item *only* if the remaining item duration is within the admin-configured grace period ("Kulanzzeit"); otherwise playback stops and the player closes. Grace period applies equally to per-item and global constraints. Player-specific details (how remaining duration is measured, repeat-mode carve-out) are in [packages/player/CLAUDE.md](packages/player/CLAUDE.md).
- **Soft visual hint in the grid.** Items must show a child-friendly indicator when they are blocked (dark + lock icon) or when the kid's remaining allowance — including the grace period — is no longer enough to hear the item to its natural end (small red timer icon in the bottom-left). Otherwise no marker is shown. No text — the indicator must be readable to non-reading children. The "cannot finish" check uses the same most-restrictive-wins combine of per-item and global allowance as everywhere else.

The unified remaining-ratio measure (duration → `remainingMs / itemDurationMs`, count → fractional plays remaining, folder-item-count → remaining slots; see `remainingPlayRatioWithAncestors()` in `constraint_evaluator.dart`) is no longer used to drive the grid hint, but still feeds the app-bar allowance indicator.

**Combining per-item and global constraints.** A per-item nearest-wins constraint and the global constraint (when configured) are combined using most-restrictive-wins semantics: blocked beats warning beats allowed; remaining-allowance and used-ratio take the smaller and larger respectively. This combine rule must live in a single shared helper in `ConstraintEvaluator` — every consumer (gates, indicators, timers) delegates there rather than re-implementing it. Constraints that are not quantifiable as a "% used" (`TimeOfDay`, `DayOfWeek`, `DateRange`, `NOT`) contribute to gating but not to indicators.

### Admin Overrides and Settings

Admin can bypass constraint enforcement for emergency / troubleshooting:

- `ignoreConstraints`: bypasses all constraint checks (per-item, per-folder, and global).
- `ignoreDateSettings`: bypasses `fromDateTime`/`toDateTime` visibility.

While either override is active, the player must show a visible warning so the override is not forgotten.

Admin-configurable thresholds shared with the constraint subsystem:

- Minimum-play seconds (default 15): the per-segment threshold (see Play Event Tracking).
- Grace period in minutes (default 5): how much of an item the kid may finish past an exhausted allowance.

### Device Identity and Kid Name

Each device has a profile UUID. A `DeviceIdentity` document (`device-id-<uuid>`) stores the UUID and `kidName`. The kid name must be collected at first startup after login if missing (blocking) and is used by the companion to label per-device statistics.

**Profile reuse on a replacement device.** All replicated per-device data — `device-id-`, `playlog-`, `playlog_archive-`, `playposition-<uuid>` — is keyed by this UUID, so a new device that adopts an existing UUID inherits listening statistics, audiobook positions, and the already-consumed constraint budget (constraint counters only read the own device's playlog — a fresh UUID would reset them). On a fresh install the player therefore offers the existing profiles (read from the **server**, so the parent can choose right after login instead of after the long initial sync) alongside "create new profile". Requirements:

- Nothing (no UUID in prefs, no `DeviceIdentity` doc) is written before that choice — a throwaway profile must never be created.
- After adopting a profile, the per-device services must not start until that profile's documents have arrived locally in at least the revision the server had at choice time. Starting earlier would create fresh per-device docs that conflict with the incoming ones, and the conflict resolver would silently drop one side's history. The pending document list is persisted so the wait survives restarts and works offline; once complete, later starts are not delayed. (The very first login itself already requires the server — dart_couch refuses it offline.)
- While waiting for the adopted profile's documents, the player must show real replication progress and surface replication errors (e.g. storage full). The documents usually arrive only late in the long initial sync, so a bare "n of 4 documents" counter looks frozen and hides failures.
- The dialog must warn that a profile may only be active on one device at a time: two devices writing the same per-device docs produce replication conflicts, and the conflict resolver keeps only one side. This is informational; the parent may still choose it.
- Device-local settings (admin password, audio-device volume limits, grid columns, minimum-play threshold, grace period, overrides) live in SharedPreferences and are **not** carried over.

### Test Coverage

The behaviour contracts in this document are guarded by tests in `packages/shared/test/constraints/` — `constraint_evaluator_test.dart` covers node types, time windows, nearest-wins, remaining allowance, and complex OR/AND interaction; `constraint_description_test.dart` covers the German text summaries; `holiday_calendar_test.dart` covers the holiday date matching. Treat these tests as a regression net for any change to the constraint DSL or evaluation semantics.
