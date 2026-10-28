# Phase 7 — Native iOS running experience

## Baseline and scope

Continued the native Swift 6 / SwiftUI iOS 17+ project with the uncommitted Phase 6
implementation present. Initial Git status was recorded; its Watch target, shared contracts,
mirroring implementation and tests were preserved. Personal-Brain CLI was unavailable;
used the explicitly supplied workspace and inspected architecture, Phase 2–6 validation,
engine/filter/session, persistence schemas, Health export, UI and tests. No Phase 1-specific
validation file exists; the architecture describes the original UI foundation.

No Watch, watchOS runtime, Android, backend, account, cloud, audio coaching or unrelated
redesign work. The existing Watch product still builds as an unchanged dependency of the
iPhone scheme. No component/runtime installation, commit or push.

## Implemented behavior

- Preparation offers Open run, Distance and Duration goals. Distance editor: 0.5–100 km in
  0.5 km steps; duration editor: 1–720 minutes in one-minute steps. The domain stores exact
  meters/seconds, independent of these presentation limits.
- Options are frozen before countdown; active sessions cannot change their goal/auto-pause/
  milestone setting. A selected goal for one run does not overwrite the saved default.
- Distance progress reads actual accepted tracker distance; duration reads exact monotonic
  active seconds. Reaching or exceeding a goal never pauses, ends, saves or exports a run.
- Progress bars cap at 100%; the numeric actual value continues past the target. Open run
  has no invented percentage. Completion and history derive reached/not-reached from original
  recorded metrics. Legacy runs retain no goal rather than a fabricated open-run selection.
- Metrics keeps pace → distance → active time → goal order. Map switching and large existing
  pause/resume/finish controls remain. Goal progress is also available above the live Map.
- Native Running Settings from Profile/preparation persists auto-pause (default off),
  kilometer alerts (default on), and default goal (default Open) locally in UserDefaults.
  Changes apply to the next run. GPS accuracy and continued paused battery use are explained.

## Auto-pause policy and limits

The implementation adds one plain Swift movement-decision policy, not another running
engine. RunTracker and LocationFilter code/thresholds are unchanged. Active recording feeds
only tracker-accepted fixes to the policy. Auto decisions additionally require precise
permission/no service issue, accuracy <=10 m, age 0–3 s and evidence gaps <=5 s.

Pause requires >=15 s within 4 m of an anchor and >=6 samples; known speed >0.5 m/s breaks
stillness. A 20 s startup/resume cooldown prevents immediate pauses/rapid oscillation.
Poor, stale, rejected, interrupted or reduced-permission evidence clears the window.
No incoming fixes means **no evidence of stopping**; it cannot cause a pause.

An auto-pause calls the existing tracker.pause at the current monotonic instant. It does
not backdate the pause or subtract detection latency. Manual pause remains distinct and
never automatically resumes. GPS stays on while paused, matching the existing background
session design. Auto-pause opts into stationary delivery only at GO using kCLDistanceFilterNone;
default runs keep the 3 m delivery gate. Finish resets monitoring. No accepted-GPS threshold
or location permission was changed, and no fixed callback frequency is promised.

Auto-resume probes go through the original LocationFilter quality/order/speed gates but
are not appended to the run, map, distance, pace or splits. Resume needs >=5 s, >=4 fixes,
>=3 consecutive outward steps of >=1 m, displacement >=max(12 m, twice anchor/current
accuracy), >=1 m/s average outward motion and reported speed >=0.8 m/s if available.
Stationary/non-forward probes reseed the window; a single jump cannot resume. The same
freshness/accuracy/gap rules apply. Manual Resume is always available. Finish confirmation
is never dismissed by automatic movement detection.

Resume calls the original tracker.resume, resets the cooldown, discards the movement
probe and lets the next recorded fix establish a fresh segment baseline. Paused travel
cannot become a distance jump or connecting line. Active time, pace, splits and elevation
continue through the original engine only.

This is a conservative GPS heuristic, not a guarantee of stop/start recognition. Very slow
walking, drift, tight turns, inaccurate fixes and the OS's distance-filtered delivery can
delay or prevent detection. In particular, a quiet stationary receiver may supply too few
fresh fixes to prove stillness. Do not reduce existing filtering thresholds merely to force
a pause. Automatic resume requires usable sustained movement; manual Resume remains the
fallback. Outdoor tuning, phone placement and battery acceptance are still outstanding.

## Kilometer milestones

Existing completed RunTracker.splits are the only event source. One RunMilestone is emitted
for each newly appended split, retaining its real duration/distance and a monotonic event
instant. A delivery cursor belongs to the session model; view reconstruction, Metrics/Map
switching and pause/resume cannot re-announce an already claimed milestone.

Enabled alerts show an eight-second native label, request a system haptic where available,
and announce the completed kilometer to VoiceOver. No audio coaching or notification
permission is introduced. Disabled alerts still preserve all actual splits/events. Events
are in-memory, not a persistent background notification queue; system suspension, VoiceOver
or haptic delivery are not guaranteed. Visual notice expiration uses monotonic time.

## SwiftData V3 migration and HealthKit preservation

