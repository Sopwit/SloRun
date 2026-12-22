import SwiftUI

struct RunningSettingsView: View {
    @Environment(RunPreferences.self) private var preferences
    @Environment(RunWeather.self) private var weather: RunWeather?
    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Toggle("Auto-pause", isOn: $preferences.autoPause)
                Text("Pause after sustained stillness with good GPS. Steady movement can resume the run; Resume always works manually. Slow movement or noisy GPS may delay detection.")
                    .font(SlorunTypography.supporting).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Kilometer notifications", isOn: $preferences.kilometerAlerts)
                Text("A brief on-screen notice, haptic when available, and VoiceOver announcement after each completed kilometer. These remain kilometer events when display units are miles. No audio coaching.")
                    .font(SlorunTypography.supporting).foregroundStyle(.secondary)
            } footer: { Text("Changes apply to the next run. Auto-pause is off by default.") }
            Section("Default goal") { RunGoalEditor(goal: $preferences.defaultGoal) }
            Section("Weather") {
                Toggle("Show nearby weather", isOn: $preferences.showWeather)
                    .disabled(weather?.isConfigured != true)
                Text("When you check weather in Run, Slorun rounds your authorized GPS location and sends the approximate area to Apple Weather. Home can show the last checked area. Weather needs a network connection.")
                    .font(SlorunTypography.supporting).foregroundStyle(.secondary)
                if weather?.isConfigured != true {
                    Text("WeatherKit is unavailable on this build.").foregroundStyle(.secondary)
                }
            }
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
            Text("Free Run (open-ended)").tag("open")
            Text("Distance Goal").tag("distance")
            Text("Duration Goal").tag("duration")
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
    var live = false
    var estimate: RunGoalEstimate?
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            if let issue { Text(issue).foregroundStyle(.secondary) }
            else if let goal {
                Text(format.goalTitle(goal)).font(.headline)
                if let progress {
                    SwiftUI.ProgressView(value: progress.fraction)
                        .accessibilityLabel("Goal progress")
                        .accessibilityValue(format.goalDetail(progress))
                    if progress.reached {
                        Text("Goal reached")
                    } else if live {
                        Text("\(((progress.fraction * 100).rounded(.down) / 100).formatted(.percent.precision(.fractionLength(0)))) complete")
                        if case .distance = progress.goal {
                            Text("\(format.distance(meters: progress.remaining)) remaining")
                        } else {
                            Text("\(DistanceFormat.clock(progress.remaining.rounded(.up))) active time remaining")
                        }
                        if let estimate {
                            Text("Estimated time left · \(DistanceFormat.clock(estimate.remainingSeconds.rounded(.up)))")
                            Text("Estimated goal time · \(estimate.finish, format: .dateTime.hour().minute())")
                        }
                    } else {
                        Text("Goal not reached")
                    }
                    Text(format.goalDetail(progress)).foregroundStyle(.secondary).monospacedDigit()
                } else if goal == .open {
                    Text("Run at your own pace").foregroundStyle(.secondary)
                } else {
                    Text("Goal progress unavailable").foregroundStyle(.secondary)
                }
            } else { Text("No goal recorded").foregroundStyle(.secondary) }
        }
    }
}
