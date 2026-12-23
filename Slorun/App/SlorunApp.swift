import SwiftUI

@main
struct SlorunApp: App {
    init() {
        // Register synchronously during launch, including background mirroring launches,
        // before any SwiftData container construction. No authorization is requested.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
           NSClassFromString("XCTestCase") == nil,
           ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" {
            WatchMirrorReceiver.shared.register()
            TrainingNotificationDelegate.shared.register()
        }
        _storage = State(initialValue: RunStorage(inMemory:
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
            || NSClassFromString("XCTestCase") != nil))
    }
    // Test hosts and previews must never open the production database.
    @State private var storage: RunStorage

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
