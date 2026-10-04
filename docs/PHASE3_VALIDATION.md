# Phase 3 validation — native MapKit routes

Validated October 4, 2026 using Xcode 27 / Swift 6 language mode and iOS 27 Simulator.
The deployment target remains iOS 17, iPhone only. No physical-device validation was
performed by Codex. No commit or push was made. Personal-Brain CLI was unavailable;
the user-supplied Slorun workspace and repository architecture were used.

## Files

Created:

- `Slorun/Features/Run/Maps/RunRouteGeometry.swift`
- `Slorun/Features/Run/Maps/RunRouteMapView.swift` (live and completed map views)
- `SlorunTests/Run/RunRouteTests.swift`
- `docs/PHASE3_VALIDATION.md`

Modified:

- `Slorun/Features/Run/RunSessionModel.swift`: append accepted points to presentation geometry; reset it with the session.
- `Slorun/Features/Run/RunSessionView.swift`: Metrics / Map picker; shared persistent recording controls.
- `Slorun/Features/Run/RunDetailView.swift`: completed route map between summary and splits; honest sample/empty states.
- `Slorun/Features/Profile/ProfileView.swift`: accurate Apple Maps availability copy.
- `docs/ARCHITECTURE.md`: implemented route flow, camera ownership, and deferred boundaries.

The running engine, LocationService, LocationFilter, RunSessionSnapshot, signing,
capabilities, deployment target, project configuration, and dependencies are unchanged.
Snapshot already retained the immutable RecordedRun with semantic segment IDs.

## Implementation

Core Location → LocationService → LocationFilter → RunTracker → accepted route segments
→ RunSessionSnapshot (completed) / RunSessionModel (live) → map presentation → MapKit.

Only a successful tracker acceptance appends geometry. Coordinates, contiguous segment
arrays, endpoints, accepted accuracy, and bounds are cached at that boundary. Semantic
IDs, not a guessed distance threshold, split the route after pauses or GPS interruptions.
Each segment with >=2 points gets one five-point Slorun-accent MapPolyline. Single-point
segments have no fabricated line, and no view/annotation is created for each route point.
A defensive invalid coordinate cannot leak or bridge omitted data.

Live Maps follow the latest accepted position on entry. Manual pan/zoom turns follow off;
Recenter restores it. Native camera callbacks retain the actual zoom distance. Following
centers without repeated animation. Marker/accuracy circle use the accepted fix, never
MapKit's independent raw user location. Paused or stale positions are explicitly labeled.
No accepted points means an unavailable state and disabled Recenter, with no default city.

Completed maps fit cached bounds with 35% padding and a 250-meter minimum extent. Native
start and finish markers have text labels and play/checkered-flag symbols. Coincident
endpoints use one combined label; fewer than two points omit endpoint markers. Samples
without coordinates show no map. Data remains in memory for the current app session only.

Coordinate projection and grouping are incremental; completed construction is linear.
No whole-track conversion/grouping runs on the one-second metrics refresh. SwiftUI MapKit
still updates the affected native overlay as accepted fixes arrive. The 10,000-point test
checks complete ordered retention, not device FPS, battery, or a production benchmark.

Native typography, system appearances, accessible position/accuracy/route captions,
start/finish labels, Recenter hint, and existing metric labels are retained. Maps have
independent fixed heights; their surrounding text can grow and scroll. Accessibility
text sizes stack status and Recenter vertically. Pause/resume/finish remain in the bottom
safe-area inset. No decoration, fake pace colors, or third-party map dependency was added.

## Automated checks

- Debug simulator build: passed.
- Release simulator build: passed.
- Full hosted Swift Testing run: 34 tests in 6 suites passed, including all 29 Phase 2 tests.
- Swift compiler/concurrency warnings and errors: none in final build/test logs.
- `git diff --check`: passed.
- No package, library, project-setting, or core engine change.

New tests cover continuous coordinate order and endpoints; fit bounds containing the
route; multiple semantic segments including repeated source IDs; empty/invalid geometry;
multiple real pause/resume cycles without empty segments; rejected/paused samples excluded;
completed snapshot preserving route IDs; session reset retaining the completed snapshot;
and 10,000 points across five segments without simplification.

Logs: `/private/tmp/slorun-phase3-debug.log`, `/private/tmp/slorun-phase3-release.log`,
`/private/tmp/slorun-phase3-tests.log`. Tests run on the separate iPhone 17 simulator so
that the iPhone 18 Pro recording flow could be inspected without a test-host relaunch.

## Simulator validation

Used `simctl location … start --speed=3 --interval=1` with geographic waypoints delivered
through the real Core Location service. No runtime demo route or production mock GPS.

Observed:

- Metrics is the initial session display; Metrics ↔ Map preserves the running session.
- Accepted moving positions produce a growing polyline and centered runner marker.
- Pan disables follow and exposes its status; manual double-tap zoom is retained
  when Recenter restores centered following.
- Pausing keeps the marker and route fixed while the simulator's GPS keeps moving.
- Resuming creates a visible disconnected segment; no straight pause line.
- Revoking location access keeps the run active, retains the last accepted geometry,
  and labels the position unavailable/stale. Restoring access recovers automatically.
- Completion/detail displayed 0.72 km, 4:32 active time, 243 accepted GPS points in
  three segments (pause and permission interruption). Both endpoints fit the viewport,
  with accessible “Run start” and “Run finish” markers and visible gaps.
- Apple imagery initially loaded as a grid, then loaded normally; overlays remained
  independent of tile loading. No offline-map capability is implied.
- Sample history detail displayed “No recorded route for this sample activity.”
  and no MapKit view or invented coordinates.
- Light/dark standard maps and native recording controls rendered appropriately.
- Maximum accessibility text size with Increase Contrast exposed a compressed-map /
  wrapped-Recenter issue; fixed by independent map height and vertically stacked controls.
  The corrected live map, marker, Recenter, and Pause were inspected at that size.
- A run with no accepted fixes showed the honest empty route state and disabled Recenter;
  supplying fresh moving fixes automatically changed it into the live map.

Accessibility tree inspection verifies labels and captions. This is not a physical
VoiceOver or external-keyboard test. iOS 17 API availability was checked and builds use
that deployment minimum, but only the installed iOS 27 runtime was exercised.

## Physical iPhone checklist (required)

1. Outdoors, start a run and switch Metrics → Map; walk/run and check the actual route.
2. Pan/zoom and confirm the map stays put; Recenter and check follow resumes at that zoom.
3. Pause, move, Resume, continue in another direction; check that the pause gap has no line.
4. Briefly background/lock, reopen, and confirm tracking and map continuity.
5. Finish; inspect the complete fit, start/finish labels, GPS gaps, and absence of pause bridges.
6. Repeat with poor GPS/network conditions, light/dark, larger text, increased contrast,
   VoiceOver, and external-keyboard focus. Check long-run responsiveness and battery use.

## Deferred / next step

No SwiftData or permanent history/persistence, HealthKit/heart rate, Apple Watch,
WatchConnectivity, planning/directions, offline/downloadable maps, heatmaps, elevation or
weather overlays, social sharing, GPX import/export, backend/cloud sync, or third-party maps.

Perform the physical checklist and review Phase 3 before approving any next phase.
