# Phase 4 validation

## Scope and environment

Native SwiftData local persistence; no dependencies, account, cloud, HealthKit or watch
integration. Xcode 27 / Swift 6 language mode / iOS 27 simulator; deployment remains
17. Personal-Brain CLI was unavailable. Work used the explicitly supplied Slorun
workspace after reading its architecture and checking the clean Phase 3 baseline
(commit 099183b). No commit or push performed.

## Automated verification

- Final Debug hosted test run: 50 tests in 9 suites passed, 0.875 seconds test execution.
- Release simulator build: succeeded.
- No compiler warnings or errors in final Debug/test or Release logs.
- git diff --check: passed.
- Runtime Core files unchanged and contain no SwiftData, SwiftUI or MapKit imports.
- No project settings, package/dependency, signing or deployment changes.

Logs: `/private/tmp/slorun-phase4-final-tests.log`,
`/private/tmp/slorun-phase4-debug-final.log` and `/private/tmp/slorun-phase4-release-final.log`. The first simulator test attempt timed out
before runner connection; a subsequent run and final rerun both passed all 50 tests.

16 new deterministic tests (11 store/codec, 1 save/retry workflow, 4 aggregation) cover
exact original dates/Double metrics/elevation, ordered split/route reconstruction,
semantic segments, stable IDs/newest-first/idempotent retry, cascade deletion across
fresh contexts, malformed/unsupported/missing detail payloads, invalid summaries,
unavailable sensors, sample exclusion, week/month/count/comparisons and DST.
The workflow injects a failing saver then retries into a real memory SwiftData store;
it proves failed completion remains available and cannot be dismissed as saved.
Native disk-full/save-failure UI has not been induced on a physical device.

The 10,000-point test round-trips binary encoding and native SwiftData, then rebuilds
both map segments losslessly. The 200-run test deliberately gives every detail a
corrupt payload: summary history and records still work without decoding those blobs.
These are integrity/scaling smoke tests, not measured device performance benchmarks.

## Simulator user flow

Completed on iPhone 18 Pro simulator with native `simctl location start` at 10 m/s,
1-second fixes (below the existing 12 m/s acceptance ceiling). No production fixture
injection or test hooks. Run started at 23:24:29 and finished at 23:28:03 on October 4,
2026, with a manual pause while the simulated device kept moving, then resume.

Before termination: explicit “Run saved on this iPhone”; History row 1.36 km / 2:16 /
1:41 min/km. Stored detail had 137 accepted points, two separate segments, start/finish
markers and one completed 1 km split at 1:41. Elevation was honestly unavailable for
these simulator fixes.

After `simctl terminate` and normal relaunch: Home showed the same real activity,
1.36 km and one run. History/detail showed the same distance/time/pace/start/end,
137 points, two segments and split. The fitted MapKit map visibly retained the gap
and distinct endpoints; no active tracker existed. Weekly and monthly Progress both
showed 1.36 km, one run and the real bar/daily data; longest-run and fastest-1K records
matched. Prior-period comparison remained unavailable with limited history.

Native Delete confirmation explained the permanent removal of run, splits and route.
Only this validation-created activity was deleted. History became empty and Progress
returned to zero with unavailable records. A second terminate/relaunch retained empty
History, zero Home totals and empty Progress. Location simulation was cleared.

Evidence captures are in `/private/tmp/slorun-phase4-reloaded-detail.txt`,
`/private/tmp/slorun-phase4-reloaded-map.png`, `/private/tmp/slorun-phase4-month.txt`
and `/private/tmp/slorun-phase4-dark-month.png`.

## UI/accessibility verification

Actual simulator light and dark views checked for Home, history/detail and Progress.
Largest accessibility Dynamic Type checked: history row values wrap without truncation;
detail metrics remain readable/scrollable; Progress replaces the chart with daily text.
Increased contrast checked; appearance, text size and contrast restored afterwards.
Accessibility inspection confirmed combined row/metric labels, named route endpoints,
segment/gap description, real split values, chart summary and unavailable sensor labels.
Loading/retry/error and disabled Done behavior are native controls and covered by code
inspection plus deterministic failure tests; disk-full/container-failure UI was not induced
in this simulator. VoiceOver speech and hardware keyboard focus remain device checks.
The first test runner startup timeout was infrastructure-only, followed by two successful
runs. No runtime crash was observed during save/load/restart/delete validation.

## Physical iPhone checks remaining

1. Check GPS outdoors, start and move with real GPS.
2. Pause while moving, resume, finish and confirm saved acknowledgement.
3. Inspect original distance, active duration, elevation quality, splits and separate map segments.
4. Terminate Slorun and reopen; inspect the same historical run and Home/Progress totals.
5. Optionally confirm deletion, relaunch and verify the run and totals are removed.
6. Check locked-screen/background recording and battery behavior, low-storage failure/retry,
   VoiceOver reading order/controls and external keyboard focus on hardware.

Physical device validation and iOS 17 runtime validation have not been performed.

## Evolution and deferred scope

V1 schema and payload versioning are documented in ARCHITECTURE.md. Future schema
changes require a new version/migration strategy and existing-disk-store migration tests.
No speculative migrations, in-progress recovery, training-plan storage, cloud/backend,
HealthKit, Watch, GPX, sharing, widgets, Live Activities or third-party database packages.
Fastest 5K remains deferred until a qualifying record definition is established.

## File manifest

Created (10):

- `Slorun/Features/History/RunHistoryView.swift`
- `Slorun/Features/Progress/RunStatistics.swift`
- `Slorun/Persistence/Models/RunSchemaV1.swift`
- `Slorun/Persistence/RunPayloadCodec.swift`
- `Slorun/Persistence/RunStorage.swift`
- `Slorun/Persistence/RunStore.swift`
- `SlorunTests/Persistence/RunSaveWorkflowTests.swift`
- `SlorunTests/Persistence/RunStoreTests.swift`
- `SlorunTests/Presentation/RunStatisticsTests.swift`
- `docs/PHASE4_VALIDATION.md`

Modified (13):

- `Slorun/App/AppRootView.swift`
- `Slorun/App/SlorunApp.swift`
- `Slorun/Features/Home/HomeView.swift`
- `Slorun/Features/Profile/ProfileView.swift`
- `Slorun/Features/Progress/ProgressView.swift`
- `Slorun/Features/Run/RunCompletionView.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Run/RunPreparationView.swift`
- `Slorun/Features/Run/RunSessionModel.swift`
- `Slorun/Features/Run/RunSessionSnapshot.swift`
- `Slorun/Features/Run/RunSessionView.swift`
- `Slorun/Features/Run/RunSummaryRow.swift`
- `docs/ARCHITECTURE.md`
