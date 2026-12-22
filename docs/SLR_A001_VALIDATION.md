# SLR-A-001 UI/UX Foundation validation

## Scope and baseline

Minimal while running. Detailed after running. Use native navigation, prioritize the current task, and present measured data with semantic colors and accessible text. At intake, `main` was at `ca6aa58` with seven modified files and the untracked SLR-F-001 report. During this turn those eight files became commit `ccd657c`, which is the comparison baseline for the UI patch. No commit or push was performed for SLR-A-001. Brain was unavailable on PATH, so the explicitly supplied workspace and its local project documentation were used.

## Regression preflight

| Code path | Static result |
| --- | --- |
| Preparation refresh | The view task runs while the scene is active and the run cover is closed. Foreground refresh updates authorization and readiness. Leaving preparation stops preparation updates. |
| Countdown | Previously the countdown task was keyed only to model state. A scene becoming inactive could leave it eligible to advance to recording. The task now requires an active scene and cancellation returns to preparation when the scene leaves active. The existing GO-time checks for current GPS readiness, Watch admission and recovery still apply. |
| Active and paused refresh | The 1 Hz task remains scoped to foreground active/paused presentation. Re-entry refreshes authorization and the monotonic display instant. |
| Background and checkpointing | Native sample callbacks feed the tracker independently. Active callbacks and foreground refresh both reach the 15-second checkpoint throttle. Lifecycle transitions and background entry retain forced captures. Checkpoint storage and formats are unchanged. |
| Automatic pause and resume | The model evaluates eligible GPS evidence in sample callbacks. The UI task refreshes presentation. Manual pause remains distinct and the finish confirmation state retains its protection. |
| Finish and completion | Finish remains available after pause, with explicit confirmation. Model completion retains its save UUID, retry, checkpoint reconciliation and post-save Health export. Completion preserves unsaved results and disables Done until the save is acknowledged. |
| Production and demos | Demo Swift files belong to the synchronized app source group for both configurations. Preview and test call sites use fixtures, and production views read local stores or live tracker data. Source membership does not establish which unused symbols survive Release optimization. |

## Implementation and exceptions

| Area | Change and retained behavior |
| --- | --- |
| Shell | Home, Plan, Run, Progress and Profile keep their native tab labels, symbols and navigation stacks. Free Run selects preparation and GPS still requires explicit user action. |
| Home | Free Run leads, followed by recovery, weekly activity and training. Recent activity and Run History retain live store data and storage feedback. |
| Plan | Native plan creation, review, schedule picker and lifecycle actions. Shared feedback for save, update and association failures. Status labels and symbols distinguish available today, upcoming, completed, missed, skipped and rest. |
| Preparation | GPS state and the appropriate permission or retry action share a card. Planned context, Watch admission and recovery each have their own actionable presentation. The start gate and goal editor remain intact. |
| Active run | Current pace leads. Elapsed time and distance pair at standard sizes and stack at accessibility sizes. Average pace uses existing tracker metrics. Active, manual pause and automatic pause have named states. GPS condition is visible and the map retains route, accuracy and text. The bottom controls remain at least 64 points high. |
| Completion and details | Shared save/retry feedback, a summary heading, consistent detail sections and separate Done and View Details actions. Existing goal, route, pace, split, elevation and HealthKit states remain; pace charts connect recorded splits directly and retain exact textual values. |
| History and recovery | Native history list and deletion alerts. Shared checkpoint notices, retry and discard failure feedback. Recovery remains review/discard only. |
| Progress | Running performance leads, native period picker adapts to text size, and the comparison uses signs and directional symbols. Daily values remain available as text. Adherence follows real activity and uses existing store snapshots. |
| Profile and settings | Native forms, pickers, toggles, editor keyboard, PhotosPicker and Health permissions. Preference copy moves to the native footer; Apple Watch and Privacy destinations are retained. |

Preserved components include `SlorunTheme`, `SlorunSpacing`, `SlorunRadius`, `SlorunTypography`, `SlorunLayout`, `SlorunSectionHeading`, `SlorunCard`, `SlorunFeedback`, both button styles and `SlorunTextInput`. Added `SlorunSection` and `slorunReadingColumn` for repeated scroll layouts, a warning feedback role, and full-width and height options for the secondary button. Native lists, forms, segmented controls, alerts, confirmation dialogs and toolbars use the system’s layout and focus behavior. The map retains its original rendering and route contrast treatment. The active screen retains its full-screen safe areas.

## Source-level accessibility and appearance

System fonts scale, cards have flexible heights, and reading columns wrap content within available width. Combined metrics carry a value and a unit, including hours for longer sessions. Section headings retain the VoiceOver heading trait, while the persistent name caption is hidden from VoiceOver because the native field is already labeled. GPS and workout status include meaningful labels. Main actions have explicit minimum heights for custom styles. Native navigation and text input preserve system keyboard and focus semantics. Existing Reduce Motion handling and chart text alternatives remain. Accent catalog entries are sRGB #244A73 in light and #8DB4DC in dark. Text, grouped surfaces and separators use semantic colors. These observations are based on source inspection.

## iPhone 13 acceptance checklist

