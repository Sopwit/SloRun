# Phase 6 — Native Apple Watch companion

## Baseline and environment

Started from clean commit `eb860a2` (Phase 5 Apple Health export), with 66 native tests.
No Flutter files. Reviewed the project configuration, app/session ownership and completion,
HealthKit adapter/export state, SwiftData V1/V2 models, running/location/map boundaries,
existing tests, entitlements, architecture and Phase 5 validation before editing.
Personal-Brain CLI was unavailable; used the explicitly supplied SlorunIOS workspace.
No subagents, runtime downloads, commit, push or Phase 7 work.

Xcode 27.1 / Swift 6; iOS 17 minimum unchanged. Installed SDKs include iOS 27.1,
watchOS 27.0 and watchOS Simulator 27.0. `simctl list runtimes` showed **iOS 27.1 only**.
The iPhone Duo iOS 27.1 simulator was available. There is **no installed watchOS runtime**
or paired Watch simulator; no Watch app was launched. SDK compilation does not require
installing that runtime. No large component was installed.

## Target, signing and privacy configuration

- Single SwiftUI application target `SlorunWatch`, minimum watchOS **10.0**, Swift 6,
  main-actor default isolation, approachable concurrency, device family 4.
- Bundle `slowrunnn.Slorun.watchkitapp`; companion `slowrunnn.Slorun`.
- Automatic signing uses the original iPhone team, `M2B2PJGA35`.
- Shared `SlorunWatch` scheme. Existing `Slorun` scheme builds its Watch dependency and
  embeds `SlorunWatch.app` under `Slorun.app/Watch`. Existing iOS test target retained.
- `WKApplication = true`; `WKRunsIndependentlyOfCompanionApp = true` permits Watch-owned
  recording offline. No legacy extension target or Watch-only product conversion.
- Watch entitlement: only `com.apple.developer.healthkit = true`.
- Watch Info.plist: `WKBackgroundModes = [workout-processing]`; no location, network,
  background-delivery, app-group or cloud entitlements added.
- NSHealthShareUsageDescription explains heart rate during Watch workouts.
  NSHealthUpdateUsageDescription explains Watch Health saves and pending iPhone history.
- iPhone entitlements, Phase 5 permission types and usage descriptions are unchanged.
- Built Watch Info.plist was inspected: deployment 10.0, companion ID, device family,
  WKApplication, background mode and usage descriptions are present. Embedded Watch
  app presence was verified in the Release iPhone product.
- Device builds used `CODE_SIGNING_ALLOWED=NO`; they do **not** establish provisioning,
  installation on hardware, App Store readiness or actual HealthKit access.

## Supported capability matrix

| Capability | iPhone-owned Free Run | Watch-owned, phone connected | Watch-owned, phone absent |
| --- | --- | --- | --- |
| Authoritative recorder | Existing RunTracker | Watch HKWorkoutSession/builder | Same Watch session |
| Start/pause/resume/finish | Existing iPhone UI | Watch UI | Watch UI |
| Duration | Existing monotonic engine | Live builder, including pause events | Same live builder |
| Heart rate | Unavailable; no automatic Watch bridge | Real HR if HealthKit supplies readings | Real HR if supplied |
| Distance/pace/GPS route | Existing accepted GPS semantics | Unavailable/deferred | Unavailable/deferred |
| Health save | Existing optional Phase 5 export | Watch builder only | Watch builder only |
| Slorun SwiftData history | Existing local-first save | Not imported; explicitly pending future ingestion | Not imported |
| iPhone presentation | Existing recording UI | Versioned mirrored last-reported values | Disconnected/unconfirmed; no predicted data |
| Remote iPhone workout control | No Watch session auto-start | Display/refresh only | Unavailable |
| Background/recovery | Existing iPhone behavior | Native Watch session/recovery APIs implemented, unvalidated | Same limitation |

Starting both devices manually creates separate logical UUIDs; there is no distributed
lock across offline devices. Both UIs explain choosing one recorder. The iPhone blocks a
new run when a known Watch workout is connecting, active or unconfirmed after disconnect,
and rechecks admission at GO. An already-running iPhone recording is not interrupted by
Watch callbacks and displays an independent-recording warning. No automatic mirroring
callback starts a second authoritative recording or exports a Watch workout from iPhone.

## Implementation and synchronization

WatchRuntime retains WatchWorkoutService + WatchWorkoutModel outside views. The service
uses HKHealthStore, running HKWorkoutConfiguration (`locationType = unknown`), primary
HKWorkoutSession, associated HKLiveWorkoutBuilder and HKLiveWorkoutDataSource. Only HR
collection remains enabled; default energy/distance/other types are disabled. Builder
session events provide pause/resume timing. UI refresh samples elapsedTime(at:), never
increments a timer as the source of elapsed duration. Ready, permission/unavailable,
countdown/cancel, starting, Active, Paused, finish confirmation, saving, Completed and
unconfirmed-result states use native SwiftUI. Lifecycle boundaries provide haptics.

