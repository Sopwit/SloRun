# SLR-B-002 — Intelligent Running Assistant, Voice Feedback & Local Recommendations

## Baseline and Scope

SLR-B-002 builds on commit `b66021c` (SLR-B-001 complete) on `main`. The baseline provided native SwiftUI, Swift 6 strict concurrency, minimum iOS 17 deployment target, zero third-party dependencies, Core Location GPS tracking (`RunTracker`, `RunSessionModel`), MapKit route visualization, SwiftData V1–V4, HealthKit export, training plans (`TrainingStore`), run goals, auto-pause, kilometer alerts, WeatherKit integration, and 192 compiled Swift Testing declarations.

This package adds an event-driven native running assistant, configurable voice and haptic feedback, audio-session interruption management, deterministic local recommendations, and factual post-run insights without replacing the Run Engine, modifying SwiftData schemas, or introducing cloud/LLM dependencies.

## Feedback Event Architecture

- **Types**: `Slorun/Core/Assistant/RunFeedbackEvent.swift` defines `RunFeedbackEvent`, `RunFeedbackMetricsSnapshot`, `FeedbackPriority` (`.low`, `.normal`, `.high`, `.critical`), and `FeedbackMilestoneTracker`.
- **Supported Events**: `countdownCompleted`, `sessionStarted`, `distanceMilestone`, `timeMilestone`, `goalProgressMilestone`, `goalAchieved`, `pausedManually`, `pausedAutomatically`, `resumedManually`, `resumedAutomatically`, `gpsDegraded`, `gpsRestored`, and `sessionCompleted`.
- **Authoritative Sources**: Events are emitted from `RunSessionModel` on existing authoritative state transitions (`advanceCountdown`, `receive`, `refresh`, `suspend`, `resume`, `finish`) using `RunTracker` metrics and `RunGoalProgress`. Feedback never mutates GPS measurements, distance, or elapsed time, and introduces no background polling.
- **Session Scoping & Deduplication**: `RunSessionModel` assigns a fresh `sessionID` per run start. Every event carries `sessionID` and a deterministic `deduplicationKey`. Changing sessions resets `FeedbackMilestoneTracker` and cancels any active or queued speech from a prior session.
- **Milestone Handling**:
  - Distance intervals (`0.5 km`, `1 km`, `1 mi`, `2 km`, or `off`) and active-time intervals (`5`, `10`, `15`, `30` min, or `off`) advance monotonically. Skipped thresholds emit only the latest crossed threshold rather than flooding the queue.
  - Time milestones track monotonic `activeSeconds`, so manual or automatic pauses never trigger time announcements.
  - Simultaneous `goalAchieved` and distance/time milestones are consolidated into `goalAchieved` (which includes current distance and active duration).
  - GPS degraded/restored transitions require a prior good GPS fix and apply a 20-second cooldown to prevent rapid flapping announcements.
  - Existing `RunPreferences.kilometerAlerts` (`run.kilometerAlerts`, default `true`) retains its exact meaning for on-screen kilometer notices and fallback haptic/VoiceOver alerts.

## Native Voice Engine & Message Generation

- **Abstractions**: `SpeechSynthesizing` and `AudioSessionManaging` protocols isolate `AVSpeechSynthesizer` and `AVAudioSession`, enabling deterministic unit testing with injected mocks (`MockSpeechSynthesizer`, `MockAudioSession`).
- **Voice Engine (`Slorun/Core/Assistant/VoiceEngine.swift`)**:
  - Uses local on-device `AVSpeechSynthesizer` and `AVSpeechSynthesisVoice`. No third-party voice API or cloud synthesis is used.
  - Bounded queue (`maxQueueSize = 4`) with priority ordering: `.critical` (`sessionCompleted`) immediately stops active speech and flushes stale queued items; `.high` (pause/resume/start/goal achieved) preempts `.low` and orders ahead of `.normal`; `.low` (GPS status) never interrupts active or queued periodic/high feedback.
  - Graceful voice fallback: if a selected language voice is not installed locally, falls back to system default voice without throwing or affecting run tracking.
  - Speech failures or audio unavailability never stop, pause, or restart the run.
