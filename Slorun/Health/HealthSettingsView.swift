import SwiftUI

struct HealthSettingsView: View {
    let health: HealthExportController
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        List {
            Section("Export saved runs") {
                Text(status).font(.headline)
                Text("After you connect, newly completed runs are saved to Slorun first, then exported with distance and recorded route. Existing runs are added only when you choose Add to Apple Health.")
                Text("No heart rate or calories are requested. Slorun does not import workouts from Apple Health.")
                if health.configuring {
                    SlorunFeedback(title: "Requesting authorization…",
                                   message: "Respond to the Apple Health permission prompt.", kind: .loading)
                }
                else if health.availability != .unavailable {
                    if health.exportsNewRuns {
                        Toggle("Automatically export new runs", isOn: Binding(
                            get: { health.autoExportEnabled },
                            set: { health.autoExportEnabled = $0 }
                        ))
                    }
                    Button(health.exportsNewRuns ? "Review Apple Health Access" : "Connect Apple Health") {
                        Task { await health.configure() }
                    }
                }
                if let message = health.configurationMessage { Text(message).foregroundStyle(.secondary) }
            }
            Section("Manage permissions") {
                Text("Open the Health app, tap your profile, then Apps and Services → Slorun to change access. Return here to retry an export from Run Detail.")
                Text("Slorun can check permission to write. Apple Health does not disclose individual read permissions.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Apple Health")
        .onAppear { health.refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { health.refresh() } }
    }
    private var status: String {
        switch health.availability {
        case .unavailable: "Unavailable on this device"
        case .notConfigured: "Not configured"
        case .ready: health.exportsNewRuns ? "Ready to export" : "Available to connect"
        case .denied: "Write access needs attention"
        }
    }
}

struct HealthRunStatusView: View {
    let id: UUID
    @Environment(RunStore.self) private var store
    private var state: HealthExportState {
        store.history.first { $0.id == id }?.snapshot.healthState ?? .notConfigured
    }
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            if store.health.exporting.contains(id) {
                SwiftUI.ProgressView("Adding to Apple Health…")
            } else {
                Label(state.title, systemImage: state == .exported ? "checkmark.circle" : "heart")
                if state != .exported {
                    if store.health.exportsNewRuns {
                        Button(state == .notConfigured ? "Add to Apple Health" : "Retry Apple Health Export") {
                            Task { await store.health.export(id, store: store) }
                        }.buttonStyle(SlorunSecondaryButtonStyle())
                    } else {
                        NavigationLink("Connect Apple Health") { HealthSettingsView(health: store.health) }
                    }
                }
            }
            if let message = store.health.messages[id] { Text(message).foregroundStyle(.secondary) }
            else if state == .pending || state == .failed {
                Text("Your run is saved to Slorun. Retry checks the existing workout before completing any missing route.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.body)
    }
}
