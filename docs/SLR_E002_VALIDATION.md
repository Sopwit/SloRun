# SLR-E-002 validation

## 1. Executive summary

**PASS — implementation and unsigned compilation.** The package adds native onboarding, local personalization, weekly goals, exports and share cards, and backup, review, merge and deletion workflows. Runtime, on-disk migration and signed hardware validation are **DEFERRED**.

## 2. Verified initial state

The supplied workspace resolved to the SloRun iOS project at commit `7ff05c5`. The tracked workspace already had 13 modified source files. Untracked work included onboarding, weekly goals, data management and a V6 schema draft. The prior inventory had 253 Swift Testing declarations. No localization catalogs were present. `command -v brain && brain projects brief SloRunIOS --json` exited 1 because the Brain executable was unavailable. The implementation used the supplied workspace and the existing architecture and cumulative validation reports. No commit, push, signing edit, provisioning change, production storage operation or Simulator runtime installation was performed.

## 3. Onboarding experience

**PASS — implementation.** Three steps cover purpose and local data, optional distance units, appearance and voice feedback, and outdoor location and optional platform integrations. Completion or Skip enters the app. Permission prompts remain in the existing feature-specific flows.

## 4. Upgrade compatibility

**PASS — implementation.** A versioned local onboarding record preserves completed, skipped, upgraded and in-progress states. Legacy preference keys, saved data, data issues or a recovery checkpoint qualify as established use. Recovery keeps its normal UI. An active session delays onboarding eligibility. Deep links queued during first run use the existing guarded router after completion. Profile can reopen the guide. The guide preserves existing selections unless explicitly changed.

## 5. Profile and personalization

**PASS — implementation.** Display name and downsampled local photo remain optional. Existing formats and recovery are retained. Import validates JPEG dimensions and re-encodes a selected backup photo before saving it. Units change display formatting. The app language row opens iOS settings.

## 6. Appearance

**PASS — implementation.** Follow System, Light and Dark persist in `app.appearance.v1`. Follow System is the default for earlier installs. The override applies at the app presentation root and respects semantic colors. Widgets, ActivityKit and system-controlled surfaces retain system appearance.

## 7. Localization

**PASS — native English and Turkish resources and compilation. DEFERRED — remaining translations and runtime language QA.** UI strings cover onboarding, tabs and primary controls across Home, Plan, Run, Completion, Detail, Workout Builder, Progress, Profile and Settings. Catalogs also cover privacy and export flows, common errors, voice cues, widget copy, local notification content, all eight intent titles and descriptions, eight shortcut phrases and three permission descriptions. Five app and four widget plural keys compile in Turkish and English. The Turkish catalogs cover 604 of 1,402 extracted app text keys and all 61 extracted widget text keys in the Debug SDK build. The denominator includes legacy presentation, platform and preview copy. Detailed analytics, training guidance, recovery and error copy, some dynamically constructed labels and diagnostic detail can still fall back to English. A widget can reuse the workout title from an existing snapshot until the host refreshes it. Persistence identifiers and user-entered text keep their existing representation.

## 8. Personal running goals

**PASS — implementation.** An explicit save sets optional weekly distance, active time or count targets. Blank fields clear their targets. Progress uses current-calendar-week `RunStatistics`, excludes sample and future activity, and displays only for opted-in targets. Targets remain fixed when display units change. They are independent of per-run goals and schedules.

## 9. Export architecture

**PASS — implementation.** Profile → Data & Privacy offers all history, local calendar date ranges, and training plans and custom definitions. Stored Run Details offers single-run files. JSON covers all scopes. CSV covers activity scopes. GPX covers one saved run. Date ranges include both selected days using a half-open interval in the current calendar. A generated file opens the iOS share sheet only after the user requests it.

## 10. JSON and CSV contracts

