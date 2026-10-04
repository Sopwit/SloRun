# Slorun architecture

Slorun is an iPhone-first, native SwiftUI running application. The foundation uses
Xcode 27, the installed Swift 6.4 compiler in Swift 6 language mode, and an iOS 17
minimum. Development favors local-first data ownership and minimal dependencies.
No running, persistence, networking, or platform integrations exist yet.

## Current structure

- `Slorun/App`: app entry point and root SwiftUI view; future composition belongs here.
- `Slorun/Resources`: shared asset catalog.
- `SlorunTests/App`: Swift Testing foundation smoke test.

Introduce these directories only with real implementation:

- `Features`: feature views, presentation state, and view models where useful.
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
MapKit and Swift Charts presentation belongs in its consuming feature. SwiftData,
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
and premature module extraction. Keep the greeting and placeholder assets until
a later phase explicitly changes them.
