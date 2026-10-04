# Phase 2 validation and device handoff

Phase 2 implements real outdoor tracking without production GPS simulation or fixture
fallback. This file records implementation limits and the manual device acceptance gate.
No commit or push was made. MapKit and persistence require separate approval.

## Changes

Created:
- `Slorun/Core/Location/LocationSample.swift`
- `Slorun/Core/Location/LocationFilter.swift`
- `Slorun/Core/Location/LocationService.swift`
- `Slorun/Core/Running/RunMetrics.swift` (RunInstant, RunMetrics, RunSplit, RunTrackPoint, RecordedRun)
- `Slorun/Core/Running/RunTracker.swift`
- `Slorun/Info.plist` (merged location background-mode array)
- `SlorunTests/Run/RunTrackerTests.swift`
- this validation document

Modified:
- `Slorun.xcodeproj/project.pbxproj`
- `Slorun/Features/Run/RunSessionModel.swift`
- `Slorun/Features/Run/RunSessionSnapshot.swift`
- `Slorun/Features/Run/RunPreparationView.swift`
- `Slorun/Features/Run/RunSessionView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Profile/ProfileView.swift` (accurate privacy/about copy)
- `SlorunTests/Run/RunSessionModelTests.swift`
- `docs/ARCHITECTURE.md`

## Recording behavior

LocationService owns CLLocationManager on MainActor. Plain location values pass through
quality gates into the deterministic RunTracker. Numeric metrics/RecordedRun feed the
snapshot formatting adapter and existing SwiftUI experience. No view calculates metrics.

Only Enable Location requests When In Use access; there is no launch prompt or Always
request. Existing access requires Check GPS. Denied/restricted/reduced accuracy explain
why Start is blocked and offer Settings. Precise permission plus a recent accepted fix
within 30 m horizontal accuracy is required; heart rate is never a prerequisite.

Configuration: best accuracy, fitness activity, 3 m recording distance filter, fresh
stationary updates for preparation, manual pause, and visible background indicator.
The built plist includes only the location background mode. Automatic signing/team/bundle
identifier and iOS 17/iPhone/Swift 6 settings are unchanged. A provisioned device is needed
for installation; an unsigned device SDK build does not establish signing success.

Filter: finite valid coordinates, finite nonnegative horizontal accuracy <=30 m, age
<=15 s, future tolerance 2 s, strictly ordered timestamps, and speed <=12 m/s. Spikes never
add route or distance. Quality gaps/outages >15 s break track segments. The 12 m/s ceiling
allows fast running; driving is not a supported recording mode.

Timing uses injected ContinuousClock offsets and stored active intervals, so paused time,
UI timer delays, suspension, and wall-clock changes do not corrupt duration. Date values
remain actual start/end metadata. Accepted CLLocation timestamps map to active-time offsets.

Distance uses Apple's geodesic distance and an anchored deadband (at least 3 m, adjusted
by horizontal accuracy) to reduce jitter. Current pace uses recent accepted distance/time
with a 20 s window plus boundary predecessor, minimum 5 s/10 m, and 15 s staleness limit.
Average pace divides total active time by kilometers. Unavailable metrics display —.

Splits interpolate active time at each 1000 m boundary; fractional seconds remain in the
domain. Partial final distance is included in totals, not reported as a completed kilometer.
Elevation gain uses reliable GPS altitude (vertical accuracy 0–10 m) and 3 m hysteresis;
missing quality is unavailable or explicitly incomplete. These conservative rules need
real outdoor tuning rather than a claim of sensor-grade accuracy.

Pause ignores all GPS route/distance updates. Resume takes a fresh baseline and never
joins paused movement. Native GPS stays active while paused for background resume, with
a battery cost. GPS/permission loss does not end the run; elapsed time continues and
reacquisition breaks the route. Finish freezes totals, accepted segments/points, splits,
altitude quality, and start/end dates into an in-memory RecordedRun. Review Last Run keeps
that result accessible after Done; completing a later run replaces it. Force quit or
process termination loses it. Sample Home/Progress history remains explicitly sample.

## Automated checks

See final results below. There is no separately configured linter. Swift 6 Debug/Release
compilation supplies type checking and concurrency diagnostics; no diagnostics are globally
suppressed. Unused App Intents metadata extraction is skipped, as there are no App Intents.
Unit tests use deterministic coordinates/instants and do not sleep or need GPS hardware.

Coverage includes stationary/jitter/normal distance, rejected spike/poor accuracy, active
time and wall-clock changes, pause/resume/finish, delayed paused samples, average/rolling/
stale pace, kilometer interpolation/multiple kilometer totals, pause exclusion in splits,
GPS interruption, altitude noise/ascent/quality, stale/invalid/out-of-order/impossible fixes,
permission/readiness/countdown cancellation, honest real completion, and sample consistency.

## Physical iPhone acceptance checklist

Use a provisioned iPhone, outdoors with a clear view of the sky. Do not use a Simulator
result as proof of GPS accuracy or sustained locked-device delivery.

