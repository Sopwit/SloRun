# Slorun architecture

Slorun is an iPhone-first, native SwiftUI running application. The foundation uses
Xcode 27, the installed Swift 6.4 compiler in Swift 6 language mode, and an iOS 17
minimum. Development favors local-first data ownership and minimal dependencies.
Phase 2 implements real iPhone outdoor recording with Core Location. Phase 3 adds
native MapKit live and completed route presentation. Phase 4 adds on-device SwiftData
persistence and real History/Home/Progress. Phase 5 adds optional Apple Health export. Phase 6 adds a native watchOS workout companion. SLR-B-001 adds optional native Apple Weather for preparation and Home.

## Current structure

- `Slorun/App`: app entry point, type-safe AppTab metadata, and native five-tab shell.
  Each destination owns an independent NavigationStack; Run opens preparation only.
- `Slorun/Features`: Home, Plan, Run, Progress, Profile, and shared WorkoutDetail UI.
  Run contains real preparation, countdown, active/paused recording, completion, and
  detail presentation. History, Home and Progress use stored real runs. Plan uses the
  persisted native training system; Profile stores optional local identity and display preferences.
- `Slorun/Core/Location`: native location adapter, plain location samples, and quality filter.
- `Slorun/Persistence`: versioned SwiftData models, primitive payload codecs, central
  container recovery, and the main-actor RunStore boundary.
- `Slorun/Core/Running`: deterministic RunTracker value engine and numeric run models.
- `Slorun/DesignSystem`: spacing (4–32 points), radius (12/16 points), and semantic
  theme access. Native system typography and controls remain in use.
  AccentColor uses sRGB #244A73 in light mode and #8DB4DC in dark mode.
  Text literals use SwiftUI localization-compatible APIs; the initial UI is English.
- `Slorun/Resources`: shared asset catalog.
- `SlorunTests/App`: Swift Testing foundation smoke test.

## Dependency direction

Core Location → LocationService → LocationSample → LocationFilter → RunTracker →
RunMetrics / RecordedRun → RunSessionSnapshot / RunSessionModel → SwiftUI.
Accepted route segments → RunSessionSnapshot (completed) / RunSessionModel (live)
→ RunRouteGeometry → RunRouteMapView → native SwiftUI MapKit.

App composes features in one app module. LocationService alone owns CLLocationManager
and converts CLLocation at the boundary. RunTracker uses Apple geodesic distance
through the sample helper; it has no manager, SwiftUI, timer, or persistence dependency.
RunSessionModel injects a narrow RunLocationSource and clock for deterministic tests.
Snapshot formatting lives in presentation; numerical meters, seconds, and pace are
independent of localized strings. No third-party packages or speculative repositories.

## State and concurrency

Use SwiftUI state for simple presentation. Introduce main-actor `@Observable`
view models for workflows that benefit from independent testing. Do not require
MVVM for every view. The app defaults to MainActor isolation and enables
approachable concurrency in Swift 6 mode. Future domain and service code must
explicitly choose appropriate isolation; do not accidentally put expensive work
on the main actor. Use async/await, cancellation, actors, and Sendable according
to ownership. Do not suppress concurrency diagnostics or introduce unsafe escape
hatches to satisfy the compiler.

## Location authorization and configuration

Nothing requests permission or starts GPS at app launch. Run's Enable Location button
requests When In Use access. Existing precise permission still requires Check GPS
before preparation updates begin. Denied, restricted, reduced-accuracy, acquiring,
poor accuracy, temporary failure, and ready states are explicit. Reduced accuracy
requires the runner to enable Precise Location in Settings; no Always permission or
temporary-accuracy prompt is requested. Start requires a quality-approved fix no
older than 15 seconds and full accuracy. Readiness is checked again after GO.

LocationService is a main-actor observable NSObject. CLLocationManager is constructed
on that actor's main run loop. Nonisolated delegate methods use MainActor.assumeIsolated
at the documented delivery boundary; this asserts Apple's creating-thread guarantee
rather than suppressing Swift concurrency warnings or sending mutable manager state
across actors. Plain sample and running value types are nonisolated and Sendable where
appropriate. There are no detached tasks or unsafe Sendable conformances.

Outdoor settings: kCLLocationAccuracyBest (not navigation mode), fitness activity,
3-meter distanceFilter during a default ongoing run (Phase 7 auto-pause opt-in allows stationary delivery), native automatic pausing disabled, and visible
background location indicator. Preparation uses kCLDistanceFilterNone to obtain fresh
stationary readiness fixes. No polling controls GPS frequency; Core Location owns it.

Generated Info.plist metadata is preserved. The usage description is supplied by the
target's Debug/Release settings. A small merged Slorun/Info.plist supplies the
UIBackgroundModes array containing only location and is excluded from resource copying.
The Xcode Background Modes capability is enabled. Signing team, bundle identifier,
automatic signing, iPhone-only family, Swift 6, and iOS 17 minimum are preserved.
App Intents metadata extraction is disabled with LM_SKIP_METADATA_EXTRACTION because
there are no App Intents; compiler/concurrency diagnostics are not suppressed.

## Filtering and accepted track

LocationFilter's centralized gates reject non-finite/out-of-range coordinates, negative,
non-finite or >30 m horizontal accuracy, samples >15 s old or >2 s into the future,
non-increasing timestamps, reported speeds >12 m/s, and point-to-point movement >12 m/s
when fixes are at most 15 s apart. Negative speed/course/vertical accuracy retain Apple's
unavailable meaning. Pace never depends on instantaneous reported speed.

Rejected samples never enter the accepted route or add distance. A single speed spike
keeps the last good baseline. Poor/stale fixes, service errors, permission changes,
and gaps >15 s sever the baseline rather than drawing a guessed straight line. Every
accepted RunTrackPoint stores the plain sample, active-time offset, and segment number.
Map presentation honors those segment breaks. Filter settings are conservative starting values
that require outdoor device tuning; this is not a Kalman filter or elevation correction.

## Running engine and timing

RunTracker owns preparing/running/paused/finished state. RunSessionModel additionally
owns countdown and finish confirmation. Tracking starts only when the final GO interval
ends with readiness still valid. Preparation/countdown points never enter the run.
Cancel stops the native location session; leaving preparation also stops it.

An injected RunInstant has a wall Date for start/end metadata and a ContinuousClock
monotonic offset for elapsed time. Active time is accumulated finished active intervals
plus the difference from the current segment's start. UI tasks refresh once per second
but never increment the source of truth. Delays, background suspension, and wall-clock
changes do not change elapsed duration. Location timestamps map onto active time using
sample age at delivery; samples predating the current active interval are ignored.

