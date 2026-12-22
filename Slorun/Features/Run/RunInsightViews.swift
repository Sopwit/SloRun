import SwiftUI

struct RunTimeSummary: View {
    let snapshot: RunSessionSnapshot

    var body: some View {
        RunMetricView(title: "Active time", value: snapshot.elapsedTime,
                      unit: RunMetricView.elapsedUnit(seconds: snapshot.elapsedSeconds))
        if let timing = snapshot.timing {
            LabeledContent("Total time", value: DistanceFormat.clock(timing.totalSeconds))
            LabeledContent("Paused time", value: DistanceFormat.clock(timing.pausedSeconds))
        } else if !snapshot.isSample {
            if let span = snapshot.recordedClockSpan {
                LabeledContent("Recorded clock span", value: DistanceFormat.clock(span))
                Text("The start and finish timestamps can be affected by system clock changes.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("Precise paused time is unavailable for this record.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct RunSplitSummary: View {
    @Environment(\.distanceFormat) private var format
    let insights: RunSplitInsights

    var body: some View {
        LabeledContent("Completed kilometer splits", value: insights.completed.formatted())
        if let fastest = insights.fastest {
            LabeledContent(insights.validPaces == 1 ? "Kilometer split pace" : "Fastest kilometer split",
                           value: pace(fastest))
        }
        if insights.validPaces > 1, let slowest = insights.slowest {
            LabeledContent("Slowest kilometer split", value: pace(slowest))
        }
        if insights.validPaces < insights.completed {
            Text("Pace available for \(insights.validPaces) of \(insights.completed) splits.")
                .foregroundStyle(.secondary)
        }
    }

    private func pace(_ split: RunSplit) -> String {
        "\(format.pace(secondsPerKilometer: split.paceSecondsPerKilometer)) \(format.unit.paceDescription)"
    }
}
