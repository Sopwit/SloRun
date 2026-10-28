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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                RunRecoveryNotice()
                if let title = trainingIntent?.title {
                    Text("Planned: \(title)").font(.headline)
                    Text("Saving does not automatically complete this workout. Confirm the association after saving.")
                    Button("Use Free Run Instead") { trainingIntent?.clear(); goal = preferences.defaultGoal }
                }
                Text("Free Run").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                NavigationLink("Apple Watch Workout") { WatchCompanionView(receiver: mirror) }
                if mirror.state.blocksPhoneStart {
                    Text("A Watch workout is connected or its result is unconfirmed. Check Apple Watch Workout before starting on iPhone.")
                        .foregroundStyle(.secondary)
                }
                Text("Find your rhythm.").font(.title2)
                Text("Record an outdoor run with your iPhone. Completed runs are saved locally on your iPhone.")
                    .font(.body).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                    Label("Outdoor run", systemImage: "sun.max").font(.headline)
                    Label(model.readiness.title, systemImage: model.readiness == .ready ? "location.fill" : "location")
                        .font(.headline)
                    Text(model.readiness.explanation)
                    if model.readiness == .permissionRequired {
                        Button("Enable Location") { model.enableLocation() }.buttonStyle(.bordered)
                    } else if [.denied, .restricted, .reducedAccuracy].contains(model.readiness) {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.buttonStyle(.bordered)
                    } else if !model.isCheckingGPS || [.acquiring, .unavailable].contains(model.readiness) {
                        Button("Check GPS") { model.enableLocation() }.buttonStyle(.bordered)
                    }
                    Text("Heart rate is not connected. You can run without it.").foregroundStyle(.secondary)
                }
                .font(.body)
                .padding(SlorunSpacing.large)
                .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent))
                VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                    Text("Run goal").font(.headline)
                    RunGoalEditor(goal: $goal)
                    Text(preferences.autoPause ? "Auto-pause on" : "Auto-pause off").foregroundStyle(.secondary)
                    NavigationLink("Running Settings") { RunningSettingsView() }
                }
                .padding(SlorunSpacing.large)
                .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent))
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
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(.bordered)
                if let completed = store.history.first {
                    NavigationLink("Review Last Run") { StoredRunDetailView(id: completed.id) }
                        .buttonStyle(.bordered)
                }
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Run")
        .fullScreenCover(isPresented: $presentsSession) {
            RunSessionView(model: model) { presentsSession = false }.tint(SlorunTheme.accent)
        }
        .task {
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