**PASS — implementation.** JSON uses UTF-8 with `formatIdentifier = com.slorun.activity-export`, `exportFormatVersion = 1`, and `persistenceSchemaVersion = 6`. The root contains generation date, scope and selected data blocks. Each record uses the saved UUID, UTC ISO 8601 timestamps with fractional seconds, meters, active seconds, seconds per kilometer, and available splits, goal, workout result and quality fields. Elapsed time is exact when monotonic totals are available, derived from a valid clock span otherwise. Missing optional values and a valid zero are distinct. Route coordinates and profile display name require explicit opt-in. Photos and HealthKit receipts are outside the activity export contract.

CSV v1 uses the fixed `ActivityExportService.csvHeaderColumns` order, UTF-8, comma separation, CRLF, UTC timestamps and decimal points independent of app locale. It includes UUID, start/end, distance and elevation in meters, active/elapsed/paused seconds, pace in seconds per kilometer, goal type/target/unit/outcome, structured workout name/status, optional plan title and workout kind, timing and elevation quality and available detail counts. Output precision is 2 decimal places for distance, pace, elevation and goal targets, and 3 for durations. Unavailable columns are blank. Double quotes, separators and line breaks are escaped. Formula-triggering user text is prefixed with an apostrophe, including when a trigger follows leading whitespace.

## 11. GPX

**PASS — implementation.** A GPX 1.1 track retains recorded sequence, coordinate values to 15 decimal places, available fractional UTC timestamps and valid recorded altitude. Each consecutive route segment is a separate `trkseg`. Point rejection breaks continuity. GPX requires explicit GPS inclusion and a location warning. Routes with no readable points produce an unavailable state.

## 12. Activity sharing

**PASS — implementation.** Run Details offers a native SloRun summary preview and iOS share sheet. Date, distance, active time, average pace, and available goal and workout details are included. Profile identity and precise coordinates are omitted. An optional normalized outline requires selection and carries a recognizable-location warning.

## 13. Backup format

**PASS — implementation.** The `.slorunbackup` file is a single unencrypted UTF-8 JSON document. The root includes `formatIdentifier = com.slorun.local-backup`, `formatVersion = 1`, `persistenceSchemaVersion = 6`, `isEncrypted = false`, creation date, optional app version and a count manifest. `Date` values in this archive are numeric seconds since 2001-01-01T00:00:00Z and retain fractional precision. Records include readable saved runs and details, scheduled workouts and completion links, training plans and custom definitions. Preferences and profile are separate opt-in sections. The flow warns before creating the routes-bearing backup. Credentials, HealthKit receipts and permission state, system files, caches, snapshots and recovery checkpoints are excluded. A partial backup requires a second share decision when unreadable or unsupported records were skipped.

## 14. Restore validation

**PASS — implementation.** Import reads at most 50 MiB plus one byte. The preview flow checks format and version, manifest, size and record limits, duplicate primary IDs, finite and valid measurements, Gregorian date bounds on activity dates, workout generation and payload invariants, route/split bounds and relationships. It rejects malformed or future-format input before writes. There are no embedded paths or external file references. Review displays backup date, counts, identical records, conflicting records and relationship warnings. Invalid backups are shown as errors before opening review.

## 15. Conflict management and atomicity

**PASS — implementation. DEFERRED — runtime rollback evidence.** Same-ID identical payloads are skipped. Same-ID conflicts retain the local record when the user acknowledges the merge. An incoming plan whose scheduled-workout identity is occupied is skipped. Newly inserted scheduled workouts can link to compatible existing or incoming records. Missing, conflicting or already-claimed targets are left unlinked and disclosed. An incoming active plan becomes paused when an active local plan already exists. One autosave-disabled SwiftData save covers all database records; on failure the context rolls back. Optional profile and preference writes are independent of the database transaction because they use separate stores. A profile failure after a successful database merge is reported. Apply the reviewed backup again only after rechecking changes to local data.

## 16. Data consistency

