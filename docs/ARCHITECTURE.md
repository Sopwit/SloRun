# Slorun architecture

Slorun is an iPhone-first, native SwiftUI running application. The foundation uses
Xcode 27, the installed Swift 6.4 compiler in Swift 6 language mode, and an iOS 17
minimum. Development favors local-first data ownership and minimal dependencies.
No real tracking, persistence, networking, or platform integrations exist yet.

## Current structure

- `Slorun/App`: app entry point, type-safe AppTab metadata, and native five-tab shell.
  Each destination owns an independent NavigationStack; Run opens preparation only.
- `Slorun/Features`: Home, Plan, Run, Progress, Profile, and shared WorkoutDetail UI.
  Run additionally contains the complete sample session and detail experience.
  No recording, analytics engine, account state, or platform integrations exist.
- `Slorun/DesignSystem`: spacing (4–32 points), radius (12/16 points), and semantic
  theme access. Native system typography and controls remain in use.
  AccentColor uses sRGB #244A73 in light mode and #8DB4DC in dark mode.
  Text literals use SwiftUI localization-compatible APIs; the initial UI is English.
- `Slorun/Resources`: shared asset catalog.
- `SlorunTests/App`: Swift Testing foundation smoke test.

Introduce these directories only with real implementation:

- `Domain`: business models, rules, and repository contracts without UI or platform dependencies.
- `Infrastructure`: concrete platform services and persistence implementations.

## Dependency direction

App composes features and infrastructure. Features depend on domain contracts;
infrastructure implements them. Domain does not depend on SwiftUI, persistence,
or platform-service implementations. Keep one app module until a concrete second
consumer justifies extracting shared code.

## State and concurrency

Use SwiftUI state for simple presentation. Introduce main-actor `@Observable`
view models for workflows that benefit from independent testing. Do not require
MVVM for every view. The app defaults to MainActor isolation and enables
approachable concurrency in Swift 6 mode. Future domain and service code must
explicitly choose appropriate isolation; do not accidentally put expensive work
on the main actor. Use async/await, cancellation, actors, and Sendable according
to ownership. Do not suppress concurrency diagnostics or introduce unsafe escape
hatches to satisfy the compiler.

## Future platform boundaries

Wrap Core Location, HealthKit, and WatchConnectivity behind narrowly scoped,
injectable services when implemented. Persistence implementations will belong in
Infrastructure; domain repository contracts should express actual use cases.
MapKit presentation belongs in its consuming feature. Swift Charts is used only
for the Progress sample distance chart. SwiftData,
ActivityKit, WidgetKit, and watchOS support is planned, not implemented. Gate APIs
newer than iOS 17 and introduce extension targets only when needed.

## Testing and scope

The shared Slorun scheme runs the hosted SlorunTests target with Swift Testing.
The initial smoke test checks root composition and testable module access; it is
not a UI rendering test. Add meaningful business tests with business logic and
inject platform dependencies for deterministic tests. No UI test target exists.
Validate Debug, Release, and unit tests after foundation changes. The deployment
minimum is compile-checked; runtime validation currently uses the available iOS
27 simulator and does not establish iOS 17 runtime coverage.

Avoid empty placeholder folders, speculative protocols, generic repositories,
and premature module extraction. The original greeting is replaced by the Home
introduction. App icon artwork remains deferred. Root previews cover light, dark, and accessibility text.

## Mock Run experience

RunSessionModel is a feature-local, main-actor observable state machine: preparing,
countdown, active, paused, finishConfirmation, completed. Invalid actions are
ignored. Confirmation cancellation returns to paused; Resume is explicit.
RunPreparationView presents RunSessionView full-screen, hiding normal tabs and
disabling interactive dismissal. Cancel or Done returns to preparation; details
are pushed within the session navigation stack and also offer Done.

RunSessionSnapshot is immutable presentation data. RunDemoData is the single
fixture source; splits agree with total distance/time, giving a rounded average
pace of 5:25/km. Metrics never update live. The view's cancellable countdown Task
only paces 3–2–1–GO; it is not a running timer. State transitions are tested without
sleeps. The initial experience uses kilometers; unit selection is deferred.

SlorunPrimaryButtonStyle is reused by preparation, session, and completion.
RunMetricView remains Run-local and combines label, value, and unit for
accessibility. Layouts scroll at large text sizes; run controls have at least
64-point targets. Reduce Motion disables countdown animation. State headings
receive accessibility focus without treating sample metrics as live regions.

All session screens identify demo data. Finish only opens a sample result; no
activity is stored. GPS, location permissions, maps, health sensors, elevation,
and the future running engine are explicitly absent. Progress now has a native
Swift Charts presentation; Run Detail still has no charts. No service or
repository abstraction is introduced.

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
the system. Health, privacy, and About screens explain actual prototype behavior;
there is no account, connection, permission prompt, or stored preference.

Views have light/dark/large-text previews; Home includes empty history and Plan
includes no-plan previews. There are no asynchronous data loads or backend errors
to simulate. Domain, Infrastructure, services, and repositories remain absent.