- **Message Formatting (`Slorun/Core/Assistant/VoiceMessageFormatter.swift`)**:
  - Concise, locale-aware announcements using `Measurement.FormatStyle` and `DateComponentsFormatter`, respecting selected `DistanceUnit` (`kilometers` vs `miles`).
  - Never announces `NaN`, infinite, negative, zero, stale, or unavailable metrics.
  - Never generates medical advice, injury predictions, fatigue diagnoses, or physiological claims.

## Audio Session Management & Background Limitations

- **Policy (`Slorun/Core/Assistant/AudioSessionController.swift`)**:
  - Configures `AVAudioSession` with category `.playback`, mode `.voicePrompt`, and options `[.duckOthers, .interruptSpokenAudioAndMixWithOthers]`.
  - Activates the audio session only when speech is about to start and deactivates with `.notifyOthersOnDeactivation` when the queue drains or is cancelled, minimizing disruption to music or podcasts.
  - Observes `AVAudioSession.interruptionNotification` (phone calls, system alerts) to cancel active/queued speech and suppress new speech until interruption ends.
  - Observes `AVAudioSession.routeChangeNotification` to cancel active speech cleanly when `.oldDeviceUnavailable` occurs (e.g., Bluetooth headphones disconnected).
  - Introduces **no** silent audio loops and does **not** add `audio` to `UIBackgroundModes`.
- **Background Audio Limitation**: `Slorun/Info.plist` currently declares only `UIBackgroundModes: [location]`. Background or locked-screen speech delivery via `AVSpeechSynthesizer` may require legitimate `audio` background mode configuration and physical-device verification; existing `Info.plist` configuration is preserved until owner approval. Locked-screen and background speech behavior is **not** claimed as verified.

## Haptic Strategy & VoiceOver Coordination

- **Haptics (`Slorun/Core/Assistant/HapticFeedbackService.swift`)**:
  - Consolidated behind `HapticProviding` / `HapticFeedbackController` using `UINotificationFeedbackGenerator` (`.success` for milestones and goal completion) and `UIImpactFeedbackGenerator` (`.medium` for countdown completion, `.light` for pause/resume).
  - Respects `AssistantPreferences.hapticsEnabled` (default `true`) and applies a 1.0-second per-pattern rate limit to prevent repeated vibration spam.
  - Never guarantees haptic delivery when backgrounded or locked; haptic failure cannot impact run recording.
- **VoiceOver Coordination (`Slorun/Core/Assistant/RunAssistantCoordinator.swift`)**:
  - When `UIAccessibility.isVoiceOverRunning` is active, announcements are routed through `UIAccessibility.post(notification: .announcement, ...)` instead of speaking simultaneously via `AVSpeechSynthesizer`, preventing overlapping audio.
  - All visual status indicators (running/paused state, kilometer notices, GPS issues, auto-resume notice, goal progress) remain visible even when voice and haptics are disabled.

## Local Recommendation Engine & Priorities

- **Engine (`Slorun/Core/Assistant/LocalRecommendationEngine.swift`)**:
  - Fully offline, deterministic, and independent of external LLM or network services.
  - Uses only verified local data (`RunStore` history excluding sample/unsaved entries, `RunStatistics`, active `TrainingPlan`, `RunPreferences.defaultGoal`, `DistanceFormat`, and optional already-cached fresh `RunWeather` condition text when opted in).
  - Every `RunRecommendation` exposes a typed `category`, `title`, `message`, factual `reason`, applicable `contexts` (`.home`, `.preparation`, `.plan`, `.completion`), `priority`, optional explicit `action`, and `dismissible` flag.
