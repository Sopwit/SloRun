import SwiftUI

struct RunPreparationView: View {
    @Environment(RunCheckpointStore.self) private var recovery: RunCheckpointStore?
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    @Environment(\.distanceFormat) private var format
    @Environment(RunPreferences.self) private var preferences
    @State private var goal: RunGoal = .open
    @State private var previousDefault: RunGoal?
    @Environment(RunStore.self) private var store
    private let mirror: WatchMirrorReceiver
    @State private var model: RunSessionModel
    init(store: RunStore, checkpoints: RunCheckpointStore? = nil, mirror: WatchMirrorReceiver = .shared, location: (any RunLocationSource)? = nil) {
        self.mirror = mirror
        _model = State(initialValue: RunSessionModel(location: location, store: store, checkpoints: checkpoints, canStart: { !mirror.state.blocksPhoneStart }))
    }
    @State private var presentsSession = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    private var shouldRefreshPeriodically: Bool {
        scenePhase == .active && !presentsSession
    }

    private var plannedWorkoutIsAvailable: Bool {
        guard let id = trainingIntent?.workoutID else { return true }
        return store.training.plans.contains { plan in
            plan.lifecycle == .active && !plan.isEnded(now: model.displayInstant.date) && plan.workouts.contains {
                $0.id == id && $0.kind != .rest && !$0.skipped && $0.runID == nil
                && trainingIntent?.goal == .duration(seconds: Double($0.targetMinutes * 60))
            }
        }
    }
    private var configuration: RunOptions {
        RunOptions(goal: trainingIntent?.goal ?? goal, autoPause: preferences.autoPause,
                   kilometerAlerts: preferences.kilometerAlerts, plannedWorkout: trainingIntent?.plannedWorkout)
    }
    private var canStart: Bool {
        configuration.isValid && plannedWorkoutIsAvailable && model.readiness == .ready
        && !mirror.state.blocksPhoneStart && recovery?.blocksNewRun != true
    }

    private var readinessFeedback: SlorunFeedbackKind {
        switch model.readiness {
        case .ready: .success
        case .acquiring: model.isCheckingGPS ? .loading : .information
        case .denied, .restricted, .reducedAccuracy, .unavailable: .warning
        default: .information
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                RunRecoveryNotice()
                if mirror.state.blocksPhoneStart {
                    SlorunFeedback(title: "Check Apple Watch",
                                   message: "A Watch workout is connected or its result is unconfirmed.",
                                   kind: .warning)
                    NavigationLink("Apple Watch Workout") { WatchCompanionView(receiver: mirror) }
                        .buttonStyle(SlorunSecondaryButtonStyle())
                }
                SlorunCard {
                    SlorunSectionHeading("Outdoor GPS")
                    SlorunFeedback(title: LocalizedStringKey(model.readiness.title),
                                   message: model.readiness.explanation,
                                   kind: readinessFeedback)
                    if model.readiness == .permissionRequired {
                        Button("Enable Location") { model.enableLocation() }.buttonStyle(SlorunSecondaryButtonStyle())
                    } else if [.denied, .restricted, .reducedAccuracy].contains(model.readiness) {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.buttonStyle(SlorunSecondaryButtonStyle())
                    } else if !model.isCheckingGPS || [.acquiring, .unavailable].contains(model.readiness) {
                        Button("Check GPS") { model.enableLocation() }.buttonStyle(SlorunSecondaryButtonStyle())
                    }
                }
                .font(.body)

                SlorunCard {
                    SlorunSectionHeading(LocalizedStringKey(configuration.mode.title))
                    if let planned = configuration.plannedWorkout {
                        Text(planned.title).font(.headline)
                        Text(format.goalTitle(configuration.goal))
                        if plannedWorkoutIsAvailable {
                            Text("Confirm the workout association after saving.").foregroundStyle(.secondary)
                        } else {
                            Text("This workout is no longer available. Choose a different workout or switch to Free Run.")
                                .foregroundStyle(.secondary)
                        }
                        Button("Switch to Free Run") { trainingIntent?.clear(); goal = .open }
                            .buttonStyle(SlorunSecondaryButtonStyle())
                    } else {
                        RunGoalEditor(goal: $goal)
                    }
                    preparationEstimate
                    Text(preferences.autoPause ? "Auto-pause on" : "Auto-pause off").foregroundStyle(.secondary)
                    Text(preferences.kilometerAlerts ? "Kilometer alerts on" : "Kilometer alerts off").foregroundStyle(.secondary)
                    NavigationLink("Running Settings") { RunningSettingsView() }
                }
                Button {
                    guard canStart, model.configure(options: configuration) else { return }
                    model.start()
                    presentsSession = model.state == .countdown
                } label: { Label("Start Run", systemImage: "play.fill") }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .disabled(!canStart)
                .accessibilityHint("Recording starts after the countdown when GPS is ready.")
                if !configuration.isValid {
                    Text("Choose a valid target to start.").foregroundStyle(.secondary)
                }
                if !presentsSession, model.state == .preparing {
                    RunWeatherCard(surface: .preparation(region: model.weatherRegion),
                                   authorized: model.location.authorization == .precise)
                }
                if !mirror.state.blocksPhoneStart {
                    NavigationLink("Apple Watch Workout") { WatchCompanionView(receiver: mirror) }
                        .buttonStyle(SlorunSecondaryButtonStyle())
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(SlorunSecondaryButtonStyle())
                if let completed = store.history.first {
                    NavigationLink("Review Last Run") { StoredRunDetailView(id: completed.id) }
                        .buttonStyle(SlorunSecondaryButtonStyle())
                }
            }
            .slorunReadingColumn()
        }
        .background(SlorunTheme.background)
        .navigationTitle("Run")
        .fullScreenCover(isPresented: $presentsSession) {
            RunSessionView(model: model) { presentsSession = false }.tint(SlorunTheme.accent)
        }
        .task(id: shouldRefreshPeriodically) {
            guard shouldRefreshPeriodically else { return }
            while !Task.isCancelled {
                model.refresh()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onAppear {
            if previousDefault != preferences.defaultGoal {
                goal = preferences.defaultGoal
                previousDefault = preferences.defaultGoal
            }
        }
        .onChange(of: preferences.defaultGoal) { _, value in
            if model.state == .preparing { goal = value; previousDefault = value }
        }
        .onChange(of: model.state) { old, new in
            if old == .completed, new == .preparing { goal = preferences.defaultGoal }
        }
        .onDisappear { model.leavePreparation() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.foreground() }
        }
    }

    @ViewBuilder
    private var preparationEstimate: some View {
        switch configuration.goal {
        case .open, .duration:
            EmptyView()
        case .distance(let target):
            if store.historyError == nil,
               let estimate = RunStatistics.preparationEstimate(targetMeters: target, history: store.history,
                                                                 now: model.displayInstant.date) {
                Text("Estimated active time · \(DistanceFormat.clock(estimate.rounded(.up)))")
                Text("Based on three recent runs of similar distance. Route, stops, and effort can change your finish time.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

#Preview("Preparation") { AppRootView() }