Pause closes the active interval and clears location/pace/elevation baselines. Paused
updates cannot accumulate distance or route points. Resume opens a new active interval;
its first accepted fix establishes a baseline without connecting pre-pause movement.
Finish freezes an immutable RecordedRun and stops native location updates.

Distance uses CLLocation.distance between accepted samples with a small anchored deadband
of max(3 m, half the smaller horizontal accuracy). This suppresses tiny stationary jitter;
legitimate sub-threshold forward movements build up against the anchor. It is a basic
noise guard and cannot guarantee zero drift in every real GPS environment.

Average pace is active seconds / kilometers when both are positive. Current pace uses
accepted cumulative distance and active-time offsets over the recent 20 s, retaining one
predecessor at the window edge. It needs >=5 s and >=10 m, becomes unavailable after
15 s without a fresh accepted fix, and resets on pause/outage. Zero distance, insufficient
movement, paused state, and absent/stale fixes display — rather than a fabricated pace.

Kilometer boundaries use a numeric 1000 m split length. Each boundary's active-time offset
is interpolated linearly between distance-anchor offsets. A loop handles every crossed
boundary deterministically. Completed splits store number, meters, fractional seconds,
and numeric pace. Incomplete final distance remains in totals without a fictitious
completed kilometer. Future mile splits can use the same meter-based strategy.

Elevation uses only accepted samples with finite altitude and vertical accuracy 0–10 m.
A 3 m hysteresis anchor ignores smaller fluctuations and counts only meaningful rises;
meaningful descent resets the anchor. Missing-quality altitude resets the anchor and marks
results incomplete. GPS outages/quality gaps also mark the estimate incomplete. No
cross-pause or cross-gap altitude jump is counted. No valid altitude means unavailable;
a partial estimate is labeled incomplete. This is an uncorrected GPS estimate.

## Background and interruption behavior

The native location session starts in the foreground. Only at the official run start
is allowsBackgroundLocationUpdates enabled. When In Use access, location background mode,
and the visible indicator allow an ongoing session to receive background/locked-screen
updates. It remains alive while paused so foreground/background resume needs no custom
background task; engine gates prevent paused accumulation. Done/Finish/Cancel stop updates.
Paused native GPS has a battery cost, intentionally chosen for reliable manual resume.

Temporary GPS loss and revoked permission do not finish or reset the run. Active time
continues, pace becomes unavailable when interrupted/stale, and reacquisition establishes
a new route segment. Foregrounding refreshes authorization. No background polling,
unrelated background modes or automatic restart is implemented. Phase 9 separately captures
bounded checkpoints for explicit review after relaunch. Force quitting, termination or device
restart ends the recording; continuing it across process clocks is not supported.
Completed runs survive once an explicit save succeeds. Simulator
cannot establish physical GPS quality, sustained background delivery, or locked-device
reliability; those require the checklist in PHASE2_VALIDATION.md on a real iPhone.

## Presentation and completion

The native five tabs and minimal active hierarchy remain intact: Current Pace, Distance,
Elapsed Time, and large pause/resume/finish controls. No fake heart rate is shown during
real recording. RunMetricView combines values/units for accessibility. Scroll layouts,
64-point active controls, Reduce Motion countdown, and accessibility heading focus remain.
Loading/readiness/error states explain blocked Start; temporary location trouble explains
that timing continues. Metrics remains the default; a native Metrics / Map picker
changes presentation without changing recording or the persistent bottom controls.

RunSessionSnapshot adapts real RecordedRun data or explicit RunDemoData fixtures. Completion
and detail show actual totals, completed splits, available elevation, start/end times,
and accepted route-point count. Finishing freezes the original result and requests an explicit
RunStore save. Only successful persistence permits the saved label and Done. Failure keeps
the snapshot and stable pending UUID in memory, offers Retry Save, and disables discard.
View Details then loads by persisted UUID. Review Last Run selects the newest surviving
stored run; deletion cannot leave an obsolete session snapshot in that shortcut.

## Route presentation (Phase 3)

`Features/Run/Maps` is the MapKit boundary. RunSessionModel appends one point to its
RunRouteGeometry only when RunTracker accepts the sample. No map or camera type enters
the engine, filter, numeric models, or location service. RunSessionSnapshot's existing
RecordedRun retains the full ordered route and semantic IDs for completed maps.

RunRouteGeometry incrementally projects coordinates, groups contiguous semantic IDs,
and maintains bounds and endpoints. It emits no empty segments. A defensive invalid
coordinate also breaks geometry, preventing a connection over omitted data. IDs are
unique per presentation segment, even if a source ID reappears. Each segment with at
least two points gets one native MapPolyline; single-point segments have no fabricated
line. There is no per-point annotation, simplification, or full-track projection in the
one-second metrics refresh. A completed route is projected once into view-owned state.
Bounds fitting is linear in point count on construction and has 35% padding plus a
250-meter minimum viewport. No route means no coordinate or arbitrary default city.

RunRouteMapView owns MapCameraPosition and follow state. Entering live Map follows the
latest accepted coordinate. Native positionedByUser disables subsequent automatic camera
updates after pan/zoom; Recenter resumes follow. Following changes center without repeated
animation. Native camera callbacks retain zoom distance through pan/zoom and Recenter. Paused samples cannot
move the marker or extend the polyline. Outages retain the last accepted position with
an explicit stale/unavailable caption; reacquisition starts a new semantic segment.
The accepted fix also supplies a native accuracy circle and an accuracy caption.
The map never uses native UserAnnotation or user-location camera data, which could
bypass the running engine's acceptance filter.

Completed detail puts a fitted map between summary and splits. Start/finish use text
and distinct symbols; coincident endpoints have a combined label, and fewer than two
points omit endpoint markers. Sample activities have an explicit no-route message.
Standard flat maps exclude POIs and traffic. System colors/backgrounds, native text,
large controls, route summaries, and marker labels support accessibility. Map imagery
is provided by Apple Maps and depends on network availability; coordinate overlays
remain separate from imagery availability. No custom tile loading or offline maps.

## Testing and deferred boundaries

Swift Testing engine tests use deterministic coordinates and injected instants without
GPS hardware or sleeps. Service-substitute workflow tests cover authorization/readiness,
countdown, cancellation, state guards, permission loss, completion, and honest empty metrics.
The shared Slorun scheme runs the hosted tests. Debug/Release compilation and runtime
validation use installed Xcode 27 / iOS 27 Simulator; iOS 17 remains the deployment minimum
but is not runtime-tested here. Device signing still requires an available provisioned team.

