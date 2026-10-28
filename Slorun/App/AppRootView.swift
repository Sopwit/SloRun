import SwiftUI

struct AppRootView: View {
    @State private var trainingIntent = TrainingRunIntent()
    @State private var preferences = RunPreferences()
    @State private var storage: RunStorage
    init(store: RunStore? = nil) {
        _storage = State(initialValue: RunStorage(store: store, inMemory: true))
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .home

    var body: some View {
        if let store = storage.store {
            TabView(selection: $selection) {
                NavigationStack { HomeView(openRun: { selection = .run }) }
                    .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.systemImage) }
                    .tag(AppTab.home)
                NavigationStack { PlanView() }
                    .tabItem { Label(AppTab.plan.title, systemImage: AppTab.plan.systemImage) }
                    .tag(AppTab.plan)
                NavigationStack { RunPreparationView(store: store) }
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
            .onChange(of: trainingIntent.requestID) { _, _ in selection = .run }
            .onChange(of: scenePhase) { _, phase in if phase == .active { store.refresh() } }
        } else { StorageUnavailableView(retry: storage.retry) }
    }
}

#Preview("Light") { AppRootView() }
#Preview("Dark") { AppRootView().preferredColorScheme(.dark) }
#Preview("Large text") { AppRootView().environment(\.dynamicTypeSize, .accessibility3) }
