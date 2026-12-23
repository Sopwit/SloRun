# SLR-D-001 — Advanced Analytics, Personal Records & Performance Intelligence Validation

## 1. Baseline & Schema Migration Preflight

SLR-D-001 builds directly on commit `89d8d5c` (`SLR-C-001` structured training and workout engine: native SwiftUI, Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, minimum deployment target iOS 17.0, zero third-party dependencies, Core Location `RunTracker`, MapKit route presentation, SwiftData V1–V5, and 225 compiled test declarations).

### `RunSchemaV4.swift` Preflight Audit

Inspection of `git log -p -- Slorun/Persistence/Models/RunSchemaV4.swift` confirmed:

- During SLR-C-001 (`89d8d5c`), **none** of the four historical `RunSchemaV4` `@Model` definitions (`StoredRun`, `StoredRunContent`, `StoredPlan`, `StoredWorkout`) or `versionIdentifier` (`4.0.0`) were modified.
- The sole edit in `RunSchemaV4.swift` was relocating `RunMigrationPlan` and the top-level active-schema `typealias` declarations (`StoredRun`, `StoredRunContent`, `StoredPlan`, `StoredWorkout`) into `RunSchemaV5.swift` when extending the lightweight migration chain (`V1 → V2 → V3 → V4 → V5`).
- `RunSchemaV1` through `RunSchemaV5` remain completely unchanged in SLR-D-001. No V6 schema or redundant analytics database was introduced; all analytics derive deterministically from existing V5 records.
- Both the existing `schemaV4ToV5LightweightMigrationPreservesExistingData` test and the new `legacyV4MigratedRecordsIntegrateWithAnalyticsWithoutDataLoss` test compile cleanly. Runtime execution of on-disk migration tests remains **DEFERRED** per project owner policy (no Simulator runtime or connected device).

---

## 2. Analytics Domain Architecture

All pure calculation logic extends the centralized `RunStatistics` namespace without duplicating statistical systems or coupling domain calculations to SwiftUI views or SwiftData contexts:

- `Slorun/Core/Analytics/AnalyticsModels.swift`: data quality wrappers (`AnalyticsMeasurementQuality`, `AnalyticsValue<T>`), lightweight non-faulting `AnalyticsRunSummary`, selective `AnalyticsRunDetail`, time range & calendar interval types, chart bucket models, calendar day/month models, and history filter/sort query models.
- `Slorun/Core/Analytics/PersonalRecordEngine.swift`: centralized 9-record evaluator replaying `RunTracker`'s exact anchored deadband and segment continuity gates on accepted GPS tracks, recorded splits, and whole-run metrics.
- `Slorun/Core/Analytics/WorkoutAndTrainingAnalytics.swift`: deterministic engines for Goal Analytics, Structured Workout Analytics, Training Adherence Analytics, and two-run Comparison Assessment.
- `Slorun/Core/Analytics/AnalyticsCoordinator.swift`: `@MainActor @Observable` coordinator managing bounded LRU detail/snapshot caches, `RunStore.dataRevision`-driven invalidation, and cancellable off-`MainActor` payload decoding.
- `Slorun/Features/Progress/RunStatistics.swift`: preserves all existing `ProgressPeriod` (`[.week, .month]`), `DistanceSample`, `RunPeriodSummary`, `period(_:history:now:calendar:)`, `preparationEstimate(targetMeters:history:now:)`, `longestRun(_:)`, and `fastestKilometer(_:)` entry points while exposing unified facades for SLR-D-001 analytics.

---

## 3. Metric Definitions & Data Quality Policy

Every significant calculated metric uses an explicit definition and `AnalyticsMeasurementQuality` classification (`.exact`, `.derived`, `.approximate`, `.incomplete`, `.unavailable`):

