import SwiftUI

struct AppRootView: View {
    @State private var selection: AppTab = .home

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack { HomeView(openRun: { selection = .run }) }
                .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.systemImage) }
                .tag(AppTab.home)
            NavigationStack { PlanView() }
                .tabItem { Label(AppTab.plan.title, systemImage: AppTab.plan.systemImage) }
                .tag(AppTab.plan)
            NavigationStack { RunPreparationView() }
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
    }
}

#Preview("Light") { AppRootView() }
#Preview("Dark") { AppRootView().preferredColorScheme(.dark) }
#Preview("Large text") { AppRootView().environment(\.dynamicTypeSize, .accessibility3) }