- [ ] Open all five tabs, navigate in and back out of history, plan detail, Health and profile settings. Check long titles and safe areas in both appearances and at standard and maximum accessibility sizes.
- [ ] Exercise empty history, empty period, unavailable run, invalid history, storage retry, photo loading/error and an empty or unavailable plan. Check clear next actions and VoiceOver focus after recovery.
- [ ] Create, review, cancel and save a training plan. Start preparation from a scheduled workout and confirm the saved-run association. Check available, completed, skipped and missed workouts with grayscale or differentiated-color settings.
- [ ] Start from Home and from the Run tab. Verify permission required, denied, reduced accuracy, waiting, ready, Watch admission and interrupted-run blocking states.
- [ ] Cancel the countdown, leave the foreground during countdown, return to preparation and start explicitly again. With Reduce Motion enabled, inspect the countdown and VoiceOver announcements.
- [ ] Record outdoors with the screen active, locked and backgrounded. Check aging GPS feedback, Metrics/Map switching, stable digits, long elapsed times, auto-pause/resume and manual pause/resume. Confirm finish and cancel finish separately.
- [ ] Check completion, failed save and retry, local history, units, route/split/chart text, Health export/retry and confirmation of deletion. Reopen a checkpoint after an interruption and verify that it cannot resume recording.
- [ ] At narrow and wider supported layouts, inspect wrapping and scrolling in Metrics, Map, the chart fallback and long profile and settings copy. Test VoiceOver rotor/order, Switch Control, Increase Contrast, and physical keyboard focus, Return, Done, Cancel and keyboard avoidance in the editor.
- [ ] Execute the complete hosted test suite, including local migration, recovery, settings, statistics and run workflows, and record runner totals. Repeat relevant compatibility checks on the oldest supported iOS version available.

## Branding

The iPhone `AppIcon.appiconset` contains metadata for three 1024 × 1024 universal iOS slots (default, dark and tinted) and assigns no image filenames. The dedicated brand package should supply a square 1024 × 1024 sRGB PNG for the default slot, opaque and with unmasked corners, plus matching dark and tint-compatible variants if approved. Use the existing blue accent as the visual reference and evaluate a simple running mark with a clear silhouette at Home Screen sizes. Asset creation and owner approval belong to the separate brand package.

## Validation and acceptance

| Check | Status | Evidence |
| --- | --- | --- |
| Debug simulator SDK | PASS | `/tmp/slorun-a001-debug-final.log` |
| Release simulator SDK | PASS | `/tmp/slorun-a001-release.log` |
| Debug build-for-testing | PASS | `/tmp/slorun-a001-tests.log` |
| Generic iOS device SDK | PASS | `/tmp/slorun-a001-device.log` |
| Swift 6 and full concurrency checking | PASS | Scheme `Slorun`, deployment target iOS 17.0, `SWIFT_STRICT_CONCURRENCY=complete` and `CODE_SIGNING_ALLOWED=NO` on Xcode 27.3 (27C47). |
| Source and guardrails | PASS | `git diff --check` passed. SLR-F-001 tests, native app shell, Run Engine, settings/storage contracts, SwiftData V1–V4, HealthKit export, Watch sources and dependencies were preserved. |
| Test source inventory | PASS | 176 `@Test` declarations before and after, using the SLR-F-001 tree as baseline. The entire test target compiled. |
| Runtime discovery and execution | DEFERRED | No executable test destination in this session. Zero tests executed. |
| Physical UI, accessibility and GPS acceptance | DEFERRED | iPhone 13 checklist above. Layout verification is source-based. |
| Existing CI | DEFERRED | Inspected the existing GitHub Actions simulator build and test workflow. Its build leg was reproduced locally. The uncommitted patch had no hosted run and the runtime leg requires an available simulator. |
| Standalone lint and typecheck jobs | NOT APPLICABLE | No standalone repository commands were found. Xcode builds performed Swift type checking. |
| Simulator installation, signing changes, Watch and Android development, AppIcon design | NOT APPLICABLE | Outside this delivery. |

The first sandboxed attempt failed when Xcode could not launch the Swift macro plugin server. The approved SDK builds ran outside the command sandbox. An intermediate Debug warning at the PhotosPicker label identified a layout constant inferred as main-actor isolated inside a Sendable closure. Making the layout constants nonisolated cleared the warning on recompile. Final builds retained the existing HealthKit iOS 17 deprecations in `HealthKitAdapter.swift` at line 43 (`addSamples(_:to:)`) and line 78 (`HKWorkout` initializer). The documented duration export semantics are preserved.

CoreDevice listed no devices and CoreSimulator listed no runtimes. No simulator runtimes were installed. The generated xctestrun manifest confirms the test build is available for later execution.

**UI/UX FOUNDATION IMPLEMENTATION COMPLETE — PHYSICAL VISUAL AND RUNTIME VALIDATION PENDING.**

## Changed files

- `Slorun/DesignSystem/SlorunComponents.swift`
- `Slorun/DesignSystem/SlorunPrimaryButtonStyle.swift`
- `Slorun/DesignSystem/SlorunSpacing.swift`
- `Slorun/Features/History/RunHistoryView.swift`
- `Slorun/Features/Home/HomeView.swift`
- `Slorun/Features/Plan/PlanView.swift`
- `Slorun/Features/Plan/TrainingWorkoutDetailView.swift`
- `Slorun/Features/Profile/ProfileView.swift`
- `Slorun/Features/Progress/ProgressView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Run/RunMetricView.swift`
- `Slorun/Features/Run/RunPreparationView.swift`
- `Slorun/Features/Run/RunRecoveryView.swift`
- `Slorun/Features/Run/RunSessionView.swift`
- `Slorun/Features/Run/Settings/RunningSettingsView.swift`
- `Slorun/Health/HealthSettingsView.swift`
- `docs/SLORUN_DESIGN_SYSTEM.md`
- `docs/SLR_A001_VALIDATION.md`
