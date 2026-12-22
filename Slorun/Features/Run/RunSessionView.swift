import SwiftUI
import UIKit

struct RunSessionView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(RunAssistantCoordinator.self) private var assistant: RunAssistantCoordinator?
    @Environment(RunPreferences.self) private var preferences: RunPreferences?
    let model: RunSessionModel
    var dismissSession: () -> Void = {}
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var statusFocused: Bool
    private let watchMirror = WatchMirrorReceiver.shared
    private enum Display: String, CaseIterable { case metrics = "Metrics", map = "Map" }
    @State private var display: Display = .metrics
    @State private var confirmsSkipSegment = false
    @ScaledMetric(relativeTo: .largeTitle) private var countdownSize = 112

    private var shouldRefreshPeriodically: Bool {
        scenePhase == .active && (model.state == .active || model.state == .paused)
    }

    private var confirmsFinish: Binding<Bool> {
        Binding(
            get: { model.state == .finishConfirmation },
            set: { if !$0 { model.continueRun() } }
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .preparing:
                    Color(uiColor: .systemBackground)
                case .countdown:
                    countdown
                case .active, .paused, .finishConfirmation:
                    session
                case .completed:
                    RunCompletionView(snapshot: model.snapshot, saveState: model.saveState, retrySave: model.retrySave, done: finish)
                }
            }
            .background(Color(uiColor: .systemBackground))
            .toolbar(.hidden, for: .navigationBar)
        }
        .interactiveDismissDisabled()
        .alert("Finish this run?", isPresented: confirmsFinish) {
            Button("Finish Run") { model.finish() }
            Button("Continue Run", role: .cancel) { model.continueRun() }
        } message: {
            Text("Finishing stops recording and saves this completed run on your iPhone.")
        }
        .confirmationDialog(
            "Skip the current workout segment?",
            isPresented: $confirmsSkipSegment,
            titleVisibility: .visible
        ) {
            Button("Skip Segment", role: .destructive) { model.skipCurrentWorkoutSegment() }
            Button("Keep Running Segment", role: .cancel) {}
        } message: {
            Text("Skipped segments are recorded as skipped, not completed.")
        }
        .task(id: scenePhase == .active && model.state == .countdown) {
            guard scenePhase == .active, model.state == .countdown else { return }
            // Animation pacing only; never a tracking clock or source of metrics.
            for _ in RunSessionModel.CountdownStep.allCases {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard !Task.isCancelled, scenePhase == .active, model.state == .countdown else { return }
                model.advanceCountdown()
            }
        }
        .task(id: shouldRefreshPeriodically) {
            guard shouldRefreshPeriodically else { return }
            while !Task.isCancelled {
                model.refresh()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                model.foreground()
            } else {
                model.cancelCountdown()
                if phase == .background { model.background() }
            }
        }
        .onAppear {
            statusFocused = true
            assistant?.beginSession(model.sessionID)
        }
        .onChange(of: model.sessionID) { _, newSessionID in
            assistant?.beginSession(newSessionID)
        }
        .onChange(of: model.state) { _, state in
            statusFocused = true
            if state == .preparing {
                assistant?.endSession(model.sessionID)
                dismissSession()
            }
        }
        .onChange(of: model.feedbackEvents.count, initial: true) { _, _ in
            while let event = model.takeNextFeedbackEvent() {
                assistant?.handle(event, preferences: model.options.assistant, format: format)
            }
        }
        .onChange(of: model.milestones.count, initial: true) { _, _ in
            let voiceDistanceActive = model.options.assistant.voiceEnabled
                && model.options.assistant.distanceInterval != .off
            while let event = model.takeNextMilestoneNotification() {
                if let assistant {
                    assistant.announceKilometerLegacy(
                        milestone: event,
                        hapticsEnabled: model.options.assistant.hapticsEnabled && !voiceDistanceActive,
                        voiceEnabled: voiceDistanceActive
                    )
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    if UIAccessibility.isVoiceOverRunning {
                        UIAccessibility.post(notification: .announcement,
                            argument: String(localized: "Kilometer \(event.id) completed"))
                    }
                }
            }
        }
        .onChange(of: model.countdownStep) { _, step in
            if let assistant {
                assistant.announceCountdown(step)
            } else if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: step.display)
            }
        }
        .onChange(of: preferences?.assistant.voiceEnabled) { _, enabled in
            if enabled == false {
                assistant?.cancelForDisabledVoice()
            }
        }
    }

    private var countdown: some View {
        ScrollView {
            VStack(spacing: SlorunSpacing.large) {
                Text("Get ready").font(.headline)
                Text(verbatim: model.countdownStep.display)
                    .font(.system(size: countdownSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: model.countdownStep)
                    .accessibilityLabel(model.countdownStep == .go ? Text("Go") : Text("\(model.countdownStep.display)"))
                    .accessibilityFocused($statusFocused)
                Text("Recording begins after GO.").font(.body)
            }
            .frame(maxWidth: .infinity)
            .padding(SlorunSpacing.large)
        }
        .defaultScrollAnchor(.center)
        .safeAreaInset(edge: .bottom) {
            Button("Cancel", role: .cancel) { model.cancelCountdown() }
                .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true, minimumHeight: SlorunLayout.runControlTarget))
                .padding(SlorunSpacing.standard)
                .background(Color(uiColor: .systemBackground))
        }
    }

    private var session: some View {
        VStack(spacing: 0) {
            Picker("Run display", selection: $display) {
                ForEach(Display.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, SlorunSpacing.standard)
            .padding(.top, SlorunSpacing.small)
            if display == .metrics {
                metrics
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                        status
                        if model.options.goal != .open {
                            goalStatus
                        }
                        RunRouteMapView(route: model.routeGeometry, live: true,
                                        paused: model.state != .active, trackingMessage: model.trackingMessage)
                            .frame(minHeight: 360)
                    }
                    .padding(SlorunSpacing.standard)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: SlorunSpacing.medium) {
                if model.state == .active {
                    Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(SlorunPrimaryButtonStyle())
                } else {
                    Button { model.resume() } label: { Label("Resume", systemImage: "play.fill") }
                        .buttonStyle(SlorunPrimaryButtonStyle())
                    Button { model.requestFinish() } label: {
                        Label("Finish", systemImage: "stop.fill")
                    }
                    .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true, minimumHeight: SlorunLayout.runControlTarget))
                }
            }
            .padding(SlorunSpacing.standard)
            .background(Color(uiColor: .systemBackground))
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(model.state == .active ? "Running" : (model.pauseReason == .automatic ? "Auto-paused" : "Paused"))
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($statusFocused)
            if let workout = model.options.plannedWorkout {
                Text(workout.title).font(.subheadline).foregroundStyle(.secondary)
            }
            if model.recentlyAutoResumed {
                Label("Automatically resumed", systemImage: "play.circle").font(.subheadline)
            }
            if model.state == .paused, model.pauseReason == .automatic {
                Text("Steady movement with good GPS can resume your run. You can also tap Resume.")
                    .font(.body).foregroundStyle(.secondary)
            }
            if let issue = model.checkpointIssue {
                SlorunFeedback(title: "Checkpoint warning", message: issue, kind: .warning)
            }
            if let event = model.recentMilestone {
                Label("Kilometer \(event.id) completed", systemImage: "flag.checkered")
                    .font(.headline).accessibilityAddTraits(.updatesFrequently)
            }
            if watchMirror.state.blocksPhoneStart {
                Text("A separate Watch workout is connected or unconfirmed. This iPhone recording stays independent. Check your Watch to avoid recording the same run twice.")
                    .font(.body).foregroundStyle(.secondary)
            }
            if model.state == .active {
                if let message = model.trackingMessage {
                    Label(message, systemImage: "location.slash")
                        .font(SlorunTypography.supporting).foregroundStyle(.secondary)
                } else {
                    Label("GPS tracking", systemImage: "location.fill")
                        .font(SlorunTypography.supporting).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var metrics: some View {
        ScrollView {
            let live = model.tracker.metrics(at: model.displayInstant)
            let paceUnit = LocalizedStringKey(format.unit.paceDescription)
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                status
                RunMetricView(title: "Current pace", value: format.pace(secondsPerKilometer: live.currentPaceSecondsPerKilometer), unit: paceUnit, prominent: true)
                let metricLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: SlorunSpacing.large))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: SlorunSpacing.standard))
                metricLayout {
                    timeMetric("Active time", seconds: live.activeSeconds)
                    distanceMetric(meters: live.distanceMeters)
                }
                RunMetricView(title: "Average pace", value: format.pace(secondsPerKilometer: live.averagePaceSecondsPerKilometer), unit: paceUnit)
                if let workoutProgress = model.workoutProgress {
                    structuredWorkoutCard(workoutProgress)
                }
                if model.options.goal != .open {
                    goalStatus
                }
                DisclosureGroup("Run metrics") {
                    VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                        if let timing = model.tracker.timing(at: model.displayInstant) {
                            timeMetric("Total time", seconds: timing.totalSeconds)
                            timeMetric("Paused time", seconds: timing.pausedSeconds)
                        }
                        Text("Kilometer split \(model.tracker.splits.count + 1) · \(model.tracker.splits.count) completed")
                        if let gain = live.elevationGainMeters {
                            let elevation = Measurement(value: gain, unit: UnitLength.meters)
                                .converted(to: format.unit == .miles ? .feet : .meters)
                                .formatted(.measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
                            Text(live.elevationIsComplete ? "Elevation gain · \(elevation)" : "Partial elevation gain · \(elevation)")
                        } else {
                            Text("Elevation gain unavailable")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, SlorunSpacing.small)
                }
            }
            .padding(SlorunSpacing.large)
        }
    }

    private var goalStatus: some View {
        RunGoalStatusView(goal: model.options.goal, progress: model.goalProgress, live: true,
                          estimate: model.goalEstimate)
    }

    @ViewBuilder
    private func structuredWorkoutCard(_ progress: StructuredWorkoutLiveProgress) -> some View {
        SlorunCard {
            if progress.isWorkoutCompleted {
                Label("Workout segments completed", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(SlorunTheme.success)
                Text("\(progress.completedCount) of \(progress.totalSteps) segments completed. GPS recording continues until you pause and finish.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let step = progress.currentStep {
                HStack(alignment: .firstTextBaseline) {
                    Label(step.displayTitle, systemImage: step.role.systemImage)
                        .font(.headline)
                    Spacer()
                    Text("Step \(step.stepIndex + 1)/\(progress.totalSteps)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let rep = step.repetitionSummary {
                    Label(rep, systemImage: "repeat")
                        .font(.subheadline.weight(.medium))
                }
                if let remSec = progress.remainingSeconds {
                    Text("\(DistanceFormat.clock(remSec.rounded(.up))) remaining")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                } else if let remMeters = progress.remainingMeters {
                    Text("\(format.distance(meters: remMeters)) remaining")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                } else {
                    Text("Manual segment · \(DistanceFormat.clock(progress.segmentActiveSeconds)) elapsed")
                        .font(.subheadline)
                        .monospacedDigit()
                }
                if let fraction = progress.segmentFraction {
                    SwiftUI.ProgressView(value: fraction)
                        .accessibilityLabel("Segment progress")
                        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
                }
                if let targetPace = step.targetPace {
                    HStack(spacing: SlorunSpacing.small) {
                        Image(systemName: progress.paceStatus.systemImage)
                            .foregroundStyle(paceStatusColor(progress.paceStatus))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(progress.paceStatus.title)
                                .font(.subheadline.weight(.medium))
                            Text("Target: \(targetPace.formatted(using: format))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if let next = progress.nextStep {
                    Text("Next: \(next.displayTitle) (\(format.workoutTargetDescription(next.target)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: SlorunSpacing.medium) {
                    if step.target == .manual {
                        Button {
                            model.completeCurrentWorkoutSegment()
                        } label: {
                            Label("Complete Step", systemImage: "checkmark")
                        }
                        .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
                    }
                    Button {
                        confirmsSkipSegment = true
                    } label: {
                        Label("Skip", systemImage: "forward.end")
                    }
                    .buttonStyle(SlorunSecondaryButtonStyle())
                }
            }
        }
    }

    private func paceStatusColor(_ status: TargetPaceStatus) -> Color {
        switch status {
        case .inRange: SlorunTheme.success
        case .fasterThanTarget, .slowerThanTarget: SlorunTheme.warning
        case .insufficientData: .secondary
        }
    }

    private func timeMetric(_ title: LocalizedStringKey, seconds: TimeInterval) -> some View {
        RunMetricView(title: title, value: DistanceFormat.clock(seconds),
                      unit: RunMetricView.elapsedUnit(seconds: Int(seconds)))
    }

    private func distanceMetric(meters: Double) -> some View {
        RunMetricView(title: "Distance", value: format.number(meters: meters), unit: LocalizedStringKey(format.unit.title.lowercased()))
    }

    private func finish() {
        model.reset()
        dismissSession()
    }
}

#Preview("Preparation boundary") { RunSessionView(model: .init()) }