- [ ] Install through Xcode with the existing team; confirm no permission prompt at launch.
- [ ] Open Run → Enable Location. Verify outdoor-run wording, then allow While Using App.
- [ ] Verify denial blocks Start; enable precise access in Settings and return.
- [ ] Turn Precise Location off: Start stays blocked with useful guidance. Re-enable it.
- [ ] Check GPS outdoors: acquiring → ready only with a recent accurate fix.
- [ ] Start → 3–2–1–GO. Cancel once and verify no recording/background session remains.
- [ ] Start again and walk/run. Distance increases, elapsed time progresses, pace settles.
- [ ] Stand still: tiny GPS jitter should not steadily inflate distance; inspect outdoor drift.
- [ ] Pause, note totals, and move. Both elapsed time and distance must remain fixed.
- [ ] Resume: totals continue with no jump for paused movement; current pace reacquires.
- [ ] Background the app while running for several minutes. Reopen and inspect continuity.
- [ ] Lock the screen while running for several minutes. Unlock and inspect time/distance.
- [ ] Pause while locked/backgrounded, then reopen/resume; no paused movement is counted.
- [ ] Temporarily lose GPS or revoke permission. Run remains active; time continues and pace
      becomes unavailable. Restore access; distance resumes without connecting the outage.
- [ ] Run beyond one kilometer; check split number/time/pace and subsequent kilometer splits.
- [ ] Pause → Finish → cancel confirmation once, then Finish. Verify actual completion totals.
- [ ] Open Details: splits, start/end times, route-point count, honest heart-rate/map state,
      and available/incomplete elevation. Done → Review Last Run shows the same result.
- [ ] Check VoiceOver status focus, large text scrolling, dark mode, landscape, and keyboard
      focus with an external keyboard. Ensure pause/resume/finish controls remain reachable.
- [ ] Finish/cancel: verify background location indicator stops. Relaunch: no permanent saved
      activity is claimed; Home/Progress still identify sample history.

## Deferred and next step

MapKit/route polylines, persistence/SwiftData/permanent history, HealthKit/heart rate,
Apple Watch/WatchConnectivity, weather, backend/accounts/social, widgets/Live Activities,
AI coaching, and third-party dependencies are not implemented. Recommended next step:
complete this real-iPhone acceptance gate and tune thresholds if evidence warrants it;
then obtain approval for MapKit with the existing segmented accepted-track model.

## Validation environment

- Date: October 4, 2026 (Europe/Istanbul).
- Xcode 27.0 (27A266a); Swift 6 language mode, strict actor-isolated implementation.
- iOS 27.0 / iPhone 18 Pro simulator; deployment minimum remains iOS 17.
- Debug build: passed, zero warnings/errors after final configuration changes.
- Release build: passed, zero warnings/errors after final configuration changes.
- Physical iPhone SDK build (unsigned): passed, zero warnings/errors.
- Built plist inspection: usage description present; UIBackgroundModes is exactly [location].
- Swift diagnostics: clean. No separate lint tool/configuration exists in this repository.
- Dependencies: no packages, lockfiles, or third-party frameworks added.

The first sandboxed build could not run Xcode macro plugins or access CoreSimulator.
Verification used approved host Xcode/simulator access; final successful builds do not
include those environment errors. Initial App Intents tool notices disappeared once
unused metadata extraction was explicitly disabled.

Simulator validation uses `simctl location start --speed=3 --interval=1` with arbitrary
Apple-campus coordinates. This feeds the real CLLocationManager delegate path. There
is no simulated GPS generator, launch flag, mock sensor, or demo metric fallback in
the production application. Hardware quality and energy use are still unvalidated.

Confirmed: Home Free Run navigates to preparation, no launch permission prompt,
Enable Location opens the native usage-description prompt, denial offers Settings
and blocks Start, and fresh precise location transitions acquiring → ready. The real
countdown starts a zero-distance session and pace settles to about 5:33/km at 3 m/s.
Paused distance/time remained fixed at 0.08 km / 0:29 while native coordinates moved.
Resume reacquired pace without bridging paused movement. After backgrounding and
reopening, active metrics progressed from about 0.39 km / 2:10 to 0.56 km / 3:07.
Portrait, landscape, dark mode, and maximum accessibility text were visually inspected;
metrics scroll and pause/resume/finish controls remain reachable. Native accessibility
labels combine metric values and units. Full external-keyboard/VoiceOver device behavior
is still part of the physical acceptance checklist, not claimed from screenshots.

The simulator was locked with Device Hub Controls → Lock during an active run, then
unlocked by swipe. Metrics advanced from 1.08 km / 6:02 to 1.23 km / 6:55; this is a
simulator lifecycle check only. Revoking location during recording left the run active,
showed a permission-loss message and — pace, and retained distance. After restoring
permission, distance resumed around 1.32 → 1.33 km rather than bridging the roughly
45-second gap; active time continued. Sustained real-device lock behavior remains required.

Final full suite: **29 tests in 5 suites passed**. Debug, Release, full-test build,
and unsigned device-SDK logs contain zero `warning:` or `error:` diagnostics.
`git diff --check` passed; project and plist syntax checks passed.

Real completion/detail showed **1.37 km, 8:24 active time, 6:09/km average pace**, one
completed kilometer split at **5:36**, and **458 accepted GPS points**. Actual start/end
metadata differed from active duration because pause time was excluded. Simulator
altitude was honestly unavailable. Canceling finish returned to paused; finishing
stopped location updates, and Done returned to preparation with Review Last Run.

Final navigation regression checks confirmed Home, Plan's sample week, Progress's
sample chart/history, and sample Run Detail with 3.42 km / 18:31 / 5:25/km plus sample
heart rate. Real recording contained no sample heart rate. The retained native tab
shell, sample labels, and back navigation remain intact.

Git remains uncommitted: 10 tracked files modified, plus 8 new files listed above.
No commit/push, third-party dependency, map implementation, or permanent storage was added.
Profile navigation and Privacy were also checked; privacy now describes real GPS,
ongoing background use, in-memory completed runs, no Health data, and no backend transfer.

Apple platform references used for the background configuration:
- https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services
- https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates
- https://developer.apple.com/videos/play/wwdc2024/10169/ (creating-thread delegate boundary)
