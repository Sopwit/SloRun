import SwiftUI
import Testing
@testable import Slorun

struct AppRootViewTests {
    @Test @MainActor
    func rootViewComposesWithoutPlatformDependencies() {
        let root = AppRootView()
        // Exercise root composition without sensors, storage, or permissions.
        _ = root.body
    }
}
