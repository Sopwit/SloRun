# SLR-C-001 — Advanced Structured Training & Workout Engine Validation

## Baseline and Scope

SLR-C-001 builds on the completed SLR-B-002 baseline (native SwiftUI, Swift 6 strict concurrency, minimum iOS 17 deployment target, zero third-party dependencies, Core Location `RunTracker`, MapKit route presentation, SwiftData V1–V4, Apple Health export, frozen Apple Watch companion, WeatherKit integration, native voice/haptic assistant, local recommendations, and 206 existing compiled test declarations).

This package extends SloRun into a local-first structured workout platform without creating a parallel Run Engine, adding third-party dependencies, modifying the frozen Watch target, or introducing medical/physiological prescriptions.

## Structured Workout Architecture

- **Single Authoritative Run Engine**: `RunTracker` remains the sole source of truth for location acceptance, distance, elapsed time, active duration, pace, pause state, and splits.
- **Deterministic Execution Engine**: `StructuredWorkoutEngine` (`Slorun/Core/Training/StructuredWorkoutEngine.swift`) is a `nonisolated Sendable` value type owned by `RunSessionModel` for the duration of a structured run. It derives segment progress strictly from `RunTracker.metrics(at:)` baselines rather than maintaining an independent timer or GPS accumulator.
- **Data Flow**:
  - `StructuredWorkout` (library or template) → immutable `StructuredWorkoutSnapshot` captured at countdown `GO` → `StructuredWorkoutEngine` → `StructuredWorkoutLiveProgress` (UI) + `StructuredWorkoutTransition` → `RunFeedbackEvent` → `RunAssistantCoordinator` (voice/haptics/VoiceOver).
  - On explicit `Pause → Finish`: `StructuredWorkoutEngine.finalize(metrics:)` → immutable `StructuredWorkoutResult` → `RunSessionSnapshot` → `RunStore` (SwiftData V5 atomic save).

## Domain Models (`Slorun/Core/Training/StructuredWorkout.swift`)

All domain models are native `nonisolated`, `Sendable`, `Codable`, `Equatable` value types with explicit validation:

- `StructuredWorkoutCategory`: `.easy`, `.long`, `.tempo`, `.intervals`, `.recovery`, `.custom`.
- `WorkoutSegmentRole`: `.warmUp`, `.work`, `.easy`, `.recovery`, `.coolDown`, `.openRun`.
- `WorkoutTarget`:
  - `.duration(seconds:)` — finite, `> 0`, `<= 12 hours`.
  - `.distance(meters:)` — finite, `> 0`, `<= 200 km`.
  - `.manual` — always valid; requires explicit user completion.
- `TargetPaceRange`: canonical `fasterSecondsPerKilometer` and `slowerSecondsPerKilometer`, both finite within `120...1200` s/km (2:00/km–20:00/km), with `fasterSecondsPerKilometer <= slowerSecondsPerKilometer`.
- `WorkoutSegment`: stable `UUID`, `role`, optional trimmed `label` (≤ 60 chars), `target`, optional `targetPace`.
- `WorkoutRepeatGroup`: non-nested repetition group (`repetitions` in `2...50`, `1...10` segments).
- `WorkoutBlock`: flat `.segment(WorkoutSegment)` or `.repeatGroup(WorkoutRepeatGroup)` — eliminates nested/unbounded expansion.
- `StructuredWorkout`: `id`, trimmed `name` (≤ 80 chars), `category`, `blocks` (1–30), optional `notes` (≤ 300 chars), `isTemplate`, `createdAt`, `updatedAt`. Total deterministic expansion is bounded by `maxExpandedSteps = 100`.
- `ExpandedWorkoutStep`: flat indexed step carrying `stepIndex`, `totalSteps`, `segmentID`, optional `repeatGroupID`/`repetitionIndex`/`repetitionCount`, `role`, `label`, `target`, `targetPace`.
- `StructuredWorkoutSnapshot`: version-1 immutable snapshot captured when a run starts; subsequent edits or deletions in the workout library never alter historical runs.
- `SegmentExecutionResult` & `StructuredWorkoutResult`: per-segment outcome (`.completed`, `.skipped`, `.partial`, `.notStarted`), measured active duration, recorded distance, derived average pace (only when both duration > 0 and distance > 0), and `isMeasurementApproximate` flag.

## Segment Progression Rules

