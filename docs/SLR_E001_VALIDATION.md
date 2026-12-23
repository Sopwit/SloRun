# SLR-E-001 — Native iOS Ecosystem Integration, Live Activities, Widgets & App Intents Validation

## 1. Baseline & Analytics Regression Preflight

SLR-E-001 builds directly on commit `89d8d5c` plus the uncommitted `SLR-D-001` workspace baseline (native SwiftUI, Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, minimum deployment target `iOS 17.0`, zero third-party dependencies, Core Location `RunTracker`, MapKit route presentation, SwiftData V1–V5, HealthKit export, structured workout engine, local voice/haptics assistant, optional WeatherKit integration, and 242 compiled test declarations).

### Analytics Preflight Audit & Narrow Fixes

1. **`RunStore.delete(_:)` Revision Invalidation**:
   - Previously, `RunStore.delete(_:)` mutated `history.removeAll { $0.id == id }` *before* calling `refresh()`. Inside `refresh()`, `previousIDs = history.map(\.id)` already lacked `id`, so `history.map(\.id) != previousIDs` evaluated to `false` and `dataRevision` did not increment on deletion.
   - Fixed narrowly in `Slorun/Persistence/RunStore.swift` by removing the premature pre-refresh mutation and ensuring `dataRevision` increments atomically whenever a persisted run is deleted.
2. **Personal Record Candidate Selection & Cache Bounding (`AnalyticsCoordinator.swift`)**:
   - Previously, `AnalyticsCoordinator.pendingDetailRequests` sorted runs by whole-run `averagePaceSecondsPerKilometer` and truncated candidates to `.prefix(12)` (for `>= 1 mi / 5K / 10K / HM / M`) and `.prefix(8)` (for `>= 1 km`), and `refresh()` capped `missingRequests` at `maxDetailEntries` (`128`). A run with a slower whole-run average pace containing a faster surge/interval effort (or histories exceeding 128 runs) could be omitted from PR evaluation.
   - Fixed narrowly in `Slorun/Core/Analytics/AnalyticsCoordinator.swift`: every saved run reaching the minimum timed-effort distance (`>= 1,000 m` with `activeSeconds > 0`) or carrying a structured workout is selected without arbitrary whole-run pace cutoffs (short `< 1,000 m` free runs still decode zero blobs), and `buildSnapshot` evaluates the complete union of cached + newly loaded details before bounded LRU eviction trims `detailCache`.
