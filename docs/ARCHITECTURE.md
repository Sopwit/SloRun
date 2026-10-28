# Slorun architecture

Slorun is an iPhone-first, native SwiftUI running application. The foundation uses
Xcode 27, the installed Swift 6.4 compiler in Swift 6 language mode, and an iOS 17
minimum. Development favors local-first data ownership and minimal dependencies.
Phase 2 implements real iPhone outdoor recording with Core Location. Phase 3 adds
native MapKit live and completed route presentation. Phase 4 adds on-device SwiftData
persistence and real History/Home/Progress. Phase 5 adds optional Apple Health export. App networking and watch support remain deferred.

## Current structure

- `Slorun/App`: app entry point, type-safe AppTab metadata, and native five-tab shell.
  Each destination owns an independent NavigationStack; Run opens preparation only.
- `Slorun/Features`: Home, Plan, Run, Progress, Profile, and shared WorkoutDetail UI.
  Run contains real preparation, countdown, active/paused recording, completion, and
  detail presentation. History, Home and Progress use stored real runs. Plan/profile
  retain explicitly labeled prototype fixtures.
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
3-meter distanceFilter during an ongoing run, automatic pausing disabled, and visible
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
unrelated background modes, automatic restart, or relaunch recovery is implemented.
Force quitting, process termination, or device restart loses an unfinished in-memory run.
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

Real-time heart rate, watchOS/connectivity, weather, accounts/backend/social,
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

PlanDemoData and WorkoutPresentation retain the fixed October 2026 training prototype.
Home's sample-plan preview is explicitly separate from real activity. Profile retains a
fictional sample identity and offers real Apple Health configuration, while privacy/about explain local
storage honestly. RunDemoData and ProgressDemoData remain useful test/preview fixtures;
production Home/Progress/history never use them as user activity. Native charts provide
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
