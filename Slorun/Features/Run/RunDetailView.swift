import SwiftUI
import Charts

struct RunDetailView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let snapshot: RunSessionSnapshot
    var done: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Text(snapshot.date, format: .dateTime.month(.wide).day().year())
                    .font(.subheadline)
                Label(snapshot.isSample ? "Sample Run" : "Recorded Run", systemImage: snapshot.isSample ? "info.circle" : "figure.run").font(.headline)
                Text(snapshot.isSample ? "Demonstration data only. This activity was not recorded or saved." : (snapshot.storedID != nil ? "Saved locally on this iPhone." : "Not saved. This completed run remains in memory only."))
                    .font(.body).foregroundStyle(.secondary)
                if let id = snapshot.storedID { HealthRunStatusView(id: id) }
                RunMetricView(title: "Distance", value: format.number(meters: snapshot.distanceKilometers * 1000), unit: LocalizedStringKey(format.unit.title.lowercased()), prominent: true)
                RunMetricView(title: "Average Pace", value: format.pace(secondsPerKilometer: snapshot.actualAveragePace), unit: LocalizedStringKey(format.unit.paceDescription))
                RunMetricView(title: "Duration", value: snapshot.elapsedTime, unit: RunMetricView.elapsedUnit(seconds: snapshot.elapsedSeconds))
                if let heartRate = snapshot.heartRate {
                    RunMetricView(title: "Heart Rate", value: heartRate.formatted(), unit: "beats per minute")
                }
                if !snapshot.isSample {
                    SlorunSection("Run Goal") {
                        RunGoalStatusView(goal: snapshot.goal, progress: snapshot.goalProgress, issue: snapshot.goalIssue)
                    }
                }
                SlorunSection("Route") {
                    if snapshot.isSample {
                        Text("No recorded route for this sample activity.")
                    } else if let issue = snapshot.routeIssue {
                        Text(issue).foregroundStyle(.secondary)
                    } else if let points = snapshot.recordedRun?.route, !points.isEmpty {
                        CompletedRunMapView(points: points)
                    } else {
                        Text("No recorded coordinates for this run.").foregroundStyle(.secondary)
                    }
                }
                SlorunSection("Splits") {
                    if let issue = snapshot.splitIssue { Text(issue).foregroundStyle(.secondary) }
                    else if snapshot.splits.isEmpty { Text("No completed kilometer splits.").foregroundStyle(.secondary) }
                    ForEach(snapshot.splits) { split in
                        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                            Text("Kilometer split \(split.id) · \(format.distance(meters: split.distanceKilometers * 1000))").font(.headline)
                            Text("Time: \(RunSessionSnapshot.clock(split.durationSeconds)) • Pace: \(format.pace(secondsPerKilometer: split.paceSecondsPerKilometer)) \(format.unit.paceSymbol)")
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                SlorunSection("Pace") {
                    Text("Average pace: \(format.pace(secondsPerKilometer: snapshot.actualAveragePace)) \(format.unit.paceSymbol)")
                    let paceSplits = snapshot.splits.compactMap { split -> (id: Int, minutesPerUnit: Double)? in
                        guard let pace = split.paceSecondsPerKilometer else { return nil }
                        return (split.id, (pace * format.unit.meters / 1000) / 60)
                    }
                    if paceSplits.count >= 2 {
                        if !dynamicTypeSize.isAccessibilitySize {
                            Chart(paceSplits, id: \.id) { item in
                                LineMark(x: .value("Split", item.id), y: .value("Pace", item.minutesPerUnit))
                                    .foregroundStyle(SlorunTheme.accent)
                                PointMark(x: .value("Split", item.id), y: .value("Pace", item.minutesPerUnit))
                                    .foregroundStyle(SlorunTheme.accent)
                            }
                            .chartXAxisLabel("Split")
                            .chartYAxisLabel(format.unit.paceSymbol)
                            .frame(height: 180)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Split pace trend chart")
                            .accessibilityValue("Pace across \(paceSplits.count) splits in \(format.unit.paceDescription). Exact values are listed in Splits above.")
                        } else {
                            Text("Split paces in \(format.unit.paceSymbol) are listed in the Splits section above.").foregroundStyle(.secondary)
                        }
                    } else {
                        Text("At least two completed splits are needed to show a pace trend.").foregroundStyle(.secondary)
                    }
                }
                if snapshot.heartRate == nil {
                    SlorunSection("Heart Rate") {
                        Text("No heart-rate data was recorded.").foregroundStyle(.secondary)
                    }
                }
                SlorunSection("Elevation") {
                    if let gain = snapshot.elevationGainMeters {
                        Text("Gain: \(gain.formatted(.number.precision(.fractionLength(0)))) m")
                        Text(snapshot.elevationIsComplete ? "GPS altitude estimate." : "Incomplete GPS altitude estimate; some samples lacked reliable altitude.")
                            .foregroundStyle(.secondary)
                    } else { Text("Reliable elevation data is unavailable.") }
                }
                SlorunSection("Run Information") {
                    Text("Type: Free Run")
                    Text(snapshot.isSample ? "Source: Slorun demo fixture" : "Source: iPhone Core Location")
                    Text(snapshot.storedID != nil ? "Storage: Saved on this iPhone" : "Storage: Not saved")
                    if let run = snapshot.recordedRun {
                        Text("Started: \(run.startedAt.formatted(date: .omitted, time: .standard))")
                        Text("Finished: \(run.endedAt.formatted(date: .omitted, time: .standard))")
                        Text("Accepted GPS points: \(run.route.count)")
                    }
                }
            }
            .slorunReadingColumn(inset: SlorunSpacing.large)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Run Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if let done {
                ToolbarItem(placement: .topBarTrailing) { Button("Done", action: done) }
            }
        }
    }

}

#Preview("Detail") { NavigationStack { RunDetailView(snapshot: RunDemoData.sample) } }
#Preview("Detail • large dark") { NavigationStack { RunDetailView(snapshot: RunDemoData.sample) }.preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