**PASS — implementation.** The main-context stores refresh and advance their shared revision after merge and bulk deletion. Analytics cache work and stale destinations are pruned. Recommendations read the revised history and training state. Widget snapshots refresh, reminder reconciliation runs and deleted training identifiers have pending and delivered reminders removed. Restore does not automatically export to Apple Health.

## 17. Privacy control center

**PASS — implementation.** Profile → Data & Privacy collects stored data categories, exports, backups, scoped deletion, profile editing and relevant settings links. It explains route sensitivity, unencrypted backups, GPS access, system services and optional Apple Weather. It points to the existing Apple Health and platform settings for widget privacy, Lock Screen redaction and notifications.

## 18. Data deletion

**PASS — implementation. DEFERRED — runtime execution.** Confirmed scopes include single saved runs, all activities, all training plans, custom definitions, local name/photo and preference reset. Clearing runs unlinks scheduled associations. Removing definitions keeps historical workout results and clears applicable future workout links. Removing plans cancels their reminders. Preference reset also turns off automatic Apple Health export. Run and recovery safeguards apply, and activity deletion waits for any affected Health export. Independently saved Apple Health records are kept.

## 19. HealthKit preflight

**DEFERRED — modernization and device export.** The legacy workout initializer accepts recorded active duration separately from wall-clock start and end. `addSamples(_:to:)` attaches a truthful aggregate walking/running distance to the reconciled workout, including retries. Workout, distance sample and route identifiers are stable. Routes continue to use separate series per segment. A builder derives active time from the wall clock and pause/resume events. Historical records have no such events, and even a new event log can disagree with the monotonic active total when device time changes or differs slightly. Authorizing a new export path would also require device evidence covering distance attachment, reconciliation after ambiguous writes, routes and retries. The existing adapter remains the production implementation. [Apple HKWorkoutBuilder elapsed-time semantics](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder/elapsedtime%28at%3A%29)

## 20. Session timing

**PASS — implementation and fixture compilation.** New completed phone runs capture exact monotonic total and active duration, paused duration, observed pause/resume transitions with source and wall clock, and a computed wall-clock consistency assessment. The stored summary exposes the exact total when available. The detailed payload is versioned. Interrupted recovery and historical records may lack authoritative timing. Historical pause dates are never synthesized.

## 21. Schema and migration

**PASS — additive schema and fixture compilation. DEFERRED — disk migration execution.** V6 adds optional total and paused seconds to the run row and an optional timing blob to run content. The lightweight V5 → V6 stage extends the existing chain. V1–V5 model definitions were statically verified byte-for-byte after excluding the migration plan and type aliases relocated from V5. No production database was opened for validation.

## 22. Settings consolidation

**PASS — implementation.** Profile houses local identity, appearance, language, unit and weekly target controls, and existing Running Settings. Apple Health and platform integrations keep their existing screens. Data & Privacy links to those controls and owns file and deletion operations. Welcome and About stay in Profile.

## 23. Performance and data protection

**PASS — implementation. DEFERRED — device profiling and file-provider QA.** File generation, import reads and preview validation use cancellable background work. Writers use app-owned temporary directories, atomic writes and protection until first user authentication. Share dismissal removes app-owned temporary copies and later generations purge older files. Existing user-exported destinations are outside cleanup paths. Limits protect against oversized imports and export preparation. File or disk failures surface in the flow. SwiftData commit runs on the main actor to serialize it with live state. Large merges and file size limits deserve device profiling.

## 24. Regression tests

**PASS — compilation. DEFERRED — execution.** All 253 prior declarations remain and 14 additional declarations bring the inventory to 267. Coverage includes onboarding/re-entry, appearance and older defaults, Turkish numbers/resources, calendar goals, route consent and GPX segmentation, JSON measurements, CSV injection/escaping, backup round trip and corrupted/future/duplicate input, route conflicts, rollback, activity and training deletion, revision/widget/reminder invalidation, V6 timing, isolated V5 fixture migration and stable Health identity and duration. Existing injected HealthKit fake tests cover retry and ambiguous saves. No tests were executed. Runtime-discovered, passed, failed and skipped counts are unavailable.

