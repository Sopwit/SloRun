# Phase 9 — iOS reliability, local profile and accessibility

## Baseline / audit

Started from clean commit `bd7fa84` (Phase 8), 149 tests. Personal-Brain CLI was unavailable;
used the supplied workspace. Inspected project settings, architecture, Phase 5–8 validation,
RunTracker/RunInstant, RunSessionModel, RunStore/TrainingStore, V1–V4 migration chain, Profile,
five tabs, maps, goals, preferences and tests. iOS 17 minimum and Swift 6 remain unchanged.
No account/backend/dependency/entitlement additions, Watch/runtime work, Android, city badges,
weather, social feature or training algorithm changes. No commit/push.

Risks identified: fictional Profile in production; scattered km/pace display; unfinished data
only in process memory; per-process monotonic origin unavailable after termination; stale
architecture claims about Home/Plan/Profile; training completion language can suggest target
achievement; profile keyboard/photo/error states did not exist. Physical HealthKit, locked GPS
and accessibility acceptance from earlier phases remain outstanding.

## Profile and photo persistence

Optional display name (trimmed, ≤60 characters, no control characters) and optional photo. No
fictional fallback name, follower counts, gear, sample goals or achievements. Empty profile is
explicit and does not block running. Native editor saves only after an atomic write succeeds;
Cancel preserves the old value. Distance/running preferences remain separately usable without
creating a profile. Profile/name/photo are not synced to any app service.

LocalProfile v1 JSON stores name and JPEG together at Application Support/LocalProfile/
profile-v1.json. Single atomic file avoids dangling photo references/orphan copies; replacement
and removal replace the embedded bytes. Max profile file 600 KiB, stored JPEG 400 KiB,
width/height 512 pixels, accepted selected source 10 MiB. ImageIO makes an orientation-corrected
thumbnail before full-resolution pixel decoding; JPEG re-encoding removes original EXIF/GPS
metadata. Data loading from the native PhotosPicker provider may materialize the selected
source before the size check; oversized sources are rejected, never retained as profile photos.
Picker provides individual selected items; no broad photo authorization or library writes.
Provider availability/iCloud download behavior remains the system's responsibility.

Profile and checkpoint directories are excluded from device backups; writes use file protection
until first user authentication so a running session can checkpoint after initial unlock. This
is not a claim of inaccessible data after every subsequent screen lock. Physical file-protection
behavior requires device acceptance. Preferences use local UserDefaults (OS backup policy may
include preferences). Malformed/future/oversized profile data is retained and reported; it is not
automatically reset or replaced. Advanced corrupt-profile repair/reset UI is deferred.

## Central distance policy

DistanceFormat supplies numeric labels, distance, pace and goal progress. RunPreferences persists
DistanceUnit v1 (km default; unsupported preference falls back to km). SwiftUI environment supplies
one policy across Home, Run, history/detail/completion, Progress chart/axis/text/records, Plan's
saved-run pickers and Profile. Underlying meters/seconds remain unchanged; 1 mile = 1609.344 meters.
Pace converts exact seconds/km to seconds/mile before rounding once, with unavailable invalid data.
Existing snapshot km helpers remain for deterministic old tests/demo fixtures; production views use
the central policy. Locale-aware decimal formatting supports comma/period conventions.

Kilometer split boundaries and milestone events remain **kilometers**, including the explicit
Kilometer announcement in miles mode. Detail labels them Kilometer split and converts displayed
length/pace, never re-buckets as miles. Fastest completed 1K remains an actual 1000-meter record,
not a fabricated fastest mile. 5K/10K plan names remain named goals using suggested durations.
GPS accuracy/elevation retain explicitly labeled meters; there is no new feet preference. Goal
selection keeps existing 500-meter increments with an explanation, while displaying the target in
the preferred unit. Changing units does not modify a selected/historical goal or reach status.

## Conservative interrupted recording review

Supported smaller recovery scope: **checkpoint review/discard only**. No automatic GPS start,
engine continuation, new saved run or Health export after relaunch. Safe partial completion is
not supported. An interrupted checkpoint is never presented as a continuously recorded or
completed saved activity. This deliberately follows the request's permitted smaller safe workflow.

