import SwiftUI
import UIKit

struct RunSessionView: View {
    @Environment(\.distanceFormat) private var format
    let model: RunSessionModel
    var dismissSession: () -> Void = {}
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var statusFocused: Bool
    private let watchMirror = WatchMirrorReceiver.shared
    private enum Display: String, CaseIterable { case metrics = "Metrics", map = "Map" }
    @State private var display: Display = .metrics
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
        .task(id: model.state) {
            guard model.state == .countdown else { return }
            // Animation pacing only; never a tracking clock or source of metrics.
            for _ in RunSessionModel.CountdownStep.allCases {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard !Task.isCancelled, model.state == .countdown else { return }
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.foreground() }
            else if phase == .background { model.background() }
        }
        .onAppear { statusFocused = true }
        .onChange(of: model.state) { _, state in
            statusFocused = true
            if state == .preparing { dismissSession() }
        }
        .onChange(of: model.milestones.count, initial: true) { _, _ in
            while let event = model.takeNextMilestoneNotification() {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if UIAccessibility.isVoiceOverRunning {
                    UIAccessibility.post(notification: .announcement,
                        argument: String(localized: "Kilometer \(event.id) completed"))
                }
            }
        }
        .onChange(of: model.countdownStep) { _, step in
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: step.display)
            }
        }
    }

    private var countdown: some View {
        VStack(spacing: SlorunSpacing.large) {
            Spacer(minLength: SlorunSpacing.standard)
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
            Spacer(minLength: SlorunSpacing.standard)
            Button(role: .cancel) {
                model.cancelCountdown()
                dismissSession()
            } label: {
                Text("Cancel").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.bordered)
        }
        .padding(SlorunSpacing.large)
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
                            RunGoalStatusView(goal: model.options.goal, progress: model.goalProgress)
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
                        Text("Finish").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 64)
                    }
                    .buttonStyle(.bordered)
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
            if model.state == .paused, model.pauseReason == .automatic {
                Text("Steady movement with good GPS can resume your run. You can also tap Resume.")
                    .font(.body).foregroundStyle(.secondary)
            }
            if let issue = model.checkpointIssue { Text(issue).font(.body).foregroundStyle(.secondary) }
            if let event = model.recentMilestone {
                Label("Kilometer \(event.id) completed", systemImage: "flag.checkered")
                    .font(.headline).accessibilityAddTraits(.updatesFrequently)
            }
            if watchMirror.state.blocksPhoneStart {
                Text("A separate Watch workout is connected or unconfirmed. This iPhone recording stays independent. Check your Watch to avoid recording the same run twice.")
                    .font(.body).foregroundStyle(.secondary)
            }
            if model.state == .active, let message = model.trackingMessage {
                Text(message).font(.body).foregroundStyle(.secondary)
            }
        }
    }

    private var metrics: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                status
                RunMetricView(title: "Current Pace", value: format.pace(secondsPerKilometer: model.tracker.metrics(at: model.displayInstant).currentPaceSecondsPerKilometer), unit: LocalizedStringKey(format.unit.paceDescription), prominent: true)
                RunMetricView(title: "Distance", value: format.number(meters: model.snapshot.distanceKilometers * 1000), unit: LocalizedStringKey(format.unit.title.lowercased()))
                RunMetricView(title: "Elapsed Time", value: model.snapshot.elapsedTime, unit: "minutes and seconds")
                if model.options.goal != .open {
                    RunGoalStatusView(goal: model.options.goal, progress: model.goalProgress)
                }
                if let heartRate = model.snapshot.heartRate {
                    RunMetricView(title: "Heart Rate", value: heartRate.formatted(), unit: "beats per minute")
                }
            }
            .padding(SlorunSpacing.large)
        }
    }

    private func finish() {
        model.reset()
        dismissSession()
    }
}

#Preview("Preparation boundary") { RunSessionView(model: .init()) }