## 25. Builds and compilation

Xcode 27.3 (27C47), iOS and Simulator SDK 27.3, iOS deployment target 17.0, Swift 6 strict concurrency. The original sandboxed Debug build exited 65 because the Xcode macro plugin server could not run in that sandbox. The first outside-sandbox build exposed in-progress Swift actor-isolation and missing-method errors (65). Both issues were resolved before the final validation commands below.

| Check | Exit | Status |
| --- | --- | --- |
| `command -v brain && brain projects brief SloRunIOS --json` | 1 | DEFERRED — Brain CLI absent |
| `xcodebuild -version && xcodebuild -showsdks` | 0 | PASS |
| `xcodebuild -list -project Slorun.xcodeproj` | 0 | PASS |
| `xcodebuild build -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/slorun-e002 -project Slorun.xcodeproj CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | 0 | PASS — Debug and generic unsigned physical iOS compilation |
| `xcodebuild build-for-testing -scheme Slorun -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/slorun-e002 -project Slorun.xcodeproj CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | 0 | PASS — hosted test bundle and `Slorun_iphoneos27.3-arm64.xctestrun` generated |
| `xcodebuild build -scheme SlorunWidgets -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/slorun-e002 -project Slorun.xcodeproj CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | 0 | PASS — standalone widget |
| `xcodebuild build -scheme Slorun -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/slorun-e002 -project Slorun.xcodeproj CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | 0 | PASS |
| `xcodebuild build -scheme Slorun -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/slorun-e002 -project Slorun.xcodeproj CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete -quiet` | 0 | PASS — SDK only |
| `python3 /tmp/slr-e002-static.py` | 0 | PASS — both built bundles, placeholders, plural resources, shortcut tokens, permission resources, test inventory, frozen historical model definitions and iOS 17 metadata. Script is a session-local check. |
| `git diff --check` | 0 | PASS |
| Standalone lint / typecheck targets | — | NOT APPLICABLE — Xcode performed Swift type checking and catalog compilation |

Existing warnings are the two deliberate iOS 17 deprecations, the explicit-duration `HKWorkout` initializer and `HKHealthStore.addSamples(_:to:)`. No new compiler warnings were observed in final logs.

## 26. Complete changed file inventory

This inventory includes pre-existing in-progress changes carried into the result.

