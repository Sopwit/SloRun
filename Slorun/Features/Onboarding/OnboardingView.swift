import SwiftUI

struct OnboardingView: View {
    @Environment(RunPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss

    let isReplayFromSettings: Bool
    var onFinish: (() -> Void)? = nil

    @State private var currentStep: Int = 0

    init(isReplayFromSettings: Bool = false, initialStep: Int = 0, onFinish: (() -> Void)? = nil) {
        self.isReplayFromSettings = isReplayFromSettings
        self.onFinish = onFinish
        _currentStep = State(initialValue: min(OnboardingRecord.totalStepCount - 1, max(0, initialStep)))
    }

    var body: some View {
        @Bindable var preferences = preferences

        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                        stepProgressIndicator

                        switch currentStep {
                        case 0:
                            purposeAndOwnershipStep
                        case 1:
                            preferencesStep(preferences: $preferences)
                        default:
                            permissionsAndIntegrationsStep
                        }
                    }
                    .slorunReadingColumn(inset: SlorunSpacing.large)
                }

                Divider()

                actionFooter
                    .padding(SlorunSpacing.standard)
                    .frame(maxWidth: SlorunLayout.readingWidth)
                    .frame(maxWidth: .infinity)
                    .background(SlorunTheme.surface)
            }
            .background(SlorunTheme.background)
            .navigationTitle(isReplayFromSettings ? String(localized: "Welcome Guide") : String(localized: "Welcome to SloRun"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isReplayFromSettings {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") {
                            complete(skipped: false)
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Skip") {
                            complete(skipped: true)
                        }
                    }
                }
            }
            .onChange(of: currentStep, initial: true) { _, newValue in
                if !isReplayFromSettings { preferences.updateOnboardingProgress(stepIndex: newValue) }
            }
        }
        .preferredColorScheme(preferences.appearance.preferredColorScheme)
    }

    private var stepProgressIndicator: some View {
        HStack(spacing: SlorunSpacing.small) {
            Text("Step \(currentStep + 1) of \(OnboardingRecord.totalStepCount)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Spacer()

            HStack(spacing: 6) {
                ForEach(0..<OnboardingRecord.totalStepCount, id: \.self) { index in
                    Capsule()
                        .fill(index == currentStep ? SlorunTheme.accent : Color.secondary.opacity(0.25))
                        .frame(width: index == currentStep ? 22 : 8, height: 6)
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: - Step 1: Purpose & Local-First Data Ownership

    private var purposeAndOwnershipStep: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.large) {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                Image(systemName: "figure.run.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(SlorunTheme.accent)
                    .accessibilityHidden(true)

                Text("Minimal while running. Detailed after running.")
                    .font(SlorunTypography.hero)

                Text("SloRun is a calm, native iPhone running companion built around accurate GPS tracking, structured workouts, and clear post-run analytics.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            SlorunCard {
                Label("Local-first data ownership", systemImage: "iphone.and.arrow.forward")
                    .font(.headline)
                Text("Your runs, GPS routes, training plans, custom workouts, and optional profile live privately on this iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Divider()

                Label("No account required", systemImage: "person.crop.circle.badge.checkmark")
                    .font(.headline)
                Text("SloRun never requires sign-in, cloud accounts, personal health demographics, or social profiles. Export or back up your data whenever you choose.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Step 2: Optional Preferences

    private func preferencesStep(preferences: Bindable<RunPreferences>) -> some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.large) {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                Text("Make SloRun yours")
                    .font(SlorunTypography.hero)

                Text("Choose your preferred display settings now, or change them anytime in Profile.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            SlorunCard {
                VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                    Text("Distance units")
                        .font(.headline)
                    Picker("Distance units", selection: preferences.distanceUnit) {
                        ForEach(DistanceUnit.allCases, id: \.self) { unit in
                            Text(unit.title).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Controls how distance and pace are displayed. Recorded measurements remain exact.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SlorunCard {
                VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                    Text("Appearance")
                        .font(.headline)
                    Picker("Appearance", selection: preferences.appearance) {
                        ForEach(AppAppearancePreference.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Follow iOS system appearance or keep SloRun in Light or Dark mode.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SlorunCard {
                Toggle("Voice feedback during runs", isOn: preferences.assistant.voiceEnabled)
                    .font(.headline)
                Text("Opt-in spoken kilometer, goal, and structured workout cues generated entirely on-device. Off by default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Step 3: Permissions & Optional Integrations

    private var permissionsAndIntegrationsStep: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.large) {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                Text("Permissions stay under your control")
                    .font(SlorunTypography.hero)

                Text("SloRun never asks for permissions at launch. Access is requested only when you explicitly use a feature.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            SlorunCard {
                Label("Outdoor GPS Location", systemImage: "location.fill")
                    .font(.headline)
                Text("Precise Location is requested only when you tap Enable Location in the Run tab to record an outdoor run, including while your screen is locked during an active session.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            SlorunCard {
                Label("Optional Apple Health Export", systemImage: "heart")
                    .font(.headline)
                Text("You can optionally connect Apple Health in Profile to export completed runs, recorded distances, and segmented routes. SloRun never imports your Health history or requests heart rate or calorie data.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            SlorunCard {
                Label("Optional Widgets, Live Activities & Reminders", systemImage: "apps.iphone")
                    .font(.headline)
                Text("Live Activities show active duration and distance on your Lock Screen during a run without exposing GPS coordinates. Local workout reminders, Shortcuts, and nearby Apple Weather remain completely optional.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Navigation Footer

    private var actionFooter: some View {
        VStack(spacing: SlorunSpacing.small) {
            if currentStep < OnboardingRecord.totalStepCount - 1 {
                Button {
                    currentStep += 1
                } label: {
                    Text("Continue")
                }
                .buttonStyle(SlorunPrimaryButtonStyle())
            } else {
                Button {
                    complete(skipped: false)
                } label: {
                    Text(isReplayFromSettings ? String(localized: "Done") : String(localized: "Start Using SloRun"))
                }
                .buttonStyle(SlorunPrimaryButtonStyle())
            }

            if currentStep > 0 {
                Button("Back") {
                    currentStep = max(0, currentStep - 1)
                }
                .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
            }
        }
    }

    private func complete(skipped: Bool) {
        if !isReplayFromSettings {
            preferences.completeOnboarding(skipped: skipped)
        }
        onFinish?()
        if isReplayFromSettings {
            dismiss()
        }
    }
}
