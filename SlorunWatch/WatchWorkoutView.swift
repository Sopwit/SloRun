import SwiftUI

struct WatchWorkoutView: View {
    let model: WatchWorkoutModel
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
            .navigationTitle("Slorun")
            .task(id: model.phase) {
                if model.phase == .countdown {
                    for _ in 0..<3 {
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard model.phase == .countdown else { return }
                        // Countdown pacing only; the retained app service owns the workout.
                        await model.advanceCountdown()
                    }
                } else if model.phase.isInFlight {
                    while !Task.isCancelled {
                        model.refresh()
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    }
                }
            }
        }
    }
    @ViewBuilder private var content: some View {
        switch model.phase {
        case .recovering: ProgressView("Checking workout…")
        case .ready:
            Text("Ready").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("Start on Watch. Watch records and saves this workout to Apple Health.")
            Text("Do not also start a run on iPhone. Watch workouts are not added to Slorun history yet.")
                .foregroundStyle(.secondary)
            Text("Heart rate uses Watch sensors. Distance, pace and GPS route are unavailable in this version.")
                .foregroundStyle(.secondary)
            if !model.available {
                Label("Health unavailable", systemImage: "heart.slash")
            } else {
                if model.permissionFailed {
                    Text("Workout write access is needed. Review Slorun permissions in Health settings and try again.")
                }
                Button(model.permissionRequested ? "Review Health Access" : "Enable Health") {
                    Task { await model.configure() }
                }
                Button("Start Watch Run", systemImage: "play.fill") { model.beginCountdown() }
                    .disabled(!model.permissionRequested)
            }
        case .requestingPermission: ProgressView("Requesting Health access…")
        case .countdown:
            Text("Get ready").font(.headline)
            Text(model.countdown.formatted()).font(.system(size: 64, weight: .bold, design: .rounded))
                .monospacedDigit().accessibilityLabel("Starting in \(model.countdown)")
            Button("Cancel", role: .cancel) { model.cancelCountdown() }
        case .starting: ProgressView("Starting workout…")
        case .active, .paused:
            Text(model.phase == .active ? "Running" : "Paused").font(.headline)
                .accessibilityAddTraits(.isHeader)
            metrics
            if !model.phoneConnected {
                Text("iPhone not connected. Watch keeps recording.").font(.caption).foregroundStyle(.secondary)
                Button("Reconnect iPhone") { model.reconnect() }.font(.caption)
            }
            if model.pendingAction { ProgressView("Updating…") }
            else if model.phase == .active { action("Pause", .pause) }
            else {
                action("Resume", .resume)
                Button("Finish…", role: .destructive) { model.requestFinish() }
            }
        case .finishConfirmation:
            Text("Finish this run?").font(.headline)
            Text("Stop recording and save this Watch workout to Apple Health.")
            action("Finish and Save", .finish, role: .destructive)
            Button("Keep Paused", role: .cancel) { model.cancelFinish() }
        case .saving:
            ProgressView("Saving to Apple Health…")
            Text("Keep Slorun open until the result appears.").foregroundStyle(.secondary)
        case .completed:
            Label("Saved to Apple Health", systemImage: "checkmark.circle").font(.headline)
            Text(Self.duration(model.elapsed)).monospacedDigit()
            Text("Recorded on Watch. Not added to Slorun iPhone history yet.").foregroundStyle(.secondary)
            Button("Done") { model.acknowledgeCompletion() }
        case .failed:
            Label("Workout not confirmed", systemImage: "exclamationmark.triangle").font(.headline)
            if model.hasUnidentifiedSession {
                Text("An active Watch workout was found, but Slorun could not verify its session ID. End it only after checking Apple Health.")
                Button("End Unverified Session", role: .destructive) { model.clearUnidentifiedSession() }
            } else {
                Text("Check Apple Health before starting another workout. Slorun cannot confirm this recording or save. It is not in Slorun history.")
                Text("A failed or interrupted save is not automatically repeated, to avoid duplicates.").foregroundStyle(.secondary)
                Button("Acknowledge") { model.acknowledgeCompletion() }
            }
        }
    }
    private var metrics: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.duration(model.elapsed)).font(.title2.monospacedDigit())
                .accessibilityLabel("Elapsed time, \(Self.duration(model.elapsed))")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let bpm = model.freshHeartRate(at: context.date)
                Label(bpm.map { "\(Int($0.rounded())) bpm" } ?? "Heart rate —", systemImage: "heart")
                    .font(.title3.monospacedDigit())
                if bpm == nil { Text("No current heart rate").font(.caption).foregroundStyle(.secondary) }
            }
            Text("Distance —  ·  Pace —").foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
    }
    private func action(_ title: String, _ action: WorkoutAction, role: ButtonRole? = nil) -> some View {
        Button(title, role: role) {
            if let command = model.command(action) { model.perform(command) }
        }
        .disabled(model.pendingAction)
    }
    private static func duration(_ value: TimeInterval) -> String {
        let seconds = Int(max(0, min(value, Double(Int.max / 2))))
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