Authorization occurs only from Enable/Review Health on Watch. Requested types:

| Health type | Read | Write |
| --- | --- | --- |
| Heart rate | Yes | No |
| Workouts | No | Yes |

Workout write readiness is checked, including immediately before session creation. Read
HR permission remains opaque. No HR grant is inferred from request completion. No energy,
distance, routes, cadence or unrelated types. A permission-review failure clears earlier
readiness. A real statistics update supplies mostRecentQuantity + its actual interval end;
missing, invalid, out-of-order, paused, >15-second-old or >2-second-future readings display
unavailable. No production fake values, fallback bpm, synthetic distance/pace or coordinates.

Shared/Workout defines protocol version 1, stable session UUID, watch owner, monotonic
revision, lifecycle, timestamps, reported elapsed, optional HR and saved Health UUID.
Commands carry idempotency UUID + expected revision + session + owner. Wrong, repeated,
stale or phase-invalid commands are ignored. Finish requires pause + confirmation; while
waiting for a native transition, another action is blocked. Saved completion requires a
Health UUID. The wire decoder validates values and limits packets to 16 KiB.

The iPhone registers workoutSessionMirroringStartHandler synchronously in App.init before
RunStorage initialization. No Health authorization or local recording starts there. The
Watch starts mirroring after native collection/metadata setup. iPhone requests current
state over HKWorkoutSession; RequestSnapshot is the only remote command. No WatchConnectivity
is used: there is no complementary durable history transfer in this phase to justify it.
No remote lifecycle controls or delivery queue are implied.

Repeated callbacks for the same native object are ignored. A reconnect attaches a new
native mirrored object, retires the old delegate and assigns a new connection token.
Old-object/token callbacks and duplicate/outdated revisions cannot overwrite it. The
Watch sender coalesces snapshots and scopes in-flight transport callbacks by generation.
Phone disconnection never ends the Watch primary. Manual Watch Reconnect retries mirroring
without starting another session. Acknowledgment after checking Watch can clear an
unconfirmed disconnected iPhone start block; it does not stop a Watch workout.

Native delegate methods are nonisolated, hop explicitly to MainActor and validate resource
identity. No unsafe Sendable, preconcurrency, assumeIsolated or diagnostic suppression.
Mirroring may be batched or unavailable; transport completion does not prove UI receipt.
The iPhone shows last-reported time and update timestamp; it expires HR and marks delayed
updates without extrapolating. End/save receipts can be missed when mirroring ends.

## Completion, persistence and duplicate prevention

Stop native activity → handle stopped once → end collection → finishWorkout once → actual
saved HKWorkout UUID → Watch Completed. The session then ends after a best-effort receipt
send. Health save failure is separate from connection failure. An uncertain failure is
never automatically re-finished; UI instructs the runner to check Apple Health first.

Metadata: `SlorunSessionID`, sync identifier `slorun.watch.<UUID>`, sync version 1. There
is no conversion to an iPhone RunSessionSnapshot, RunStore save or Phase 5 export. The
Phase 5 sync namespace, adapter, persisted export status and V1/V2 migrations are untouched.
“Saved to Apple Health” means a Watch save receipt; “Saved to Slorun” is never shown for it.

A last-receipt UserDefaults record stores identity/revision/start/elapsed/phase/workout UUID.
HR and its sample date are stripped before caching. It is not a workout-history database,
transactional log or import queue. OS persistence timing is best effort. The primary UUID
is cached before start and save intent before Health commit. Active-workout recovery uses
recoverActiveWorkoutSession and the same builder, reusing metadata/receipt identity.
Recovery never creates a replacement recording. Without an active session, an unfinished
receipt queries only the app's own Health workout by stable metadata; a found workout
confirms completion. Empty/error means unconfirmed, and does not trigger another save.
A previously saved receipt is historical acknowledgment, not a live Health deletion check.
Identity-loss and native recovery edge cases require hardware acceptance.

No Health/GPS logs, analytics, app backend, networking, cloud storage, Watch GPS collection,
Health import or schema changes were added. System Health sync/mirroring follows Apple and
the user's device settings.

## Automated validation

Final complete native suite: **94 tests in 12 suites passed**, 2.442 seconds execution.
All **66 Phase 5 tests** are preserved. **28 added tests** run on the iOS hosted test
runner, compiling the shared Watch model/contracts with a deterministic fake backend.
No new test requests actual authorization, starts a HealthKit workout or simulates sensors
in production. They cover:

