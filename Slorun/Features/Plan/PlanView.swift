import SwiftUI

struct PlanView: View {
    @Environment(RunStore.self) private var store
    @Environment(RunPreferences.self) private var preferences
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    @Environment(RecommendationDismissalStore.self) private var dismissals: RecommendationDismissalStore?
    @Environment(\.distanceFormat) private var format
    @State private var creating = false
    @State private var now = Date.now
    private var training: TrainingStore { store.training }

    private var planRecommendation: RunRecommendation? {
        LocalRecommendationEngine.recommendations(
            for: .plan,
            limit: 1,
            history: store.history,
            activePlan: training.active,
            validRunIDs: training.validRunIDs,
            defaultGoal: preferences.defaultGoal,
            format: format,
            structuredWorkouts: store.workoutLibrary.workouts,
            dismissedIDs: dismissals?.dismissedIDs ?? [],
            now: now
        ).first
    }
    var body: some View {
        List {
            if let error = training.error { Section { SlorunFeedback(title: "Plans unavailable", message: error, kind: .error); Button("Retry") { store.refresh() } } }
            if training.invalidPlanCount > 0 {
                Section { Text("\(training.invalidPlanCount) plan records are unavailable. Your data has been retained.") }
            }
            if let plan = training.active {
                Section("Current plan") { NavigationLink { TrainingPlanDetailView(id: plan.id) } label: { TrainingPlanSummary(plan: plan, now: now) } }
                if let recommendation = planRecommendation {
                    Section("Suggested next step") {
                        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                            Text(recommendation.title).font(.headline)
                            Text(recommendation.message)
                            Text(recommendation.reason)
                                .font(SlorunTypography.supporting)
                                .foregroundStyle(.secondary)
                            HStack(spacing: SlorunSpacing.medium) {
                                if case .preparePlannedWorkout(_, let workoutID, _, _) = recommendation.action,
                                   let workout = plan.workouts.first(where: { $0.id == workoutID }) {
                                    let linked = workout.structuredWorkoutID.flatMap { store.workoutLibrary.workout(id: $0) }
                                    Button("Prepare Workout") { trainingIntent?.prepare(workout, structuredWorkout: linked) }
                                        .buttonStyle(SlorunSecondaryButtonStyle())
                                } else if case .prepareStructuredWorkout(let structuredID, _) = recommendation.action,
                                          let structured = store.workoutLibrary.workout(id: structuredID) {
                                    Button("Prepare Workout") { trainingIntent?.prepareStructuredWorkout(structured) }
                                        .buttonStyle(SlorunSecondaryButtonStyle())
                                }
                                Button("Dismiss") { dismissals?.dismiss(recommendation.id) }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, SlorunSpacing.extraSmall)
                    }
                }
            } else {
                Section {
                    ContentUnavailableView("No active plan", systemImage: "calendar", description: Text("Create a suggested schedule or resume a paused plan. Free Run is always available."))
                }
            }
            Section("Structured workouts") {
                NavigationLink {
                    WorkoutLibraryView()
                } label: {
                    VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                        Label("Workout Library", systemImage: "list.bullet.rectangle")
                            .font(.headline)
                        Text(store.workoutLibrary.workouts.isEmpty
                             ? "Create custom workouts or browse example templates."
                             : "\(store.workoutLibrary.workouts.count) custom \(store.workoutLibrary.workouts.count == 1 ? "workout" : "workouts") · \(store.workoutLibrary.templates.count) templates")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section { Button { creating = true } label: { Label("Create Plan", systemImage: "plus.circle") }.frame(minHeight: 44) }
            let previous = training.plans.filter { $0.lifecycle != .active }
            if !previous.isEmpty {
                Section("Drafts and previous plans") {
                    ForEach(previous) { plan in NavigationLink { TrainingPlanDetailView(id: plan.id) } label: { TrainingPlanSummary(plan: plan, now: now) } }
                }
            }
        }
        .navigationTitle("Plan")
        .sheet(isPresented: $creating) { NavigationStack { CreateTrainingPlanView() } }
        .task { now = .now; store.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = .now }
    }
}
struct TrainingPlanSummary: View {
    @Environment(RunStore.self) private var store
    let plan: TrainingPlan
    var now: Date = .now
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(plan.title).font(.headline)
            Text(plan.isEnded(now: now) ? "Schedule ended" : plan.lifecycle.rawValue.capitalized)
            Text("Week \(plan.week(now: now)) of \(plan.configuration.weeks) · \(plan.configuration.daysPerWeek) days/week")
            let currentWeek = plan.week(now: now)
            let weekWorkouts = plan.workouts.filter { $0.kind != .rest && $0.dayOffset / 7 + 1 == currentWeek }
            let weekCompleted = weekWorkouts.filter { $0.status(configuration: plan.configuration, validRunIDs: store.training.validRunIDs, now: now) == .completed }.count
            Text("Training week: \(weekCompleted) of \(weekWorkouts.count) workouts linked")
            Text("\(plan.completed(validRunIDs: store.training.validRunIDs, now: now)) of \(plan.workouts.filter { $0.kind != .rest }.count) workouts linked to saved runs")
                .foregroundStyle(.secondary)
        }
    }
}
struct CreateTrainingPlanView: View {
    @Environment(RunStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var config: TrainingConfiguration
    let editingID: UUID?
    init(configuration: TrainingConfiguration = TrainingConfiguration(), editingID: UUID? = nil) {
        _config = State(initialValue: configuration); self.editingID = editingID
    }
    @State private var review = false
    @State private var error: String?
    var body: some View {
        Form {
            if !review {
                Section("Your schedule") {
                    Picker("Experience", selection: $config.experience) { ForEach(TrainingExperience.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("Goal", selection: $config.goal) { ForEach(TrainingGoal.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Stepper("\(config.daysPerWeek) training days per week", value: $config.daysPerWeek, in: 2...5)
                    Picker("Weeks", selection: $config.weeks) { ForEach([4,6,8,12], id: \.self) { Text("\($0) weeks").tag($0) } }
                    DatePicker("Start date", selection: $config.startDate, in: Date.now..., displayedComponents: .date)
                        .environment(\.timeZone, config.calendar.timeZone)
                    ForEach(1...7, id: \.self) { day in
                        Toggle(config.calendar.weekdaySymbols[day - 1], isOn: Binding(get: { config.preferredDays.contains(day) }, set: { selected in
                            config.preferredDays.removeAll { $0 == day }; if selected { config.preferredDays.append(day); config.preferredDays.sort() }
                        }))
                    }
                    Text("Time zone: \(config.timeZoneID). Dates stay in this zone when travelling.").font(.caption)
                }
                if let issue = config.validationIssue { Section { Text(issue).foregroundStyle(.secondary) } }
                Button("Review Plan") { review = true }.disabled(config.validationIssue != nil)
            } else {
                Section("Review suggested schedule") {
                    Text(config.goal.title).font(.headline)
                    Text("\(config.experience.title) · \(config.weeks) weeks · \(config.daysPerWeek) days/week")
                    Text("Starts \(config.date(dayOffset: 0).formatted(config.scheduleDateFormat))")
                    if let schedule = try? TrainingGenerator.generate(config) {
                        Text("\(schedule.filter { $0.kind != .rest }.count) running workouts. Duration targets; no pace requirement.")
                        ForEach(Array(schedule.prefix(7)), id: \.dayOffset) { item in
                            LabeledContent(config.date(dayOffset: item.dayOffset).formatted(config.scheduleDateFormat), value: item.kind.title + (item.targetMinutes > 0 ? " · \(item.targetMinutes) min" : ""))
                        }
                    }
                    Button("Edit Configuration") { review = false }
                }
                Section {
                    Button("Save Draft") { save(activate: false) }
                    if editingID == nil { Button("Activate Plan") { save(activate: true) } }
                }
            }
            Section {
                Text("Suggested structure, not medically personalized training. Experience does not establish fitness. Run comfortably, shorten or skip sessions when needed. A 5K/10K goal does not guarantee that distance or an outcome.")
                    .foregroundStyle(.secondary)
            }
            if let error {
                Section { SlorunFeedback(title: "Could not save plan", message: error, kind: .error) }
            }
        }
        .navigationTitle(review ? "Review Plan" : "Create Plan")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
    @State private var draftID = UUID()
    private func save(activate: Bool) {
        do {
            if let editingID { try store.training.reviseDraft(editingID, configuration: config) }
            else { _ = try store.training.create(config, id: draftID, activate: activate) }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
struct TrainingPlanDetailView: View {
    @Environment(RunStore.self) private var store
    let id: UUID
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedWeek = 1
    @State private var error: String?
    @State private var archive = false
    @State private var editing = false
    @State private var now = Date.now
    private var plan: TrainingPlan? { store.training.plans.first { $0.id == id } }
    var body: some View {
        List {
            if let plan {
                Section { TrainingPlanSummary(plan: plan, now: now)
                    Text("\(plan.configuration.experience.title) · \(plan.configuration.timeZoneID)")
                    Text("Suggested durations, including 5K/10K plans, do not guarantee those distances. Linked means a saved run is associated, not that its target was achieved. Missed sessions do not move future dates.").foregroundStyle(.secondary)
                }
                Section("Plan lifecycle") {
                    if plan.lifecycle == .draft { Button("Edit Draft") { editing = true } }
                    if plan.lifecycle == .draft || plan.lifecycle == .paused {
                        Button(plan.lifecycle == .draft ? "Activate Plan" : "Resume Plan") { action { try store.training.transition(id, to: .active) } }.disabled(plan.isEnded(now: now))
                    }
                    if plan.lifecycle == .active { Button("Pause Plan") { action { try store.training.transition(id, to: .paused) } } }
                    if plan.lifecycle != .archived { Button("End and Archive Plan", role: .destructive) { archive = true } }
                    if plan.isEnded(now: now) { Text("Schedule ended. Only linked workouts count as completed sessions.") }
                }
                if let next = plan.next(validRunIDs: store.training.validRunIDs, now: now), !plan.isEnded(now: now) {
                    Section("Next scheduled workout") { NavigationLink { TrainingWorkoutDetailView(planID: id, workoutID: next.id) } label: { TrainingWorkoutRow(plan: plan, workout: next, now: now) } }
                }
                Section("Weekly schedule") {
                    Picker("Training week", selection: $selectedWeek) { ForEach(1...plan.configuration.weeks, id: \.self) { Text("Week \($0)").tag($0) } }
                    ForEach(plan.workouts.filter { $0.dayOffset / 7 + 1 == selectedWeek }) { workout in
                        NavigationLink { TrainingWorkoutDetailView(planID: id, workoutID: workout.id) } label: { TrainingWorkoutRow(plan: plan, workout: workout, now: now) }
                    }
                }
                TrainingAdherenceSection(plan: plan, now: now)
            } else { ContentUnavailableView("Plan unavailable", systemImage: "calendar.badge.exclamationmark", description: Text("Retry from Plan. Stored data has not been removed.")) }
            if let error {
                Section { SlorunFeedback(title: "Could not update plan", message: error, kind: .error) }
            }
        }
        .navigationTitle("Training Plan")
        .sheet(isPresented: $editing) {
            if let plan { NavigationStack { CreateTrainingPlanView(configuration: plan.configuration, editingID: id) } }
        }
        .onAppear { now = .now; if let plan { selectedWeek = plan.week(now: now) } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = .now } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = .now }
        .confirmationDialog("End this plan? Its schedule and associations will remain in previous plans.", isPresented: $archive, titleVisibility: .visible) {
            Button("Archive Plan", role: .destructive) { action { try store.training.transition(id, to: .archived) } }
        }
    }
    private func action(_ operation: () throws -> Void) { do { try operation(); error = nil } catch { self.error = error.localizedDescription } }
}
struct TrainingWorkoutRow: View {
    @Environment(RunStore.self) private var store
    let plan: TrainingPlan
    let workout: TrainingWorkout
    var now: Date = .now
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(plan.configuration.date(dayOffset: workout.dayOffset), format: plan.configuration.scheduleDateFormat)
            Text(workout.kind.title).font(.headline)
            if workout.targetMinutes > 0 { Text("Suggested: \(workout.targetMinutes) min") }
            let status = workout.status(configuration: plan.configuration, validRunIDs: store.training.validRunIDs, now: now)
            Label(status.presentationTitle, systemImage: status.presentationSymbol)
                .font(SlorunTypography.supporting)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

extension TrainingWorkoutStatus {
    var presentationSymbol: String {
        switch self {
        case .upcoming: "calendar"
        case .today: "figure.run"
        case .completed: "checkmark.circle"
        case .missed: "clock"
        case .skipped: "forward.end"
        case .rest: "moon"
        }
    }

    var presentationTitle: String {
        self == .completed ? String(localized: "Completed · saved run linked") : rawValue
    }
}
