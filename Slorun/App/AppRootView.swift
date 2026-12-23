import SwiftUI
import UIKit

struct AppRootView: View {
    @State private var location: LocationService
    @State private var weather: RunWeather
    @State private var profile: LocalProfileStore
    @State private var recovery: RunCheckpointStore
    @State private var trainingIntent = TrainingRunIntent()
    @State private var preferences: RunPreferences
    @State private var assistant: RunAssistantCoordinator
    @State private var dismissedRecommendations = RecommendationDismissalStore()
    @State private var analytics = AnalyticsCoordinator()
    @State private var liveActivities = RunLiveActivityController()
    @State private var widgetSync = WidgetSyncCoordinator()
    @State private var reminders = TrainingReminderCoordinator()
    @State private var navigationRouter = AppNavigationRouter()
    private let pendingNavigationQueue = PendingNavigationQueue.shared
    private let injectedStore: RunStore?
    private let allowsFirstRunOnboarding: Bool
    @State private var fallbackStorage: RunStorage?

    init(store: RunStore? = nil, weatherProvider: (any RunWeatherProvider)? = nil) {
        let isolated = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        let isolatedDefaults = isolated
            ? UserDefaults(suiteName: "slorun.isolated.\(UUID().uuidString)") ?? .standard
            : .standard
        _location = State(initialValue: LocationService())
        _weather = State(initialValue: RunWeather(provider: weatherProvider ?? (isolated ? nil : NativeWeatherProvider.configured())))
        _profile = State(initialValue: LocalProfileStore(transient: isolated))
        _recovery = State(initialValue: RunCheckpointStore(transient: isolated))
        _preferences = State(initialValue: RunPreferences(defaults: isolatedDefaults))
        _assistant = State(initialValue: RunAssistantCoordinator())
        injectedStore = store
        allowsFirstRunOnboarding = !isolated
        // Avoid double-owning RunStorage when SlorunApp injects the production store.
        _fallbackStorage = State(initialValue: store == nil ? RunStorage(inMemory: isolated) : nil)
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .home

    var body: some View {
        if let store = injectedStore ?? fallbackStorage?.store {
            configuredRoot(store: store)
        } else if let fallbackStorage {
            StorageUnavailableView(retry: fallbackStorage.retry)
        }
    }

    private func configuredRoot(store: RunStore) -> some View {
        withSharedEnvironment(
            rootContent(store: store)
                .safeAreaInset(edge: .top) {
                    statusNoticeBanner
                }
                .sheet(item: $navigationRouter.presentedDestination) { destination in
                    withSharedEnvironment(
                        NavigationStack {
                            routedDestinationView(for: destination, store: store)
                        },
                        store: store
                    )
                },
            store: store
        )
        .preferredColorScheme(preferences.appearance.preferredColorScheme)
        .onOpenURL { url in
            if case .presentFirstRun = onboardingDecision(store: store),
               case .success(let route) = SlorunDeepLinkParser.parse(url) {
                pendingNavigationQueue.enqueue(route)
                return
            }
            _ = navigationRouter.handle(
                url: url,
                store: store,
                recovery: recovery,
                trainingIntent: trainingIntent,
                selection: &selection
            )
        }
        .onChange(of: pendingNavigationQueue.revision, initial: true) { _, _ in
            drainPendingNavigation(store: store)
        }
        .onChange(of: trainingIntent.requestID) { _, _ in
            if !navigationRouter.isSessionInFlight {
                navigationRouter.presentedDestination = nil
                selection = .run
            }
        }
        .onChange(of: preferences.assistant.voiceEnabled) { _, enabled in
            if !enabled { assistant.cancelForDisabledVoice() }
        }
        .onChange(of: store.dataRevision, initial: true) { _, _ in
            analytics.pruneInvalidatedCaches(revision: store.dataRevision, validRunIDs: Set(store.history.map(\.id)))
            LocalBackupService.sanitizeNavigationDestinationIfNeeded(router: navigationRouter, store: store)
            syncPlatformServices(store: store)
        }
        .onChange(of: preferences.distanceUnit) { _, _ in
            widgetSync.sync(store: store, preferences: preferences)
        }
        .onChange(of: preferences.platform) { _, updated in
            widgetSync.sync(store: store, preferences: preferences)
            reminders.scheduleReconcile(preferences: updated, store: store)
        }
        .onChange(of: scenePhase) { _, phase in
            handleScenePhaseChange(phase, store: store)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            syncPlatformServices(store: store)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name.NSSystemTimeZoneDidChange)) { _ in
            syncPlatformServices(store: store)
        }
        .onChange(of: preferences.showWeather) { _, enabled in
            if !enabled { weather.clear() }
        }
        .onChange(of: location.authorization) { _, authorization in
            if authorization != .precise { weather.clear() }
        }
        .task {
            if !navigationRouter.isSessionInFlight {
                liveActivities.cleanupOrphanedActivities(keepingSessionID: nil)
            }
        }
        .task(id: weather.discardAt) {
            guard let discardAt = weather.discardAt else { return }
            do { try await Task.sleep(for: .seconds(max(0, discardAt.timeIntervalSinceNow))) }
            catch { return }
            weather.expire(at: .now)
        }
    }

