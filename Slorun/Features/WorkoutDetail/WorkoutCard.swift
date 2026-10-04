import SwiftUI

/// Shared by Home and Plan; deliberately specific to workout presentation.
struct WorkoutCard: View {
    let workout: WorkoutPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
            Label(workout.status.title, systemImage: workout.status.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(workout.status == .today ? SlorunTheme.accent : .primary)
            Text(workout.title).font(.title2.weight(.semibold))
            if workout.durationMinutes > 0 {
                Text("\(workout.durationMinutes) min • sample workout").font(.body)
                Text(workout.effort).font(.body).foregroundStyle(.secondary)
            } else {
                Text("No run scheduled").font(.body).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SlorunSpacing.standard)
        .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent))
        .accessibilityElement(children: .combine)
    }
}