- **Priority Ordering**:
  1. `todaysWorkout` (100): Unlinked, unskipped workout scheduled today in an active, non-ended plan.
  2. `upcomingWorkout` (85): Next unlinked workout within 7 days in an active, non-ended plan.
  3. `continueGoal` (70): Non-open `defaultGoal` in `RunPreferences` when no workout is scheduled today.
  4. `repeatRecentRun` (60): Recent saved run within 14 days (its goal or rounded distance >= 1 km).
  5. `weeklyProgress` (50): Factual current calendar-week saved runs and distance via `RunStatistics.period(.week, ...)`.
  6. `reviewLatestRun` (40): Most recent saved run in local history.
- **Guardrails & Presentation**:
  - Returns `[]` when history is empty, no active plan exists, and `defaultGoal` is `.open`.
  - Never recommends increasing training volume or intensity, never infers injury/readiness/recovery, never computes fitness scores, and never makes unconditional "safe to run" claims.
  - Integrated into `HomeView`, `RunPreparationView`, `PlanView`, and `RunCompletionView` without adding a new navigation tab.
  - Users can dismiss any recommendation via `RecommendationDismissalStore` (in-memory, non-persisted).
  - Actions only navigate or pre-fill preparation goals/workouts; they never auto-start GPS recording or mutate training plans.

## Post-Run Insights

- **Engine (`Slorun/Core/Assistant/PostRunInsightEngine.swift`)**:
  - Produces factual insights for completed real runs in `RunCompletionView`:
    - Goal outcome (reached/exceeded with exact margin, or remaining amount).
    - Planned workout status (linked vs pending explicit association confirmation).
    - Completed kilometer splits and fastest valid split via `RunSplitInsights`.
    - Comparable recent run comparison (strictly within 60 days, 80%–125% distance, both >= 1 km with valid paces); explicitly states when insufficient comparable history exists.
    - Current calendar-week distance contribution via `RunStatistics.period(.week, ...)`.

## User Settings & Persistence Compatibility

- **Settings (`Slorun/Features/Run/Settings/RunningSettingsView.swift`)**:
  - `RunningAssistantSettingsView` provides opt-in Voice feedback (default `false`), Haptic feedback (default `true`), distance/time interval pickers, included metrics toggles, event toggles, local speech language picker, speech rate, speech volume slider, and a user-triggered **Preview Voice** / **Stop Voice Preview** button (never auto-plays on screen open).
- **Compatibility (`Slorun/Features/Run/Settings/RunPreferences.swift`)**:
  - Preserves all existing UserDefaults keys (`run.distanceUnit.v1`, `run.showWeather.v1`, `run.autoPause`, `run.kilometerAlerts`, `run.defaultGoal.v1`).
  - Stores `AssistantPreferences` at `run.assistant.v1` with backward-compatible decoding defaults.
  - Zero SwiftData schema changes (`RunSchemaV1`–`V4` untouched). Recommendations and dismissals are derived/in-memory only.

## Privacy Considerations

- All voice synthesis, haptic control, recommendation logic, and post-run insights run 100% locally on device.
- No run history, personal goals, GPS routes, health records, or speech text are transmitted externally.
- No telemetry, tracking, or analytics SDKs were added.
- Optional WeatherKit context reuses the existing opt-in, rounded-coordinate `RunWeather` cache in memory and never triggers network requests from recommendations or during active runs.

## Build and Automated Regression Validation

Xcode 27.3 (`27C47`), iOS and iOS Simulator SDKs 27.3. Commands run with signing disabled and `SWIFT_STRICT_CONCURRENCY=complete`:

```sh
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-b002-debug-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-b002-release-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-b002-debug-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build-for-testing
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/slorun-b002-device-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
xcrun simctl list runtimes
xcrun devicectl list devices
git diff --check
git diff --exit-code b66021c -- Slorun.xcodeproj Slorun/Persistence Slorun/Health Slorun/Slorun.entitlements Slorun/Info.plist Slorun/Core/Location SlorunWatch Shared .github
rg -o '@Test\b' SlorunTests | wc -l
```