    private func onboardingDecision(store: RunStore) -> OnboardingPresentationPolicy.Decision {
        guard allowsFirstRunOnboarding else { return .alreadyCompleted }
        return OnboardingPresentationPolicy.evaluate(
            onboarding: preferences.onboarding,
            hadPreExistingPreferences: preferences.hadPreExistingPreferenceKeysOnInit,
            hasSavedRunsOrIssues: !store.history.isEmpty || store.historyError != nil || store.invalidSummaryCount > 0,
            hasTrainingPlansOrCustomWorkouts: !store.training.plans.isEmpty || !store.workoutLibrary.workouts.isEmpty
                || store.training.error != nil || store.training.invalidPlanCount > 0
                || store.workoutLibrary.error != nil || store.workoutLibrary.invalidWorkoutCount > 0,
            hasLocalProfileOrIssue: profile.profile != nil || profile.issue != nil,
            hasRecoveryCheckpointOrIssue: recovery.blocksNewRun,
            isSessionInFlight: navigationRouter.isSessionInFlight
        )
    }

    @ViewBuilder
    private func rootContent(store: RunStore) -> some View {
        switch onboardingDecision(store: store) {
        case .presentFirstRun(let step):
            OnboardingView(initialStep: step) { drainPendingNavigation(store: store) }
        case .autoSatisfyExistingInstallation:
            tabShell(store: store).task { preferences.satisfyOnboardingForExistingInstallation() }
        default:
            tabShell(store: store)
        }
    }

    private func tabShell(store: RunStore) -> some View {
        TabView(selection: $selection) {
            NavigationStack { HomeView(openRun: { selection = .run }, weatherAuthorized: location.authorization == .precise) }
                .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.systemImage) }
                .tag(AppTab.home)
            NavigationStack { PlanView() }
                .tabItem { Label(AppTab.plan.title, systemImage: AppTab.plan.systemImage) }
                .tag(AppTab.plan)
            NavigationStack { RunPreparationView(store: store, checkpoints: recovery, location: location) }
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

    private func withSharedEnvironment<Content: View>(_ content: Content, store: RunStore) -> some View {
        content
            .tint(SlorunTheme.accent)
            .environment(store)
            .environment(preferences)
            .environment(trainingIntent)
            .environment(profile)
            .environment(recovery)
            .environment(weather)
            .environment(assistant)
            .environment(dismissedRecommendations)
            .environment(analytics)
            .environment(liveActivities)
            .environment(widgetSync)
            .environment(reminders)
            .environment(navigationRouter)
            .environment(\.distanceFormat, DistanceFormat(unit: preferences.distanceUnit))
    }

    @ViewBuilder
    private var statusNoticeBanner: some View {
        if let notice = navigationRouter.statusNotice, !navigationRouter.isSessionInFlight {
            HStack(alignment: .firstTextBaseline, spacing: SlorunSpacing.small) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(SlorunTheme.accent)
                Text(notice)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    navigationRouter.dismissNotice()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Dismiss notice")
            }
            .padding(SlorunSpacing.medium)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SlorunRadius.compact, style: .continuous))
            .padding(.horizontal, SlorunSpacing.standard)
            .padding(.top, SlorunSpacing.extraSmall)
        }
    }

    private func syncPlatformServices(store: RunStore) {
        widgetSync.sync(store: store, preferences: preferences)
        reminders.scheduleReconcile(preferences: preferences.platform, store: store)
    }

    private func handleScenePhaseChange(_ phase: ScenePhase, store: RunStore) {
        guard phase == .active else { return }
        location.refreshAuthorization()
        weather.expire(at: .now)
        store.refresh()
        if !navigationRouter.isSessionInFlight {
            liveActivities.cleanupOrphanedActivities(keepingSessionID: nil)
        }
        syncPlatformServices(store: store)
        drainPendingNavigation(store: store)
    }

    private func drainPendingNavigation(store: RunStore) {
        if case .presentFirstRun = onboardingDecision(store: store) { return }
        let actions = pendingNavigationQueue.drainAll()
        for action in actions {
            _ = navigationRouter.handle(
                action: action,
                store: store,
                recovery: recovery,
                trainingIntent: trainingIntent,
                selection: &selection
            )
        }
    }

    @ViewBuilder
    private func routedDestinationView(
        for destination: AppNavigationDestination,
        store: RunStore
    ) -> some View {
        switch destination {
        case .recordedRun(let runID):
            StoredRunDetailView(id: runID) {
                navigationRouter.presentedDestination = nil
            }
        case .trainingPlan(let planID):
            TrainingPlanDetailView(id: planID)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { navigationRouter.presentedDestination = nil }
                    }
                }
        case .scheduledWorkout(let planID, let workoutID):
            TrainingWorkoutDetailView(planID: planID, workoutID: workoutID)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { navigationRouter.presentedDestination = nil }
                    }
                }
        case .structuredWorkout(let workoutID):
            if let workout = store.workoutLibrary.workout(id: workoutID) {
                StructuredWorkoutDetailView(workout: workout)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { navigationRouter.presentedDestination = nil }
                        }
                    }
            } else {
                ContentUnavailableView(
                    "Workout unavailable",
                    systemImage: "list.bullet.rectangle",
                    description: Text("This structured workout is no longer available.")
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { navigationRouter.presentedDestination = nil }
                    }
                }
            }
        case .interruptedRunRecovery:
            RunRecoveryView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { navigationRouter.presentedDestination = nil }
                    }
                }
        }
    }
}

#Preview("Light") { AppRootView() }
#Preview("Dark") { AppRootView().preferredColorScheme(.dark) }
#Preview("Large text") { AppRootView().environment(\.dynamicTypeSize, .accessibility3) }
