import SwiftUI

struct AppRootView: View {
    @State private var profile: LocalProfileStore
    @State private var recovery: RunCheckpointStore
    @State private var trainingIntent = TrainingRunIntent()
    @State private var preferences: RunPreferences
    private let injectedStore: RunStore?
    @State private var fallbackStorage: RunStorage?
    init(store: RunStore? = nil) {
        let isolated = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        let isolatedDefaults = isolated ? UserDefaults(suiteName: "slorun.isolated.\(UUID().uuidString)") ?? .standard : .standard
        _profile = State(initialValue: LocalProfileStore(transient: isolated))
        _recovery = State(initialValue: RunCheckpointStore(transient: isolated))
        _preferences = State(initialValue: RunPreferences(defaults: isolatedDefaults))
        injectedStore = store
        // Avoid double-owning RunStorage when SlorunApp injects the production store.
        _fallbackStorage = State(initialValue: store == nil ? RunStorage(inMemory: isolated) : nil)
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .home

    var body: some View {
        if let store = injectedStore ?? fallbackStorage?.store {
            TabView(selection: $selection) {
                NavigationStack { HomeView(openRun: { selection = .run }) }
                    .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.systemImage) }
                    .tag(AppTab.home)
                NavigationStack { PlanView() }
                    .tabItem { Label(AppTab.plan.title, systemImage: AppTab.plan.systemImage) }
                    .tag(AppTab.plan)
                NavigationStack { RunPreparationView(store: store, checkpoints: recovery) }
                    .tabItem { Label(AppTab.run.title, systemImage: AppTab.run.systemImage) }
                    .tag(AppTab.run)
                NavigationStack { ProgressView() }
                    .tabItem { Label(AppTab.progress.title, systemImage: AppTab.progress.systemImage) }
                    .tag(AppTab.progress)
                NavigationStack { ProfileView() }
                    .tabItem { Label(AppTab.profile.title, systemImage: AppTab.profile.systemImage) }
                    .tag(AppTab.profile)
            }
            .tint(SlorunTheme.accent)
            .environment(store)
            .environment(preferences)
            .environment(trainingIntent)
            .environment(profile)
            .environment(recovery)
            .environment(\.distanceFormat, DistanceFormat(unit: preferences.distanceUnit))
            .onChange(of: trainingIntent.requestID) { _, _ in selection = .run }
            .onChange(of: scenePhase) { _, phase in if phase == .active { store.refresh() } }
        } else if let fallbackStorage { StorageUnavailableView(retry: fallbackStorage.retry) }
    }
}

#Preview("Light") { AppRootView() }
#Preview("Dark") { AppRootView().preferredColorScheme(.dark) }
#Preview("Large text") { AppRootView().environment(\.dynamicTypeSize, .accessibility3) }
