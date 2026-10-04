import SwiftUI

struct RunDetailView: View {
    let snapshot: RunSessionSnapshot
    var done: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Text(snapshot.date, format: .dateTime.month(.wide).day().year())
                    .font(.subheadline)
                Label("Sample Run", systemImage: "info.circle").font(.headline)
                Text("Demonstration data only. This activity was not recorded or saved.")
                    .font(.body).foregroundStyle(.secondary)
                RunMetricView(title: "Distance", value: snapshot.distance, unit: "kilometers", prominent: true)
                RunMetricView(title: "Average Pace", value: snapshot.averagePace, unit: "minutes per kilometer")
                RunMetricView(title: "Duration", value: snapshot.elapsedTime, unit: "minutes and seconds")
                if let heartRate = snapshot.heartRate {
                    RunMetricView(title: "Heart Rate", value: heartRate.formatted(), unit: "beats per minute")
                }
                section("Route") {
                    Text("Route visualization is unavailable. GPS and maps are not connected in this prototype.")
                }
                section("Splits") {
                    ForEach(snapshot.splits) { split in
                        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                            Text("Split \(split.id) • \(split.distanceKilometers.formatted()) km").font(.headline)
                            Text("Time: \(RunSessionSnapshot.clock(split.durationSeconds))")
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                section("Pace") {
                    Text("Average pace: \(snapshot.averagePace) min/km")
                    Text("Pace samples and trends are unavailable in this demo.").foregroundStyle(.secondary)
                }
                section("Heart Rate") {
                    if let heartRate = snapshot.heartRate {
                        Text("Sample heart rate: \(heartRate) bpm")
                    } else {
                        Text("No heart-rate sample available.")
                    }
                    Text("No sensor is connected. Heart-rate history is unavailable.").foregroundStyle(.secondary)
                }
                section("Elevation") { Text("Elevation data is unavailable in this demo.") }
                section("Run Information") {
                    Text("Type: Free Run")
                    Text("Source: Slorun demo fixture")
                    Text("Storage: Not saved")
                }
            }
            .padding(SlorunSpacing.large)
        }
        .navigationTitle("Free Run")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if let done {
                ToolbarItem(placement: .topBarTrailing) { Button("Done", action: done) }
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
            Divider()
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content().font(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Detail") { NavigationStack { RunDetailView(snapshot: RunDemoData.sample) } }
#Preview("Detail • large dark") { NavigationStack { RunDetailView(snapshot: RunDemoData.sample) }.preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
