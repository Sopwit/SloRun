import SwiftUI

struct RunningSettingsView: View {
    @Environment(RunPreferences.self) private var preferences
    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Toggle("Auto-pause", isOn: $preferences.autoPause)
                Text("Pause after sustained stillness with good GPS. Steady movement can resume the run; Resume always works manually. Slow movement or noisy GPS may delay detection.")
                    .foregroundStyle(.secondary)
                Toggle("Kilometer notifications", isOn: $preferences.kilometerAlerts)
                Text("A brief on-screen notice, haptic when available, and VoiceOver announcement after each completed kilometer. These remain kilometer events when display units are miles. No audio coaching.")
                    .foregroundStyle(.secondary)
            } footer: { Text("Changes apply to the next run. Auto-pause is off by default.") }
            Section("Default goal") { RunGoalEditor(goal: $preferences.defaultGoal) }
            Section("GPS & battery") {
                Text("Allow Precise Location and record outdoors. Buildings and trees can reduce accuracy. Missing or poor GPS does not mean you have stopped.")
                Text("Auto-pause requests stationary GPS updates and can use more battery. GPS remains on while paused to detect movement. You can pause and resume manually at any time.")
            }
        }
        .navigationTitle("Running Settings")
    }
}

struct RunGoalEditor: View {
    @Environment(\.distanceFormat) private var format
    @Binding var goal: RunGoal
    var body: some View {
        Picker("Goal", selection: Binding(get: { goal.kind }, set: { kind in
            switch kind {
            case "distance": goal = .distance(meters: 5_000)
            case "duration": goal = .duration(seconds: 1_800)
            default: goal = .open
            }
        })) {
            Text("Open run").tag("open")
            Text("Distance").tag("distance")
            Text("Duration").tag("duration")
        }
        if case .distance(let meters) = goal {
            Stepper(value: Binding(get: { meters / 1000 }, set: { goal = .distance(meters: $0 * 1000) }),
                    in: 0.5...100, step: 0.5) {
                Text(format.distance(meters: meters))
            }.accessibilityLabel("Distance goal")
            .accessibilityValue(format.distance(meters: meters))
            Text("Adjustments remain 500 meters; changing display units never changes the selected target.").font(.footnote).foregroundStyle(.secondary)
        } else if case .duration(let seconds) = goal {
            Stepper(value: Binding(get: { seconds / 60 }, set: { goal = .duration(seconds: $0 * 60) }),
                    in: 1...720, step: 1) {
                Text("\((seconds / 60).formatted()) minutes")
            }.accessibilityLabel("Duration goal, \((seconds / 60).formatted()) minutes")
        }
        Text("Reaching a goal does not end or save your run.").font(.footnote).foregroundStyle(.secondary)
    }
}

struct RunGoalStatusView: View {
    @Environment(\.distanceFormat) private var format
    let goal: RunGoal?
    let progress: RunGoalProgress?
    var issue: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            if let issue { Text(issue).foregroundStyle(.secondary) }
            else if let goal {
                Text(format.goalTitle(goal)).font(.headline)
                if let progress {
                    SwiftUI.ProgressView(value: progress.fraction)
                        .accessibilityLabel("Goal progress")
                        .accessibilityValue(format.goalDetail(progress))
                    Text(progress.reached ? "Goal reached" : "Goal in progress")
                    Text(format.goalDetail(progress)).foregroundStyle(.secondary).monospacedDigit()
                } else { Text("No target · run at your own pace").foregroundStyle(.secondary) }
            } else { Text("No goal recorded").foregroundStyle(.secondary) }
        }
    }
}

extension RunGoal {
    var title: String {
        switch self {
        case .open: String(localized: "Open run")
        case .distance(let meters): String(localized: "Distance goal · \((meters / 1000).formatted()) km")
        case .duration(let seconds): String(localized: "Duration goal · \((seconds / 60).formatted()) min")
        }
    }
}
extension RunGoalProgress {
    var detail: String {
        if goal.kind == "distance" {
            return String(localized: "\((actual / 1000).formatted(.number.precision(.fractionLength(2)))) of \((target / 1000).formatted()) km")
        }
        return String(localized: "\(RunSessionSnapshot.clock(Int(min(actual, Double(Int.max / 2))))) of \(RunSessionSnapshot.clock(Int(target))) active time")
    }
}
