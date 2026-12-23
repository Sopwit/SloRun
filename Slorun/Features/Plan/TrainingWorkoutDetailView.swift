import SwiftUI

struct TrainingWorkoutDetailView: View {
    @Environment(RunStore.self) private var store
    @Environment(RunPreferences.self) private var preferences: RunPreferences?
    @Environment(TrainingReminderCoordinator.self) private var reminders: TrainingReminderCoordinator?
    @Environment(TrainingRunIntent.self) private var intent: TrainingRunIntent?
    @Environment(\.distanceFormat) private var format
    let planID: UUID
    @State private var workoutID: UUID
    init(planID: UUID, workoutID: UUID) {
        self.planID = planID; _workoutID = State(initialValue: workoutID)
    }
    @State private var now = Date.now
    @Environment(\.scenePhase) private var scenePhase
    @State private var error: String?
    @State private var remove = false
    @State private var pickingStructuredWorkout = false
    @State private var pendingStructuredSelection: StructuredWorkout?
    @State private var confirmsStructuredChange = false
    @State private var confirmsClearStructured = false
    var body: some View {
        List {
            if let plan = store.training.plans.first(where: { $0.id == planID }),
               let workout = plan.workouts.first(where: { $0.id == workoutID }) {
                Section { TrainingWorkoutRow(plan: plan, workout: workout, now: now)
                    Text("Scheduled in \(plan.configuration.timeZoneID)").font(.caption)
                }
                if workout.kind == .rest { Section { Text("No run required. Rest days do not count as completed running workouts.") } }
                else {
                    Section {
                        Text("5K/10K names describe a goal; these suggested durations do not guarantee that distance. Suggested comfortable effort, with no pace requirement. You may shorten or skip this workout. Linking a run records participation, not achievement of the suggested target.")
                        if let runID = workout.runID, store.training.validRunIDs.contains(runID) {
                            NavigationLink("View Associated Run") { StoredRunDetailView(id: runID) }
                            Button("Remove Association", role: .destructive) { remove = true }
                        } else {
                            if workout.runID != nil { Text("The associated run is missing. This workout is not completed.")
                                Button("Clear Missing Association") { action { try store.training.removeAssociation(workoutID) } }
                            }
                            if plan.lifecycle == .active, !plan.isEnded(now: now), !workout.skipped, intent != nil {
                                let linkedStructured = workout.structuredWorkoutID.flatMap { store.workoutLibrary.workout(id: $0) }
                                Button("Prepare Planned Run") { intent?.prepare(workout, structuredWorkout: linkedStructured) }
                                Text(linkedStructured != nil
                                     ? "Opens Run preparation with \(linkedStructured!.name). Start and GPS checks are still required. Completion requires confirming a saved-run association."
                                     : "Opens Run preparation with a duration goal. Start and GPS checks are still required. Completion requires confirming a saved-run association.")
                                    .font(.caption)
                            }
                            NavigationLink("Associate Existing Run") { WorkoutRunPicker(workoutID: workoutID) }
                            if workout.runID == nil {
                                Button(workout.skipped ? "Undo Skip" : "Skip Workout") { action { try store.training.setSkipped(workoutID, !workout.skipped) } }
                            }
                            if let preferences,
                               preferences.platform.trainingRemindersEnabled,
                               plan.lifecycle == .active,
                               !plan.isEnded(now: now),
                               !workout.skipped,
                               workout.runID == nil {
                                Toggle(
                                    "Reminder for this workout",
                                    isOn: Binding(
                                        get: { !preferences.platform.isWorkoutReminderMuted(workout.id) },
                                        set: { enabled in
                                            preferences.platform.setWorkoutReminderMuted(!enabled, for: workout.id)
                                            reminders?.scheduleReconcile(preferences: preferences.platform, store: store, now: now)
                                        }
                                    )
                                )
                            }
                        }
                    }

                    Section("Structured workout") {
                        if let linkedID = workout.structuredWorkoutID,
                           let linked = store.workoutLibrary.workout(id: linkedID) {
                            NavigationLink {
                                StructuredWorkoutDetailView(workout: linked)
                            } label: {
                                WorkoutLibraryRow(workout: linked, format: format)
                            }
                            Button("Change Structured Workout") { pickingStructuredWorkout = true }
                            Button("Remove Structured Workout", role: .destructive) { confirmsClearStructured = true }
                        } else {
                            if workout.structuredWorkoutID != nil {
                                Text("The previously attached structured workout was removed.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button("Attach Structured Workout") { pickingStructuredWorkout = true }
                            Text("Optional. Attaching a structured workout guides segments during this scheduled run without changing your plan dates or adherence rules.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                ContentUnavailableView("Workout unavailable", systemImage: "calendar.badge.exclamationmark",
                                       description: Text("Return to Plan and retry."))
            }
            if let error {
                Section { SlorunFeedback(title: "Could not update workout", message: error, kind: .error) }
            }
        }
        .navigationTitle("Workout")
        .onAppear { now = .now }
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = .now } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = .now }
        .confirmationDialog("Remove this association? The recorded run and Apple Health data will remain.", isPresented: $remove, titleVisibility: .visible) {
            Button("Remove Association", role: .destructive) { action { try store.training.removeAssociation(workoutID) } }
        }
        .confirmationDialog("Attach \"\(pendingStructuredSelection?.name ?? "")\" to this scheduled workout?", isPresented: $confirmsStructuredChange, titleVisibility: .visible) {
            Button("Confirm Attachment") {
                if let selection = pendingStructuredSelection {
                    action { try store.training.setStructuredWorkout(selection.id, for: workoutID) }
                }
                pendingStructuredSelection = nil
            }
            Button("Cancel", role: .cancel) { pendingStructuredSelection = nil }
        }
        .confirmationDialog("Remove the structured workout from this scheduled day? Completed runs keep their original snapshots.", isPresented: $confirmsClearStructured, titleVisibility: .visible) {
            Button("Remove Structured Workout", role: .destructive) {
                action { try store.training.setStructuredWorkout(nil, for: workoutID) }
            }
        }
        .sheet(isPresented: $pickingStructuredWorkout) {
            NavigationStack {
                StructuredWorkoutPickerSheet { chosen in
                    pendingStructuredSelection = chosen
                    confirmsStructuredChange = true
                }
            }
        }
    }
    private func action(_ operation: () throws -> Void) { do { try operation(); error = nil } catch { self.error = error.localizedDescription } }
}
struct WorkoutRunPicker: View {
    @Environment(RunStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let workoutID: UUID
    var onlyRunID: UUID? = nil
    @State private var candidate: UUID?
    @State private var confirm = false
    @State private var error: String?
    var body: some View {
        List {
            Section { Text("Choose a saved run, then confirm. A run may be associated with one scheduled workout across all plans. Dates and target achievement are not assumed.") }
            if store.historyError != nil { Text("Run history unavailable. Retry from Plan.") }
            else if store.history.isEmpty { ContentUnavailableView("No saved runs", systemImage: "figure.run", description: Text("Finish and save a run first.")) }
            else {
                ForEach(store.history.filter { onlyRunID == nil || $0.id == onlyRunID }) { run in
                    Button { candidate = run.id; confirm = true } label: { RunSummaryRow(run: run.snapshot).foregroundStyle(.primary).accessibilityHint("Selects this saved run for association confirmation.") }
                }
            }
            if let error { SlorunFeedback(title: "Could not associate run", message: error, kind: .error) }
        }
        .navigationTitle("Associate Run")
        .confirmationDialog("Associate this actual saved run with the scheduled workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Confirm Association") {
                guard let candidate else { return }
                do { try store.training.associate(workoutID: workoutID, runID: candidate); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}
struct TrainingAdherenceSection: View {
    @Environment(RunStore.self) private var store
    let plan: TrainingPlan
    var now: Date = .now
    var body: some View {
        Section("Plan adherence · saved-run associations") {
            let runs = store.training.validRunIDs
            let scheduled = plan.workouts.filter { $0.kind != .rest }
            let completed = plan.completed(validRunIDs: runs, now: now)
            Text("\(completed) of \(scheduled.count) scheduled workouts linked to saved runs")
            SwiftUI.ProgressView(value: Double(completed), total: Double(max(1, scheduled.count)))
                .accessibilityLabel("Plan adherence").accessibilityValue("\(completed) of \(scheduled.count)")
            ForEach(1...plan.configuration.weeks, id: \.self) { week in
                let workouts = scheduled.filter { $0.dayOffset / 7 + 1 == week }
                let count = workouts.filter { $0.status(configuration: plan.configuration, validRunIDs: runs, now: now) == .completed }.count
                Text("Week \(week): \(count) of \(workouts.count) linked")
            }
            Text("Adherence measures participation. Running performance below includes actual saved activity, independently of plan targets.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct TrainingHomeCard: View {
    @Environment(RunStore.self) private var store
    var body: some View {
        SlorunSection("Training plan") {
            if let plan = store.training.active {
                TrainingPlanSummary(plan: plan)
                if let next = plan.next(validRunIDs: store.training.validRunIDs, now: .now) {
                    TrainingWorkoutRow(plan: plan, workout: next)
                    NavigationLink("View Next Workout") { TrainingWorkoutDetailView(planID: plan.id, workoutID: next.id) }
                }
                NavigationLink("View Plan") { TrainingPlanDetailView(id: plan.id) }
            } else {
                Text("No active training plan. Your saved runs still count toward activity statistics.")
                NavigationLink("Create or Resume Plan") { PlanView() }
            }
            if let error = store.training.error {
                SlorunFeedback(title: "Plans unavailable", message: error, kind: .error)
            }
        }
    }
}

struct PlannedRunAssociationStatus: View {
    @Environment(RunStore.self) private var store
    let workoutID: UUID
    let runID: UUID
    var body: some View {
        if store.training.plans.flatMap(\.workouts).contains(where: { $0.id == workoutID && $0.runID == runID }),
           store.training.validRunIDs.contains(runID) {
            Label("Associated with planned workout", systemImage: "checkmark.circle.fill")
        } else {
            NavigationLink("Associate with Planned Workout") { WorkoutRunPicker(workoutID: workoutID, onlyRunID: runID) }
            Text("Requires confirmation. The recorded run is already saved independently.").font(.caption)
        }
    }
}
