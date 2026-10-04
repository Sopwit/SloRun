import SwiftUI

struct WorkoutDetailView: View {
    let workout: WorkoutPresentation

    var body: some View {
        List {
            Section {
                Label("Sample workout", systemImage: "info.circle").font(.headline)
                Text("This is illustrative training content, not a personalized recommendation. Structured workout execution is not implemented.")
                    .foregroundStyle(.secondary)
            }
            Section("Purpose") { Text(workout.purpose) }
            Section("Planned session") {
                Text("\(workout.durationMinutes) minutes")
                Text(workout.effort)
            }
            Section("Structure") {
                ForEach(workout.steps.indices, id: \.self) { index in
                    Text(workout.steps[index]).padding(.vertical, SlorunSpacing.small)
                }
            }
        }
        .navigationTitle(Text(workout.title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview { NavigationStack { WorkoutDetailView(workout: PlanDemoData.week.workouts[2]) } }
#Preview("Dark • large") { NavigationStack { WorkoutDetailView(workout: PlanDemoData.week.workouts[2]) }.preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