3. **Rolling GPS Effort Measurement Quality (`PersonalRecordEngine.swift`)**:
   - Rolling GPS track distance efforts (`.rollingTrackEffort`) reconstruct cumulative checkpoints from GPS samples and linearly interpolate boundary timestamps across GPS steps (`<= 60–100 m`). In `PersonalRecordEngine.swift` and `AnalyticsDataQualityView`, `.rollingTrackEffort` entries now report `quality: .approximate` (matching `AnalyticsMeasurementQuality.approximate`'s boundary-interpolated sensor definition) rather than `.derived`, and exact-tie breaking prefers exact recorded splits/whole-run matches over interpolated rolling windows.
4. **Custom Range Snapshot Check (`ProgressView.swift`)**:
   - Updated `ProgressView.snapshot` to compare `current.interval.range == activeRange` rather than `range.kind == rangeKind` so custom date edits never reuse a prior custom date window transiently.

---

## 2. Native Extension Architecture

- **New WidgetKit Extension Target (`SlorunWidgets`)**:
  - Product type: `com.apple.product-type.app-extension` (`SlorunWidgets.appex`).
  - Bundle identifier: `slowrunnn.Slorun.Widgets` (child of host app `slowrunnn.Slorun`).
  - Minimum deployment target: `IPHONEOS_DEPLOYMENT_TARGET = 17.0`, `SWIFT_VERSION = 6.0`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`.
  - Embedded into `Slorun.app/PlugIns/SlorunWidgets.appex` via `"Embed Foundation Extensions"` (`dstSubfolderSpec = 13`) and explicit `PBXTargetDependency`.
  - `Info.plist`: `NSExtensionPointIdentifier = com.apple.widgetkit-extension`.
- **Isolated Shared Platform Module (`SlorunShared/`)**:
  - File-system synchronized root group compiled into **`Slorun`** and **`SlorunWidgets`** only.
  - Contains strictly pure, `nonisolated Sendable` value models, deep-link routes, formatters, `ActivityAttributes`, and atomic JSON snapshot persistence:
    - `SlorunShared/SharedFormatting.swift`
    - `SlorunShared/SlorunDeepLink.swift`
    - `SlorunShared/RunLiveActivityAttributes.swift`
    - `SlorunShared/WidgetSnapshotModels.swift`
  - **Zero private dependencies in extension**: `SlorunWidgets` does not link or compile `RunTracker`, Core Location, SwiftData (`RunSchemaV1`–`V5`), HealthKit, WeatherKit, or AVFoundation.
  - **Frozen Apple Watch Target Preserved**: `SlorunWatch` (`slowrunnn.Slorun.watchkitapp`) and `Shared/Workout` remain completely unmodified.

---

## 3. Live Activity Lifecycle & Metric Update Policy

- **Attributes & Content State (`RunLiveActivityAttributes`)**:
  - Static per-session attributes: `sessionID: UUID`, `mode`, optional truncated `workoutTitle` (`<= 48` chars), and `startedAt`.
  - Compact dynamic `ContentState` (~250–350 bytes, well below ActivityKit's 4 KB limit): `recordingState` (`.active`, `.pausedManual`, `.pausedAutomatic`, `.finishing`, `.ended`), `activeDurationSeconds`, `activeTimerOrigin: Date?`, `distanceMeters`, `latestPaceSecondsPerKilometer: Double?`, `paceStatusNote: String?`, `distanceUnit`, optional `GoalSnapshot`, optional `SegmentSnapshot`, `capturedAt`, and `redactLockScreenDetails`.
  - Excludes GPS coordinates, route polylines, HealthKit samples, and personal profile data.
- **Active-Time Presentation Without Parallel Clocks**:
  - When `recordingState == .active` and fresh (`!context.isStale`), `activeTimerOrigin` is set to `capturedAt.addingTimeInterval(-activeDurationSeconds)`, driving system `Text(timerInterval:countsDown: false)` in 1:1 lockstep with `RunTracker.elapsed(at:)` without background CPU polling.
  - When manually paused, auto-paused, awaiting finish confirmation, ended, or marked stale by iOS (`staleDate`), `activeTimerOrigin` is `nil` and `LiveActiveDurationText` renders the frozen static string `SharedMetricFormatter.clock(activeDurationSeconds)`.
  - On resume, `activeTimerOrigin` shifts forward by the exact paused span so wall-clock elapsed duration is never shown as active running duration.
- **Lifecycle & Bounded Throttling (`RunLiveActivityController`)**:
  - Injected `LiveActivityManaging` boundary (`SystemLiveActivityDriver` in production, `InertLiveActivityDriver` in previews/test hosts, `MockLiveActivityDriver` in unit tests).
  - Never starts during `.preparing` or `.countdown`.
  - Starts at most one Live Activity per `RunSessionModel.sessionID` upon entering `.active`, adopting any matching session activity and ending orphaned activities from prior sessions.
  - Emits **immediate** updates on semantic state transitions (recording/pause/auto-pause/resume/finish-check, structured segment step change or completion, goal target reached, GPS pace availability transition, unit/privacy change).
  - **Throttles** continuous active GPS updates (`>= 8.0 s` with meaningful metric delta, or `>= 50 m` distance advance after `>= 4.0 s`) and suppresses 1 Hz foreground refresh ticks when metrics have not changed.
  - Sets explicit `staleDate` (`120 s` while active, `900 s` while paused) and isolates all ActivityKit errors so recording, checkpointing, and SwiftData saving are never interrupted.

---

## 4. Lock Screen Live Activity, Dynamic Island & Interaction Policy

- **Lock Screen Live Activity (`RunLiveActivityLockScreenView`)**:
  - Completely independent of Dynamic Island hardware so iPhone 13 and all non-Dynamic Island iOS 17+ devices receive full Lock Screen Live Activity presentation.
  - Three-column primary hierarchy (`ACTIVE TIME`, `DISTANCE`, `PACE` or honest `"—"` + `"GPS wait"` / `"Paused"`), status header, luminance-aware opacity for Always-On displays, and a single contextual footer showing either current structured workout segment (`Step X/N · Role · Remaining`) or goal progress bar when applicable and unredacted.
- **Dynamic Island (`RunLiveActivityWidget`)**:
  - **Compact Leading**: recording/pause symbol tinted by active vs paused/stale state with VoiceOver label.
  - **Compact Trailing**: live active duration timer (frozen when paused/stale) with monospaced digits.
  - **Minimal**: compact state symbol.
  - **Expanded**: leading status + active duration, trailing distance + valid pace/note, bottom structured segment or goal progress summary.
- **Interaction Evaluation & Intentional Safety Boundaries**:
  - Tapping the Lock Screen Live Activity or Dynamic Island opens `slorun://run/active?sessionID=<UUID>`, focusing the authoritative in-app `RunSessionView` (or `RunRecoveryView` if the app was previously terminated).
  - Background extension-process pause/resume or finish buttons are intentionally omitted: `RunSessionModel` is owned in-memory by the foreground/background location session, so extension-side state mutation cannot reliably command a suspended/terminated session without risking split brain or misleading UI, and destructive Finish/Discard actions must never bypass SloRun's two-step confirmation alert.

---

## 5. Widget Data Architecture, App Group Configuration & Timeline Management

- **Shared Snapshot Format (`SlorunWidgetSnapshot`, Schema Version `1`)**:
  - Stored at `<Container>/WidgetSnapshots/widget-snapshot-v1.json` (`<= 32 KB`, ISO-8601 dates, `.atomic`, `.completeFileProtectionUntilFirstUserAuthentication`, `isExcludedFromBackup = true`).
  - Contains `schemaVersion`, `generatedAt`, `weekStart`, `weekEnd`, `distanceUnit`, `privacyMode` (`.standard` / `.compactPrivate`), `availability` (`.ready`, `.emptyHistory`, `.storageUnavailable`), `weeklyProgress` (distance, run count, active duration, 7 weekday buckets), optional `nextWorkout`, and optional `latestActivity`.
  - Never opens the production SwiftData database from `SlorunWidgets`.
- **App Group Configuration & Safe Fallback (`group.slowrunnn.Slorun`)**:
  - Declared in `Slorun/Slorun.entitlements` and `SlorunWidgets/SlorunWidgets.entitlements` under `com.apple.security.application-groups`.
  - When `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.slowrunnn.Slorun")` is unavailable (unsigned builds, test hosts, or unprovisioned developer teams), `WidgetSnapshotStore.appDefault()` falls back transparently to private `Application Support/WidgetSnapshots` so the main app remains 100% functional, while `PlatformIntegrationsSettingsView` and data widgets report container status honestly without fabricating metrics.
- **Home Screen & Lock Screen Widgets (`SlorunWidgetBundle`)**:
  1. **`WeeklyProgressWidget`** (`.systemSmall`, `.systemMedium`, `.accessoryCircular`, `.accessoryRectangular`, `.accessoryInline`) → links to `slorun://progress`. Resets displayed weekly totals cleanly via `effectiveWeeklyProgress(at:)` if the calendar week rolls over before SloRun is reopened.
  2. **`NextWorkoutWidget`** (`.systemSmall`, `.systemMedium`, `.accessoryRectangular`, `.accessoryInline`) → links to `slorun://plan/<planID>/workout/<workoutID>` (or `slorun://plan` when empty). Suppresses past-due workout dates after midnight rollover.
  3. **`LatestActivityWidget`** (`.systemSmall`, `.systemMedium`) → links to `slorun://history/run/<runID>` (or `slorun://run/prepare` when history is empty).
  4. **`QuickRunWidget`** (`.systemSmall`, `.accessoryCircular`, `.accessoryRectangular`) → links to `slorun://run/prepare`. Functions even without App Group provisioning and never starts GPS recording automatically.
- **Timeline & Reload Rules**:
  - `SlorunSnapshotTimelineProvider` refreshes at `min(now + 3h, nextLocalMidnight + 5s)` and emits a midnight boundary timeline entry when midnight falls within the 3-hour window.
  - `WidgetSyncCoordinator` writes snapshots and calls `WidgetCenter.shared.reloadAllTimelines()` on `RunStore.dataRevision` mutations (run save, run deletion, plan creation/lifecycle/association/skip, workout library edits), `distanceUnit` changes, `widgetPrivacyMode` changes, foreground activation, and system time/time-zone notifications, coalescing identical semantic payloads to prevent redundant reload calls.

---

## 6. Local Notification Architecture & Training Reminders

- **Opt-In Permission Policy**:
  - Notification permission is **never** requested on first launch or background refresh. `UNUserNotificationCenter.requestAuthorization(options: [.alert, .sound])` is invoked strictly from `TrainingReminderCoordinator.enableRemindersFromUserAction(...)` when the user enables `"Scheduled workout reminders"` in Settings.
- **Deterministic Scheduling (`TrainingReminderPlanner` & `TrainingReminderCoordinator`)**:
  - Schedules up to `24` upcoming calendar notifications (`slorun.training.reminder.<planID>.<workoutID>`) strictly for an `.active`, non-ended `TrainingPlan`.
  - Excludes `.rest` days, completed (linked) workouts, skipped workouts, per-workout muted workouts (`Reminder for this workout` toggle in `TrainingWorkoutDetailView`), and past fire timestamps (`fireDate <= now`).
  - Evaluates each workout's scheduled calendar date `(year, month, day)` at the user's selected `(hour, minute)` in the active `TimeZone`, automatically rescheduling on `UIApplication.significantTimeChangeNotification` and `NSSystemTimeZoneDidChange`.
  - Reconciles pending requests without duplicating unchanged reminders, cancels pending reminders on plan pause/archive/skip/completion, and removes delivered banners for completed or skipped workouts.
  - `TrainingNotificationDelegate` routes notification taps through `SlorunDeepLinkParser` into `PendingNavigationQueue.shared` without ever mutating training or run records.

---

## 7. App Intents, Shortcuts & Deep Link Routing

- **Native App Intents (`Slorun/Core/Platform/SlorunAppIntents.swift`)**:
  - All intents declare `openAppWhenRun = true` and enqueue validated navigation actions onto `@MainActor PendingNavigationQueue.shared` for identical cold-start and warm-start behavior:
    - `OpenRunPreparationIntent`
    - `PrepareFreeRunIntent`
    - `PrepareDistanceGoalRunIntent` (validates `0.5 km ... 100 km` across `.kilometers` / `.miles`)
    - `PrepareDurationGoalRunIntent` (validates `1 ... 720` minutes)
    - `PrepareNextScheduledWorkoutIntent`
    - `OpenProgressIntent`
    - `OpenTrainingPlanIntent`
    - `ViewLatestActivityIntent`
  - `SlorunShortcutsProvider` registers concise App Shortcuts phrases without exporting private workout history entities to Spotlight/system indexing.
- **Deep Link Scheme & Validation (`slorun://` via `SlorunDeepLinkParser` & `AppNavigationRouter`)**:
  - Registered `slorun` URL scheme in `Slorun/Info.plist` (`CFBundleURLTypes`) and wired `.onOpenURL` in `AppRootView`.
  - Supported routes:
    - `slorun://home`
    - `slorun://progress`
    - `slorun://run` / `slorun://run/prepare` (`?mode=free`, `?mode=distance&meters=<500...100000>`, `?mode=duration&seconds=<60...43200>`, `?mode=next-workout`, `?mode=planned&planID=<UUID>&workoutID=<UUID>`)
    - `slorun://run/active` (`?sessionID=<UUID>`)
    - `slorun://plan` / `slorun://plan/<planUUID>`
    - `slorun://plan/<planUUID>/workout/<workoutUUID>`
    - `slorun://history/run/<runUUID>`
    - `slorun://workout/<structuredWorkoutUUID>`
  - Rejects unknown schemes, unknown hosts, duplicate query parameters, malformed UUIDs, out-of-bounds numbers, and destructive/silent-start verbs (`start`, `record`, `finish`, `stop`, `discard`, `delete`, `archive`, `skip`, `export`).
  - Missing or deleted UUIDs fall back safely to the parent tab with a dismissible notice.
  - **Active-Session Protection**: While a run is in countdown, active, paused, or finish confirmation, external routes (other than focusing the matching `.activeRun`) are blocked from switching tabs, presenting sheets over `RunSessionView`, or mutating `TrainingRunIntent`.

---

## 8. Privacy Decisions & Platform Settings

- `PlatformIntegrationsSettingsView` (accessible from both `ProfileView → Connections` and `RunningSettingsView → Running Assistant`) exposes only controls backed by live implementations:
  - Live Activities enable/disable toggle, Lock Screen workout-detail redaction toggle, and live `ActivityAuthorizationInfo` status.
  - Widget privacy mode (`Standard summaries` vs `Hide workout names & pace`), live App Group container availability diagnostic, and manual `"Refresh Widgets"` action.
  - Opt-in Training Reminders toggle, live `UNUserNotificationCenter` permission status, reminder time `DatePicker`, scheduled reminder count / next fire timestamp, and iOS Settings shortcut when denied.
- Zero GPS coordinates, route polylines, HealthKit workout UUIDs, profile photos, or profile display names ever leave private app storage into ActivityKit or WidgetKit snapshots. `.privacySensitive(true)` is applied on personal widget metrics when `Hide workout names & pace` is selected. Zero telemetry, cloud services, or remote push dependencies exist.

---

## 9. Build, Concurrency & Extension Validation Results

Executed on macOS with Xcode `27.3`, Swift `6.0` language mode (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`), minimum deployment target `iOS 17.0`, without installing Simulator runtimes or requiring a connected physical device:

| Check | Command | Exit Code | Diagnostics / Notes |
| --- | --- | --- | --- |
| Project & Scheme Discovery | `xcodebuild -list -project Slorun.xcodeproj` | `0` | **PASS** — Targets: `Slorun`, `SlorunTests`, `SlorunWatch`, `SlorunWidgets`; Schemes: `Slorun`, `SlorunWatch`, `SlorunWidgets`. |
| Debug App + Extension + Strict Concurrency | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | `0` | **PASS** — 0 errors, 0 warnings across `Slorun`, `SlorunWidgets`, `SlorunWatch`, and AppIntents metadata extraction. |
| Release App + Embedded Extension | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | **PASS** — 0 errors, 0 new warnings (only the 2 pre-existing deliberate `HealthKitAdapter.swift` iOS 17 deprecation warnings). |
| Standalone Widget Extension Scheme | `xcodebuild build -project Slorun.xcodeproj -scheme SlorunWidgets -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | `0` | **PASS** — `SlorunWidgets.appex` compiles cleanly with 0 warnings. |
| Build-for-Testing (`SlorunTests`) | `xcodebuild build-for-testing -project Slorun.xcodeproj -scheme Slorun -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | `0` | **PASS** — All **253** test declarations (**242** preserved + **11** new in `PlatformIntegrationTests.swift`) compile cleanly with 0 warnings. |
| Generic iOS Simulator SDK Build | `xcodebuild build -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO -quiet` | `0` | **PASS** — Simulator SDK compilation succeeds without installing Simulator runtimes. |
| Diff & Whitespace Hygiene | `git diff --check` | `0` | **PASS** — Clean diff with zero whitespace errors. |
| Automated Test Runtime Execution | N/A (Simulator runtime installation prohibited; no connected device required) | **DEFERRED** | **DEFERRED** — Compiled only; zero unexecuted tests are claimed as runtime-passed. |

---

## 10. Cumulative Owner Provisioning & Capability Activation Checklist

Before signed physical-device validation of optional ecosystem capabilities, the project owner must activate the following in the Apple Developer Portal & Xcode Signing settings for Team `M2B2PJGA35` (no credentials or profiles were modified in source control):

1. **App Group Registration (`SLR-E-001` — Required for Data Widgets)**:
   - Register App Group identifier **`group.slowrunnn.Slorun`** in Apple Developer Portal (`Certificates, Identifiers & Profiles → Identifiers → App Groups`).
   - Enable the **App Groups** capability and attach `group.slowrunnn.Slorun` to **both**:
     - Host app App ID: `slowrunnn.Slorun` (matches `Slorun/Slorun.entitlements`)
     - Widget extension App ID: `slowrunnn.Slorun.Widgets` (matches `SlorunWidgets/SlorunWidgets.entitlements`)
   - Regenerate/refresh automatic provisioning profiles in Xcode so `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.slowrunnn.Slorun")` resolves on signed hardware (`PlatformIntegrationsSettingsView` will transition from `"Not provisioned"` to `"Active"`).
2. **Live Activities & Push-Free ActivityKit (`SLR-E-001`)**:
   - `NSSupportsLiveActivities = YES` is already configured in `Slorun/Info.plist`, and `RunLiveActivityController` uses local `pushType: nil` (no APNs/remote push capability required).
   - Ensure `slowrunnn.Slorun.Widgets` is signed with the same team (`M2B2PJGA35`) when installing `Slorun.app` onto a physical iPhone running iOS 17.0+.
3. **Local Notifications & App Shortcuts (`SLR-E-001`)**:
   - Uses local `UNUserNotificationCenter` and `AppIntents` (`Metadata.appintents` extracted during build); no APNs entitlement or SiriKit `.intentdefinition` profile is required.
4. **WeatherKit Provisioning (`SLR-B-001` — Cumulative Carry-Forward)**:
   - Enable **WeatherKit** on App ID `slowrunnn.Slorun` in Apple Developer Portal, add `com.apple.developer.weatherkit` to `Slorun/Slorun.entitlements`, and set `SlorunWeatherKitEnabled = YES` in `Slorun/Info.plist` once provisioned.
5. **HealthKit Provisioning (`Phase 5` & `Phase 6` — Existing)**:
   - Verify `com.apple.developer.healthkit` remains active on `slowrunnn.Slorun` and frozen `slowrunnn.Slorun.watchkitapp` profiles when signing for physical hardware.

---

## 11. Cumulative Deferred Runtime & Physical Device Validation Scenarios

All items below remain **DEFERRED** until an approved Simulator runtime or signed physical iPhone is available:

1. **Automated Test Suite Execution (253 compiled declarations)**:
   - Run all 11 new `PlatformIntegrationTests` alongside all 242 pre-existing tests (`SLR-D-001` analytics + baseline suites) and verify 100% runtime pass rate.
2. **Live Activity & Dynamic Island Physical Hardware Validation**:
   - **iPhone 13 (or non-Dynamic Island iPhone on iOS 17+)**: Verify Lock Screen Live Activity banner creation at run GO, live active-time counting, immediate timer freeze on manual pause and outdoor GPS auto-pause, accurate timer reconciliation on resume, `"GPS wait"` pace display on signal loss, structured workout step transitions, Lock Screen detail redaction toggle, and tap-to-open active run (`slorun://run/active`).
   - **Dynamic Island-capable iPhone (iPhone 14 Pro / 15 / 16 series)**: Verify Compact Leading/Trailing pill truncation bounds, Minimal icon presentation, Expanded region layout across Dynamic Type sizes, Always-On Display reduced-luminance legibility, and post-finish dismissal retention.
   - **Force-quit / Crash Recovery**: Force-quit SloRun during an active run, confirm the stale Live Activity stops advancing past `staleDate`, and confirm tapping it opens `RunRecoveryView` and cleans up orphaned activities on relaunch.
3. **Home Screen & Lock Screen Widgets on Signed Provisioned Device**:
   - Confirm `PlatformIntegrationsSettingsView` reports `"Shared widget container: Active"` on a signed App Group build.
   - Add `Weekly Progress`, `Next Workout`, `Latest Activity`, and `Quick Run` across `.systemSmall`, `.systemMedium`, `.accessoryCircular`, `.accessoryRectangular`, and `.accessoryInline` surfaces.
   - Verify widget refresh after saving a run, deleting a run, activating/pausing a training plan, changing km/mi units, toggling `Hide workout names & pace` (including Lock Screen device-locked redaction), and crossing local midnight / Monday week boundaries.
4. **Local Training Reminders, App Intents & Deep Links on Device**:
   - Verify zero notification prompt on clean install; toggle on `Scheduled workout reminders` in Settings, accept system prompt, verify banner delivery at configured time, tap banner to open `TrainingWorkoutDetailView`, verify skipping/completing/pausing cancels pending notifications and clears delivered banners, and verify airplane/time-zone change reschedules local fire time.
   - Execute all 8 SloRun actions from the Apple Shortcuts app across cold launch and warm foreground states (including while an active run is recording to verify active-session navigation protection).
5. **Prior Cumulative Backlog (`Phase 2`–`SLR-D-001`)**:
   - `SLR-D-001` interactive Swift Charts scrubbing, VoiceOver chart announcements, 500+ run on-device performance profiling, and V1→V5 on-disk SwiftData migration execution.
   - `SLR-C-001` / `SLR-B-002` outdoor structured workout guidance, locked-screen/Bluetooth `AVSpeechSynthesizer` ducking & interruption handling.
   - `SLR-B-001` signed WeatherKit live outdoor fetch and attribution rendering.
   - `Phase 2` / `Phase 5` / `Phase 6` outdoor Core Location GPS accuracy & auto-pause tuning, Apple Health workout/segmented route export inspection, and frozen watchOS companion hardware checks.
