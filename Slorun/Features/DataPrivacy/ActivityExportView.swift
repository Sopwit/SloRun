import SwiftUI
import UIKit

struct ActivityExportView: View {
    private enum Scope: CaseIterable, Identifiable {
        case all, dates, training
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .all: "All Saved Activities"
            case .dates: "Date Range"
            case .training: "Training Plans and Custom Workouts"
            }
        }
    }

    let run: RunSessionSnapshot?
    @Environment(RunStore.self) private var store
    @Environment(LocalProfileStore.self) private var profile
    @Environment(AppNavigationRouter.self) private var router
    @Environment(RunCheckpointStore.self) private var recovery
    @Environment(\.calendar) private var calendar
    @State private var scope = Scope.all
    @State private var format = ActivityExportFormat.json
    @State private var start = Calendar.current.date(byAdding: .day, value: -29, to: .now) ?? .now
    @State private var end = Date.now
    @State private var includeRoute = false
    @State private var includeName = false
    @State private var includeTraining = true
    @State private var worker: Task<Void, Never>?
    @State private var share: LocalShare?
    @State private var error: String?

    init(run: RunSessionSnapshot? = nil) { self.run = run }

    private var selectableFormats: [ActivityExportFormat] {
        if run != nil { return [.json, .csv, .gpx] }
        return scope == .training ? [.json] : [.json, .csv]
    }

    private var protected: Bool { router.isSessionInFlight || recovery.blocksNewRun }

    var body: some View {
        Form {
            Section("Export format") {
                if run == nil {
                    Picker("Data to export", selection: $scope) {
                        ForEach(Scope.allCases) { item in Text(item.title).tag(item) }
                    }
                    if scope == .dates {
                        DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
                        DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
                    }
                }
                Picker("Format", selection: $format) {
                    ForEach(selectableFormats) { Text($0.title).tag($0) }
                }
                Text(format.subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            .disabled(worker != nil)
            Section("Include in file") {
                if format == .gpx || (format == .json && scope != .training) {
                    Toggle("Include recorded GPS route", isOn: $includeRoute)
                    Text("GPS routes can reveal your home, workplace and other sensitive locations.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if format == .gpx && (run?.routeIssue != nil || run?.recordedRun?.route.isEmpty != false) {
                        Text("No valid GPS route is available for this run.").foregroundStyle(.secondary)
                    }
                }
                if format == .json && profile.profile?.displayName != nil {
                    Toggle("Include local display name", isOn: $includeName)
                }
                if scope != .training && format != .gpx {
                    Toggle("Include training associations", isOn: $includeTraining)
                }
            }
            .disabled(worker != nil)
            if let error { Text(error).foregroundStyle(.secondary) }
            if worker == nil {
                Button("Prepare Export", action: export)
                    .disabled(protected || (format == .gpx && !includeRoute))
            } else {
                SwiftUI.ProgressView("Preparing export…")
                Button("Cancel") { worker?.cancel() }
            }
        }
        .navigationTitle("Export Activities")
        .onChange(of: scope) {
            if !selectableFormats.contains(format) { format = .json }
            includeRoute = false
        }
        .onChange(of: format) { includeRoute = false }
        .onDisappear { worker?.cancel() }
        .sheet(item: $share) { item in item.sheet }
    }

    private func export() {
        guard worker == nil, !protected else { return }
        let request: ActivityExportScope
        if let id = run?.storedID {
            request = .singleRun(id)
        } else {
            switch scope {
            case .all: request = .allHistory
            case .dates: request = .dateRange(start: start, end: end)
            case .training: request = .trainingAndWorkouts
            }
        }
        let options = ActivityExportOptions(
            includeRouteCoordinates: format != .csv && scope != .training && includeRoute,
            includeTrainingContext: includeTraining,
            includeProfileDisplayName: format == .json && includeName
        )
        error = nil
        let dataRevision = store.dataRevision
        worker = Task {
            defer { worker = nil }
            do {
                let artifact = try await ActivityExportService.exportToTemporaryFile(
                    container: store.modelContainer, format: format, scope: request, options: options,
                    profileDisplayName: options.includeProfileDisplayName ? profile.profile?.displayName : nil, calendar: calendar
                )
                guard !Task.isCancelled, !protected, store.dataRevision == dataRevision else {
                    ActivityExportService.removeOwnedTemporaryFile(at: artifact.fileURL)
                    if !Task.isCancelled, !protected {
                        error = String(localized: "Local data changed while the file was being prepared. Try again.")
                    }
                    return
                }
                share = LocalShare(items: [artifact.fileURL]) {
                    ActivityExportService.removeOwnedTemporaryFile(at: artifact.fileURL)
                }
            } catch is CancellationError {
                return
            } catch { if !Task.isCancelled { self.error = exportFeedback(error) } }
        }
    }
}

struct ActivitySummaryShareView: View {
    let snapshot: RunSessionSnapshot
    @Environment(\.distanceFormat) private var format
    @Environment(\.colorScheme) private var colorScheme
    @State private var includeRoute = false
    @State private var share: LocalShare?
    @State private var renderFailed = false

    var body: some View {
        let payload = ActivityShareSummaryPayload.build(
            snapshot: snapshot, format: format, options: ActivityShareOptions(includeRouteSilhouette: includeRoute)
        )
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                ActivityShareCardView(payload: payload)
                if snapshot.routeIssue == nil, snapshot.recordedRun?.route.isEmpty == false {
                    Toggle("Include route outline", isOn: $includeRoute)
                    Text("The outline can reveal where you ran if the route shape is recognizable.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Share Summary") {
                    if let image = ActivityShareRenderer.renderImage(payload: payload, colorScheme: colorScheme) {
                        share = LocalShare(items: [image])
                    } else {
                        renderFailed = true
                    }
                }
                .buttonStyle(.borderedProminent)
                if renderFailed { Text("The summary image could not be prepared.").foregroundStyle(.secondary) }
            }
            .slorunReadingColumn(inset: SlorunSpacing.standard)
        }
        .navigationTitle("Activity Summary")
        .sheet(item: $share) { item in item.sheet }
    }
}

struct LocalShare: Identifiable {
    let id = UUID()
    let items: [Any]
    var cleanup: () -> Void = {}

    var sheet: some View {
        LocalShareSheet(items: items).onDisappear(perform: cleanup)
    }
}

private struct LocalShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

func exportFeedback(_ error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? String(localized: "Local data could not be read or saved. Check available storage and try again.")
}
