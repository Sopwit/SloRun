# Phase 5 — Apple Health export validation

## Scope and environment

Native Swift 6 / SwiftUI, iOS 17 minimum. Xcode 27.1 (27A9275), available iPhone Duo
simulator running iOS 27.1. Native source baseline was clean; no Flutter code exists.
Personal-Brain CLI was absent from PATH and usual local install paths. The supplied
workspace and repository architecture/Phase 4 validation were inspected before editing.
No commit or push. No Apple Watch or Android implementation.

## Integration and permissions

`Slorun.entitlements` contains only `com.apple.developer.healthkit = true`. Both app
configurations reference it, the HealthKit project capability is enabled, and the file
is excluded from resource copying. Existing location background mode is unchanged.
Info.plist adds Slorun-specific NSHealthShareUsageDescription (own-workout/route retry
reconciliation) and NSHealthUpdateUsageDescription (saved runs, distance, GPS routes).

An explicit Profile → Apple Health → Connect/Review action requests:

| Type | Write | Read | Current purpose |
| --- | --- | --- | --- |
| Workouts | Yes | Yes | Running workout and own-workout retry reconciliation |
| Workout routes | Yes | Yes | Attach accepted GPS segments and reconcile partial writes |
| Walking + running distance | Yes | No | Truthful aggregate distance associated with the workout |

No heart rate, energy, cadence, speed or unrelated permission. Request completion is
not reported as read access granted. Write denial and unavailable devices are separate
states. Profile/launch never requests authorization. Health settings explains how to
change permissions in Health; no private URL scheme. Connecting never exports history.

See ARCHITECTURE.md for dependency direction, V2 migration, primitive states, local-first
save acknowledgment, per-segment retry strategy, privacy, Android counterpart and exact
API tradeoffs. Apple references checked during implementation:

