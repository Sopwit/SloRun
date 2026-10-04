import SwiftUI

@main
struct SlorunApp: App {
    // Test hosts and previews must never open the production database.
    @State private var storage = RunStorage(inMemory:
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        || NSClassFromString("XCTestCase") != nil)

    var body: some Scene {
        WindowGroup {
            if let store = storage.store {
                AppRootView(store: store)
            } else {
                StorageUnavailableView(retry: storage.retry)
            }
        }
    }
}

struct StorageUnavailableView: View {
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Local storage unavailable", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("Slorun could not open your saved runs. Your data has not been reset. Retry opening local storage.")
        } actions: {
            Button("Retry", action: retry).buttonStyle(.borderedProminent)
        }
    }
}
