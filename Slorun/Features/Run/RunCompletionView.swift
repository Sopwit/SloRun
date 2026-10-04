import SwiftUI

struct RunCompletionView: View {
    let snapshot: RunSessionSnapshot
    var done: () -> Void = {}
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Label("Run Complete", systemImage: "checkmark.circle")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                Text(snapshot.isSample ? "Sample run • not saved" : "Recorded run • available this app session only").font(.body).foregroundStyle(.secondary)
                RunMetricView(title: "Distance", value: snapshot.distance, unit: "kilometers", prominent: true)
                RunMetricView(title: "Average Pace", value: snapshot.averagePace, unit: "minutes per kilometer")
                RunMetricView(title: "Time", value: snapshot.elapsedTime, unit: "minutes and seconds")
                NavigationLink {
                    RunDetailView(snapshot: snapshot, done: done)
                } label: { Text("View Details") }
                .buttonStyle(SlorunPrimaryButtonStyle())
                Button(action: done) {
                    Text("Done").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(.bordered)
            }
            .padding(SlorunSpacing.large)
        }
        .onAppear { titleFocused = true }
    }
}

#Preview("Completion") { NavigationStack { RunCompletionView(snapshot: RunDemoData.sample) } }
#Preview("Completion • dark") { NavigationStack { RunCompletionView(snapshot: RunDemoData.sample) }.preferredColorScheme(.dark) }
