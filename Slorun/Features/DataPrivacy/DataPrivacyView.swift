import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct DataPrivacyView: View {
    @Environment(RunStore.self) private var store
    @Environment(RunPreferences.self) private var preferences
    @Environment(LocalProfileStore.self) private var profile
    @Environment(RunCheckpointStore.self) private var recovery
    @Environment(AppNavigationRouter.self) private var router
    @Environment(AnalyticsCoordinator.self) private var analytics
    @Environment(WidgetSyncCoordinator.self) private var widgets
    @Environment(TrainingReminderCoordinator.self) private var reminders
    @Environment(RunAssistantCoordinator.self) private var assistant
    @Environment(RunWeather.self) private var weather
    @Environment(RecommendationDismissalStore.self) private var dismissals
    @Environment(\.openURL) private var openURL
    @State private var includePreferences = false
    @State private var includeProfile = false
    @State private var confirmBackup = false
    @State private var importFile = false
    @State private var review: RestoreReview?
    @State private var share: LocalShare?
    @State private var worker: Task<Void, Never>?
    @State private var deletion: Deletion?
    @State private var message: String?
    @State private var incompleteBackup: LocalShare?

    private var protected: Bool { router.isSessionInFlight || recovery.blocksNewRun }

    var body: some View {
        @Bindable var preferences = preferences
        List {
            Section("Stored on this iPhone") {
                Text("Saved activities include measurements, splits and available GPS routes. Training plans, custom workouts, preferences and your optional name and photo also stay on this iPhone.")
                NavigationLink("Manage Local Profile") { ProfileEditorView() }
            }
            Section("Activity export") {
                NavigationLink("Export Activities") { ActivityExportView() }.disabled(protected)
            }
            Section("Local backup") {
                Toggle("Include preferences", isOn: $includePreferences)
                Toggle("Include local name and photo", isOn: $includeProfile)
                Text("Backups contain saved routes and training data. The backup file is unencrypted and may reveal sensitive locations. Choose where to save it when sharing.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Create Backup") { confirmBackup = true }
                Button("Open Backup for Review") { importFile = true }
            }
            .disabled(protected || worker != nil)
            if worker != nil {
                Section {
                    SwiftUI.ProgressView("Preparing data…")
                    Button("Cancel") { worker?.cancel() }
                }
            }
            if protected {
                Text("Finish the active run or review the interrupted run before managing stored activities.")
                    .foregroundStyle(.secondary)
            }
            Section("Permissions and visibility") {
                Text("Enable precise location from Run when you are ready to record an outdoor activity. You can review location access in iOS Settings.")
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                NavigationLink("Apple Health") { HealthSettingsView(health: store.health) }
                Toggle("Show nearby weather", isOn: $preferences.showWeather)
                Text("Optional nearby weather uses Apple Weather when available. Apple Health and other system integrations follow your iOS permissions.")
                    .font(.footnote).foregroundStyle(.secondary)
                NavigationLink("Widgets, Live Activities & Reminders") { PlatformIntegrationsSettingsView() }
            }
            Section("Delete local data") {
                ForEach(Deletion.allCases) { operation in
                    Button(role: .destructive) { deletion = operation } label: { Text(operation.title) }
                }
            }
            .disabled(protected || worker != nil)
        }
        .navigationTitle("Data & Privacy")
        .alert("Create a backup with GPS routes?", isPresented: $confirmBackup) {
            Button("Create Backup", action: createBackup)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This file can reveal the locations where you start, finish or run. Anyone with the file can read its contents.")
        }
        .alert(item: $deletion) { item in
            Alert(title: Text(item.title), message: Text(item.explanation),
                  primaryButton: .destructive(Text("Confirm")) { delete(item) },
                  secondaryButton: .cancel())
        }
        .alert("Data & Privacy", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
        .alert("Some records could not be backed up", isPresented: Binding(
            get: { incompleteBackup != nil }, set: { _ in }
        )) {
            Button("Share Partial Backup") { share = incompleteBackup; incompleteBackup = nil }
            Button("Cancel", role: .cancel) { incompleteBackup?.cleanup(); incompleteBackup = nil }
        } message: {
            Text("The backup includes readable, supported records. Your original records are kept.")
        }
        .fileImporter(isPresented: $importFile, allowedContentTypes: [.data]) { result in
            do { prepareRestore(try result.get()) }
            catch { message = String(localized: "The selected backup could not be opened.") }
        }
        .sheet(item: $share) { item in item.sheet }
        .sheet(item: $review) { item in
            BackupRestoreReviewView(preview: item.preview, canRestore: !protected) { decision in
                restore(item, decision: decision)
            }
        }
        .onDisappear { worker?.cancel() }
    }

    private func createBackup() {
        guard !protected, worker == nil else { return }
        let options = LocalBackupCreationOptions(includePreferences: includePreferences, includeLocalProfile: includeProfile)
        let profileSnapshot = profile.profile
        let preferenceSnapshot = preferences.portableSnapshot()
        let dataRevision = store.dataRevision
        worker = Task {
            defer { worker = nil }
            do {
                let artifact = try await LocalBackupService.createBackupFile(
                    container: store.modelContainer, options: options,
                    preferencesSnapshot: preferenceSnapshot, profileSnapshot: profileSnapshot
                )
                guard !Task.isCancelled, !protected, store.dataRevision == dataRevision else {
                    LocalBackupService.removeOwnedTemporaryBackupFile(at: artifact.fileURL)
                    if !Task.isCancelled, !protected {
                        message = String(localized: "Local data changed while the file was being prepared. Try again.")
                    }
                    return
                }
                let item = LocalShare(items: [artifact.fileURL]) {
                    LocalBackupService.removeOwnedTemporaryBackupFile(at: artifact.fileURL)
                }
                if artifact.skippedUnreadableRecordCount > 0 {
                    incompleteBackup = item
                } else {
                    share = item
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { message = exportFeedback(error) }
            }
        }
    }

    private func prepareRestore(_ url: URL) {
        guard !protected, worker == nil else { return }
        let revision = store.dataRevision
        let localPreferences = preferences.portableSnapshot()
        let localProfile = profile.profile
        worker = Task {
            defer { worker = nil }
            do {
                let result = try await LocalBackupService.validateAndPreviewFromFile(
                    url: url, container: store.modelContainer,
                    currentPreferences: localPreferences, currentProfile: localProfile
                )
                try Task.checkCancellation()
                guard !protected else { return }
                review = RestoreReview(archive: result.archive, preview: result.preview, revision: revision,
                                       preferences: localPreferences, profile: localProfile)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { message = exportFeedback(error) }
            }
        }
    }

    private func restore(_ item: RestoreReview, decision: BackupRestoreDecision) -> String? {
        guard !protected, store.health.exporting.isEmpty else {
            return String(localized: "Finish the current run or Apple Health export before restoring.")
        }
        guard store.dataRevision == item.revision,
              preferences.portableSnapshot() == item.preferences, profile.profile == item.profile else {
            review = nil
            message = String(localized: "Local data changed. Open the backup again to review the current merge.")
            return nil
        }
        do {
            let result = try LocalBackupService.performRestore(
                archive: item.archive, decision: decision, store: store, preferences: preferences,
                profileStore: profile, analytics: analytics, widgetSync: widgets, reminders: reminders,
                navigationRouter: router
            )
            let inserted = result.insertedRuns + result.insertedPlans + result.insertedCustomWorkouts
            review = nil
            message = String(localized: "Restore finished. Records added: \(inserted).")
            if decision.applyBackupProfile && !result.appliedProfile {
                message = String(localized: "Activities and training were restored. The local profile could not be saved.")
            }
            return nil
        } catch {
            return exportFeedback(error)
        }
    }

    private func delete(_ item: Deletion) {
        guard !protected, worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            guard !protected else { return }
            do {
                switch item {
                case .activities:
                    _ = try await LocalDataDeletionService.deleteAllSavedRuns(
                        store: store, preferences: preferences, analytics: analytics, widgetSync: widgets,
                        reminders: reminders, navigationRouter: router
                    )
                case .plans, .workouts:
                    _ = try await LocalDataDeletionService.deleteTrainingData(
                        scope: item == .plans ? .trainingPlansOnly : .customWorkoutsOnly,
                        store: store, preferences: preferences, analytics: analytics, widgetSync: widgets,
                        reminders: reminders, navigationRouter: router
                    )
                case .profile:
                    _ = try LocalDataDeletionService.removeLocalProfile(profileStore: profile, navigationRouter: router)
                case .preferences:
                    _ = try await LocalDataDeletionService.resetPreferences(
                        preferences: preferences, store: store, assistant: assistant, weather: weather,
                        dismissals: dismissals, widgetSync: widgets, reminders: reminders, navigationRouter: router
                    )
                }
                message = String(localized: "Your local data was updated.")
            } catch { message = exportFeedback(error) }
        }
    }
}

private enum Deletion: String, CaseIterable, Identifiable {
    case activities, plans, workouts, profile, preferences
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .activities: "Delete All Saved Activities"
        case .plans: "Delete Training Plans"
        case .workouts: "Delete Custom Workouts"
        case .profile: "Remove Local Name and Photo"
        case .preferences: "Reset Preferences"
        }
    }
    var explanation: LocalizedStringKey {
        switch self {
        case .activities: "Permanently deletes saved runs, routes and splits and clears their training associations. Training plans, custom workouts, profile, settings and Apple Health copies are kept."
        case .plans: "Permanently deletes your plans and scheduled workouts and cancels their reminders. Saved runs and custom workout definitions are kept."
        case .workouts: "Permanently deletes custom workout definitions and removes links to them on planned workouts. Saved run results and training plans are kept."
        case .profile: "Removes your display name and photo from this iPhone. Activities, training, and preferences are kept."
        case .preferences: "Resets appearance, units, running, assistant and platform preferences, turns off automatic Apple Health export and clears weekly targets. Activities, training and profile are kept."
        }
    }
}