V3 adds only optional `goalKindRaw` and `goalTarget` primitives to StoredRun. The V1/V2
model definitions are frozen; migration plan now explicitly lists lightweight V1→V2→V3.
Route/split payloads remain version 1. New completed sessions persist explicit Open/Distance/
Duration selections. Existing nil goal fields remain nil. Unknown/malformed goal metadata
shows unavailable goal details without hiding valid run metrics or maps.

Reached status is derived on load, not duplicated in storage. Summary history reads primitive
goal fields without touching route blobs. Invalid new goals are rejected before saving.
Local-first save order, stable run UUID, Health export state/checkpoints/metadata and retries
are unchanged. Goal targets never replace Health's actual exported distance or duration.

## Automated verification

Final suite: **123 tests in 16 suites passed**, 2.428 seconds execution. All original **94**
tests are preserved. **29 new tests**, including a three-goal parameterized persistence case,
cover:

- Open, distance, duration, exact goal boundary, over-target actual values, invalid targets;
- frozen options, manual pause/resume and exact active-time goal/completion accounting;
- auto-pause default off, conservative activation without backdating;
- sustained auto-resume with no paused points/distance/route bridge;
- GPS outage, rejected/poor/aged-but-accepted fixes, permission reduction and interruptions;
- cooldown/hysteresis, single movement spike, manual pause immunity, finish confirmation;
- one event/notification per completed split, disabled alerts, monotonic visual expiration;
- preference persistence and malformed default-goal fallback;
- default/opt-in native GPS delivery policy and activation only at GO/reset at finish;
- exact Open/Distance/Duration metadata and derived results in fresh contexts;
- actual V2 on-disk migration preserving route, splits, metrics, exported state and Health UUID;
- unsupported stored goals remaining unavailable rather than falsified;
- goal/auto-pause completion exported with original actual dates, duration, distance and route.

The preserved V1 disk migration test now exercises the complete V1→V2→V3 chain. All existing
GPS/metrics/split/MapKit/session/save/history/Home/Progress/Health export/retry and Watch
contract tests pass. Tests use injected clocks/locations, memory/temp disk stores and a
Health protocol fake. None depend on real GPS, sleeps or Health authorization.

Debug iPhone simulator build/test passed. Release iPhone simulator build passed. Existing
Watch code compiled only as the preserved iPhone dependency; no Watch runtime work/testing.
Two pre-existing Phase 5 HealthKit deprecation warnings remain (duration HKWorkout initializer
and addSamples(_:to:)); no new Swift 6 concurrency warnings. No lint script exists; Xcode
compilation performs Swift type checking. `git diff --check` passes.

Logs:

- `/private/tmp/slorun-phase7-tests-final.log`
- `/private/tmp/slorun-phase7-release.log`

## Simulator validation

Available iPhone Duo / iOS 27.1. Native production app and native simctl synthetic location
input, not an in-app fake source. Initial launch opened the existing V2 simulator store
successfully with the V3 schema. Empty Home and the original permission/readiness gate were
visible. Goal menu showed all three choices; native decrement controls stopped at 0.5 km.
Running Settings showed auto-pause off initially, kilometer alerts on, default Open and
accuracy/battery explanations. Auto-pause was explicitly enabled for validation; the chosen
per-run 0.5 km distance goal survived the settings round trip.

Synthetic stream: latitude 37 / longitude -122, then north at 10 m/s and one-second fixes,
below the unchanged 12 m/s GPS gate. Simulator-only Allow Once was used. A stale preparation
fix correctly blocked Start until fresh streaming fixes restored readiness. Countdown and
recording then worked. Live pace was 1:40 min/km; 0.47 km showed goal in progress. After
0.5 km, Map showed Goal reached and actual over-target distance while Running continued.
At 1.03 km, the accessible “Kilometer 1 completed” label appeared with a real completed split.
Map retained accepted GPS points and its segment/gap description.

A repeated one-shot stationary-location attempt did not provide continuous fresh movement
evidence; recording correctly continued with a stale-GPS message rather than a false pause.
This demonstrates the no-GPS-is-not-stopped safeguard and the stationary-delivery limitation.
This exposed the need for an explicit stationary-delivery opt-in; it is now implemented and
tested without changing the default 3 m setting or accepted-GPS gates. Further final user-flow
observations are recorded below.

Simulator cannot establish physical GPS noise behavior, background delivery, haptic sensation,
battery impact or outdoor auto-resume reliability. Physical acceptance remains separate.

## Physical iPhone acceptance — NOT PERFORMED