- [Authorization semantics](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data)
- [Route permissions and builder](https://developer.apple.com/documentation/healthkit/creating-a-workout-route)
- [Stable sync metadata](https://developer.apple.com/documentation/healthkit/hkmetadatakeysyncidentifier)
- [Workout builder duration](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder/elapsedtime(at:))

## Automated tests

Initial complete run: **63 tests in 10 suites passed**, 1.921 seconds execution.
All original 50 tests are preserved. Sixteen added deterministic tests use a protocol
substitute, memory stores and temporary on-disk stores, without real authorization:

1. unavailable Health leaves local save intact and never requests access;
2. not configured causes no export or prompt;
3. connection does not bulk export history, manual export works;
4. authorization failure does not enable automatic export;
5. declined writes are not reported as granted;
6. local save and pending checkpoint precede export; exact dates/duration/distance and ordered segments;
7. workout failure → retry → already-exported no-op;
8. ambiguous workout result reconciles the same UUID;
9. partial/ambiguous route result → retry keeps one workout and one copy per segment;
10. empty route creates no invented points;
11. actual RunTracker rejected and paused fixes do not reach export;
12. pending/failed/exported state and workout identity survive disk close/reopen;
13. controller recreation after partial failure retries using the same workout;
14. Health becomes unavailable after configuration without losing a newly saved run;
15. actual adapter-created HKWorkout preserves exact dates/duration/distance, running/outdoor type and stable metadata without creating an HKHealthStore;
16. real V1 database migrates to V2 without changing accepted route/splits/metrics or exporting history.

Tests verify the abstraction's reconciliation contract. They do not prove platform-level
HealthKit duplicate behavior, permission UI, route rendering or Fitness presentation.
Those require the physical checklist. A restart during export is represented by durable
pending status and requires manual retry; launch does not automatically write anything.

## Build and diagnostic notes

Initial sandboxed build could not run Swift macro plugins or reach CoreSimulator. The
build/test commands were rerun with required service access. Early compile errors were
fixed before the successful suite. Initial unsigned simulator hosting logged a missing
HealthKit entitlement when availability was eagerly checked; HealthKit initialization is
now lazy, and availability is checked only in Health settings/export. Final verification
uses normal simulator signing to include the entitlement.

Two deliberate source deprecation diagnostics remain (no suppression):

- duration-based HKWorkout initializer;
- HKHealthStore.addSamples(_:to:).

Both were deprecated in iOS 17 in favor of HKWorkoutBuilder. The existing engine records
exact monotonic active time but not wall-date pause/resume events. The initializer preserves
that source of truth, including existing V1 runs, without fabricated pause events. A future
builder conversion needs a real event log plus a legacy/clock-change strategy. No working
running algorithms were changed for this integration.

Release simulator build succeeded. Final Debug build/test: **66 tests in 10 suites passed**, 2.829 seconds test execution.
Final Release simulator build: **BUILD SUCCEEDED**. Visible simulator scope is recorded below. Runtime toolchain messages about iOS 27.1 build-number
parsing, launch measurements and duplicate system accessibility classes are simulator/Xcode
diagnostics, not suppressed app compiler warnings.

## Physical iPhone acceptance — NOT PERFORMED

Every item below remains unchecked; simulator/test success does not establish device acceptance.

1. Install a development-signed Slorun with a HealthKit-enabled provisioning profile.
2. Launch; verify no Health prompt. Open Profile; verify no Health prompt.
3. Open Apple Health settings and explicitly select Connect Apple Health.
4. Inspect workout, workout-route and distance write types plus workout/route read types.
5. Confirm heart rate and energy are absent. Exercise cancel/deny and review the honest state.
6. Allow intended write types; perform a real outdoor run with accepted GPS fixes.
7. Pause while moving; ensure local distance/route stop accumulating.
8. Resume and continue running; verify a new route segment.
9. Finish and confirm “Saved to Slorun” independently of Health export.
10. Wait for actual export and confirm “Added to Apple Health” only on full success.
11. Open Apple Health/Fitness and locate the Slorun running workout.
12. Verify original date, start time and end time.
13. Verify active duration (excluding pauses) and exact recorded distance within display rounding.
14. Confirm no fabricated energy, heart rate, cadence or speed samples.
15. Inspect GPS route and all segment timestamps; confirm pauses/outages do not draw connecting lines.
16. Specifically verify Apple Health/Fitness renders all separate route objects as intended.
17. Return to Slorun; inspect the subtle Run Detail export state.
18. Terminate Slorun, relaunch, and verify the exported status remains.
19. Export one older run intentionally; verify connecting alone did not export older history.
20. Deny/revoke writes, finish another run and verify local save plus separate Health failure.
21. Terminate/relaunch; verify failed status and Retry remain available.
22. Restore permissions; retry and verify exactly one matching workout.
23. Where practical interrupt route save/device lock; retry unfinished segments and count workouts/routes.
24. Exercise termination after workout save but before local checkpoint; verify stable-identity reconciliation.
25. Check pending state after interrupted export; verify no automatic historical writes on relaunch.
26. Check VoiceOver, keyboard focus/activation, largest Dynamic Type, light/dark and compact layouts.
27. Repeat on supported iOS 17 hardware/runtime and confirm signed entitlement and usage descriptions.

## Known limits and next step

Physical HealthKit/Fitness acceptance, multiple-route display, minimum-iOS runtime behavior,
locked-device Health database failure, real background GPS and on-device duplicate reconciliation
remain unverified. Test doubles validate orchestration, not Apple's implementation. Deleting a
Slorun run leaves its Health copy; manual Health deletion is not monitored, and exported status
is an export receipt rather than a live sync indicator. Reinstall/restore across changed source
identity is not covered. No automatic retry queue or import. Proceed next with physical-device
Phase 5 acceptance and resolve any findings; do not proceed to Apple Watch without approval.


## Final simulator and regression scope

The normal signed Debug host includes `com.apple.developer.healthkit = true` in Xcode's
`Slorun.app-Simulated.xcent` embedded simulator entitlement section (simulator entitlements
are separate from the ordinary codesign entitlement dictionary). No production permission
or Health data access was granted during UI inspection.

Visible flow: launched Slorun → empty Home (zero runs) → Profile → Apple Health settings
→ Not configured → explicit Connect → native Health Access sheet. Neither launch nor
Profile displayed an authorization prompt. Settings explained future-run export, manual
existing-run export, absent heart rate/calories, and permission management. Its native
scroll layout was readable on the simulator's compact iPhone screen. The request loading
indicator was visible before the system sheet appeared. The sheet displayed the Slorun
read-usage description and “Select All 5 Topics”; complete permission toggles and write
results were not exercised. Device Hub did not expose the sheet's accessibility tree or
respond to attempted sheet scrolling. The app was restarted without granting access.

Empty-state and settings navigation are visually checked. Export errors, partial results,
unavailable/configuration failures and persisted statuses are deterministically tested;
their entire rendered UI is not screenshot-tested. External keyboard focus, VoiceOver
speech, largest Dynamic Type, dark mode and further responsive widths remain explicit
acceptance checks. No full GPS run or real Health export was performed in this Phase 5
simulator session. Existing running/map/save/history/Home/Progress behavior is covered by
all 50 preserved native tests; the detailed Phase 4 manual evidence remains historical,
not a newly repeated Phase 5 physical or simulator run.

`git diff --check` passes. Core/Running, Core/Location and Maps have no changes. No lint
or standalone typecheck script exists; Debug/test and Release builds perform Swift 6
type checking. There are no added concurrency diagnostics. The two explicit HealthKit
deprecation warnings above remain. Final logs are at:

- `/private/tmp/slorun-phase5-tests-final.log`
- `/private/tmp/slorun-phase5-release-final.log`

## File manifest and Git

Created (7):

- `Slorun/Health/HealthExport.swift`
- `Slorun/Health/HealthKitAdapter.swift`
- `Slorun/Health/HealthSettingsView.swift`
- `Slorun/Persistence/Models/RunSchemaV2.swift`
- `Slorun/Slorun.entitlements`
- `SlorunTests/Health/HealthExportTests.swift`
- `docs/PHASE5_VALIDATION.md`

Modified (11):

- `Slorun.xcodeproj/project.pbxproj`
- `Slorun/Features/History/RunHistoryView.swift`
- `Slorun/Features/Profile/ProfileView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Run/RunSessionModel.swift`
- `Slorun/Features/Run/RunSessionSnapshot.swift`
- `Slorun/Info.plist`
- `Slorun/Persistence/Models/RunSchemaV1.swift` (aliases moved; V1 model definitions unchanged)
- `Slorun/Persistence/RunStore.swift`
- `docs/ARCHITECTURE.md`

Working tree intentionally contains these uncommitted changes. No commit or push.