| Metric | Mathematical Definition | Quality / Missing-Data Behavior |
| --- | --- | --- |
| **Total Distance** | $\sum \text{distanceMeters}$ across valid non-sample saved runs in period | `.exact` (`0` when period has 0 runs) |
| **Total Active Duration** | $\sum \text{activeSeconds}$ (monotonic running time excluding pauses) | `.exact` (`0` when period has 0 runs) |
| **Total Elapsed Duration** | $\sum (\text{endedAt} - \text{startedAt})$ across runs where wall span $\ge \text{activeSeconds}$ | `.derived` when all runs valid; `.incomplete` when backward clock shifts invalidate subset; `.unavailable` if none valid |
| **Run Count & Active Days** | Count of valid saved runs and distinct `calendar.startOfDay(for: startedAt)` days | `.exact` |
| **Average Distance / Run** | $\text{totalDistanceMeters} / \text{runCount}$ when $\text{runCount} > 0$ | `.derived`; `.unavailable` (`nil`, never `0`) when $\text{runCount} = 0$ |
| **Weighted Average Pace** | $\left(\sum_{d_i > 0, t_i > 0} t_i\right) / \left(\sum_{d_i > 0, t_i > 0} d_i / 1000\right)$ | `.derived` (or `.incomplete` if 0-distance runs exist); **never** an unweighted mean of per-run paces; `.unavailable` when no positive distance |
| **Longest Recorded Run** | $\max_{d_i > 0} d_i$ within period | `.exact`; `.unavailable` when empty |
| **Elevation Gain** | $\sum \text{elevationGainMeters}$ across runs with non-nil GPS altitude | `.approximate` when all runs have `elevationIsComplete == true`; `.incomplete` with explicit complete/partial/missing counts otherwise; `.unavailable` (`nil`, never `0`) when unmeasured |
| **Goal Completion Rate** | $\text{achievedExplicitGoals} / (\text{achievedExplicitGoals} + \text{incompleteExplicitGoals})$ | Excludes open Free Runs (`.open`), legacy `nil`-goal runs, and unreadable goal rows from denominator |
| **Completed Structured Workouts** | Count of runs whose decoded `StructuredWorkoutResult.status == .completed` | Excludes `.completedWithSkips`, `.partial`, and `.notStarted` from full-completion count |

---

## 4. Calendar & Time Range Semantics

- **Supported Ranges**: `Week`, `Month`, `Year`, `All Time`, and `Custom(start: Date, end: Date)` (with automatic chronological normalization if `start > end`).
- **Authoritative Grouping Timestamp**: Every activity is grouped strictly by `startedAt` evaluated in the active `Calendar` and `TimeZone`. Runs spanning local midnight remain a single undivided activity attributed to their start day (`midnightSpanningRunCount` is tracked explicitly).
- **DST, Leap Years & Month Lengths**: All day, week, month, and year progressions step via `calendar.date(byAdding:value:to:)` and `calendar.dateInterval(of:for:)` rather than fixed `86_400`-second arithmetic, preserving exact boundaries across 23-hour/25-hour DST transitions, 29-day leap Februaries, and `calendar.firstWeekday` conventions.
- **Future Timestamps**: Runs with `startedAt > now` are excluded from current totals and tracked in `excludedFutureRunCount`.
- **Honest Period Comparisons**:
  - Partial in-progress periods (`Week`, `Month`, `Year`) compare strictly against the **equivalent elapsed day + time-of-day window** of the immediately preceding period, requiring saved history reaching `priorStart`.
  - Comparisons across unequal month or leap-year lengths (e.g., Day 30 of March vs 28-day February) clamp cleanly and set `hasLengthDifferenceWarning = true` with explicit day-count labeling.
  - `All Time` marks prior-period comparison `.notApplicable`.

---

## 5. Personal Record Engine & Accuracy Limitations

`PersonalRecordEngine` evaluates nine categories:

1. **Fastest 1 km** (`1,000.0 m`)
2. **Fastest 1 mile** (`1,609.344 m`)
3. **Best 5K Effort** (`5,000.0 m`)
4. **Best 10K Effort** (`10,000.0 m`)
5. **Half Marathon** (`21,097.5 m`)
6. **Marathon** (`42,195.0 m`)
7. **Longest Run** (whole-activity distance)
8. **Longest Active Duration** (whole-activity active time)
9. **Highest Elevation Gain** (whole-activity complete-coverage GPS elevation gain)

### Eligibility & Non-Fabrication Rules

- **Measurement Bases**:
  - `.wholeActivity`: exact `distanceMeters`, exact `activeSeconds`, complete-coverage `elevationGainMeters` (`elevationIsComplete == true`), or unscaled whole-run duration when an unpaused run (`pausedSeconds <= 5 s`) finishes within `[D, D × 1.015]`.
  - `.completeSplit`: recorded completed 1,000 m split (`StoredRun.fastestKilometerSeconds` / `RunSplit`).
  - `.rollingTrackEffort`: two-pointer sliding window over `RunTracker`-reconstructed cumulative GPS distance checkpoints requiring:
    1. Reconstructed route total matching `metrics.distanceMeters` within `max(15 m, 2%)`.
    2. Boundary interpolation step $\le \min(100\text{ m}, \max(60\text{ m}, 0.015 D))$ and no internal single-step gap $> 200\text{ m}$.
    3. Continuous unpaused execution: single unbroken GPS `segment`, or monotonic wall-clock span within `5 s` of active duration.
    4. Realistic human pace sanity gate (`90...1800` s/km).
  - `.approximate` (**never** labeled or counted as a verified Personal Best): multi-segment/paused GPS tracks or contiguous 1,000 m active split sums (5 splits for 5K, 10 splits for 10K) when continuous GPS route verification is unavailable.
  - `.unsupported` / `.noQualifyingActivity`: reported honestly when runs lack sufficient distance or GPS point resolution.
