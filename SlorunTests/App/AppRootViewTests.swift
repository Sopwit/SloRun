import SwiftUI
import Testing
@testable import Slorun

struct AppRootViewTests {
    @Test @MainActor
    func rootViewComposesWithoutPlatformDependencies() {
        // Host the stateful shell instead of reading body outside SwiftUI.
        let host = UIHostingController(rootView: AppRootView())
        host.loadViewIfNeeded()
        #expect(host.isViewLoaded)
    }
}