iPhone-started heart-rate bridging, weather, accounts/backend/social,
widgets/Live Activities, and coaching remain deferred. No third-party dependencies.

## Local persistence (Phase 4)

RunTracker → immutable RecordedRun → completed RunSessionSnapshot → RunStore →
SwiftData → summary history / selected detail reconstruction → SwiftUI → MapKit.
The runtime engine remains unchanged and has no SwiftData, SwiftUI, or MapKit dependency.
LocationSample already imports CoreLocation for its iOS conversion/distance helper; Android will implement its own native location/geodesic boundary. Phase 4
adds no further Apple framework coupling to these value types.

SlorunApp centrally owns RunStorage. Production creates an on-device ModelContainer;
SwiftData cloud and group containers are disabled. Previews and hosted tests use memory
containers, never the developer database. Initialization failure shows a recovery screen
and Retry, with no automatic reset, deletion, or silent volatile fallback.

RunSchemaV1 is a VersionedSchema at 1.0.0 with two models per activity. StoredRun has a
unique UUID, original start/end Date, exact Double meters and fractional active seconds,
optional elevation gain/completeness, and a fastest-completed-kilometer summary index.
Average pace is derived from the frozen numeric distance/time, not a future GPS algorithm.
The sole current activity type is Free Run; no formatted strings or redundant title are
persisted. StoredRunContent is a faulted one-to-one child with a cascade delete relationship.
It holds route and split Data. Route uses externalStorage so SwiftData can manage larger
blobs; there is no per-point object graph or custom sidecar database management.

Both payloads are version-1 Codable binary property lists. The ordered route preserves
primitive coordinates, optional sensor values, reference-date timestamp seconds, active
time offsets, and semantic segment integers. Binary numbers retain original precision.
Loading never re-filters or simplifies the accepted GPS track. Map geometry respects
stored IDs and never bridges a pause or outage. Ordered splits retain index, meters and
fractional duration; pace/formatting is derived. No MapKit type is serialized.

RunStore owns one main-actor ModelContext with autosave disabled. Features receive an
observable store rather than contexts/queries. Save encodes before insertion, explicitly
saves, rolls back on error, and acknowledges only success. A retry uses the same UUID to
avoid duplication. Deletion has a native destructive confirmation, explicitly saves, and
cascades both payloads; observed summary history updates Home, History and Progress.

Summary fetches never access the content relationship. Home totals, recent rows and
Progress aggregation therefore never decode GPS tracks. Only selected Run Detail decodes
whole-run payloads. Invalid summary rows are excluded with a visible count. Invalid,
unsupported or missing route/split data leaves the valid summary usable with an honest
unavailable message. Coordinates are never manufactured. Optional elevation remains
unavailable/incomplete as recorded. Read failures show Retry and suppress misleading totals.

Schema changes introduce the next VersionedSchema and an explicit migration strategy,
with migration tests using an existing on-disk store before shipping. Phase 5 introduces V2 with a tested lightweight V1 migration. Payload versions independently reject unknown
formats safely. Container failures do not destroy existing user data.

## Real statistics and prototype separation

RunHistoryView sorts real persisted summaries newest first; UUID breaks equal-date ties.
Home shows real current-week totals and recent activity, with an honest empty state.
Progress groups summary meters by local calendar day into current week/month buckets,
using Calendar intervals and date addition across DST. Future-dated entries and sample
fixtures do not contribute to current-period totals. Work is linear in summaries plus
calendar days, independent of route size. Comparisons use equivalent elapsed prior periods
only when saved history spans them and both periods have real entries; no fake percentages.
Records are the longest saved run and fastest original completed 1000-meter split. A 5K
record is deferred until a qualifying result definition exists.

PlanDemoData, WorkoutPresentation and ProfileDemoData retain labeled fixtures for tests and
previews only. Production Home and Plan use persisted training plans; Profile uses optional
local name/photo and real preferences. RunDemoData and ProgressDemoData remain test/preview
fixtures; production Home/Plan/Progress/Profile/history never use them as user activity. Native charts provide
exact daily text values, with text-only presentation at accessibility sizes.


## Native platform decision

iOS remains Swift + SwiftUI + HealthKit. Android will be Kotlin + Jetpack Compose +
Health Connect. There is no Flutter migration and no shared executable cross-platform
framework. Shared behavioral specifications cover GPS acceptance, numeric distance and
active time, splits, pause/gap semantics and local-first export behavior. Each platform
implements its own adapter. Android/Health Connect implementation is outside Phase 5.

## Apple Health export (Phase 5)

RunTracker → RecordedRun → RunSessionSnapshot → RunStore explicit SwiftData save →
local save acknowledged → optional HealthExportController → HealthExporting →
HealthKitAdapter → HKHealthStore. Core running/filter/metrics/split code is unchanged.
HealthKit types occur only in HealthKitAdapter; SwiftData stores primitive export values.
No import, live HealthKit workout session, Watch target, or bidirectional synchronization.

HealthExportController lives with RunStore. The session starts an asynchronous export
only after `.saved` is set; its task is independent of completion view dismissal.
Failures cannot roll back local run data. Automatic export applies only to a newly
completed run after an explicit configuration request. Connecting does not traverse
history. Existing runs require the per-run Add to Apple Health action. Pending attempts
after process termination wait for manual Retry; launch never writes historical runs.

Health settings requests authorization only from its explicit Connect/Review button.
The configured preference means an authorization request finished, not blanket permission.
Write statuses for workouts, routes and walking/running distance are checked before export.
Read permission is never inferred. Read requests contain workouts and routes only, as
required by Apple's route API; queries restrict to Slorun's own source and stable identity.
Distance samples are write-only permission; own samples remain queryable without read
permission. No energy, heart rate, cadence, speed, or unrelated categories are requested.
Health data is not queried at launch or when Profile is merely opened. Health settings
refreshes availability without requesting access. UI provides Health-app instructions
rather than using undocumented settings deep links.

V2 adds default `healthStateRaw = notConfigured` and optional `healthWorkoutID` to
StoredRun. RunMigrationPlan performs a lightweight V1→V2 migration; the V1 models remain
frozen. A disk migration test preserves original metrics, accepted route and splits.
Route/split payload version stays 1. UserDefaults stores only configuration intent.
Export states are notConfigured, pending, exported and failed. Pending is persisted before
external writes, the workout UUID before route writes, and exported only after all route
segments succeed. Failed or interrupted states survive relaunch. If the final local status
save fails, stable external identity permits safe reconciliation on manual Retry.