| Check | Exit | Classification | Details |
| --- | ---: | --- | --- |
| Debug build (generic iOS Simulator SDK) | 0 | PASS | Zero errors, zero new warnings (only 2 pre-existing HealthKit iOS 17 deprecations). |
| Release build (generic iOS Simulator SDK) | 0 | PASS | Zero errors, zero new warnings. |
| Debug `build-for-testing` (generic iOS Simulator SDK) | 0 | PASS | Compiled `SlorunTests`, produced `Slorun_iphonesimulator27.3-arm64-x86_64.xctestrun`, zero warnings/errors. |
| Debug build (generic physical iOS device SDK, signing disabled) | 0 | PASS | Zero errors, zero new warnings. |
| Swift 6 strict concurrency (`SWIFT_STRICT_CONCURRENCY=complete`) | 0 | PASS | Zero concurrency errors or warnings across all new/modified files. |
| Static regression & whitespace checks | 0 | PASS | `git diff --check` clean; guarded persistence, health, location, entitlements, Info.plist, watch, shared, and CI files unchanged. |
| Test declarations compiled | — | PASS | 206 `@Test` declarations total (192 original unchanged + 14 new in `SlorunTests/Assistant/`). |
| Runtime test execution | — | DEFERRED | No Simulator runtimes installed (`xcrun simctl list runtimes` empty) and no physical device connected (`xcrun devicectl list devices`: No devices found). 0 tests executed. |

## Deferred Physical-Device and Audio Runtime Validation Backlog

Carry forward prior physical-device validation items from [SLR-F-001](SLR_F001_VALIDATION.md), [SLR-A-001](SLR_A001_VALIDATION.md), and [SLR-B-001](SLR_B001_VALIDATION.md), and add the following SLR-B-002 hardware scenarios:

- [ ] **Bluetooth headphones**: Pair AirPods/Bluetooth headphones, enable voice feedback, run a session, and verify clean routing and disconnect behavior (`.oldDeviceUnavailable` cancels active speech cleanly).
- [ ] **Music & podcast playback coexistence**: Play Apple Music and Apple Podcasts during a run; verify announcements duck music and briefly pause/duck spoken audio, then restore playback via `.notifyOthersOnDeactivation`.
- [ ] **Incoming calls & system interruptions**: Receive a phone call and timer alarm mid-announcement; verify speech stops immediately, stays quiet during the call, and resumes eligibility after interruption ends without affecting GPS tracking.
- [ ] **Locked-screen & background speech behavior**: Lock the iPhone screen during an active run with voice feedback enabled; observe actual iOS `AVSpeechSynthesizer` delivery under `UIBackgroundModes: [location]` and evaluate whether owner-approved `audio` background mode is required.
- [ ] **Foreground and background transitions**: Switch apps and return during countdown, active run, paused state, and settings voice preview.
- [ ] **VoiceOver interaction**: Enable VoiceOver with voice feedback on and off; verify no simultaneous overlapping speech between VoiceOver and `AVSpeechSynthesizer`, and verify accessible labels/values across `RunningAssistantSettingsView` and `RecommendationCardView`.
- [ ] **Audio route changes**: Plug/unplug wired or Lightning/USB-C audio adapters and switch Bluetooth outputs mid-run.
- [ ] **Voice language availability**: Select installed and non-installed local voices in `RunningAssistantSettingsView`; verify graceful fallback and accurate locale pronunciation for kilometers and miles.
- [ ] **Battery consumption**: Measure battery impact during a 30–60 minute outdoor run with voice feedback and haptics enabled vs disabled.
- [ ] **Hosted `SlorunTests` execution**: Execute all 206 tests on a real device or simulator runtime and record discovered, executed, passed, failed, and skipped counts.

**SLR-B-002 IMPLEMENTATION COMPLETE — AUDIO RUNTIME AND PHYSICAL DEVICE VALIDATION DEFERRED.**