- launch/recovery without prompts or recording; unavailable, declined and failed authorization;
- failed permission review clears old readiness (the new test caught and verified this fix);
- countdown, cancel, stable single start, guarded start failure;
- pause/resume/finish confirmation, saving vs actual saved completion;
- duplicate/delayed/wrong-owner/wrong-session/wrong-revision commands;
- HR initially unavailable, real update value/date, expiration, invalid/out-of-order/paused values;
- elapsed duration reads the backend despite repeated UI refresh or time jumps;
- disconnect/reconnect without replacing Watch authority;
- identity/revision recovery, pending-save confirmation without another finish;
- save failure stays unconfirmed and cannot double-finish;
- Watch completion does not insert/export an iPhone run;
- repeated mirror attachments, duplicate/delayed/wrong-session packets;
- replacement connection tokens reject old callbacks and accept fresh revision;
- disconnect-before-handshake needs acknowledgment; live connections cannot be cleared;
- completed receipt requires a Health UUID and cannot regress to Active;
- wire round trip, schema/owner/size validation, phone HR freshness;
- iPhone admission checked both before countdown and at final GO.

Native HKWorkoutSession/builder/delegate behavior, real paired transport and physical sensor
behavior are **not established** by these fakes. All original run/filter/split/save/SwiftData
migration/map/history/Home/Progress/Phase 5 export/retry tests still pass. Original engine,
location/filter, maps, store, schemas and Health adapter have no diff.

Build evidence:

| Configuration | iOS | watchOS |
| --- | --- | --- |
| Device SDK Debug | Passed | Passed, embedded target |
| Device SDK Release | Passed | Passed, embedded target |
| Simulator Debug | Build + 94 tests passed | Embedded Watch code compiled; no runtime launch |
| Simulator Release | Passed | Embedded Watch target compiled; no runtime launch |

Two existing Phase 5 iOS deprecation warnings remain: duration-based HKWorkout initializer
and HKHealthStore.addSamples(_:to:). The Watch implementation uses live builder APIs and
has no new compiler or Swift concurrency warnings. An early captured mutable test flag
warning was fixed using an actor-isolated test object. SDK async method-name compile
errors were corrected before final successful builds. Initial sandbox runtime enumeration
could not reach CoreSimulator; enumeration/validation succeeded with required service access.
Xcode's iOS 27.1 build-number parsing messages remain infrastructure diagnostics.

Logs:

- `/private/tmp/slorun-phase6-tests-final.log`
- `/private/tmp/slorun-phase6-device-Debug-final.log`
- `/private/tmp/slorun-phase6-device-Release-final.log`
- `/private/tmp/slorun-phase6-simulator-release.log`

## Visible iPhone validation and blocked Watch runtime validation

On iPhone Duo / iOS 27.1, normal launch showed empty Home without Health prompts. Run
retained its explicit location-permission gate, disabled Start and honest disconnected HR.
Run → Apple Watch Workout opened “No Watch workout connected” with the correct authority,
Health save, pending local-history, deferred distance/pace/routes and separate phone-mode
explanations. The companion view was visually readable in compact and expanded device
layouts; compact size was restored. Accessibility inspection exposed named native controls,
headings and unavailable labels. No actual location/Health permission was granted for
this validation; no workout or sensor value was injected into production.

Connecting/loading, active/paused, delayed, disconnected/error and completed Watch/phone
states are covered by deterministic state tests and native UI code inspection. They were
not all rendered from actual native sessions. Full Keyboard Access, VoiceOver speech,
largest Dynamic Type, dark mode and all Watch screen sizes remain acceptance items.
Watch runtime launch and all paired-device flows are blocked by the missing watchOS runtime;
real HR/wrist-down/background/battery behavior require physical hardware regardless.

## Physical Watch + iPhone acceptance checklist — NOT PERFORMED

Every item remains unchecked. Install only with correctly provisioned HealthKit profiles.

