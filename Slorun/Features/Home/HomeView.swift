import SwiftUI

struct HomeView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.calendar) private var calendar
    @Environment(RunStore.self) private var store
    @Environment(RunPreferences.self) private var preferences
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    @Environment(RunWeather.self) private var weather: RunWeather?
    @Environment(RecommendationDismissalStore.self) private var dismissals: RecommendationDismissalStore?
    var openRun: () -> Void = {}
    var weatherAuthorized = false
    private struct ComparisonPair: Identifiable, Hashable {
        let baselineID: UUID
        let comparisonID: UUID
        var id: String { "\(baselineID.uuidString)-\(comparisonID.uuidString)" }
    }
    @State private var selectedRunID: UUID?
    @State private var selectedPlanID: UUID?
    @State private var selectedComparison: ComparisonPair?
    private var week: RunPeriodSummary { RunStatistics.period(.week, history: store.history) }

    private var homeRecommendation: RunRecommendation? {
        guard store.historyError == nil else { return nil }
        let weatherNote: RecommendationWeatherNote?
        if preferences.showWeather, weatherAuthorized,
           let reading = weather?.reading(for: nil, at: .now),
           reading.freshness != .stale,
           let condition = reading.report.conditions.condition {
            weatherNote = RecommendationWeatherNote(conditionSummary: condition)
        } else {
            weatherNote = nil
        }
        return LocalRecommendationEngine.recommendations(
            for: .home,
            limit: 1,
            history: store.history,
            activePlan: store.training.active,
            validRunIDs: store.training.validRunIDs,
            defaultGoal: preferences.defaultGoal,
            format: format,
            structuredWorkouts: store.workoutLibrary.workouts,
            weatherNote: weatherNote,
            dismissedIDs: dismissals?.dismissedIDs ?? []
        ).first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Button(action: openRun) {
                    Label("Prepare Run", systemImage: "figure.run")
                }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .accessibilityHint("Opens Run preparation. Does not start recording.")
                RunRecoveryNotice()
                RunStoreNotice()
                if store.historyError == nil {
                    PersonalWeeklyGoalsCard(report: PersonalGoalEvaluator.evaluateCurrentWeek(
                        goals: preferences.personalGoals, history: store.history, plans: store.training.plans, calendar: calendar
                    ))
                    SlorunCard {
                        SlorunSectionHeading("This week")
                        Text(format.distance(meters: week.totalDistance * 1000))
                            .font(SlorunTypography.hero).monospacedDigit()
                        Text("\(week.runs.count) saved runs")
                    }
                }
                if let recommendation = homeRecommendation {
                    RecommendationCardView(
                        recommendation: recommendation,
                        onAction: { handleRecommendationAction($0) },
                        onDismiss: { dismissals?.dismiss(recommendation.id) }
                    )
                }
                RunWeatherCard(surface: .home(openRun: openRun), authorized: weatherAuthorized)
                TrainingHomeCard()
                if store.historyError == nil || !store.history.isEmpty {
                    SlorunSectionHeading("Recent activity")
                }
                if store.history.isEmpty, store.historyError == nil {
                    ContentUnavailableView("No saved runs", systemImage: "figure.run",
                                           description: Text("Finish a run to see your activity here."))
                }
                ForEach(Array(store.history.prefix(3))) { entry in
                    NavigationLink { StoredRunDetailView(id: entry.id) } label: {
                        SlorunCard { RunSummaryRow(run: entry.snapshot).foregroundStyle(.primary) }
                    }
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(SlorunSecondaryButtonStyle())
            }
            .slorunReadingColumn()
        }
        .background(SlorunTheme.background)
        .navigationTitle("Home")
        .navigationDestination(item: $selectedRunID) { runID in
            StoredRunDetailView(id: runID)
        }
        .navigationDestination(item: $selectedPlanID) { planID in
            TrainingPlanDetailView(id: planID)
        }
        .navigationDestination(item: $selectedComparison) { pair in
            RunComparisonView(initialBaselineID: pair.baselineID, initialComparisonID: pair.comparisonID)
        }
    }

    private func handleRecommendationAction(_ action: RecommendationAction) {
        switch action {
        case .preparePlannedWorkout(_, let workoutID, _, _):
            if let workout = store.training.active?.workouts.first(where: { $0.id == workoutID }) {
                let linked = workout.structuredWorkoutID.flatMap { store.workoutLibrary.workout(id: $0) }
                trainingIntent?.prepare(workout, structuredWorkout: linked)
            }
        case .prepareStructuredWorkout(let structuredID, _):
            if let structured = store.workoutLibrary.workout(id: structuredID) {
                trainingIntent?.prepareStructuredWorkout(structured)
            }
        case .prepareGoal(let goal):
            trainingIntent?.prepareGoal(goal)
        case .openRunDetail(let runID):
            selectedRunID = runID
        case .compareRuns(let baselineID, let comparisonID):
            selectedComparison = ComparisonPair(baselineID: baselineID, comparisonID: comparisonID)
        case .openPlan(let planID):
            selectedPlanID = planID
        case .openRunPreparation:
            openRun()
        }
    }
}

#Preview("Empty history") { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
