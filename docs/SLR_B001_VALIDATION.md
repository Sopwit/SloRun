# SLR-B-001 — Advanced Running Experience & Weather Intelligence

## Baseline and scope

Brain was unavailable in the shell (`brain projects brief SloRunIOS --json`, exit 127). Inspection proceeded in the supplied workspace. The initial status showed SLR-A-001 work in progress on `main`. The existing SLR-A-001 commit `0c0ac5d` appeared in HEAD during inspection, before SLR-B-001 edits. Its file set matched the initial status, including the validation report. The working tree was clean by the time the baseline diff was captured. SLR-B-001 changes are uncommitted.

The baseline already had an iOS 17 SwiftUI five-tab shell, a Swift 6 Core Location engine, a single run goal model, plan-to-run navigation, countdown, pause and resume, kilometer notifications, local save and retry, checkpoint recovery, SwiftData V1–V4, and Apple Health export. It had 176 Swift Testing declarations. This package extends those paths. Platform features and the Apple Health adapter are outside this change.

## Run flow and configuration

- **Free Run** records open-ended activity. **Distance Goal** and **Duration Goal** use existing `RunGoal` targets. **Planned Workout** uses the scheduled workout’s duration goal and immutable workout context.
- Preparation combines goal or workout context, GPS state, auto-pause and kilometer alert settings, and explicit Start availability. A planned workout must still be unlinked and eligible under the active plan. Switching to Free Run clears the planned selection and selects the open goal.
- The model accepts options only in preparation. Start and GO recheck GPS, Watch admission, and recovery. Countdown and switching create no new record. Goal achievement leaves recording active. Finish confirmation and idempotent local save retain the existing behavior.
- A planned run keeps the selected duration goal in history. Its workout association uses the existing explicit post-save confirmation and V4 training relationship. An unconfirmed association is absent from history. The originally selected workout context and exact pause totals are in memory through the immediate completion screen. A recovered checkpoint retains its original goal under the existing format.
- Distance preparation estimates use the median active pace of the three most recent eligible saved runs among the last 30 records. Eligibility is within 60 days, at least 1 km, between 67% and 150% of the proposed distance, and between 120 and 1,200 seconds per kilometer. Estimates use recorded pace across different routes and efforts and can change with conditions.

## Live and post-run metrics

| Metric | Meaning and source |
| --- | --- |
| Active time | Monotonic time while the recorder is unpaused. It includes stillness and GPS gaps while the run is active. |
| Total time | Monotonic time from GO to the present or confirmed finish, including pauses. |
| Paused time | Monotonic total minus active time. |
| Recorded clock span | Difference of saved start and finish timestamps, when consistent with active time. Clock changes can affect it and precise paused time is unavailable after reload. |
| Distance and current pace | Existing accepted GPS distance and rolling current pace. A missing, poor, rejected, or stale fix gets an explicit status. |
| Average pace | Active seconds divided by recorded kilometers. |
| Goal progress | Recorded meters or active seconds divided by the target. Remaining is floored at zero. Visible percentage floors before the target; reaching or exceeding it shows Goal reached. |
| Live estimate | For an incomplete target, active recording with current usable GPS and at least four accepted pace samples spanning 15 seconds and 50 meters. Each half spans at least five seconds and must yield 120–1,200 sec/km. The slower half may be at most 1.5× the faster half. Distance uses remaining meters times recent pace. Duration uses remaining active seconds. The estimated clock finish assumes continued running, with estimates beyond 12 hours suppressed. |
| Kilometer splits | Tracker split count and next kilometer are available in the live disclosure. Completion and detail identify the fastest and slowest valid completed kilometer splits, retaining fractional timing for comparisons. Invalid pace and unreadable split data have explicit paths. |
| Elevation and route | Live GPS elevation labels partial and unavailable values. Detail uses existing GPS quality flags, route availability, and segment breaks. |

The live screen preserves the primary pace, distance, and time hierarchy. Secondary timing, split, and elevation values sit in a disclosure. Existing kilometer feedback remains intact. Auto-resume displays a short transition notice, and it and goal completion can each trigger a VoiceOver announcement on the state transition. Save success/failure, retry, and pending recovery keep the existing UI and storage workflow.

## Weather service and activation

`RunWeatherProvider` is injected at app composition. `NativeWeatherProvider` requests current conditions and a bounded hourly forecast with WeatherKit, normalizes optional values, and supplies official Apple Weather attribution marks and a legal link. It exposes current and apparent temperature, condition, wind speed and direction, humidity, UV, conditions timestamp, and precipitation probability with its forecast-hour timestamp when supplied. Temperature uses locale weather conventions and wind follows the running distance unit. The native detail sheet shows available data and explicit unavailability for missing measurements.

The WeatherKit SDK integration compiles at the existing minimum of iOS 17. The project uses iPhone App ID `slowrunnn.Slorun`. Its entitlement currently declares HealthKit. WeatherKit capability and account-side provisioning could not be validated here. The owner activation sequence is:

1. Enable WeatherKit in both **App Services** and **Capabilities** for the registered iPhone App ID in Apple Developer.
2. Add the WeatherKit capability to the iPhone target in Xcode and obtain a provisioning profile containing `com.apple.developer.weatherkit`. Check a signed iPhone build contains that entitlement.
3. Set the Boolean `SlorunWeatherKitEnabled` to `true` in the iPhone app’s merged Info.plist. The app flag gates provider composition and does not grant authorization.
4. Verify signed Apple Weather data, mark variants, and the legal attribution link on a device.

[Apple Developer account setup](https://developer.apple.com/help/account/services/weatherkit/) · [WeatherKit entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.weatherkit) · [Apple Weather attribution](https://developer.apple.com/weatherkit/)

## Weather privacy, offline use and lifetime

The new `run.showWeather.v1` preference defaults to off. Running Settings describes the location transfer before opt-in. A request requires an explicit Check Weather or Refresh Weather action, an existing authorized, fresh preparation GPS fix, and an enabled provider. The adapter receives only coordinates already rounded to hundredths of a degree. Home opens Run for a first check and labels cached results with “last checked area.” Neither view requests an extra permission. The app sends no route, raw coordinate, or diagnostic log containing a coordinate through the weather feature.

The coordinator admits a single in-flight request, reuses a fresh same-area response, and applies a one-minute cooldown after attempted requests. A response is fresh for at most ten minutes after retrieval and only while its conditions timestamp is recent and its provider expiration has not passed. A forecast hour also expires at its end. Reused, cached, and stale results are labeled, alongside explicit loading, offline, location or service authorization, unavailable, and general failure states. Known URL connectivity failures map to Offline. Unclassified service failures use the generic error state. Missing attribution prevents displaying a report.

One report and its attribution are kept in memory for at most 20 minutes. Expiration and cooldown update presentation without polling the network. Opting out or losing location authorization clears cached data. Leaving preparation, backgrounding, and starting a run cancel view-owned request work, and canceled or invalidated responses cannot publish. The iPhone app uses no fallback weather provider, disk cache, new background mode, or weather request during active recording. The local run starts and saves independently of weather status. [Apple Developer Program License Agreement, Attachment 8](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)

## Persistence, concurrency and interfaces

- SwiftData V1–V4 and the checkpoint payload retain their existing schema and migration chain. History goals and associations use existing fields. Weather data, coordinates, exact paused time, and split rankings add no database fields.
- The app root shares the existing location adapter with preparation and passes authorization to Home. MainActor owns SwiftUI state, the weather coordinator, and the provider boundary. Native API calls use structured async work and task cancellation. Deterministic metrics and weather normalization accept plain values. The existing engine timing and refresh ownership are preserved.
- The design uses existing cards, section headings, semantic colors, navigation and run controls. Source review covered loading, empty, error, native focus semantics and adaptive layouts. Runtime visual and keyboard checks are deferred.

## Build and test validation

Xcode 27.3 (27C47), iOS and iOS Simulator SDKs 27.3. The final commands were run in the workspace with signing disabled:

```sh
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-b001-debug-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-b001-release-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-b001-debug-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build-for-testing
xcodebuild -project Slorun.xcodeproj -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/slorun-b001-device-sdk -jobs 4 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
xcrun simctl list runtimes
xcrun devicectl list devices
git diff --check
git diff --exit-code 0c0ac5d -- Slorun.xcodeproj Slorun/Persistence Slorun/Health Slorun/Slorun.entitlements Slorun/Info.plist Slorun/Core/Location SlorunWatch Shared .github
git diff --exit-code 0c0ac5d -- SlorunTests
rg -o '@Test\b' SlorunTests | wc -l
```

| Check | Exit | Classification | Evidence |
| --- | ---: | --- | --- |
| Debug, generic simulator SDK | 0 | PASS | `/tmp/slorun-b001-final-debug.log` |
| Release, generic simulator SDK | 0 | PASS | `/tmp/slorun-b001-final-release.log` |
| Debug build-for-testing, generic simulator SDK | 0 | PASS | `/tmp/slorun-b001-final-tests.log` |
| Debug, generic physical-device SDK, signing disabled | 0 | PASS | `/tmp/slorun-b001-final-device.log` |
| Swift 6 with complete strict concurrency | 0 | PASS | All four builds used `SWIFT_STRICT_CONCURRENCY=complete`. No concurrency warnings. |
| Whitespace and static regression checks | 0 | PASS | Git checks passed, new files were checked for whitespace, and the guarded source and test files match `0c0ac5d`. |
| Runtime and device inventory | 0 each | DEFERRED | CoreSimulator listed no runtimes. CoreDevice listed no connected devices. |
| Runtime test discovery and execution | — | DEFERRED | 192 declarations counted in source, including the original 176 unchanged and 16 added. One hosted test target, `SlorunTests`, compiled and produced an `.xctestrun` manifest. Zero tests executed. Runtime-discovered, passed, failed and skipped counts are unavailable. |
| Standalone lint and typecheck jobs | — | NOT APPLICABLE | Xcode provides type checking for this project. |

Final compiler diagnostics include zero errors and zero new warnings. The only distinct warnings in the build matrix were the two existing iOS 17 HealthKit deprecations at `HealthKitAdapter.swift:43` and `:78`. The full build before the last incremental pass emitted those warnings in Debug and the device configuration as well.

Initial sandboxed SDK build exited 65 when the sandbox blocked Xcode’s macro plugin server. Unrestricted SDK builds used the installed SDKs. Standalone lint and typecheck targets are not configured. Xcode performed Swift 6 type checking. Hosted CI, simulator/device UI, and actual Apple Weather responses are deferred.

## Cumulative physical-device backlog

The prior matrices remain the baseline for iPhone 13 validation. Carry forward [SLR-F-001 §§14–16](SLR_F001_VALIDATION.md) for hosted tests, local data migration, GPS, screen lock, recovery, HealthKit and performance. Carry forward the [SLR-A-001 iPhone 13 acceptance checklist](SLR_A001_VALIDATION.md#iphone-13-acceptance-checklist) for the product-wide UI and accessibility flows. Use the current suite count in place of the older counts. Add these SLR-B-001 checks:

- [ ] Cold launch without any WeatherKit capability. Check that preparation and save work in airplane mode. Verify there is no location prompt before the existing Enable Location action.
- [ ] Switch across open, distance, duration, and planned workouts. Cancel countdown, change modes, start again, and save once. Inspect metadata before and after linking and reopening an associated workout. Verify the recovery and Watch start gates.
- [ ] Record a steady run, then vary pace, lose GPS, pause manually and automatically, resume, and cross or exceed a target. Check forecast-style ETA labels and suppression, active/total/paused time, transition announcements, and unchanged save/Health export. Compare current completion and reopened detail timing labels.
- [ ] On an owner-provisioned build, turn weather on, check GPS then weather, navigate between Home and Run, and inspect current, cached, stale, loading, network loss, authorization, unavailable and error states. Retry, background mid-request, toggle off, revoke location, and begin a run while a request is active. Inspect network activity for rounded, deduplicated requests and no active-run refresh.
- [ ] Inspect both Apple Weather marks, the legal attribution link, locale temperature and running-unit wind displays. Verify sheet focus and dismissal, large Dynamic Type, narrow and wide layouts, VoiceOver, full keyboard access, and Switch Control. Include the oldest supported OS available.
- [ ] Execute the hosted `SlorunTests` bundle and record runtime-discovered, executed, passed, failed and skipped totals. Repeat the existing locked-screen GPS, save/retry, V1–V4 upgrade, and Health export checks under real device conditions.

## Changed files

- App and Home composition — `Slorun/App/AppRootView.swift`, `Slorun/Features/Home/HomeView.swift`
- Domain and planning — `Slorun/Core/Running/RunGoal.swift`, `Slorun/Core/Running/RunTracker.swift`, `Slorun/Core/Running/RunInsights.swift`, `Slorun/Features/Plan/TrainingNavigation.swift`, `Slorun/Features/Progress/RunStatistics.swift`
- Run presentation and settings — `Slorun/Features/Run/RunPreparationView.swift`, `RunSessionModel.swift`, `RunSessionSnapshot.swift`, `RunSessionView.swift`, `RunCompletionView.swift`, `RunDetailView.swift`, `RunInsightViews.swift`, `Settings/RunPreferences.swift`, `Settings/RunningSettingsView.swift`
- Weather — `Slorun/Core/Weather/RunWeather.swift`, `Slorun/Core/Weather/NativeWeatherProvider.swift`, `Slorun/Features/Weather/RunWeatherCard.swift`
- Tests — `SlorunTests/RunExperience/AdvancedRunTests.swift`, `SlorunTests/Weather/RunWeatherTests.swift`
- Documentation — `docs/ARCHITECTURE.md`, `docs/SLR_B001_VALIDATION.md`

## Acceptance and verdict

| Acceptance criterion | Classification |
| --- | --- |
| Existing running functionality and data contracts preserved in source and builds | PASS |
| New modes, metrics, estimates and optional weather integrated in the native SwiftUI architecture | PASS |
| Weather failure independent of run admission, recording and persistence | PASS by source and compilation |
| Offline recording and recovery on physical hardware | DEFERRED |
| Accurate metric definitions, optional weather values, and production data provenance | PASS by source |
| Existing accessibility and design patterns at the source level | PASS |
| Runtime navigation, focus, responsive behavior, Dynamic Type, and outdoor flows | DEFERRED |
| Existing test assertions preserved and 16 regression declarations added | PASS |
| Debug, Release, simulator test build, and signing-disabled generic device build | PASS |
| Minimum iOS 17 and Swift 6 compatibility at compile time | PASS |
| Signed WeatherKit provisioning, service responses, and attribution on an actual device | DEFERRED |
| Hardware and simulator installation required for implementation | NOT APPLICABLE |

**SLR-B-001 IMPLEMENTATION COMPLETE — RUNTIME AND PHYSICAL DEVICE VALIDATION DEFERRED.**
