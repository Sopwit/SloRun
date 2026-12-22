import SwiftUI

struct RunCompletionView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    let snapshot: RunSessionSnapshot
    var saveState: RunSessionModel.SaveState = .notSaved
    var retrySave: () -> Void = {}
    var done: () -> Void = {}
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Label("Run Complete", systemImage: "checkmark.circle")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                if snapshot.isSample {
                    Text("Sample run • not saved").foregroundStyle(.secondary)
                } else {
                    switch saveState {
                    case .saved:
                        Label("Saved to Slorun", systemImage: "checkmark.circle.fill")
                        if let id = snapshot.storedID {
                            HealthRunStatusView(id: id)
                            if let workoutID = snapshot.plannedWorkout?.workoutID {
                                PlannedRunAssociationStatus(workoutID: workoutID, runID: id)
                            }
                        }
                    case .saving:
                        SlorunFeedback(title: "Saving run…", message: "Writing this run to local history.", kind: .loading)
                    case .failed(let message):
                        SlorunFeedback(title: "Save failed", message: message, kind: .error)
                        Button("Retry Save", action: retrySave).buttonStyle(SlorunPrimaryButtonStyle())
                    case .notSaved:
                        Text("Run not saved yet").foregroundStyle(.secondary)
                    }
                }
                SlorunSectionHeading("Run summary")
                RunMetricView(title: "Distance", value: format.number(meters: snapshot.distanceKilometers * 1000), unit: LocalizedStringKey(format.unit.title.lowercased()), prominent: true)
                RunMetricView(title: "Average Pace", value: format.pace(secondsPerKilometer: snapshot.actualAveragePace), unit: LocalizedStringKey(format.unit.paceDescription))
                RunTimeSummary(snapshot: snapshot)
                if let planned = snapshot.plannedWorkout {
                    Label(planned.title, systemImage: "calendar")
                }
                if !snapshot.isSample {
                    RunGoalStatusView(goal: snapshot.goal, progress: snapshot.goalProgress, issue: snapshot.goalIssue)
                }
                if let splits = snapshot.splitInsights, splits.completed > 0 {
                    RunSplitSummary(insights: splits)
                }
                NavigationLink {
                    if case .saved(let id) = saveState {
                        StoredRunDetailView(id: id, done: { trainingIntent?.clear(); done() })
                    } else {
                        RunDetailView(snapshot: snapshot)
                    }
                } label: { Text("View Details") }
                .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
                Button("Done") { trainingIntent?.clear(); done() }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .disabled(!snapshot.isSample && snapshot.storedID == nil)
            }
            .slorunReadingColumn(inset: SlorunSpacing.large)
        }
        .background(SlorunTheme.background)
        .onAppear { titleFocused = true }
    }
}

#Preview("Completion") { NavigationStack { RunCompletionView(snapshot: RunDemoData.sample) } }
#Preview("Completion • dark") { NavigationStack { RunCompletionView(snapshot: RunDemoData.sample) }.preferredColorScheme(.dark) }
