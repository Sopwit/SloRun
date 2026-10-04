import SwiftUI

struct PlanView: View {
    var week: TrainingWeekPresentation? = PlanDemoData.week

    var body: some View {
        Group {
            if let week {
                ScrollView {
                    VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                        Label("Sample training plan", systemImage: "info.circle").font(.body)
                        Text(verbatim: week.goal).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                        Text("Target: \(week.target.formatted(date: .abbreviated, time: .omitted))").font(.body)
                        Text("Week of \(week.start.formatted(date: .abbreviated, time: .omitted)) – \(week.end.formatted(date: .abbreviated, time: .omitted))")
                            .font(.headline)
                        Text("An illustrative schedule, not a personalized training recommendation.").foregroundStyle(.secondary)
                        ForEach(week.workouts) { workout in
                            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                                Text(workout.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                                    .font(.headline).accessibilityAddTraits(.isHeader)
                                if workout.status == .rest {
                                    WorkoutCard(workout: workout)
                                } else {
                                    NavigationLink { WorkoutDetailView(workout: workout) } label: {
                                        WorkoutCard(workout: workout).foregroundStyle(.primary)
                                    }
                                    .accessibilityHint("Opens sample workout details.")
                                }
                            }
                        }
                        Text("Planned total: \(week.plannedMinutes) min, including optional recovery.")
                            .font(.headline)
                        Text("No calendar integration or adaptive training is active.").foregroundStyle(.secondary)
                    }
                    .padding(SlorunSpacing.standard)
                }
                .background(SlorunTheme.background)
            } else {
                ContentUnavailableView("No training plan", systemImage: "calendar", description: Text("Training plans are not configured. You can still explore Free Run from the Run tab."))
            }
        }
        .navigationTitle("Plan")
    }
}

#Preview { NavigationStack { PlanView() }.tint(SlorunTheme.accent) }
#Preview("Dark • large") { NavigationStack { PlanView() }.preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
#Preview("No plan") { NavigationStack { PlanView(week: nil) } }
