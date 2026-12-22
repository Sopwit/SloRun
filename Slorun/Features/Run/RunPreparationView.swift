import SwiftUI

struct RunPreparationView: View {
    @Environment(RunCheckpointStore.self) private var recovery: RunCheckpointStore?
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    @Environment(RunPreferences.self) private var preferences
    @State private var goal: RunGoal = .open
    @State private var previousDefault: RunGoal?
    @Environment(RunStore.self) private var store
    private let mirror: WatchMirrorReceiver
    @State private var model: RunSessionModel
    init(store: RunStore, checkpoints: RunCheckpointStore? = nil, mirror: WatchMirrorReceiver = .shared) {
        self.mirror = mirror
        _model = State(initialValue: RunSessionModel(store: store, checkpoints: checkpoints, canStart: { !mirror.state.blocksPhoneStart }))
    }
    @State private var presentsSession = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    private var shouldRefreshPeriodically: Bool {
        scenePhase == .active && !presentsSession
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
                if let title = trainingIntent?.title {
                    SlorunCard {
                        SlorunSectionHeading("Planned workout")
                        Text(title).font(.headline)
                        Text("Confirm the workout association after saving.").foregroundStyle(.secondary)
                        Button("Use Free Run Instead") { trainingIntent?.clear(); goal = preferences.defaultGoal }
                            .buttonStyle(SlorunSecondaryButtonStyle())
                    }
                }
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
                    RunGoalEditor(goal: $goal)
                    Text(preferences.autoPause ? "Auto-pause on" : "Auto-pause off").foregroundStyle(.secondary)
                    NavigationLink("Running Settings") { RunningSettingsView() }
                }

                Button {
                    model.configure(options: RunOptions(goal: goal, autoPause: preferences.autoPause,
                                                        kilometerAlerts: preferences.kilometerAlerts))
                    model.start()
                    presentsSession = model.state == .countdown
                } label: { Label("Start Run", systemImage: "play.fill") }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .disabled(model.readiness != .ready || mirror.state.blocksPhoneStart || recovery?.blocksNewRun == true)
                .accessibilityHint("Recording starts after the countdown when GPS is ready.")
                Text("Finish your run to save it. If interrupted, the latest checkpoint may be available for review only; recording cannot continue after termination.")
                    .font(.body).foregroundStyle(.secondary)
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
            if let plannedGoal = trainingIntent?.goal, model.state == .preparing { goal = plannedGoal }
            else if previousDefault != preferences.defaultGoal {
                goal = preferences.defaultGoal; previousDefault = preferences.defaultGoal
            }
        }
        .onChange(of: trainingIntent?.requestID) { _, _ in
            if model.state == .preparing, let plannedGoal = trainingIntent?.goal { goal = plannedGoal }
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
}

#Preview("Preparation") { AppRootView() }