Workout metadata uses HKMetadataKeySyncIdentifier `slorun.run.<UUID>` and sync version 1.
Distance uses `<identity>.distance`; each contiguous accepted route segment uses
`<identity>.route.<ordinal>`. Every retry queries its own matching source first. All writes
retain the same sync version, so ambiguous saves cannot produce a fresh independently
identified workout. The adapter re-queries after workout/route writes rather than assuming
the candidate UUID was inserted. Query errors stop export; they never count as absence.
A process-local per-run guard prevents concurrent retries. No blanket historical queries,
foreign workouts, GPS logging or health-data analytics. Deleting a local run does not
delete its Apple Health copy; the delete confirmation explains this.

The workout is running/outdoor, using original start/end, exact monotonic active seconds
and exact stored meters. All real runs currently originate in outdoor Core Location
recording. A single matching distance quantity sample is associated with the workout;
no calories or heart rate are synthesized. The engine never retains actual pause wall-date
events. To preserve exact duration for current and V1 runs, the adapter deliberately uses
the duration-based HKWorkout initializer and addSamples API, both deprecated in iOS 17.
The compiler warnings are retained. Moving fully to HKWorkoutBuilder requires recording
actual pause/resume events and deciding how to handle legacy runs and wall-clock changes;
we do not invent pause timestamps to fit the builder's duration calculation.

Route export uses only the persisted accepted track in original order and timestamps.
Each contiguous semantic segment is its own HKWorkoutRoute so pauses/GPS outages are not
bridged by Slorun. Insertion uses bounded 500-point batches. Missing altitude is marked
unavailable using negative vertical accuracy; no coordinates are fabricated. No simplifier
or GPS re-filter runs on export. Route failure leaves a persisted workout checkpoint and
failed status; retry reconciles existing segments before adding missing ones. Empty tracks
export just the workout; unreadable route payloads fail rather than silently claiming full
export. Invalid backward wall dates fail safely; local history remains intact.

No network client, backend, cloud sync or analytics was added. HealthKit itself and Apple
Health follow the user's platform storage/sync settings. MapKit imagery retains its existing
Apple Maps behavior. Slorun does not transmit Health/GPS data to its own service.
Device acceptance and limitations are tracked in PHASE5_VALIDATION.md.


## Watch companion and ownership (Phase 6)

`SlorunWatch` is a single native watchOS app target (minimum watchOS 10), using Swift 6,
SwiftUI, HealthKit and WatchKit. It is embedded in the existing iPhone app, shares the
same signing team, and uses bundle ID `slowrunnn.Slorun.watchkitapp` with companion
`slowrunnn.Slorun`. `WKApplication` identifies the single-target app; no legacy extension.
`WKRunsIndependentlyOfCompanionApp` allows a Watch-owned workout without a connected phone.
Only HealthKit entitlement and `WKBackgroundModes/workout-processing` are added on Watch.
There is no route/GPS/location background mode or entitlement on Watch in this phase.

Two intentionally separate recording modes:

| Mode | Authority | Health save | Slorun local history |
| --- | --- | --- | --- |
| Start Free Run on iPhone | Existing RunTracker | Existing optional Phase 5 exporter | Existing SwiftData save first |
| Start Watch Run on Watch | HKWorkoutSession + HKLiveWorkoutBuilder | Watch builder only | Not imported; explicitly deferred |

A Watch receipt is never converted into RunSessionSnapshot, passed to RunStore, or
passed to HealthExportController. No second phone Health workout is made for a mirrored
Watch session. No iPhone session automatically starts a Watch session. No iPhone-started
Watch HR bridge, remote lifecycle controls, import, conflict merge or bidirectional sync.
Both devices explain that the runner should choose one recording device. A known live,
connecting, or unconfirmed disconnected Watch recording blocks a *new* iPhone countdown
and is checked again at GO. A previously active iPhone run is never stopped or mutated
by mirroring callbacks; it shows an independent-recording warning. Across disconnected
devices there is no distributed lock: the user can intentionally start different logical
sessions on both. We cannot guarantee prevention of user-created duplicate recordings
of the same physical activity while offline. They always have different session identities.

### Watch service, UI and real metrics

WatchRuntime owns one WatchWorkoutService and WatchWorkoutModel for the app lifetime.
Views never construct HealthKit sessions. Ready, unavailable/permission failure, permission
loading, cancellable countdown, starting, Active, Paused, finish confirmation, saving,
Completed and unconfirmed-result screens use native scrollable SwiftUI controls.
Start/pause/resume/success/failure haptics come from WatchKit at lifecycle boundaries.
UI task refreshes only sample `builder.elapsedTime(at:)`; they never accumulate seconds.
HKLiveWorkoutBuilder's collected pause/resume events remain the timing authority.

Explicit Enable/Review Health requests workout **write** and heart-rate **read** only.
Write status is checked before start. Read HR permission cannot be inspected, so there
is no “HR access granted” state. Start creates running HKWorkoutConfiguration with
location `.unknown`, an HKWorkoutSession, its associated live builder and a live data
source. All default data-source types other than HR are disabled; HR collection is
enabled explicitly. No distance, energy, route, cadence or other permission is requested.
Neither iPhone Health permissions nor the Phase 5 export adapter are changed.

Delegate methods are nonisolated because HealthKit invokes them on background queues.
Sendable native objects/plain values are captured by Tasks explicitly hopping to MainActor;
current session/builder object identity is checked before mutations. There are no unsafe
Sendable conformances, preconcurrency imports, assumeIsolated calls or warning suppressions.
A running UI appears only after collection and metadata setup succeeds. Partial setup
failure ends/discards the incomplete builder instead of claiming a recording/save.

HR uses `statistics(for: heartRate).mostRecentQuantity()` with its real sample interval end,
converted to bpm. No readings, nonfinite/invalid values, paused state, timestamps more than
2 seconds in the future, or readings older than 15 seconds produce unavailable display.
Out-of-order HR never replaces a newer sample. There is no averaging, inference from time,
random value or production sensor fake. Watch distance/pace display —; no GPS service or
route builder exists on Watch. This deliberately avoids claiming parity with iPhone filtering,
splits and segmented route semantics without hardware validation.

### Coordination contract and mirroring

