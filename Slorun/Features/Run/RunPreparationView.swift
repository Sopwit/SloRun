import SwiftUI

struct RunPreparationView: View {
    @Environment(RunStore.self) private var store
    @State private var model: RunSessionModel
    init(store: RunStore) {
        _model = State(initialValue: RunSessionModel(store: store))
    }
    @State private var presentsSession = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Text("Free Run").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("Find your rhythm.").font(.title2)
                Text("Record an outdoor run with your iPhone. Completed runs are saved locally on your iPhone.")
                    .font(.body).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                    Label("Outdoor run", systemImage: "sun.max").font(.headline)
                    Label(model.readiness.title, systemImage: model.readiness == .ready ? "location.fill" : "location")
                        .font(.headline)
                    Text(model.readiness.explanation)
                    if model.readiness == .permissionRequired {
                        Button("Enable Location") { model.enableLocation() }.buttonStyle(.bordered)
                    } else if [.denied, .restricted, .reducedAccuracy].contains(model.readiness) {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.buttonStyle(.bordered)
                    } else if !model.isCheckingGPS || [.acquiring, .unavailable].contains(model.readiness) {
                        Button("Check GPS") { model.enableLocation() }.buttonStyle(.bordered)
                    }
                    Text("Heart rate is not connected. You can run without it.").foregroundStyle(.secondary)
                }
                .font(.body)
                .padding(SlorunSpacing.large)
                .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent))
                Button {
                    model.start()
                    presentsSession = model.state == .countdown
                } label: { Label("Start Run", systemImage: "play.fill") }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .disabled(model.readiness != .ready)
                .accessibilityHint("Recording starts after the countdown when GPS is ready.")
                Text("Finish your run to save it. An unfinished recording is not recovered after app termination.")
                    .font(.body).foregroundStyle(.secondary)
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(.bordered)
                if let completed = store.history.first {
                    NavigationLink("Review Last Run") { StoredRunDetailView(id: completed.id) }
                        .buttonStyle(.bordered)
                }
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Run")
        .fullScreenCover(isPresented: $presentsSession) {
            RunSessionView(model: model) { presentsSession = false }.tint(SlorunTheme.accent)
        }
        .task {
            while !Task.isCancelled {
                model.refresh()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onDisappear { model.leavePreparation() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.foreground() }
        }
    }
}

#Preview("Preparation") { AppRootView() }
