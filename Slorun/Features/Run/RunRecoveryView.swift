import SwiftUI

struct RunRecoveryNotice: View {
    @Environment(RunCheckpointStore.self) private var recovery: RunCheckpointStore?
    var body: some View {
        if let recovery, recovery.blocksNewRun {
            SlorunCard {
                SlorunFeedback(title: "Interrupted recording",
                               message: "Review or discard the checkpoint before starting another iPhone run.",
                               kind: .warning)
                NavigationLink("Review Interrupted Run") { RunRecoveryView() }
                    .buttonStyle(SlorunSecondaryButtonStyle())
            }
        }
    }
}
struct RunRecoveryView: View {
    @Environment(RunCheckpointStore.self) private var recovery
    @Environment(RunStore.self) private var store
    @Environment(\.distanceFormat) private var format
    @State private var confirmsDiscard = false
    @State private var error: String?
    var body: some View {
        List {
            Section("Checkpoint review only") {
                Text("This is an interrupted recording, not a completed saved run. Recording has stopped. No GPS or active time is added after the last checkpoint, and nothing is exported to Apple Health.")
                Text("Continuing a terminated run or saving a partial activity is not supported. You can review the captured data or discard it, then start a separate run.")
            }
            if let checkpoint = recovery.pending {
                Section("Captured data") {
                    LabeledContent("Recording state", value: checkpoint.phase.reviewTitle)
                    Text("Started: \(checkpoint.startedAt.formatted())")
                    Text("Last checkpoint: \(checkpoint.capturedAt.formatted())")
                    LabeledContent("Accepted distance", value: format.distance(meters: checkpoint.distanceMeters))
                    LabeledContent("Captured active time", value: DistanceFormat.clock(checkpoint.activeSeconds))
                    Text(format.goalTitle(checkpoint.goal))
                    if let workoutName = checkpoint.structuredWorkoutName {
                        LabeledContent("Structured workout", value: workoutName)
                        if let stepSummary = checkpoint.structuredWorkoutStepSummary {
                            LabeledContent("Last captured step", value: stepSummary)
                        }
                        Text("Structured workout progress cannot be restored across app termination.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Session: \(checkpoint.sessionID.uuidString)").font(.caption).textSelection(.enabled)
                    if checkpoint.routeTruncated { Text("Only the last 5,000 accepted route points are retained. Distance is the authoritative total at capture.") }
                    if checkpoint.splitsTruncated { Text("Only the first 1,000 completed kilometer splits are retained.") }
                    if let route = try? RunPayloadCodec.decodeRoute(checkpoint.routeData), !route.isEmpty {
                        CompletedRunMapView(points: route, checkpoint: true)
                        Text("Checkpoint route ends at the last accepted fix; it does not show a completed finish.").font(.caption)
                    } else { Text("No accepted coordinates in this checkpoint.") }
                }
                if store.history.contains(where: { $0.id == checkpoint.sessionID }) {
                    Section {
                        Text("This session is already saved. Clearing the checkpoint will not save or export another copy.")
                        NavigationLink("View Saved Run") { StoredRunDetailView(id: checkpoint.sessionID) }
                    }
                }
            }
            if let issue = recovery.issue {
                Section {
                    SlorunFeedback(title: "Checkpoint needs attention", message: issue, kind: .warning)
                    Button("Retry Checkpoint") { recovery.reload() }
                }
            }
            if let error {
                Section { SlorunFeedback(title: "Could not discard checkpoint", message: error, kind: .error) }
            }
            if recovery.blocksNewRun {
                Section { Button("Discard Checkpoint", role: .destructive) { confirmsDiscard = true }.frame(minHeight: 44) }
            } else { Section { Text("No interrupted recording remains. Completed history is unchanged.") } }
        }
        .navigationTitle("Interrupted Run")
        .confirmationDialog("Discard this interrupted checkpoint? This cannot be undone. Completed runs and Apple Health data will remain.", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard Checkpoint", role: .destructive) {
                do { try recovery.discard(); error = nil } catch { self.error = error.localizedDescription }
            }
        }
    }
}
extension RunCheckpoint.Phase {
    var reviewTitle: String {
        switch self { case .active: String(localized: "Was recording")
        case .pausedManual: String(localized: "Was manually paused")
        case .pausedAutomatic: String(localized: "Was auto-paused")
        case .finishConfirmation: String(localized: "Was awaiting finish confirmation")
        case .finishedPendingSave: String(localized: "Finished, local save unconfirmed") }
    }
}