`Shared/Workout` contains small Foundation/Observation contracts and the testable Watch
presentation model, compiled for iOS and watchOS; it contains no HealthKit, SwiftData,
Core Location or iPhone views. It is not a cross-platform executable framework for Android.
Protocol version 1 carries a stable session UUID, `.watch` owner, monotonic UInt64 revision,
phase, generated/start dates, exact reported elapsed time, optional real HR/date and optional
saved Health workout UUID. Decoder caps messages at 16 KiB and validates types/values;
completed packets require a saved workout UUID. No remote Start message exists.

Local lifecycle commands carry their own UUID, session UUID, owner, expected revision and
specific action (pause/resume/finish, never toggle). The command guard rejects duplicates,
wrong owner/session, outdated revisions and invalid phases; pending transitions block new
actions until native acknowledgment. Finish requires paused + explicit confirmation.
RequestSnapshot is the only phone→Watch command and is read-only/idempotent. The iPhone
view offers Refresh, never controls the Watch lifecycle.

The iPhone mirroring receiver is registered synchronously in SlorunApp.init before local
storage construction, so HealthKit background launches can attach early. It requests no
authorization at launch. The Watch service starts HealthKit mirroring after collection setup.
Mirroring failure does not stop its primary session. The native delegate receives connection
loss; Watch offers an explicit Reconnect action without creating a new recording. Watch
marks phone connection confirmed only after receiving a snapshot request over the channel.

Repeated native callbacks for the same mirrored object are no-ops. A reconnect delivers a
new valid mirrored object, replaces the invalid one, assigns a new connection token, and
requests fresh state. Late callbacks/data from old objects/tokens are ignored. Versions
reject delayed/duplicate snapshots; terminal saved receipts cannot regress to Active.
Unknown identity while connecting and disconnected-before-first-snapshot remain explicit.
The phone retains last reported values and expires HR; it never extrapolates a disconnected
recording's elapsed time or claims immediate/guaranteed delivery. Explicit acknowledgment
after checking Watch can clear an unconfirmed disconnected admission block.

Sending coalesces pending snapshots and scopes transport callbacks to their generation.
Snapshots are emitted on real HR/lifecycle events and approximately every five seconds while
UI refresh runs. HealthKit may batch/suspend phone delivery for minutes. No WatchConnectivity
queue, reachability promise, network backend, Live Activity or retry daemon was added.

### Watch completion, recovery and duplicates

Watch Finish stops activity, handles native stopped state once, ends builder collection,
and calls finishWorkout once. Only a nonnil saved HKWorkout UUID produces Completed and
“Saved to Apple Health.” Session end follows a best-effort completion receipt transmission;
phone loss does not roll back the Watch Health save. The iPhone may miss that final receipt
and must continue saying unconfirmed. “Saved to Slorun” is never used for Watch recordings.

Metadata uses `SlorunSessionID`, `HKMetadataKeySyncIdentifier = slorun.watch.<UUID>` and
sync version 1. This namespace is independent of unchanged Phase 5 identities. A small
last-receipt UserDefaults record preserves session/revision/start/elapsed/outcome/workout
UUID for recovery, with HR and its date stripped. It is not a workout history database or
an import queue. Identity is recorded before starting; the save intent is recorded before
Health commit. UserDefaults is best-effort OS persistence, not a transactional commit log.

On launch and the WKApplication recovery callback, the retained service attempts native
recoverActiveWorkoutSession; recovered primary/builder resources are reused rather than
creating another workout. Metadata/last receipt recovers identity/revision. A saved receipt
is a historical save acknowledgment, not proof that a user hasn't subsequently deleted it
in Health. With no active primary, an unfinished receipt queries only this app's own Health
workout by stable metadata. A found workout confirms completion; empty/error results are
unconfirmed. A stopped/recovered or ambiguous save is never re-finished automatically.
A missing identity blocks adoption rather than starting a replacement. Recovery and
physical background behavior remain unvalidated without a Watch runtime/device.

No schema changes, Phase 5 idempotency changes, shared database containers, cloud/analytics,
Health/GPS logging or unrelated product features were added. Physical acceptance and the
SDK/runtime distinction are maintained in PHASE6_VALIDATION.md.


## Native iPhone running experience (Phase 7)

Watch development and mirroring are frozen at Phase 6. No Watch/shared transport/project
configuration changes are part of Phase 7. iPhone remains SwiftUI/Core Location/MapKit/
SwiftData/HealthKit; Android remains a separate Kotlin/Compose implementation.

### Goals and preferences

RunGoal is a small numeric domain value: explicit open run, distance in meters, or active
duration in seconds. Preparation selects it before countdown. RunOptions freezes goal,
auto-pause and kilometer alerts for that session; changing settings cannot edit an active
run. Goals do not finish, pause, save or export a run. Live progress uses the existing
tracker's accepted distance and exact monotonic active duration; completion/history use
the original recorded totals. A progress bar clamps at 100%, while actual values continue
past the target and remain visible. Open has no manufactured percentage or target.

AppRootView owns local observable RunPreferences, injected into iPhone features. Auto-pause
is off by default, kilometer alerts on, default goal open. UserDefaults stores the two
booleans and a versioned Codable default goal. Invalid preference payloads fall back to open.
Running Settings is available from Profile and preparation and explains accuracy, battery,
continued paused GPS, and that changes apply to the next run. Goal selection for one run
does not silently replace the user's default. No accounts/cloud/dependencies are added.

### Auto-pause evidence and orchestration

AutoPausePolicy is plain Swift movement evidence; it is not another running engine or GPS
filter. RunTracker and LocationFilter implementations and thresholds are unchanged.
During recording it consumes only points RunTracker actually accepted, and only with precise
location permission/no current service issue. Its stricter decision eligibility does not
change which fixes enter the original route or distance:

- horizontal accuracy <=10 m, timestamp age 0–3 s, evidence gaps <=5 s;
- >=15 s stationary within 4 m of an anchor, >=6 fixes;
- reported speed >0.5 m/s breaks stillness evidence; unknown speed is not fabricated as zero;
- the first pause is inhibited until 20 s after run start; another pause is inhibited until
  20 s after any resume;
- rejection, service interruption, reduced permission, aged/poor evidence and evidence gaps
  reset the decision window. No timer or absence of fixes can prove stillness.

On an automatic decision, RunSessionModel calls the original tracker.pause(at:) at the
current monotonic instant. The detection window is not retroactively removed from active
time. Manual pause has a distinct reason and never auto-resumes. Native GPS remains on
while paused as it already did; this has a battery cost. Slow walking/noisy GPS/OS distance-filter delivery may delay or prevent detection.