- `Slorun.xcodeproj/project.pbxproj`
- `Slorun/App/AppRootView.swift`
- `Slorun/AppShortcuts.xcstrings`
- `Slorun/Core/Analytics/AnalyticsCoordinator.swift`
- `Slorun/Core/Analytics/AnalyticsModels.swift`
- `Slorun/Core/DataManagement/ActivityExportService.swift`
- `Slorun/Core/DataManagement/ActivitySummarySharing.swift`
- `Slorun/Core/DataManagement/LocalBackupModelsAndService.swift`
- `Slorun/Core/DataManagement/LocalDataDeletionService.swift`
- `Slorun/Core/PersonalGoals/PersonalRunningGoals.swift`
- `Slorun/Core/Platform/TrainingReminderCoordinator.swift`
- `Slorun/Core/Running/RunInsights.swift`
- `Slorun/Core/Running/RunTracker.swift`
- `Slorun/Features/DataPrivacy/ActivityExportView.swift`
- `Slorun/Features/DataPrivacy/DataPrivacyView.swift`
- `Slorun/Features/History/RunHistoryView.swift`
- `Slorun/Features/Home/HomeView.swift`
- `Slorun/Features/Onboarding/OnboardingModels.swift`
- `Slorun/Features/Onboarding/OnboardingView.swift`
- `Slorun/Features/PersonalGoals/PersonalGoalsViews.swift`
- `Slorun/Features/Plan/WorkoutLibraryView.swift`
- `Slorun/Features/Profile/LocalProfile.swift`
- `Slorun/Features/Profile/PlatformIntegrationsSettingsView.swift`
- `Slorun/Features/Profile/ProfileView.swift`
- `Slorun/Features/Progress/ProgressView.swift`
- `Slorun/Features/Progress/RunStatistics.swift`
- `Slorun/Features/Run/RunDetailView.swift`
- `Slorun/Features/Run/RunSessionModel.swift`
- `Slorun/Features/Run/RunSessionSnapshot.swift`
- `Slorun/Features/Run/Settings/RunPreferences.swift`
- `Slorun/Health/HealthExport.swift`
- `Slorun/Health/HealthKitAdapter.swift`
- `Slorun/InfoPlist.xcstrings`
- `Slorun/Localizable.xcstrings`
- `Slorun/Persistence/Models/RunSchemaV5.swift`
- `Slorun/Persistence/Models/RunSchemaV6.swift`
- `Slorun/Persistence/RunPayloadCodec.swift`
- `Slorun/Persistence/RunStore.swift`
- `SlorunTests/DataManagement/PersonalDataTests.swift`
- `SlorunTests/Platform/PlatformIntegrationTests.swift`
- `SlorunWidgets/Localizable.xcstrings`
- `SlorunWidgets/SlorunHomeAndLockWidgets.swift`
- `docs/ARCHITECTURE.md`
- `docs/SLR_E002_VALIDATION.md`

## 27. Remaining provisioning

**DEFERRED.** Carry forward the SLR-E-001 provisioning checklist. Attach `group.slowrunnn.Slorun` to the app and widget App IDs and refresh matching profiles before signed widget verification. Verify existing HealthKit and background location capabilities. Provision WeatherKit only if the owner enables it. ActivityKit remains local and local notifications and App Intents retain their existing configuration. [SLR-E-001 provisioning and validation backlog](SLR_E001_VALIDATION.md)

## 28. Deferred runtime and physical-device validation

**DEFERRED.** Run the 267 compiled declarations on an authorized host and exercise V1–V6 migrations against isolated copies or fixtures. Verify failed import, rollback, duplicate and conflict review, canceled Files/share operations, storage pressure and app suspension. Exercise fresh, upgraded, interrupted and skipped onboarding, onboarding re-entry, permission denial, English/Turkish app-language changes, appearance, small and wide layouts, Dynamic Type, VoiceOver and hardware-keyboard focus. Inspect empty, loading, corrupt and permission-error states on the normal user flows. On signed iOS 17+ hardware, validate physical file protection and cleanup, Health authorization and retries, segmented routes, Health state after restore and deletion, widget/ActivityKit visibility, notifications, all eight intents, WeatherKit if provisioned and the prior GPS, background audio, recovery, analytics performance and frozen Watch compatibility scenarios. [Cumulative runtime matrix](SLR_E001_VALIDATION.md)

## 29. Acceptance criteria

| Area | Status |
| --- | --- |
| Onboarding, preferences, theme, goals and native controls implemented | PASS |
| English and Turkish resources and primary workflows build | PASS |
| Exhaustive Turkish translation and real UI, keyboard and responsive validation | DEFERRED |
| JSON, CSV, GPX, summary sharing, versioned backups and reviewed merge implemented | PASS |
| Confirmed deletion and downstream invalidation implemented | PASS |
| New and preserved test declarations compile, app and widget build, iOS 17 retained | PASS |
| Restore runtime/rollback, migration execution, HealthKit and hardware validation | DEFERRED |
| Release readiness | DEFERRED |

## 30. Final verdict

**SLR-E-002 IMPLEMENTATION COMPLETE — DATA MIGRATION, HEALTHKIT AND PHYSICAL DEVICE VALIDATION DEFERRED WHERE APPLICABLE.**