- **Duration segments**: advance from authoritative `activeSeconds`. Single-boundary crossings carry exact residual active time forward and interpolate distance proportionally across the crossing interval only when GPS is valid and `deltaTime > 0`.
- **Distance segments**: advance from authoritative `distanceMeters` only when `deltaDistance > 0`. Zero-distance updates and GPS outages never advance distance segments. Single-boundary crossings carry exact residual distance forward and interpolate active time proportionally.
- **Manual segments**: never auto-advance; advance only on explicit `completeCurrentWorkoutSegment()` or `skipCurrentWorkoutSegment()`.
- **Multiple boundary crossings** (e.g., large update after foreground re-entry): loop advances deterministically across all crossed boundaries, carrying residual time/distance forward, marking intermediate indeterminate dimensions as `nil` with `isMeasurementApproximate = true` rather than fabricating exact transition splits, and coalescing transitions so only the actual current segment (or final workout completion) is announced.
- **Pause/resume & duplicate callbacks**: paused updates never advance segments and reset target pace stabilization; duplicate/non-advancing updates produce no duplicate transitions.
- **Final workout completion**: marks `isWorkoutCompleted = true` and emits `.structuredWorkoutCompleted`, but **never** terminates, pauses, or auto-saves `RunTracker`. The existing explicit `Pause → Finish` confirmation workflow is preserved.

## Target Pace Semantics (`Slorun/Core/Training/TargetPaceEvaluator.swift`)

- **Speed vs. Pace**: faster speed = **smaller** seconds/km (`pace < fasterSecondsPerKilometer` → `.fasterThanTarget`); slower speed = **larger** seconds/km (`pace > slowerSecondsPerKilometer` → `.slowerThanTarget`); inside bounds → `.inRange`; nil/non-finite/paused/GPS-issue → `.insufficientData`.
- **Anti-flapping**: requires `stabilizationSeconds` (default 5s) and ≥ 2 consecutive samples before announcing, applies boundary hysteresis (default 5 s/km), and enforces an announcement cooldown (default 30s). Resets on segment transition, pause, or GPS loss. Never fabricates pace or prescribes faster paces.

## Workout Builder, Library & Plan Integration

- **Custom Workout Builder (`Slorun/Features/Plan/WorkoutBuilderView.swift`)**: uses `WorkoutDraft` value model; supports name, category, notes, warm-up/cool-down shortcuts, adding/editing/reordering/deleting segments and repetition groups, optional unit-aware target pace ranges, live summary (separating known duration, known distance, and manual segments without fabricating finish times), and inline validation. Canceling preserves the original saved workout.
- **Workout Library (`Slorun/Features/Plan/WorkoutLibraryView.swift`)**: integrated inside the existing `Plan` tab (no new main navigation tab). Displays user-created custom workouts with empty state and clearly labeled editable example templates (`StructuredWorkoutTemplates.all`) that are never written to run history or presented as prescriptions.
- **Training Plan Integration**: `TrainingWorkout` gains optional `structuredWorkoutID: UUID?`. Users can attach, change, or remove a structured workout on any non-rest scheduled workout with explicit confirmation dialogs. Existing plans, dates, skip/undo, adherence, and run associations remain untouched. Deleting a custom workout from the library atomically clears scheduled plan links while preserving immutable historical run snapshots.

## Run Preparation, Active Run, Voice Assistant & Results

- **Run Preparation (`RunPreparationView.swift`)**: presents the selected structured workout, segment/repetition summary, known duration/distance with honest mixed-target explanation, target pace indicator, GPS readiness, weather, preferences, and Switch to Free Run.
- **Active Run (`RunSessionView.swift`)**: keeps primary metrics (Current Pace, Active Time, Distance, Average Pace) and large Pause/Resume/Finish controls prominent while showing a compact structured workout card (current step, repetition badge, remaining target, progress bar, non-color-only pace status indicator, next step, manual Complete Step button, and confirmation-gated Skip button).
- **Voice Assistant Integration**: extends `RunFeedbackEvent.Kind`, `VoiceMessageFormatter`, and `RunAssistantCoordinator` with `.structuredWorkoutStarted`, `.workoutSegmentStarted`, `.workoutSegmentApproaching`, `.workoutSegmentCompleted`, `.workoutRepetitionChanged`, `.workoutPaceStatus`, and `.structuredWorkoutCompleted`. Reuses bounded queue, priorities, deduplication, VoiceOver routing, haptics, and audio interruption handling.
- **Post-Run Results (`StructuredWorkoutResultView.swift`)**: integrated into `RunCompletionView` and `RunDetailView`, clearly separated from overall kilometer splits, displaying planned vs. measured segment outcomes, skipped/partial counts, and approximate-measurement disclosures.
- **Local Recommendations & Insights**: `LocalRecommendationEngine` surfaces linked today's structured workouts, saved custom workouts, and latest completed workouts (all optional, explainable, requiring explicit user action). `PostRunInsightEngine` adds a factual structured workout completion summary.

