import SwiftUI

struct WatchCompanionView: View {
    let receiver: WatchMirrorReceiver
    @State private var confirmsAcknowledgment = false
    var body: some View {
        List {
            Section("Watch-owned workout") {
                Text("Start on your Apple Watch. Watch owns recording and saves the workout to Apple Health. This iPhone view only displays received state.")
                if receiver.state.awaitingIdentity {
                    SwiftUI.ProgressView("Waiting for Watch state…")
                }
                if let snapshot = receiver.state.snapshot {
                    Text(title(snapshot)).font(.headline)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        LabeledContent("Last reported time", value: RunSessionSnapshot.clock(Int(min(snapshot.elapsed, Double(Int.max / 2)))))
                        LabeledContent("Heart rate", value: snapshot.freshHeartRate(at: context.date).map { "\(Int($0.rounded())) bpm" } ?? "Unavailable")
                        Text("Updated \(snapshot.generatedAt.formatted(date: .omitted, time: .standard))")
                            .foregroundStyle(.secondary)
                        if context.date.timeIntervalSince(snapshot.generatedAt) > 15 {
                            Text("Watch updates are delayed. Values are last reported, not current.").foregroundStyle(.secondary)
                        }
                    }
                    Text("Not added to Slorun history. No second iPhone workout is created.").foregroundStyle(.secondary)
                } else if !receiver.state.awaitingIdentity {
                    Text("No Watch workout connected").font(.headline)
                }
                if receiver.state.disconnected, receiver.state.snapshot?.phase != .completed {
                    Text("Watch disconnected. Recording or saving may still be continuing on Watch. Check your Watch; this iPhone cannot confirm its result.")
                    Button("I’ve checked my Watch…") { confirmsAcknowledgment = true }
                } else if receiver.state.connection != nil {
                    Button("Refresh Watch State") { receiver.requestLatest() }
                }
            }
            Section("Supported in this version") {
                Text("Start, pause, resume and finish on Watch. Real heart rate appears only when available. Watch distance, pace, GPS routes and iPhone history import are not available yet.")
                Text("iPhone Free Run remains a separate mode. Starting on iPhone does not start a Watch workout or connect heart rate. Use one recording device for a run.")
            }
        }
        .navigationTitle("Apple Watch")
        .alert("Allow a new iPhone run?", isPresented: $confirmsAcknowledgment) {
            Button("I’ve checked; continue") { receiver.acknowledgeDisconnectedWorkout() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Confirm the Watch recording is finished before starting on iPhone. A disconnected Watch can still be recording. This does not stop or delete its workout.")
        }
    }
    private func title(_ snapshot: WatchWorkoutSnapshot) -> String {
        switch snapshot.phase {
        case .completed: "Saved to Apple Health on Watch"
        case .saving: "Watch is saving; confirmation pending"
        case .failed: "Watch workout result unconfirmed"
        case .paused, .finishConfirmation: "Paused on Watch"
        case .active: "Recording on Watch"
        default: "Watch workout"
        }
    }
}
