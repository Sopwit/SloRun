import SwiftUI

struct RunSummaryRow: View {
    let run: RunSessionSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(run.isSample ? "Sample Free Run" : "Free Run").font(.headline)
            Text(run.date, format: .dateTime.month(.abbreviated).day().year())
                .font(.subheadline).foregroundStyle(.secondary)
            Text("\(run.distance) km • \(run.elapsedTime) • \(run.averagePace) min/km")
                .font(.body).monospacedDigit()
            if let goal = run.goal {
                Text(goal.title).font(.subheadline).foregroundStyle(.secondary)
                if let progress = run.goalProgress {
                    Text(progress.reached ? "Goal reached" : "Goal not reached")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SlorunSpacing.small)
        .accessibilityElement(children: .combine)
        .accessibilityHint(run.isSample ? "Opens sample run details." : "Opens saved run details.")
    }
}
