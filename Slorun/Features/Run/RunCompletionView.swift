import SwiftUI

struct RunCompletionView: View {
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
                            if let workoutID = trainingIntent?.workoutID {
                                PlannedRunAssociationStatus(workoutID: workoutID, runID: id)
                            }
                        }
                    case .saving:
                        SwiftUI.ProgressView("Saving run…")
                    case .failed(let message):
                        Text("Save failed").font(.headline)
                        Text(message).foregroundStyle(.secondary)
                        Button("Retry Save", action: retrySave).buttonStyle(.borderedProminent)
                    case .notSaved:
                        Text("Run not saved yet").foregroundStyle(.secondary)
                    }
                }
                RunMetricView(title: "Distance", value: snapshot.distance, unit: "kilometers", prominent: true)
                RunMetricView(title: "Average Pace", value: snapshot.averagePace, unit: "minutes per kilometer")
                RunMetricView(title: "Time", value: snapshot.elapsedTime, unit: "minutes and seconds")
                if !snapshot.isSample {
                    RunGoalStatusView(goal: snapshot.goal, progress: snapshot.goalProgress, issue: snapshot.goalIssue)
                }
                NavigationLink {
                    if case .saved(let id) = saveState {
                        StoredRunDetailView(id: id, done: done)
                    } else {
                        RunDetailView(snapshot: snapshot)
                    }
                } label: { Text("View Details") }
                .buttonStyle(SlorunPrimaryButtonStyle())
                Button(action: { trainingIntent?.clear(); done() }) {
                    Text("Done").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(.bordered)
                .disabled(!snapshot.isSample && snapshot.storedID == nil)
            }
            .padding(SlorunSpacing.large)
        }
        .onAppear { titleFocused = true }
    }
}

#Preview("Completion") { NavigationStack { RunCompletionView(snapshot: RunDemoData.sample) } }
#Preview("Completion • dark") { NavigationStack { RunCompletionView(snapshot: RunDemoData.sample) }.preferredColorScheme(.dark) }
