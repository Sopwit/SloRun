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
                Text("A brief on-screen notice, haptic when available, and VoiceOver announcement after each completed kilometer. These remain kilometer events when display units are miles.")
                    .font(SlorunTypography.supporting).foregroundStyle(.secondary)
            } footer: { Text("Changes apply to the next run. Auto-pause is off by default.") }
            Section("Running Assistant") {
                NavigationLink {
                    RunningAssistantSettingsView()
                } label: {
                    VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                        Text("Voice & Haptic Feedback")
                        Text(assistantSummary)
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    PlatformIntegrationsSettingsView()
                } label: {
                    VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                        Text("Live Activities, Widgets & Reminders")
                        Text(platformSummary)
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                    }
                }
            }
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

    private var assistantSummary: String {
        let voice = preferences.assistant.voiceEnabled ? String(localized: "Voice on") : String(localized: "Voice off")
        let haptics = preferences.assistant.hapticsEnabled ? String(localized: "Haptics on") : String(localized: "Haptics off")
        return "\(voice) · \(haptics)"
    }

    private var platformSummary: String {
        let live = preferences.platform.liveActivitiesEnabled
            ? String(localized: "Live Activity on")
            : String(localized: "Live Activity off")
        let rem = preferences.platform.trainingRemindersEnabled
            ? String(localized: "Reminders on")
            : String(localized: "Reminders off")
        return "\(live) · \(rem)"
    }
}

struct RunningAssistantSettingsView: View {
    @Environment(RunPreferences.self) private var preferences
    @Environment(RunAssistantCoordinator.self) private var assistant: RunAssistantCoordinator?
    @Environment(\.distanceFormat) private var format
    @State private var availableLanguages: [VoiceLanguageOption] = []

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Toggle("Voice feedback", isOn: $preferences.assistant.voiceEnabled)
                Toggle("Haptic feedback", isOn: $preferences.assistant.hapticsEnabled)
                Text("Voice feedback is opt-in and uses on-device speech synthesis. No workout data or speech text leaves your iPhone.")
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Feedback")
            }

            if preferences.assistant.voiceEnabled {
                Section("Periodic announcements") {
                    Picker("Distance interval", selection: $preferences.assistant.distanceInterval) {
                        ForEach(DistanceAnnouncementInterval.allCases, id: \.self) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                    Picker("Time interval", selection: $preferences.assistant.timeInterval) {
                        ForEach(TimeAnnouncementInterval.allCases, id: \.self) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                }

                Section("Included metrics") {
                    ForEach(VoiceFeedbackMetric.allCases, id: \.self) { metric in
                        Toggle(metric.title, isOn: Binding(
                            get: { preferences.assistant.includedMetrics.contains(metric) },
                            set: { enabled in
                                if enabled { preferences.assistant.includedMetrics.insert(metric) }
                                else { preferences.assistant.includedMetrics.remove(metric) }
                            }
                        ))
                    }
                }

                Section("Run events") {
                    Toggle("Goal progress (50%)", isOn: $preferences.assistant.goalProgressAnnouncements)
                    Toggle("Goal completion", isOn: $preferences.assistant.goalCompletionAnnouncements)
                    Toggle("Pause and resume", isOn: $preferences.assistant.pauseResumeAnnouncements)
                    Toggle("GPS status changes", isOn: $preferences.assistant.gpsStatusAnnouncements)
                }

                Section("Voice settings") {
                    Picker("Speech language", selection: Binding(
                        get: { preferences.assistant.speechLanguageCode ?? "" },
                        set: { preferences.assistant.speechLanguageCode = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("System default").tag("")
                        ForEach(availableLanguages) { option in
                            Text(option.displayName).tag(option.id)
                        }
                    }
                    if let selected = preferences.assistant.speechLanguageCode,
                       assistant?.voice.hasVoice(for: selected) == false {
                        Text("Selected language voice is not installed locally. System default voice will be used.")
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Speech rate", selection: $preferences.assistant.speechRate) {
                        ForEach(SpeechRatePreset.allCases, id: \.self) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                        HStack {
                            Text("Speech volume")
                            Spacer()
                            Text(preferences.assistant.speechVolume.formatted(.percent.precision(.fractionLength(0))))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $preferences.assistant.speechVolume,
                            in: AssistantPreferences.volumeRange,
                            step: 0.1
                        )
                        .accessibilityLabel("Speech volume")
                        .accessibilityValue(preferences.assistant.speechVolume.formatted(.percent.precision(.fractionLength(0))))
                    }
                }

                Section {
                    if assistant?.voice.isSpeaking == true {
                        Button("Stop Voice Preview", role: .destructive) {
                            assistant?.stopPreview()
                        }
                    } else {
                        Button("Preview Voice") {
                            assistant?.previewVoice(preferences: preferences.assistant, format: format)
                        }
                        .accessibilityHint("Speaks a short sample announcement using your current voice settings.")
                    }
                    Text("Voice preview plays only when you tap this button. Audio ducks music or podcasts briefly and stops during phone calls.")
                        .font(SlorunTypography.supporting)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Audio & background notes") {
                Text("SloRun does not run silent background audio loops. Locked-screen or background speech delivery depends on iOS audio policies and system configuration.")
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)
                Text("Visual alerts remain available on screen even when voice and haptics are turned off.")
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Running Assistant")
        .onAppear {
            if availableLanguages.isEmpty {
                availableLanguages = assistant?.voice.availableLanguages() ?? []
            }
        }
        .onDisappear {
            assistant?.stopPreview()
        }
        .onChange(of: preferences.assistant.voiceEnabled) { _, enabled in
            if !enabled { assistant?.cancelForDisabledVoice() }
        }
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