## Data Persistence, Migration & Recovery

- **Additive SwiftData V5 (`Slorun/Persistence/Models/RunSchemaV5.swift`)**:
  - Preserves `RunSchemaV1`, `RunSchemaV2`, `RunSchemaV3`, and `RunSchemaV4` completely frozen/unchanged.
  - Adds `StoredStructuredWorkout` model for user-created workouts.
  - Adds optional `StoredRun.structuredWorkoutName: String?` (summary metadata without decoding blobs).
  - Adds optional `StoredRunContent.workoutResultData: Data?` (`@Attribute(.externalStorage)` for immutable `StructuredWorkoutResult`).
  - Adds optional `StoredWorkout.structuredWorkoutID: UUID?`.
  - `RunMigrationPlan` adds a `.lightweight(fromVersion: RunSchemaV4.self, toVersion: RunSchemaV5.self)` stage.
  - `RunPayloadCodec` adds version-1 validated encoding/decoding for `StructuredWorkout` and `StructuredWorkoutResult`. Corrupt payloads produce visible unavailable notices without losing valid run summaries/routes/splits.
- **Interrupted Session Recovery (`RunCheckpoint.swift`)**:
  - Adds optional backward-compatible `structuredWorkoutName` and `structuredWorkoutStepSummary` fields (V1 checkpoints without these keys decode cleanly as `nil`).
  - `RunRecoveryView` displays the last captured workout step honestly and explicitly states that structured workout progress cannot be resumed across app termination.

## Build and Static Validation Results

All commands executed on Xcode 27.3 (`27C47`), Swift 6 language mode, minimum deployment target iOS 17.0, without installing Simulator runtimes or requiring a connected physical device:

| Check | Command | Exit Code | Notes |
| --- | --- | --- | --- |
| Debug Build (Generic iOS) | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | PASS. Zero errors, zero new warnings. |
| Release Build (Generic iOS) | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | PASS. Zero errors; only 2 pre-existing deliberate `HealthKitAdapter.swift` iOS 17 deprecation warnings. |
| Build-for-Testing | `xcodebuild build-for-testing -project Slorun.xcodeproj -scheme Slorun -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | PASS. `Slorun` and `SlorunTests` compiled cleanly under Swift 6 strict concurrency. |
| Whitespace / Diff Check | `git diff --check` | `0` | PASS. Clean diff. |
| Test Declarations Count | `grep -rn '@Test\|func test' SlorunTests/ \| wc -l` | `0` | **225** total compiled test declarations (**206** preserved existing + **19** new in `StructuredWorkoutTests.swift`). |
| Automated Test Execution | N/A (no Simulator runtime or connected device per owner policy) | DEFERRED | **DEFERRED** — tests are compiled, NOT executed. Migration safety is NOT claimed as runtime-proven until executed. |

## Cumulative Deferred Runtime & Physical Device Validation Backlog

The following validations remain **DEFERRED** until a Simulator runtime or provisioned physical iPhone is available:

1. **Automated Unit & Migration Test Execution**: Run all 225 `SlorunTests` declarations (including `schemaV4ToV5LightweightMigrationPreservesExistingData`, boundary crossing tests, pace hysteresis/cooldown tests, immutable snapshot tests, and checkpoint backward-compatibility tests).
2. **Real-Device Outdoor Structured Workouts**:
   - Duration, distance, mixed, and repeated interval workouts outdoors with real Core Location GPS.
   - GPS signal loss / tunnel recovery during distance-based intervals and target pace evaluation.
   - Foreground/background transitions and locked-screen multi-segment boundary crossings.
   - Manual completion and confirmation-gated skipping during active runs.
   - Verifying final workout completion does not stop GPS recording and explicit Pause → Finish saves atomically.
3. **Voice Assistant & Haptics**:
   - `AVSpeechSynthesizer` audio ducking, interruption handling (phone calls/Bluetooth disconnect), and VoiceOver non-overlap during rapid segment transitions.
   - Locked-screen/background voice delivery (still subject to `UIBackgroundModes` audio policy).
4. **UI, Accessibility & Persistence on Device**:
   - Dynamic Type (up to `.accessibility5`), Light/Dark mode, VoiceOver focus order, and small iPhone layout verification for Builder, Library, Preparation, Active Run, and Results.
   - Production on-disk V4 → V5 SwiftData store upgrade verification on a real device.
5. **Prior Deferred Validations**: Core Location outdoor accuracy/auto-pause tuning (Phase 2/7), Apple Health export on device (Phase 5), Apple Watch companion (Phase 6, frozen), WeatherKit activation on provisioned device (SLR-B-001), Voice/Audio session on device (SLR-B-002).