While automatically paused, independent *movement probes* pass the same LocationFilter
quality/order/speed gates. They never enter RunTracker, route, distance, pace or splits.
Resume needs >=5 s, >=4 fixes, >=3 consecutive >=1 m increases in anchor displacement,
>=max(12 m, twice anchor/current accuracy) displacement, >=1 m/s average outward movement,
and >=0.8 m/s reported speed if known. Stationary/non-forward probes reseed that window.
A single jump does not resume. Poor GPS/outages clear the window. Manual Resume remains
available, and finish confirmation cannot be dismissed by auto-resume.

Resume calls the original tracker.resume(at:), clears the probe, resets the cooldown, and
waits for the next recorded fix to establish a fresh baseline. No paused movement or route
bridge is added. Existing tracker semantics preserve active-time, current pace, elevation,
splits and route gaps. Detection is a conservative GPS heuristic requiring physical tuning;
it cannot guarantee flawless stop/start detection or distinguish every slow walk/drift.

### Kilometer milestones and active presentation

Newly appended RunTracker.splits are the sole kilometer event source. RunSessionModel emits
one RunMilestone per split, retaining original split values and a monotonic event instant.
A model-owned delivery cursor lets UI reconstruction/Map switching/pause/resume claim each
notification only once. Turning alerts off suppresses haptic/visual/VoiceOver delivery but
never changes splits. Milestone visual notices expire after 8 monotonic seconds. Pending
notifications are in-memory, not a durable background notification service; no audio coaching.

Active Metrics retains current pace first, then distance and elapsed active time, followed
by goal progress for a selected target. Map switching and bottom pause/resume/finish controls
remain. Goal status is also accessible on Map. Auto-paused and manual paused states have
separate copy; native Resume remains available. A kilometer notice is visible, requests a
system haptic when available, and posts a VoiceOver announcement without claiming delivery
when the app/system is suspended. No new motion animation or Reduce Motion exception.

### Goal persistence and compatibility

RunSessionSnapshot carries optional goal metadata outside RecordedRun/RunTracker. V3 adds
optional primitive goalKindRaw/goalTarget to StoredRun. Frozen V1/V2 model definitions remain;
RunMigrationPlan explicitly lists lightweight V1→V2→V3 stages. Accepted route/split payloads
stay at version 1, and Health export fields/identities remain unchanged. Summary reads use
primitive goal fields without decoding route blobs.

New completed sessions persist an explicit open/distance/duration selection. Legacy nil
metadata stays nil and detail says No goal recorded; it is not reinterpreted as a historical
open-run choice. Unsupported/corrupt goal fields show unavailable goal details while valid
run metrics/maps/history remain readable. Reached/not-reached is derived from frozen actual
metrics, not stored as a second outcome value. No new Health metadata, export permissions,
export algorithms or duplicate-prevention behavior are added.

See PHASE7_VALIDATION.md for deterministic tests, on-disk migrations, simulator evidence,
remaining iPhone acceptance, known auto-pause limits and preservation of the frozen Watch files.


Phase 7 simulator evidence showed that the default native 3 m delivery gate suppresses
stationary fixes. Auto-pause therefore explicitly opts into `kCLDistanceFilterNone` only
at GO; default runs keep the original 3 m delivery gate. Finish/cancel reset monitoring.
This is an acquisition setting, not a change to LocationFilter acceptance or RunTracker
calculation thresholds. Core Location still owns cadence and may throttle updates; no
fixed-rate delivery is promised. More stationary callbacks can use more battery, which
Running Settings explains. Tests protect the default delivery policy and opt-in lifecycle.

## Phase 8 — Native training plans

`Core/Training/TrainingPlan.swift` owns version-1 deterministic duration schedules, validated
configuration, pinned-zone calendar days and derived statuses. It does not call location,
HealthKit or the recording engine. `TrainingStore` shares RunStore's explicit transaction
context and exposes validated immutable plan snapshots. V4 adds plan/workout rows; V1/V2/V3
model definitions remain frozen and migrate through the explicit lightweight chain. Run
summary/content fields, payload codecs and Health idempotency remain unchanged. Run deletion
clears plan associations atomically before removing the run.

Only one plan is active; drafts/paused/archived schedules retain history. Completion requires
an actual valid saved-run UUID, with one-to-one association across all plans. Rest days do not
inflate completion. Skips are reversible. Dates never shift automatically after missed days.
Missing runs cannot count as completed. Lifecycle/association changes never touch Apple Health.
`TrainingRunIntent` is transient navigation context: planned workout → existing Run preparation
with duration goal → ordinary recording/local save → explicit association confirmation. It
cannot start recording or mark a session complete. Free Run remains independently available.

Plan uses native guided configuration/review, weekly schedules, workout details and history.
Home reads active-plan/next-workout snapshots; Progress separates adherence from actual saved
running metrics. Sample Plan fixtures remain only for existing labeled demos/tests, not these
production flows. Full generator rules, supported combinations, storage/status invariants and
verification evidence: `docs/PHASE8_VALIDATION.md`.


## Phase 9 — Local profile, units and interrupted checkpoints

LocalProfileStore persists a version-1 optional display name and JPEG in one atomic, bounded
app-private JSON file. It does not require an account, expose fictional identity, or write to
the photo library. Native PhotosPicker selects an individual image. ImageIO downsamples to
512 pixels before decoding full-size pixels; UIImage re-encoding drops original EXIF/GPS
metadata. Accepted input ≤10 MB, stored JPEG ≤400 KB, profile file ≤600 KB. Replacing/removing
the embedded photo leaves no orphan photo files. Malformed/future profiles remain untouched
and show a retryable unavailable state. Profile and checkpoint directories are excluded from
backup, with file protection until first user authentication; physical locked-device behavior
requires acceptance. UserDefaults retains local display/running preferences independently.

DistanceFormat is the centralized presentation policy, supplied through SwiftUI environment.
RunPreferences persists kilometers/miles; 1 mile = 1609.344 meters. Home/Run/history/detail/
completion/Progress charts/goals and Plan run pickers convert display only. Pace converts exact
seconds per kilometer before rounding once. Stored meters/seconds, goal values, GPS gates,
kilometer splits and kilometer milestone identity never change. A fastest 1K record stays a
1K split; milestone announcements remain explicitly Kilometer even in miles. Distance goal
editing retains 500-meter increments and explains this rather than silently changing targets.