- **No Extrapolation**: Average pace from a longer run (e.g., 12 km without route/splits) is **never** scaled down to infer a 5K, 10K, or 1-mile time. Intermediate non-kilometer splits (such as 1 mile or Half Marathon) are **never** fabricated from 1 km splits.
- **Deterministic Tie-Breaking**: Better value beyond `1e-6` wins; ties prefer earlier `achievedAt` timestamp (original record holder), then lexicographically smaller `runID.uuidString`.
- **Source Navigation & Invalidation**: Every record links directly to `StoredRunDetailView(id:)`. Deleting a run evicts its cached detail payload, increments `RunStore.dataRevision`, and recalculates or invalidates dependent records immediately.

---

## 6. Charts, Activity Calendar, History Filtering & Run Comparison

- **Native Swift Charts (`AnalyticsChartViews.swift`)**:
  - Visualizes Daily, Weekly, and Monthly distance, active duration (minutes), running frequency, weighted average pace trend, goal completion breakdown, repeated structured workout progression, and 2-run split overlays.
  - Pace charts plot **discrete measured observations only** (`PointMark` without bridging empty periods), format Y-axis labels as `m:ss`, and explicitly state that **lower time per unit represents faster running**.
  - Supports interactive `.chartXSelection` callouts, VoiceOver summary descriptions, expandable exact value tables, and automatic text-only presentation at Accessibility Dynamic Type sizes.
- **Activity Calendar (`ActivityCalendarView.swift`)**:
  - Locale- and `firstWeekday`-aligned 7-column month grid with month navigation, current-day ring, multi-run count badges (`2×`), numeric daily distances (never color-only), non-physiological distance shading disclosure, and day selection listing linked runs.
- **Run History Filtering (`RunHistoryView.swift`)**:
  - Filters by Date Range (`All`, `This Week`, `This Month`, `This Year`, `Custom`), Run Category (`Free Run`, `Goal Run`, `Structured Workout`, `Planned Workout`), Distance Range (presets + unit-aware custom min/max), Goal Outcome (`Reached`, `Not Reached`, `Open / No Goal`, `Unavailable`), and meaningful metadata search (workout name, plan title, workout kind, goal category, formatted date — no fabricated run title/description search).
  - Sorts by `Most Recent`, `Longest Distance`, and `Fastest Valid Pace` (sorting invalid/zero-distance runs last, never as `0:00/km`). Includes active-filter banner and one-tap Reset.
- **Run Comparison Engine (`RunComparisonView.swift` & `WorkoutAndTrainingAnalytics.swift`)**:
  - Classifies pairs as `.directlyComparable`, `.partiallyComparable(reasons:)`, or `.notDirectlyComparable(reasons:)` (checking $< 1\text{ km}$ runs, $> 25\%$ and $> 2\times$ distance differences, category mismatches, and incomplete workouts).
  - Compares distance, active duration, average pace, 1,000 m splits, goals, complete-coverage elevation (omitting numeric delta if either run has incomplete/missing GPS altitude), and matching-signature structured workout segments (omitting pace deltas on skipped/incomplete blocks). Displays an explicit disclaimer that session differences do not establish verified physiological fitness changes.

---

## 7. Structured Workout, Goal & Training Adherence Analytics

- **Structured Workout Analytics**: Aggregates immutable `StructuredWorkoutResult` payloads across completed, completed-with-skips, and partial sessions. Skipped blocks are never counted as completed segments or completed repetitions. Separates exact target-pace evaluations from approximate/incomplete segments, summarizes performance by `WorkoutSegmentRole`, and groups repeated workouts by canonical step-role/target signature independently of subsequent library edits.
- **Goal Analytics**: Reports total explicit goal sessions, achieved vs below-target counts, distance vs duration goal contributions, and chronological goal history with clearly disclosed denominators.
- **Training Adherence**: Evaluates non-draft plans excluding rest days, separating completed (linked to surviving saved runs, 1-to-1 deduplicated), skipped, past unlinked (`workoutDate < today`), and upcoming (`workoutDate >= today` — never counted as missed). Distinguishes linked participation from full structured workout completion.
- **Recommendation Engine Integration**: Extends `LocalRecommendationEngine` with purely local, dismissible `.verifiedPersonalRecord` (only when $\ge 2$ saved runs exist and latest run holds a verified record) and `.compareEquivalentRuns` insights, with zero external AI, readiness scores, injury predictions, or intensity prescriptions.

---

## 8. Performance & Cache Invalidation