RunInstant.clock captures a ContinuousClock origin per process. Its seconds cannot be joined to
a new process or wall-clock gap. A read-only RunTracker.checkpoint(at:) captures current metrics,
original start and current wall capture date, accepted points/segments and original splits. It
never changes tracker state, infers pause events or restores anchors. RunSessionModel allocates
the ordinary save UUID at GO; checkpoint and completed save share it. Session identity, exact
captured active seconds, accepted distance, goal and current active/manual-pause/auto-pause/
finish-confirmation/finished-unconfirmed phase persist. No raw/rejected/paused movement probes
are recorded. Last accepted GPS time can precede capture time; missing route is not synthesized.
Wall-clock start/end may reverse after clock adjustment, as with existing normal records.

Separate v1 binary property list, Application Support/RunRecovery/checkpoint-v1.plist. Route/split
blobs reuse existing validated v1 codecs. Max 5,000 trailing accepted points, first 1,000 splits,
2 MiB total. Truncation is explicit; original summary totals remain authoritative at capture.
No SwiftData migration or changes to V1–V4 definitions. Atomic replacement keeps one current file.
Periodic write attempts are limited to every 15 monotonic seconds on existing refresh/sample
callbacks, plus real lifecycle transitions at GO/pause/resume/confirmation/finish/background.
No extra timer or background mode. OS suspension/termination can prevent the last write; cadence
and loss are not guaranteed. Bounded synchronous local IO occurs at the orchestration boundary.

Relaunch offers Review Interrupted Run on Home/Run and blocks another iPhone start until the
checkpoint is reviewed/discarded. Review shows captured state/time/distance/goal, explicit truncation,
route summary and last accepted checkpoint position (not a fabricated finish). Retaining the file
allows repeated review. Discard requires destructive confirmation and affects only the checkpoint.
Malformed/partial/oversized/future files remain untouched, with Retry and explicit discard.

Normal RunStore acknowledgment clears only a checkpoint with its matching UUID. Same-save retries
remain idempotent. Save failure retains the checkpoint with finished/unconfirmed status; after
termination it is reviewable but cannot be retried into history through this phase's recovery UI.
A crash between normal commit and checkpoint removal can show the already-saved activity, with
no second save or export. Recovery has no RunStore.save/Health export command, so repeated review
or discard cannot create duplicates. A different pending session cannot be overwritten. Write
failure is visible, keeps the live engine running and rate-limits periodic retry attempts.

## Accessibility and consistency

- Native profile field labels/constraints/count, FocusState, Return/Done and keyboard toolbar;
  explicit loading/error state, Save disabled during photo preparation/overlong name.
- Profile image is one labeled element, not an unlabeled/decorative duplicate. Photo actions and
  recovery actions have ≥44-point targets; existing running controls retain ≥64-point height.
- Combined metric/row text contains actual units; goal bars have numeric accessible values.
- Training rows combine date/type/target/status and say Completed · saved run linked. Explanations
  distinguish participation from target achievement. Schedule ended does not claim all workouts
  were completed. 5K/10K text explicitly disclaims guaranteed distance.
- Map retains visible/accessible point/segment/gap summary; increased contrast thickens route
  strokes. Checkpoint map names the last accepted position rather than a finish marker.
- Existing semantic light/dark colors, scalable text, scroll layouts, accessibility-size chart
  text fallback, Reduce Motion countdown and animation-free map following remain.
- No custom keyboard interception, color-only status or new animation. Native keyboard/Switch
  Control semantics are used; full hardware traversal and contrast acceptance are pending.

Architecture's stale Home sample-plan/Profile-fiction and complete-loss-only recovery claims were
corrected. Demo fixtures remain tests/previews only; production five-tab content uses real storage.

## Automated/build evidence