- [ ] Install with real local history and verify V1/V2→V3 migration without data loss.
- [ ] Check Open/Distance/Duration defaults and per-run selection; restart to verify preferences.
- [ ] Start with auto-pause off; verify existing running/manual pause/resume behavior.
- [ ] Repeat with auto-pause enabled outdoors and fresh high-quality fixes.
- [ ] Stop, inspect detection latency and exact active time; ensure the detection window is not subtracted.
- [ ] Move steadily and verify conservative resume; exercise manual Resume when GPS cannot establish it.
- [ ] Walk slowly/turn/repeatedly stop; check no rapid oscillation and tune only with evidence.
- [ ] Exercise trees/buildings, GPS outages, stale/poor fixes and reduced/revoked precision; no false pause.
- [ ] Verify no paused distance accumulation or route bridge; splits/pace/elevation remain consistent.
- [ ] Reach and exceed both goal types; verify no automatic ending or save.
- [ ] Verify kilometer notices/haptic/VoiceOver, optional mute and no duplicates after Map switching/foregrounding.
- [ ] Check wrist-independent iPhone lock/background recording, battery and phone-placement effects.
- [ ] Finish, confirm Saved to Slorun, inspect goal/outcome/map/splits, terminate/relaunch and recheck.
- [ ] Exercise local save failure/retry and optional Health failure/retry; actual metrics remain authoritative.
- [ ] Check Dynamic Type, VoiceOver speech/focus, Reduce Motion, light/dark, external keyboard and compact/landscape.
- [ ] Repeat on minimum-supported iOS 17 hardware/runtime; current simulator uses iOS 27.1.

## File manifest / Git

Phase 7 created (7):

- `Slorun/Core/Running/RunGoal.swift`
- `Slorun/Core/Running/AutoPausePolicy.swift`
- `Slorun/Features/Run/Settings/RunPreferences.swift`
- `Slorun/Features/Run/Settings/RunningSettingsView.swift`
- `Slorun/Persistence/Models/RunSchemaV3.swift`
- `SlorunTests/RunExperience/RunExperienceTests.swift`
- `docs/PHASE7_VALIDATION.md`

Phase 7 modified (13):

- `Slorun/Core/Location/LocationService.swift` (opt-in stationary delivery only)
- `Slorun/App/AppRootView.swift`
- `Slorun/Features/Profile/ProfileView.swift`
- `Slorun/Features/Run/RunPreparationView.swift`
- `Slorun/Features/Run/RunSessionModel.swift`
- `Slorun/Features/Run/RunSessionSnapshot.swift`
- `Slorun/Features/Run/RunSessionView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Run/RunSummaryRow.swift`
- `Slorun/Persistence/Models/RunSchemaV2.swift` (migration plan/aliases moved; models unchanged)
- `Slorun/Persistence/RunStore.swift`
- `docs/ARCHITECTURE.md`

Working-tree status also includes the pre-existing uncommitted Phase 6 files. SHA-256
comparison against the start of this task confirms the Watch target/scheme, Shared,
WatchCompanion, Watch tests and Xcode project remain unchanged. RunTracker, LocationFilter,
Maps and Health files have no Phase 7 changes. LocationService changes only delivery policy. No commit or push.

## Known limits

Auto-pause/resume is conservative and may not trigger with insufficient/noisy/slow-moving
GPS evidence. Detection latency counts as active time; this is intentional. No guarantee of
perfect stop recognition, independent sensor fusion, in-progress crash recovery or durable
background milestone delivery. Haptic/VoiceOver behavior needs hardware validation. Goal
metadata does not retroactively appear on old runs. HealthKit's two existing deprecated APIs
remain as documented in Phase 5. Watch work stays frozen. Stop after Phase 7 for approval.


## Final simulator observations

The final opt-in delivery build was relaunched after the first simulated run had been
explicitly finished and confirmed Saved to Slorun. Home reopened that 1.61 km / 7:56 run
with its original 0.5 km goal and Goal reached, proving production-store V3 goal retention.
Auto-pause preference remained on after restart; the next per-run goal correctly returned
to the saved default Open rather than inventing a new default from the previous selection.

A second run used a continuous 0.01 m/s synthetic stream. With opt-in stationary delivery,
it displayed Auto-paused at 0:20 active time, distance 0.00 km and unavailable pace. After
switching to sustained 10 m/s movement it resumed automatically; the UI showed Running,
0.24 km and 0:46 active time. The map described 51 accepted points in two unconnected
segments, separating the pre-pause and post-resume route. This verifies native adapter
wiring in simulator, not physical-world motion classification.

Manual Pause then showed Paused (not Auto-paused) while the synthetic source kept moving.
The route retained 87 accepted points in two segments and Resume/Finish stayed available.
No automatic resume is allowed from a manual pause. All synthetic coordinates belong only
to simulator validation; no Health authorization/export was enabled and no production
sensor fallback/test hook was introduced.


The wider and compact simulator Map layouts retained readable route information and
accessible recording controls. After manual resume, a third segment began with a fresh
baseline. Explicit Pause → Finish → Finish Run saved the second activity locally:
0.65 km / 4:08 active time, Open run. View Details showed the same goal and metrics,
247 accepted points in three unconnected segments, and no completed kilometer splits.
The screen explicitly said Not added to Apple Health. The synthetic GPS fixture was
cleared after validation. The two synthetic local activities remain in the simulator;
auto-pause remains enabled there from this validation, while fresh-install default is off.
Full Dynamic Type, VoiceOver interaction, keyboard focus, dark appearance and physical
background/battery acceptance remain unchecked; accessible labels and compact/wide
layouts were inspected, not claimed as a complete accessibility certification.
