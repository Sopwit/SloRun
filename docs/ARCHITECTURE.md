# Slorun architecture

Slorun is an iPhone-first, native SwiftUI running application. The foundation uses
Xcode 27, the installed Swift 6.4 compiler in Swift 6 language mode, and an iOS 17
minimum. Development favors local-first data ownership and minimal dependencies.
Phase 2 implements real iPhone outdoor recording with Core Location. Phase 3 adds
native MapKit live and completed route presentation. Persistence, HealthKit, app
networking, and watch support remain deferred.

## Current structure

- `Slorun/App`: app entry point, type-safe AppTab metadata, and native five-tab shell.
  Each destination owns an independent NavigationStack; Run opens preparation only.
- `Slorun/Features`: Home, Plan, Run, Progress, Profile, and shared WorkoutDetail UI.
  Run contains real preparation, countdown, active/paused recording, completion, and
  detail presentation. Explicit sample fixtures remain shared by Home and Progress.
- `Slorun/Core/Location`: native location adapter, plain location samples, and quality filter.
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
Force quitting, process termination, or device restart loses the in-memory run. Simulator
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
and accepted route-point count. A completed run remains in RunSessionModel and Review Last
Run after Done, for the current app session only. Starting another run replaces that result
on completion. Sample historical activities remain labeled sample; real runs never use
fixture fallback and are not inserted into the prototype history or Progress analytics.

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

Persistence/SwiftData, HealthKit/heart rate, watchOS/connectivity,
weather, accounts/backend/social, widgets/Live Activities, and coaching remain deferred.
Swift Charts continues to render only the sample Progress chart. Add platform wrappers
only when those integrations exist. No third-party dependencies were introduced.

## Cohesive Phase 1 screens

Home, Plan, and WorkoutDetail consume WorkoutPresentation and PlanDemoData's fixed
October 5–11 sample week, with October 7 designated as today. The sample intervals
structure totals 38 minutes (three recoveries between four repetitions).
WorkoutCard is shared by Home and Plan and remains workout-specific. Home's
Start Workout previews this content; it does not execute it. Free Run invokes an
AppRootView callback that selects the existing Run tab without starting a session.

RunDemoData.recent is the common three-run history. Home and Progress reuse
RunSummaryRow and RunDetailView with RunSessionSnapshot. Done is optional in the
detail view: session callers supply it; history uses native back navigation.
No persistence-facing activity model is added.

ProgressDemoData computes sample period totals and daily distances from that
history: week-to-date (October 5–7), month-to-date (October 1–7). Prior-period
comparisons are explicit fixed fixtures over equivalent elapsed periods. Home
uses the same weekly summary. The native Swift Charts bar chart has an accessible
summary and exact daily values as text; accessibility text sizes use the textual
representation alone. Records are sample presentation data, not detected records.

ProfileDemoData references the shared goal and uses a fictional identity. Units
and shoes are informational fixtures, not editable settings. Appearance follows
the system. Health, privacy, and About screens explain the current recording and in-memory storage
behavior. There is no account, Health connection, or stored preference.

Views have light/dark/large-text previews; Home includes empty history and Plan
includes no-plan previews. There are no backend data loads. LocationService is the implemented native service;
repositories and permanent storage remain absent.