Complete native suite: **174 tests in 19 suites passed**, preserving all 149 existing tests
unchanged. **25 added tests** cover optional/invalid profile persistence, bounded photo
normalization/replacement/removal, corrupt/future profile retention and write failure; exact
km/mi/pace conversion and preference fallback; goal/metric invariance; read-only tracker capture,
active/manual/automatic pause checkpoints, accepted/rejected route evidence, time/segment
accounting, bounded frequency/payloads, corrupt/future checkpoints, identity/admission checks,
write failures, ordinary save idempotency/cleanup, repeated review/discard with configured Health
fake isolation, unconfirmed finish, and accessible presentation labels. Existing V1/V2/V3 disk
migration, V4 plan restart/association, Health export/retries, running/GPS/map and Watch tests pass.
No tests use real GPS, Health authorization or sleeps. Final test execution: **3.278 seconds**.

Debug build/test and Release simulator build succeeded. No new Swift 6 concurrency warnings;
the same two existing Phase 5 HKWorkout/addSamples deprecation diagnostics remain. Invalid-image
tests may produce expected ImageIO runtime error logs while correctly rejecting their input.
These are not ignored source compile failures. `git diff --check` passed. Project, Watch/shared/
mirroring/test files and V1–V4 schema definitions match their starting SHA-256 hashes. Training
algorithms, RunStore, TrainingStore, Health code and GPS filtering thresholds are unchanged.

Logs: `/private/tmp/slorun-phase9-debug.log`, `/private/tmp/slorun-phase9-tests-final.log`,
`/private/tmp/slorun-phase9-release.log`. Final Debug sources are checked by the successful
full test build. The unchanged embedded Watch product builds only as an iPhone dependency;
no watchOS runtime was installed or inspected.

### Simulator observations

Installed iPhone Duo / iOS 27.1, using Device Hub native controls. No physical acceptance is claimed.

1. Existing V4 history (three prior synthetic runs) and training plan/association remained.
   Profile showed No profile yet with optional fields and no fictional identity.
2. Native editor accepted Runner; Return/Done dismissed the keyboard. PhotosPicker showed its
   selected-item-only privacy notice and loading state. The simulator's stock flower photo
   was selected, resized and saved locally. Relaunch retained name/photo. Saved JPEG was
   110,579 bytes; metadata inspection found no GPS pointer. JPEG re-encoding can generate
   orientation/resolution/pixel-dimension tags; these are not retained source GPS/camera tags.
3. Miles preference updated Home totals, rows, goals, average/current pace, Detail and Progress
   chart/text/axis consistently. An original 0.5 km goal displayed 0.31 mi; kilometer split 1
   displayed 0.62 mi with min/mi pace while the actual 1K record stayed labeled 1K. Plan retained
   1/16 linked, independent of unit selection. Miles persisted after relaunch.
4. Ordinary synthetic GPS recording (three meters/second CoreSimulator input) used temporary
   Allow Once. Countdown → Running → manual Pause → Finish confirmation → local save worked.
   Displayed 0.55 mi / 5:41 / 10:19 min/mi, Open run, Not added to Apple Health. Filesystem
   inspection confirmed its matching checkpoint was removed only after save. Home then showed
   four saved runs, 2.01 mi; no interrupted notice remained before the next test.
5. A separate run selected the existing 5,000-meter distance goal (3.11 mi display). It was
   manually paused at displayed 1:33 / 0.17 mi, then terminated without Finish. Synthetic GPS
   was cleared before relaunch. Home showed Interrupted recording and still four saved runs.
   Review showed Was manually paused, the same 1:33/0.17 mi and 3.11 mi goal, original session
   identity and capture dates, with explicit review-only/no-continuation/no-Health wording.
6. The retained checkpoint route showed 92 accepted points, one segment, gap summary and last
   accepted checkpoint position rather than a completed finish. Subsequent reviews/relaunches
   did not add time or history. Final installed build exposed First retained checkpoint position and Last accepted checkpoint
   position in accessibility output, accurate even when older points have been truncated.
7. Compact and wider review layouts were inspected. Simulator Appearance controls applied Dark,
   maximum Text Size (11), Increase Contrast and Reduce Motion. Profile, editor and review text
   wrapped in scrollable layouts; native Save/Cancel remained reachable. Text size 3, Light,
   Increase Contrast off and Reduce Motion off were restored afterward.
8. Accessibility inspection exposed the distance Stepper's raw kilometer numeric value in
   miles mode. The final value override was rebuilt and verified: both Increment and Decrement
   exposed Value 3.11 mi, matching the visible goal rather than raw 5. Start stayed disabled
   while the interrupted checkpoint remained unresolved; deterministic ready-GPS admission
   tests separately verify this checkpoint guard.

