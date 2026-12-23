import SwiftUI

struct RunSummaryRow: View {
    @Environment(\.distanceFormat) private var format
    let run: RunSessionSnapshot
    var associatedPlanTitle: String? = nil

    private var rowTitle: String {
        if run.isSample { return String(localized: "Sample Free Run") }
        if let workoutName = run.structuredWorkoutName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !workoutName.isEmpty {
            return workoutName
        }
        return String(localized: "Free Run")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(rowTitle).font(.headline)
            Text(run.date, format: .dateTime.month(.abbreviated).day().year())
                .font(.subheadline).foregroundStyle(.secondary)
            Text("\(format.distance(meters: run.distanceKilometers * 1000)) • \(run.elapsedTime) • \(format.pace(secondsPerKilometer: run.actualAveragePace)) \(format.unit.paceSymbol)")
                .font(.body).monospacedDigit()
            if !run.isSample, run.structuredWorkoutName != nil {
                Text("Structured Workout")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let associatedPlanTitle {
                Text(associatedPlanTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let goal = run.goal {
                Text(format.goalTitle(goal)).font(.subheadline).foregroundStyle(.secondary)
                if let progress = run.goalProgress {
                    Text(progress.reached ? "Goal reached" : "Goal not reached")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else if run.goalIssue != nil {
                Text("Goal details unavailable")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SlorunSpacing.small)
        .accessibilityElement(children: .combine)
        .accessibilityHint(run.isSample ? "Opens sample run details." : "Opens saved run details.")
    }
}
