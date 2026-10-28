import SwiftUI
import WatchKit

@MainActor
final class WatchRuntime {
    static let shared = WatchRuntime()
    let service: WatchWorkoutService
    let model: WatchWorkoutModel
    private init() {
        let service = WatchWorkoutService()
        self.service = service
        model = WatchWorkoutModel(backend: service)
    }
}

@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        Task { await WatchRuntime.shared.model.recover() }
    }
}

@main
struct SlorunWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    private let runtime = WatchRuntime.shared
    var body: some Scene {
        WindowGroup {
            WatchWorkoutView(model: runtime.model)
                .task { await runtime.model.recover() }
        }
    }
}