No Health permission or real sensor data was used. Full VoiceOver speech/rotor, Switch Control,
external-keyboard traversal, physical lock/background and battery remain pending. Native keyboard
entry/dismissal, accessibility labels/values, loading, empty and selected error logic were checked;
this is not an accessibility certification. The Mac briefly locked during checks; work continued
on builds/docs, then the user unlocked it and the final value check completed.

Four synthetic saved runs, the optional Runner/stock-photo profile, miles preference and one
paused synthetic checkpoint remain in the simulator. The checkpoint was retained for review;
its irreversible UI discard was not executed. Temp-store tests exercise discard and idempotency.
No GPS fixture remains active.

## Physical acceptance remaining

- [ ] iOS 17+ hardware upgrade with populated V1/V2/V3/V4 database; verify routes, goals, plans,
      associations and Health export receipts remain intact.
- [ ] Photo selection from camera/library/iCloud provider, cancellation, orientation, oversized or
      unsupported images, deletion/replacement, app restart, metadata and backup exclusion.
- [ ] VoiceOver reading order, rotor, announcements, accessibility sizes, light/dark/high contrast,
      Reduce Motion, external keyboard Tab/Return/Escape and Switch Control traversal.
- [ ] Real GPS foreground/background/lock, manual and auto pause/resume, milestones in miles mode.
- [ ] Terminate active/paused and near normal save, relaunch, verify no extra elapsed time/GPS,
      explicit review/discard, stable identity and no duplicate history or Health workouts.
- [ ] Device restart/first unlock, file protection, storage pressure and write/clear failures.
- [ ] Real Health export/route rendering/retry behavior remains the Phase 5 hardware checklist.

## Limits and recommended Phase 10

No restored/continued interrupted engine, safe partial history save, full event log, promised
checkpoint delivery, background recovery queue or automatic recovery export. No partial activity
can be linked to a plan without a normal completed saved run. Photo input is capped on acceptance,
not before the provider materializes it. Corrupt-profile repair and long-history checkpoint
continuation remain deferred. Simulator tests cannot prove physical file protection, GPS, battery,
VoiceOver speech or Health writes. Recommended Phase 10: physical iPhone acceptance and focused
hardening of these existing contracts before new features; do not start City Achievements, social
or weather here. Stop after Phase 9 for approval.


## File manifest and Git

Created (10):

- `Slorun/Core/Formatting/DistanceFormat.swift`
- `Slorun/DesignSystem/DistanceEnvironment.swift`
- `Slorun/Features/Profile/LocalProfile.swift`
- `Slorun/Features/Run/RunRecoveryView.swift`
- `Slorun/Persistence/PrivateLocalFiles.swift`
- `Slorun/Persistence/Recovery/RunCheckpoint.swift`
- `Slorun/Persistence/Recovery/RunCheckpointStore.swift`
- `SlorunTests/Reliability/ProfileAndFormatTests.swift`
- `SlorunTests/Reliability/RunRecoveryTests.swift`
- `docs/PHASE9_VALIDATION.md`

Modified (17):

- `Slorun/App/AppRootView.swift`
- `Slorun/Core/Running/RunTracker.swift`
- `Slorun/Features/Home/HomeView.swift`
- `Slorun/Features/Plan/PlanView.swift`
- `Slorun/Features/Plan/TrainingWorkoutDetailView.swift`
- `Slorun/Features/Profile/ProfileView.swift`
- `Slorun/Features/Progress/ProgressView.swift`
- `Slorun/Features/Run/Maps/RunRouteMapView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Run/RunPreparationView.swift`
- `Slorun/Features/Run/RunSessionModel.swift`
- `Slorun/Features/Run/RunSessionView.swift`
- `Slorun/Features/Run/RunSummaryRow.swift`
- `Slorun/Features/Run/Settings/RunPreferences.swift`
- `Slorun/Features/Run/Settings/RunningSettingsView.swift`
- `docs/ARCHITECTURE.md`

Only Phase 9 files are modified/untracked. No commit or push. Frozen files remain unchanged.
