import SwiftUI

struct RunPreparationView: View {
    @State private var model = RunSessionModel()
    @State private var presentsSession = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Text("Free Run").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("Find your rhythm.").font(.title2)
                Text("Record an outdoor run with your iPhone. Your latest completed run stays available during this app session.")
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
                Text("No permanent storage yet. Keep Slorun open until you have reviewed your run.")
                    .font(.body).foregroundStyle(.secondary)
                if let completed = model.lastCompletedSnapshot {
                    NavigationLink("Review Last Run") { RunDetailView(snapshot: completed) }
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

#Preview("Preparation") { NavigationStack { RunPreparationView() } }
#Preview("Preparation • dark") { NavigationStack { RunPreparationView() }.preferredColorScheme(.dark) }
#Preview("Preparation • large") { NavigationStack { RunPreparationView() }.environment(\.dynamicTypeSize, .accessibility3) }