RunTracker gains only a read-only capture method; the running algorithm and state transitions
are unchanged. RunSessionModel allocates the stable normal-save UUID at GO and, when injected
with RunCheckpointStore by the app composition, checkpoints its authoritative metrics and
accepted route. The separate version-1 binary property list holds session identity, current
phase/pause reason, goal, original start/capture dates, captured active time/distance and existing
versioned route/split payloads. At most 5,000 trailing accepted points and 1,000 first splits,
with explicit truncation flags; total encoded file ≤2 MB. Periodic capture is at most once per
15 monotonic seconds (UI refresh or native sample callback), with additional lifecycle captures
at GO, pause, resume, confirmation, finish and background. Atomic replacement bounds storage to
one checkpoint. No new SwiftData schema; V1–V4 remain unchanged.

The per-process ContinuousClock origin cannot be restored honestly. Relaunch only loads review
metadata: no GPS start, automatic timing, engine restoration, new saved activity or Health write.
The user must review/discard before another iPhone run. Review shows captured state, metrics,
checkpoint route (last accepted point, not a fabricated finish) and limitations. Resume across
termination and saving partial activities are explicitly deferred. Normal acknowledged save
uses the same UUID and removes only its matching checkpoint. Failed saves retain unconfirmed
checkpoint review; a crash after commit can display the already-saved activity without another
save/export. Recovery has no RunStore.save or Health export command, making repeated review
idempotent and incapable of creating duplicate workouts.

Profile editing uses native focus/dismissal, accessible field constraints and loading/errors.
Run controls retain their minimal hierarchy and large targets. Training statuses combine their
labels and explain linked participation separately from target achievement. Map text summaries
remain available; increased contrast thickens route strokes. Existing Reduce Motion behavior,
semantic light/dark colors and accessibility-size chart fallback remain. Full physical VoiceOver,
Switch Control, keyboard, high-contrast and locked/background acceptance is still required.
See `docs/PHASE9_VALIDATION.md` for exact evidence and limits.


## SLR-B-001 — Run configuration, insights, and weather

`RunOptions` derives Free Run, Distance Goal, Duration Goal, and Planned Workout
from `RunGoal` and optional in-memory workout context. Preparation validates the
selected workout against the plan store. The model freezes options at countdown
and checks GPS/recovery/start admission at Start and GO. Save retains the existing goal
metadata. The plan store remains the authority for an explicitly confirmed workout
association.

`RunTracker` continues to own timing and accepted GPS data. Its monotonic start/finish
and active intervals provide live total and paused time and the immediate completion
summary. Stored runs expose the recorded start/finish clock span with its limitations.
Goal estimates and split insights derive from accepted metrics. No change to the
filter, distance accumulation, pace display algorithm, or SwiftData schema was needed.

`Core/Weather` contains the `RunWeatherProvider` boundary, optional WeatherKit adapter,
and an app-scoped main-actor coordinator. A weather check uses one rounded,
quality-approved preparation fix. `RunWeather` owns one temporary in-memory cache,
request admission, cooldown, and freshness. Home reads the last checked area.
The existing app root shares location authorization and supplies these dependencies.
See [SLR-B-001 validation](SLR_B001_VALIDATION.md) for activation, privacy, metric
definitions, and deferred checks.


## SLR-C-001 — Structured Training & Workout Engine

`Core/Training/StructuredWorkout.swift`, `TargetPaceEvaluator.swift`, and
`StructuredWorkoutEngine.swift` add composable, validated structured workouts
(easy, long, tempo, intervals, recovery, custom; duration, distance, and manual
targets; non-nested repetition groups bounded at 100 expanded steps; optional
target pace ranges). `RunTracker` remains the sole authoritative source for GPS,
distance, active time, pace, and splits; `StructuredWorkoutEngine` derives segment
progress from authoritative tracker baselines and never terminates recording upon
final segment completion.

`RunSchemaV5` introduces a purely additive lightweight migration from frozen V4:
`StoredStructuredWorkout`, optional `StoredRun.structuredWorkoutName`, optional
`StoredRunContent.workoutResultData` (immutable `StructuredWorkoutResult` snapshot),
and optional `StoredWorkout.structuredWorkoutID`. `WorkoutLibraryStore` shares
`RunStore`'s `ModelContext` and manages user-created workouts alongside clearly
labeled editable templates without creating a new main tab. `RunCheckpoint` adds
optional backward-compatible structured workout review fields while keeping
cross-process resumption explicitly unsupported. Full validation and deferred
runtime backlog: `docs/SLR_C001_VALIDATION.md`.


## SLR-D-001 — Running Analytics, Personal Records & Performance Intelligence

`Core/Analytics/` (`AnalyticsModels.swift`, `PersonalRecordEngine.swift`,
`WorkoutAndTrainingAnalytics.swift`, `AnalyticsCoordinator.swift`) extends the
centralized `RunStatistics` namespace into a deterministic, local-first analytics
platform without introducing a new SwiftData schema (V1–V5 remain untouched),
third-party dependencies, external services, or physiological/AI fitness claims.

### Domain Separation & Data Quality

Pure `nonisolated Sendable` value calculations operate on `AnalyticsRunSummary`
(extracted from `StoredRun` summary columns and `TrainingStore` associations without
faulting `StoredRunContent`) and optional on-demand `AnalyticsRunDetail` payloads.
Every significant metric carries an explicit `AnalyticsMeasurementQuality`
(`.exact`, `.derived`, `.approximate`, `.incomplete`, `.unavailable`), ensuring
missing measurements (such as unrecorded elevation or zero-run average pace) are
never substituted with fabricated zeros.

### Calendar Semantics & Weighted Metrics

Time ranges (`Week`, `Month`, `Year`, `All Time`, `Custom`) group activities
strictly by `startedAt` in the active `Calendar` and `TimeZone`, keeping
midnight-spanning runs undivided on their start day and stepping buckets via
calendar component addition across DST, leap years, and varying month lengths.
Overall average pace is computed exclusively as distance-weighted pace
(`qualifyingActiveSeconds / qualifyingKilometers`), never an unweighted mean of
per-run paces. Prior-period comparisons match equivalent elapsed windows and flag
calendar-length differences explicitly.

### Personal Record Engine & Bounded Performance

`PersonalRecordEngine` evaluates nine record categories (`Fastest 1 km`,
`Fastest 1 mile`, `Best 5K`, `Best 10K`, `Half Marathon`, `Marathon`,
`Longest Run`, `Longest Active Duration`, `Highest Elevation Gain`), distinguishing
`.wholeActivity`, `.completeSplit`, `.rollingTrackEffort` (replaying `RunTracker`'s
exact anchored deadband and segment breaks across continuous accepted GPS tracks),
`.approximate` alternatives (never promoted to verified personal bests), and
`.unsupported` states. Average pace from a longer run is never scaled to infer a
shorter-distance record.