- [ ] Pair a watchOS 10+ Watch and iOS 17+ iPhone; install both Slorun apps and verify IDs/signing.
- [ ] Launch iPhone normally and by a Watch mirroring background launch; confirm early handler attachment.
- [ ] Open either app and Ready/Profile without unsolicited Health authorization.
- [ ] Enable Health explicitly on Watch. Inspect workout-write and HR-read only; no energy/distance/routes.
- [ ] Cancel/deny workout writes, review again, and verify Start readiness and honest error handling.
- [ ] Allow workouts while denying HR; verify elapsed workout can run with HR unavailable.
- [ ] Allow HR and wear the Watch; confirm actual builder readings appear with correct timestamps/bpm.
- [ ] Remove/loosen the Watch or otherwise lose readings; verify unavailable after 15 seconds and recovery.
- [ ] Start countdown, cancel, restart; verify exactly one workout session after the actual start.
- [ ] Check start haptic, minimal Active metrics, unavailable distance/pace and no route claim.
- [ ] Pause; verify frozen active time/HR unavailable. Repeated taps cannot issue extra transitions.
- [ ] Resume; verify pause time is excluded and fresh HR resumes; check haptics.
- [ ] Lower wrist and background Watch; verify real workout/sensor continuity and acceptable CPU behavior.
- [ ] Lock iPhone; verify Watch authority and saving do not depend on phone execution.
- [ ] Inspect iPhone mirrored state, honest last-reported time/HR and refresh handshake.
- [ ] Verify a known Watch workout blocks a fresh phone Start and final GO without resetting an existing phone run.
- [ ] Start iPhone Free Run separately; verify it never auto-starts Watch and never displays Watch HR as its own.
- [ ] Disconnect Bluetooth/phone reachability; verify Watch continues and phone shows delayed/unconfirmed state.
- [ ] Disconnect before first snapshot; verify iPhone acknowledgment is required to clear the start block.
- [ ] Reconnect/retry mirroring; verify new native callback attaches, same logical UUID survives and no new recording starts.
- [ ] Exercise delayed/repeated callbacks/commands where feasible; verify state does not regress or toggle twice.
- [ ] Open finish confirmation, cancel, then finish once; verify stop/collection end/actual Health save/haptic.
- [ ] Open Apple Health/Fitness; verify exactly one Watch workout, original time, pause-aware duration and real HR.
- [ ] Confirm no app-created energy/distance/speed/cadence samples or synthetic GPS route.
- [ ] Verify Watch distance/pace/route are explicitly unavailable; GPS parity is deferred, not an acceptance claim.
- [ ] Check Completed says Saved to Apple Health and not Saved to Slorun; iPhone history remains unchanged.
- [ ] Disconnect during finish; confirm Watch save remains independent and phone does not invent confirmation.
- [ ] Induce save/locked-database failure where practical; verify unconfirmed outcome, no automatic duplicate save.
- [ ] Terminate/relaunch Watch while active, paused and near commit; validate native recovery and stable identity/receipt.
- [ ] Verify no second phone export or historical bulk import occurs after Watch completion/relaunch.
- [ ] Confirm compact/large Watch layouts, Dynamic Type, VoiceOver, focus order and iPhone keyboard activation.
- [ ] Measure a meaningful outdoor workout's battery/CPU use, wrist-down behavior and reconnect cost.
- [ ] Repeat minimum-supported OS acceptance; SDK deployment settings alone do not validate iOS 17/watchOS 10 runtime behavior.

## File manifest and Git status

Created (12):

- `Shared/Workout/WorkoutContract.swift`
- `Shared/Workout/WatchWorkoutModel.swift`
- `SlorunWatch/SlorunWatchApp.swift`
- `SlorunWatch/WatchWorkoutService.swift`
- `SlorunWatch/WatchWorkoutView.swift`
- `SlorunWatch/Info.plist`
- `SlorunWatch/SlorunWatch.entitlements`
- `Slorun.xcodeproj/xcshareddata/xcschemes/SlorunWatch.xcscheme`
- `Slorun/WatchCompanion/WatchMirrorReceiver.swift`
- `Slorun/WatchCompanion/WatchCompanionView.swift`
- `SlorunTests/Watch/WatchWorkoutTests.swift`
- `docs/PHASE6_VALIDATION.md`

Modified (7): project.pbxproj; SlorunApp.swift; ProfileView.swift; RunPreparationView.swift;
RunSessionModel.swift (presentation admission closure only); RunSessionView.swift (warning
only); docs/ARCHITECTURE.md. No existing tests removed or changed. No schema/API/export
migration changes. All changes remain uncommitted; no push. `git diff --check` passes.

## Known limits and recommended Phase 7

Watch code compiles, but paired mirroring/native workout lifecycle and all Watch UI/sensor
behavior remain unvalidated without a runtime/device. Device signing/provisioning is not
validated. There is no Watch distance/pace/GPS parity, iPhone-started HR bridging, phone
lifecycle remote control, local-history ingestion, durable completion transfer, automatic
ambiguous-save retry, global offline exclusion, or live Health deletion monitoring. Only
the last redacted receipt is cached, so it is not a durable backlog of unimported workouts.

Recommended Phase 7: first perform physical Phase 5/6 acceptance and resolve failures,
then design a durable, idempotent Watch-owned local-history ingestion contract with explicit
source provenance and no second Health export. Evaluate Watch GPS parity separately against
accepted-point/pause/split specifications after hardware evidence. No Phase 7 work started.
