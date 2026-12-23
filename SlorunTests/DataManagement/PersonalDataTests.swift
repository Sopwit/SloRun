import Foundation
import HealthKit
import SwiftData
import Testing
@testable import Slorun

@MainActor
struct PersonalDataTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000.125)

    private func withPreferences<T>(_ body: (RunPreferences, UserDefaults) throws -> T) rethrows -> T {
        let suite = "slorun.personal-data.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        return try body(RunPreferences(defaults: defaults), defaults)
    }

    private func store() throws -> RunStore {
        RunStore(container: try RunStore.makeContainer(inMemory: true))
    }

    private func onboarding(
        _ preferences: RunPreferences, hasRuns: Bool = false, hasRecovery: Bool = false, busy: Bool = false
    ) -> OnboardingPresentationPolicy.Decision {
        OnboardingPresentationPolicy.evaluate(
            onboarding: preferences.onboarding, hadPreExistingPreferences: preferences.hadPreExistingPreferenceKeysOnInit,
            hasSavedRunsOrIssues: hasRuns, hasTrainingPlansOrCustomWorkouts: false,
            hasLocalProfileOrIssue: false, hasRecoveryCheckpointOrIssue: hasRecovery, isSessionInFlight: busy
        )
    }

    @Test func firstRunResumesAndSkipPersistsWithoutResettingChoices() {
        withPreferences { preferences, defaults in
            #expect(onboarding(preferences) == .presentFirstRun(resumeStep: 0))
            #expect(preferences.appearance == .system)
            #expect(!preferences.assistant.voiceEnabled)
            preferences.updateOnboardingProgress(stepIndex: 1)
            preferences.distanceUnit = .miles
            preferences.appearance = .dark
            let next = RunPreferences(defaults: defaults)
            #expect(onboarding(next) == .presentFirstRun(resumeStep: 1))
            next.completeOnboarding(skipped: true, now: date)
            let reopened = RunPreferences(defaults: defaults)
            #expect(onboarding(reopened) == .alreadyCompleted)
            #expect(reopened.distanceUnit == .miles)
            #expect(reopened.appearance.preferredColorScheme == .dark)
        }
    }

    @Test func upgradesAndRecoveryKeepExistingPreferences() {
        withPreferences { preferences, defaults in
            #expect(onboarding(preferences, hasRuns: true) == .autoSatisfyExistingInstallation)
            #expect(onboarding(preferences, hasRecovery: true) == .autoSatisfyExistingInstallation)
            #expect(onboarding(preferences, busy: true) == .deferredForSafeguard)
            defaults.set("miles", forKey: "run.distanceUnit.v1")
            let upgraded = RunPreferences(defaults: defaults)
            #expect(onboarding(upgraded) == .autoSatisfyExistingInstallation)
            upgraded.satisfyOnboardingForExistingInstallation(now: date)
            #expect(upgraded.distanceUnit == .miles)
            #expect(upgraded.appearance.preferredColorScheme == nil)
        }
    }

    @Test func turkishResourcesAndNumberFormatting() throws {
        let app = Bundle(for: HealthKitAdapter.self)
        let path = try #require(app.path(forResource: "tr", ofType: "lproj"))
        let turkish = try #require(Bundle(path: path))
        #expect(turkish.localizedString(forKey: "Data & Privacy", value: nil, table: nil) == "Veriler ve Gizlilik")
        #expect(turkish.localizedString(forKey: "Prepare Free Run", value: nil, table: nil) == "Serbest Koşuya Hazırlan")
        #expect(DistanceFormat(locale: Locale(identifier: "tr_TR")).number(meters: 1_250) == "1,25")
    }

    @Test func weeklyGoalsExcludeFutureAndPriorWeekRecords() throws {
        let store = try store()
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let start = try #require(calendar.dateInterval(of: .weekOfYear, for: date)?.start)
        for time in [start.addingTimeInterval(-1), start, date.addingTimeInterval(1)] {
            _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run(at: time)), id: UUID())
        }
        let report = PersonalGoalEvaluator.evaluateCurrentWeek(
            goals: PersonalRunningGoals(weeklyDistanceMeters: 2_000, weeklyActiveDurationSeconds: 900, weeklyRunCount: 2),
            history: store.history, now: date, calendar: calendar
        )
        #expect(report.recordedRunCount == 1)
        #expect(report.recordedDistanceMeters == 2_150)
        #expect(report.recordedActiveSeconds == 700.125)
        #expect(report.distanceProgress?.isReached == true)
        #expect(report.runCountProgress?.remaining == 1)
        #expect(report.durationProgress?.remaining == 199.875)
    }

    @Test func jsonKeepsMetricsAndRequiresExplicitRouteAndNameSelection() throws {
        let store = try store()
        let id = UUID()
        let run = RunStoreTests().run(at: date, meters: 0, elevation: nil)
        _ = try store.save(RunSessionSnapshot(recorded: run), id: id)
        let raw = try ActivityExportService.buildExportData(
            container: store.modelContainer, format: .json, scope: .singleRun(id),
            options: ActivityExportOptions(), profileDisplayName: "Private", now: date
        )
        let root = try #require(JSONSerialization.jsonObject(with: raw.data) as? [String: Any])
        let runs = try #require(root["runs"] as? [[String: Any]])
        let record = try #require(runs.first)
        #expect(root["exportFormatVersion"] as? Int == 1)
        #expect(record["distanceMeters"] as? Double == 0)
        #expect(record["activeDurationSeconds"] as? Double == 700.125)
        #expect((record["elevationGainMeters"] as? [String: Any])?["value"] == nil)
        #expect(!String(decoding: raw.data, as: UTF8.self).contains("Private"))
        #expect(!String(decoding: raw.data, as: UTF8.self).contains("latitude"))
    }

    @Test func csvEscapesMultilineTextAndNeutralizesFormulaPrefixes() {
        #expect(ActivityExportService.escapeCSVField("lap,\"easy\"\nnext", protectFormula: true) == "\"lap,\"\"easy\"\"\nnext\"")
        #expect(ActivityExportService.escapeCSVField("  =1+2", protectFormula: true) == "'  =1+2")
        #expect(ActivityExportService.sanitizeSpreadsheetFormula("\n@SUM(A1)").hasPrefix("'"))
        #expect(ActivityExportService.sanitizeSpreadsheetFormula("Easy Run") == "Easy Run")
    }

    @Test func gpxPreservesSeparateSegmentsAndRecordedTimestamps() throws {
        let store = try store()
        let id = UUID()
        let run = RunStoreTests().run(at: date)
        _ = try store.save(RunSessionSnapshot(recorded: run), id: id)
        #expect(throws: ActivityExportError.routeConsentRequiredForGPX) {
            try ActivityExportService.buildExportData(
                container: store.modelContainer, format: .gpx, scope: .singleRun(id), options: ActivityExportOptions()
            )
        }
        let raw = try ActivityExportService.buildExportData(
            container: store.modelContainer, format: .gpx, scope: .singleRun(id),
            options: ActivityExportOptions(includeRouteCoordinates: true)
        )
        let gpx = String(decoding: raw.data, as: UTF8.self)
        #expect(gpx.components(separatedBy: "<trkseg>").count == 3)
        #expect(gpx.components(separatedBy: "<trkpt ").count == run.route.count + 1)
        #expect(gpx.contains(ActivityExportService.iso8601Timestamp(run.route[0].sample.timestamp)))
    }

    private func archive(from store: RunStore) throws -> Data {
        try LocalBackupService.buildArchiveData(
            container: store.modelContainer, options: LocalBackupCreationOptions(),
            preferencesSnapshot: nil, profileSnapshot: nil, now: date
        ).data
    }

    private func preview(_ data: Data, into store: RunStore, preferences: RunPreferences) throws
        -> (archive: SlorunBackupArchive, preview: BackupRestorePreview) {
        try LocalBackupService.validateAndPreview(
            data: data, container: store.modelContainer, currentPreferences: preferences.portableSnapshot(), currentProfile: nil
        )
    }

    @Test func backupRoundTripPreservesIdentityPrecisionAndTrainingLinks() throws {
        try withPreferences { preferences, _ in
            let source = try store()
            let target = try store()
            let id = UUID()
            let run = RunStoreTests().run(at: date)
            _ = try source.save(RunSessionSnapshot(recorded: run), id: id)
            let planID = try source.training.create(TrainingConfiguration(startDate: date))
            let workout = try #require(source.training.plans.first?.workouts.first(where: { $0.kind != .rest }))
            try source.training.associate(workoutID: workout.id, runID: id)
            let data = try archive(from: source)
            let restored = try preview(data, into: target, preferences: preferences)
            #expect(restored.preview.newRunIDs == [id])
            _ = try LocalBackupService.performRestore(
                archive: restored.archive, decision: BackupRestoreDecision(), store: target,
                preferences: preferences, profileStore: LocalProfileStore(transient: true)
            )
            #expect(try target.load(id).recordedRun?.route == run.route)
            #expect(try target.load(id).recordedRun?.startedAt == date)
            let plan = try #require(target.training.plans.first)
            #expect(plan.id == planID)
            #expect(plan.workouts.first(where: { $0.id == workout.id })?.runID == id)
            let again = try preview(data, into: target, preferences: preferences)
            #expect(again.preview.totalIdenticalSkippedCount == 2)
        }
    }

    @Test func rejectsMalformedFutureVersionAndDuplicateIDsBeforeMutation() throws {
        try withPreferences { preferences, _ in
            let source = try store()
            let target = try store()
            _ = try source.save(RunSessionSnapshot(recorded: RunStoreTests().run(at: date)), id: UUID())
            let data = try archive(from: source)
            #expect(throws: LocalBackupError.malformedOrTruncatedArchive) {
                try preview(Data(data.dropLast()), into: target, preferences: preferences)
            }
            var root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            root["formatVersion"] = 999
            let future = try JSONSerialization.data(withJSONObject: root)
            #expect(throws: LocalBackupError.unsupportedFutureVersion(999)) {
                try preview(future, into: target, preferences: preferences)
            }
            root["formatVersion"] = 1
            var manifest = try #require(root["manifest"] as? [String: Any])
            manifest["runCount"] = 2
            root["manifest"] = manifest
            let runs = try #require(root["runs"] as? [[String: Any]])
            let id = try #require(runs.first?["id"] as? String)
            root["runs"] = runs + runs
            let duplicate = try JSONSerialization.data(withJSONObject: root)
            #expect(throws: LocalBackupError.duplicateIdentifier("Run \(id)")) {
                try preview(duplicate, into: target, preferences: preferences)
            }
            #expect(target.history.isEmpty)
        }
    }

    @Test func changedRouteIsAConflictAndExistingRunIsKept() throws {
        try withPreferences { preferences, _ in
            let source = try store()
            let target = try store()
            let id = UUID()
            let original = RunStoreTests().run(at: date)
            let changed = RecordedRun(startedAt: original.startedAt, endedAt: original.endedAt, metrics: original.metrics,
                                      route: Array(original.route.dropLast()) + [original.route[original.route.count - 2]],
                                      splits: original.splits)
            _ = try source.save(RunSessionSnapshot(recorded: changed), id: id)
            _ = try target.save(RunSessionSnapshot(recorded: original), id: id)
            let restore = try preview(archive(from: source), into: target, preferences: preferences)
            #expect(restore.preview.conflictingRunIDs == [id])
            _ = try LocalBackupService.performRestore(
                archive: restore.archive, decision: BackupRestoreDecision(), store: target,
                preferences: preferences, profileStore: LocalProfileStore(transient: true)
            )
            #expect(try target.load(id).recordedRun?.route == original.route)
        }
    }

    @Test func failureBeforeCommitRollsBackRunsAndPlans() throws {
        try withPreferences { preferences, _ in
            let source = try store()
            let target = try store()
            let existingID = UUID()
            let incomingID = UUID()
            let run = RunStoreTests().run(at: date)
            _ = try target.save(RunSessionSnapshot(recorded: run), id: existingID)
            _ = try source.save(RunSessionSnapshot(recorded: run), id: incomingID)
            _ = try source.training.create(TrainingConfiguration(startDate: date))
            let restore = try preview(archive(from: source), into: target, preferences: preferences)
            #expect(throws: LocalBackupError.restoreTransactionFailed) {
                try LocalBackupService.performRestore(
                    archive: restore.archive, decision: BackupRestoreDecision(), store: target,
                    preferences: preferences, profileStore: LocalProfileStore(transient: true),
                    beforeDatabaseCommit: { throw CocoaError(.fileWriteOutOfSpace) }
                )
            }
            target.refresh()
            #expect(target.history.map(\.id) == [existingID])
            #expect(target.training.plans.isEmpty)
            #expect(try target.context.fetchCount(FetchDescriptor<StoredRunContent>()) == 1)
        }
    }

    @Test func authoritativeTimingRoundTripKeepsLegacyHealthDurationAndSyncIdentity() throws {
        let store = try store()
        let id = UUID()
        let run = RunStoreTests().run(at: date)
        let timing = try #require(AuthoritativeSessionTiming(
            totalDurationSeconds: 730.25, activeDurationSeconds: run.metrics.activeSeconds,
            wallClockStartedAt: date, wallClockEndedAt: run.endedAt,
            events: [
                RunSessionTimingEvent(kind: .pause, source: .manual, occurredAt: date.addingTimeInterval(10),
                                      monotonicOffsetSeconds: 10, activeSecondsAtEvent: 10),
                RunSessionTimingEvent(kind: .resume, source: .manual, occurredAt: date.addingTimeInterval(40.125),
                                      monotonicOffsetSeconds: 40.125, activeSecondsAtEvent: 10)
            ]
        ))
        var snapshot = RunSessionSnapshot(recorded: run)
        snapshot.authoritativeTiming = timing
        _ = try store.save(snapshot, id: id)
        let loaded = try store.load(id)
        #expect(loaded.authoritativeTiming == timing)
        #expect(loaded.timing?.pausedSeconds == 30.125)
        let restored = try #require(loaded.recordedRun)
        let modern = HealthRunExport(id: id, run: restored, authoritativeTiming: timing)
        let legacy = HealthRunExport(id: id, run: restored)
        #expect(modern.identity == legacy.identity)
        #expect(HealthKitAdapter.makeWorkout(modern).duration == run.metrics.activeSeconds)
        #expect(HealthKitAdapter.makeWorkout(legacy).duration == run.metrics.activeSeconds)
    }

    @Test func v5FixtureMigratesWithoutInventingHistoricalTiming() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Migration.store")
        let id = UUID()
        let run = RunStoreTests().run(at: date)
        do {
            let schema = Schema(versionedSchema: RunSchemaV5.self)
            let config = ModelConfiguration("SlorunRuns", schema: schema, url: url, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
            let content = RunSchemaV5.StoredRunContent(
                routeData: try RunPayloadCodec.encodeRoute(run.route), splitData: try RunPayloadCodec.encodeSplits(run.splits)
            )
            context.insert(RunSchemaV5.StoredRun(id: id, run: run, content: content))
            try context.save()
        }
        let upgraded = RunStore(container: try RunStore.makeContainer(url: url))
        let snapshot = try upgraded.load(id)
        #expect(snapshot.recordedRun?.route == run.route)
        #expect(snapshot.recordedRun?.metrics.activeSeconds == run.metrics.activeSeconds)
        #expect(snapshot.authoritativeTiming == nil)
        #expect(snapshot.timing == nil)
    }
}