- `ProgressView` computes immediate summary metrics, comparisons, chart buckets, and calendar cells strictly from `StoredRun` summary columns in `RunStore.history` — **zero** route or split blobs are decoded on screen load for non-qualifying runs.
- `AnalyticsCoordinator.pendingDetailRequests` selectively requests off-`MainActor` `StoredRunContent` decoding (`Task.detached` with a read-only background `ModelContext(container)`) **only** for structured workouts and top pace contenders reaching PR distance thresholds (`1 km`, `1 mi`, `5K`, `10K`, `21.1K`, `42.2K`).
- Both caches are strictly bounded (`maxDetailEntries = 128`, `maxSnapshotEntries = 12` LRU). `RunStore.dataRevision` remains stable across no-op foreground refreshes and increments atomically on `save`, `delete`, `TrainingStore.commit`, or `WorkoutLibraryStore.commit`, evicting deleted run IDs immediately.

---

## 9. Build, Static Analysis & Test Compilation Results

Executed on macOS with Xcode `27.3` (`27C47`), Apple Swift `6.4.4` (`swiftlang-6.4.4.3.6`), language mode Swift `6.0`, minimum deployment target `iOS 17.0`, without installing Simulator runtimes or requiring a connected device:

| Check | Command | Exit Code | Diagnostics / Notes |
| --- | --- | --- | --- |
| Debug Build (Generic iOS) | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | **PASS** — 0 errors, 0 new warnings. |
| Release Build (Generic iOS) | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | **PASS** — 0 errors; only the 2 pre-existing deliberate `HealthKitAdapter.swift` iOS 17 deprecation warnings. |
| Build-for-Testing | `xcodebuild build-for-testing -project Slorun.xcodeproj -scheme Slorun -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | **PASS** — `Slorun` and `SlorunTests` compiled cleanly with 0 warnings. |
| Strict Swift 6 Concurrency | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | `0` | **PASS** — 0 concurrency errors or warnings under complete checking. |
| Diff & Whitespace Hygiene | `git diff --check` | `0` | **PASS** — clean diff. |
| Test Declaration Inventory | `grep -rn '@Test\|func test' SlorunTests/ \| wc -l` | `0` | **242** total compiled test declarations (**225** preserved existing + **17** new in `SlorunTests/Analytics/AnalyticsPlatformTests.swift`). |
| Automated Test Execution | N/A (Simulator runtime installation prohibited; no physical device required) | **DEFERRED** | **DEFERRED** — compiled only; zero unexecuted tests are claimed as runtime-passed. |

---

## 10. Cumulative Deferred Runtime & Physical Device Validation Backlog

The following runtime and hardware validations remain **DEFERRED** until an approved Simulator runtime or provisioned physical iPhone is available:

1. **Automated Test Suite Execution (242 declarations)**:
   - Execute all 17 new `AnalyticsPlatformTests` (leap-year/DST/time-zone boundaries, midnight-spanning run grouping, distance-weighted average pace, rolling GPS track PR verification vs approximate/unsupported states, deterministic PR tie-breaking, record invalidation after run deletion, activity calendar weekday alignment, history filtering/sorting/reset, goal completion denominators, structured workout skipped-block & repetition rules, training adherence deduplication, run comparability caveats, bounded cache invalidation, and V4→V5 migrated record analytics) alongside all 225 pre-existing tests.
2. **Physical-Device Analytics & UI Verification**:
   - Interactive Swift Charts `.chartXSelection` scrubbing, VoiceOver rotor/chart announcements, Dynamic Type scaling through `.accessibility5`, Light/Dark contrast, and narrow-screen layout inspection across `ProgressView`, `ActivityCalendarSection`, `PersonalRecordsDetailView`, `GoalAnalyticsDetailView`, `StructuredWorkoutAnalyticsView`, `RunHistoryView` filter sheet, and `RunComparisonView`.
   - Large-history performance profiling (500+ saved outdoor GPS runs) on physical iPhone storage verifying non-blocking `MainActor` responsiveness and bounded memory footprint.
   - Real-device on-disk SwiftData V1→V2→V3→V4→V5 migration followed by analytics computation and run deletion invalidation.
3. **Prior Cumulative Backlog Items**:
   - SLR-C-001 outdoor structured workouts, multi-boundary foreground recovery, and `AVSpeechSynthesizer` audio ducking/interruption handling.
   - SLR-B-002 locked-screen/Bluetooth voice & haptic delivery.
   - SLR-B-001 WeatherKit entitlement provisioning and live weather fetch on signed hardware.
   - Phase 2/7 Core Location outdoor GPS accuracy and auto-pause threshold tuning.
   - Phase 5 Apple Health workout and segmented route export verification on device.
   - Phase 6 Apple Watch companion (frozen) physical watchOS validation.