private struct RestoreReview: Identifiable {
    let id = UUID()
    let archive: SlorunBackupArchive
    let preview: BackupRestorePreview
    let revision: UInt64
    let preferences: PortablePreferencesSnapshot
    let profile: LocalProfile?
}

private struct BackupRestoreReviewView: View {
    @Environment(\.dismiss) private var dismiss
    let preview: BackupRestorePreview
    let canRestore: Bool
    let onRestore: (BackupRestoreDecision) -> String?
    @State private var keepConflicts = false
    @State private var preferences = false
    @State private var profile = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Backup contents") {
                    LabeledContent("Created") { Text(preview.backupCreatedAt, format: .dateTime) }
                    LabeledContent("Saved runs", value: preview.manifest.runCount.formatted())
                    LabeledContent("Training plans", value: preview.manifest.trainingPlanCount.formatted())
                    LabeledContent("Custom workouts", value: preview.manifest.customWorkoutCount.formatted())
                    LabeledContent("New records", value: preview.totalNewCount.formatted())
                    LabeledContent("Matching records", value: preview.totalIdenticalSkippedCount.formatted())
                    LabeledContent("Conflicting records", value: preview.totalRecordConflictCount.formatted())
                }
                Section("Merge behavior") {
                    Text("Add new records and skip matching records. Existing records are kept when there is a conflict.")
                    if preview.hasAnyMaterialConflict {
                        Toggle("Keep existing records and continue", isOn: $keepConflicts)
                    }
                    if preview.hasActivePlanCollision {
                        Text("An imported active plan will be paused if an active plan already exists.")
                    }
                    ForEach(Array(preview.unlinkedMissingReferenceNotes.enumerated()), id: \.offset) { _, note in Text(note) }
                    DisclosureGroup("Conflict details") {
                        ForEach(preview.conflicts) { conflict in
                            VStack(alignment: .leading) {
                                Text(conflict.title).font(.headline)
                                Text(conflict.detail).foregroundStyle(.secondary)
                            }
                        }
                    }.disabled(preview.conflicts.isEmpty)
                    if preview.preferencesDisposition == .newLocalEmpty || preview.preferencesDisposition == .differsFromLocal {
                        Toggle("Apply backup preferences", isOn: $preferences)
                    }
                    if preview.profileDisposition == .newLocalEmpty || preview.profileDisposition == .differsFromLocal {
                        Toggle("Apply backup name and photo", isOn: $profile)
                    }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
                Button("Restore Reviewed Backup") {
                    error = onRestore(BackupRestoreDecision(applyBackupPreferences: preferences, applyBackupProfile: profile))
                }
                .disabled(!canRestore || (preview.hasAnyMaterialConflict && !keepConflicts))
            }
            .navigationTitle("Review Backup")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