`AnalyticsCoordinator` maintains bounded in-memory caches (`maxDetailEntries = 128`,
`maxSnapshotEntries = 12`) keyed by `RunStore.dataRevision`, selectively decoding
`StoredRunContent` off the `MainActor` for structured workouts and qualifying PR
contenders (`>= 1,000 m`), and evicting deleted run IDs immediately. Full validation
and deferred runtime backlog: `docs/SLR_D001_VALIDATION.md`.


## SLR-E-001 — Native iOS Ecosystem Integration, Live Activities, Widgets & App Intents

`SlorunShared/` (`SharedFormatting.swift`, `SlorunDeepLink.swift`,
`RunLiveActivityAttributes.swift`, `WidgetSnapshotModels.swift`) defines a lightweight,
`nonisolated Sendable` shared integration boundary compiled into both `Slorun` and the
`SlorunWidgets` WidgetKit extension (`slowrunnn.Slorun.Widgets`, iOS 17.0 minimum,
Swift 6 language mode). `SlorunWatch` and `Shared/Workout` remain untouched and frozen.
The widget extension never links `RunTracker`, Core Location, HealthKit, WeatherKit,
or opens the production SwiftData database.

### Live Activities & Dynamic Island

`RunLiveActivityAttributes` and `RunLiveActivityController` (`Core/Platform/`) mirror
authoritative `RunSessionModel` and `RunTracker` state without introducing a second
clock or GPS engine. While actively recording, `activeTimerOrigin` equals
`capturedAt - activeDurationSeconds`, allowing system `Text(timerInterval:)` to display
smooth active time without per-second background wakeups; pausing (manual or automatic)
or entering finish confirmation sets `activeTimerOrigin = nil` so active duration
freezes immediately and reconciles on resume. Continuous metric updates are throttled
(`>= 8 s` or `>= 50 m` after `>= 4 s`), while semantic transitions emit immediately.
ActivityKit errors are isolated so recording, checkpointing, and saving never fail.
Lock Screen banner presentation is self-contained and independent of Dynamic Island
availability; interactions route safely to the active run screen (`slorun://run/active`)
without destructive or silent-start extension actions.

### Privacy-Preserving Widget Snapshots & App Group Fallback

`WidgetSnapshotGenerator` and `WidgetSyncCoordinator` write a minimal versioned JSON
snapshot (`widget-snapshot-v1.json`, `<= 32 KB`, atomic + file protection + backup
exclusion) containing current-week distance/runs/active duration/7-day buckets, next
active-plan workout, and latest saved run summary — excluding GPS routes, coordinates,
HealthKit identifiers, and profile identity. `WidgetSnapshotStore` prefers the shared
App Group container (`group.slowrunnn.Slorun`) and falls back safely to private
`Application Support` in the host app (or honest unavailable/Quick Run states in the
extension) when App Group provisioning is inactive. `SlorunWidgetBundle` provides
`WeeklyProgressWidget`, `NextWorkoutWidget`, `LatestActivityWidget`, and
`QuickRunWidget` across Home Screen and Lock Screen families, with coalesced
`WidgetCenter` reloads and calendar midnight boundary timeline transitions.

### Local Training Reminders, App Intents & Deep Link Router

`TrainingReminderPlanner` and `TrainingReminderCoordinator` reconcile bounded (`<= 24`)
`UserNotifications` calendar reminders strictly for upcoming uncompleted, non-skipped,
non-rest workouts in an `.active` training plan, adapting to time-zone changes and
never requesting permission without an explicit user toggle or mutating training
records on delivery. `SlorunAppIntents` provides eight foreground-opening `AppIntent`s
and `SlorunShortcutsProvider` phrases routed through `PendingNavigationQueue` and
`AppNavigationRouter`, validating all parameters, handling deleted records gracefully,
and protecting in-flight recording sessions. Full validation and owner provisioning
requirements: `docs/SLR_E001_VALIDATION.md`.

## SLR-E-002 personal experience and local data

`AppRootView` evaluates onboarding after the local store and recovery checkpoint
are available. Existing runs, training, profile data, recovery state or historical
preference keys establish an upgrade. First-run progress and outcomes use
`app.onboarding.v1`. Deep links wait while first-run onboarding is visible and
then pass through the normal router. The welcome guide is also available in Profile.

`RunPreferences` owns appearance, running and platform preferences, and optional
weekly distance, active duration and count targets. Targets use `RunStatistics`
for the active calendar week and store canonical units. The app applies a root
color scheme. Widgets and Live Activities use system appearance. English and
Turkish compile from native catalogs and iOS manages the per-app language.

Profile → Data & Privacy owns file creation, restore review and confirmed scoped
deletion. Saved Run Details offers individual JSON, CSV and GPX exports and the
optional summary card. Export and backup workers read through independent SwiftData
contexts off the main actor. Files are generated in protected app-owned temporary
directories and surfaced to the iOS share sheet by explicit action. Backup import
decodes and validates a bounded standalone JSON document before review. No live
SQLite files or external file references are part of the contract.

Restore performs an insert-only record merge on the same main-actor SwiftData
context used by the app. Existing identifiers take precedence. Identical records
are skipped. Material conflicts are shown for acknowledgement. The importer can
skip an entire plan when a scheduled workout identifier is occupied and clears
missing or incompatible links on newly inserted scheduled workouts. Active plan
collisions import paused. A single save commits runs, plans, scheduled workouts
and custom definitions together, with rollback on failure. Profile and preferences
are optional independently persisted sections. A failed optional profile write
is displayed after the record merge. Deletion and restore refresh shared stores,
advance the revision and reconcile downstream analytics, recommendations, widgets,
navigation and reminders.

`RunSchemaV6` adds optional total and paused duration on the run row and a versioned
authoritative session timing payload on its content model. V1–V5 model definitions
are unchanged. New completed runs retain monotonic totals and observed pause/resume
events, with original wall-clock timestamps. Older records and recovered sessions
without this information do not acquire synthetic events. HealthKit continues
using the explicit active duration and existing sync identifiers and route
segmentation. Migration, restore and HealthKit execution still require runtime
validation. See [SLR-E-002 validation](SLR_E002_VALIDATION.md) for the file
contracts, merge rules and deferred checks.
