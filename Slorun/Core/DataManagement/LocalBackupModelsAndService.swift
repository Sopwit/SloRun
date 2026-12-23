import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

// MARK: - Portable Local Backup Format Contract (Task 14)

/// Portable, versioned, unencrypted structured JSON local backup archive.
///
/// Included when available:
/// - Saved runs and validated detailed payloads (routes, splits, structured workout results, V6 session timing).
/// - Training plans and scheduled workout states/links.
/// - User-created structured workout definitions.
/// - Optional portable preferences (excluding system authorization states).
/// - Optional local profile (`displayName` and metadata-stripped bounded JPEG).
///
/// Explicitly excluded:
/// - Account credentials or signing keys.
/// - Analytics caches and WidgetKit snapshot caches.
/// - Temporary interrupted-run checkpoint files.
/// - Core Location, HealthKit, UserNotifications, and ActivityKit permission authorization flags.
nonisolated struct SlorunBackupArchive: Codable, Equatable, Sendable {
    static let currentFormatIdentifier = "com.slorun.local-backup"
    static let currentFormatVersion = 1
    static let currentPersistenceSchemaVersion = 6
    static let fileExtension = "slorunbackup"

    static let maximumArchiveBytes = 50 * 1_024 * 1_024
    static let maximumRunCount = 10_000
    static let maximumPointsPerRun = 100_000
    static let maximumSplitsPerRun = 5_000
    static let maximumPlanCount = 200
    static let maximumCustomWorkoutCount = 500

    struct Manifest: Codable, Equatable, Sendable {
        let runCount: Int
        let trainingPlanCount: Int
        let scheduledWorkoutCount: Int
        let customWorkoutCount: Int
        let includesPreferences: Bool
        let includesProfile: Bool
    }

    struct RoutePointDTO: Codable, Equatable, Sendable {
        let latitude: Double
        let longitude: Double
        let altitude: Double?
        let horizontalAccuracy: Double
        let verticalAccuracy: Double?
        let speed: Double?
        let course: Double?
        let timestamp: Date
        let activeSeconds: Double
        let segment: Int

        init(from point: RunTrackPoint) {
            let s = point.sample
            latitude = s.latitude
            longitude = s.longitude
            altitude = s.altitude.isFinite ? s.altitude : nil
            horizontalAccuracy = s.horizontalAccuracy
            verticalAccuracy = (s.verticalAccuracy.isFinite && s.verticalAccuracy >= 0) ? s.verticalAccuracy : nil
            speed = (s.speed.isFinite && s.speed >= 0) ? s.speed : nil
            course = (s.course.isFinite && s.course >= 0) ? s.course : nil
            timestamp = s.timestamp
            activeSeconds = point.activeSeconds
            segment = point.segment
        }

        var isValid: Bool {
            latitude.isFinite && (-90...90).contains(latitude)
                && longitude.isFinite && (-180...180).contains(longitude)
                && horizontalAccuracy.isFinite && horizontalAccuracy >= 0
                && timestamp.timeIntervalSinceReferenceDate.isFinite
                && activeSeconds.isFinite && activeSeconds >= 0
                && segment >= 0
                && [altitude, verticalAccuracy, speed, course].allSatisfy { $0?.isFinite ?? true }
        }

        var domainPoint: RunTrackPoint {
            RunTrackPoint(
                sample: LocationSample(
                    latitude: latitude,
                    longitude: longitude,
                    altitude: altitude ?? .nan,
                    horizontalAccuracy: horizontalAccuracy,
                    verticalAccuracy: verticalAccuracy ?? -1,
                    speed: speed ?? -1,
                    course: course ?? -1,
                    timestamp: timestamp
                ),
                activeSeconds: activeSeconds,
                segment: segment
            )
        }
    }

    struct SplitDTO: Codable, Equatable, Sendable {
        let number: Int
        let distanceMeters: Double
        let durationSeconds: Double

        init(from split: RunSplit) {
            number = split.number
            distanceMeters = split.distanceMeters
            durationSeconds = split.durationSeconds
        }

        var isValid: Bool {
            number > 0
                && distanceMeters.isFinite && distanceMeters > 0
                && durationSeconds.isFinite && durationSeconds >= 0 && durationSeconds < Double(Int.max / 2)
        }

        var domainSplit: RunSplit {
            RunSplit(number: number, distanceMeters: distanceMeters, durationSeconds: durationSeconds)
        }
    }

    struct RunRecord: Codable, Equatable, Sendable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date
        let distanceMeters: Double
        let activeSeconds: Double
        let totalDurationSeconds: Double?
        let pausedDurationSeconds: Double?
        let elevationGainMeters: Double?
        let elevationIsComplete: Bool
        let fastestKilometerSeconds: Double?
        let goalKindRaw: String?
        let goalTarget: Double?
        let structuredWorkoutName: String?
        let routePoints: [RoutePointDTO]
        let splits: [SplitDTO]
        let structuredWorkoutResult: StructuredWorkoutResult?
        let authoritativeTiming: AuthoritativeSessionTiming?
    }

    struct ScheduledWorkoutRecord: Codable, Equatable, Sendable {
        let id: UUID
        let planID: UUID
        let dayOffset: Int
        let kindRaw: String
        let targetMinutes: Int
        let runID: UUID?
        let skipped: Bool
        let structuredWorkoutID: UUID?
    }

    struct TrainingPlanRecord: Codable, Equatable, Sendable {
        let id: UUID
        let configuration: TrainingConfiguration
        let generatorVersion: Int
        let lifecycleRaw: String
        let createdAt: Date
        let workouts: [ScheduledWorkoutRecord]
    }

    struct CustomWorkoutRecord: Codable, Equatable, Sendable {
        let id: UUID
        let version: Int
        let createdAt: Date
        let updatedAt: Date
        let workout: StructuredWorkout
    }

    let formatIdentifier: String
    let formatVersion: Int
    let persistenceSchemaVersion: Int
    let isEncrypted: Bool
    let createdAt: Date
    let appVersion: String?
    let manifest: Manifest
    let runs: [RunRecord]
    let trainingPlans: [TrainingPlanRecord]
    let customWorkouts: [CustomWorkoutRecord]
    let preferences: PortablePreferencesSnapshot?
    let profile: LocalProfile?
}

nonisolated struct LocalBackupCreationOptions: Equatable, Sendable {
    var includePreferences: Bool = true
    var includeLocalProfile: Bool = false

    init(includePreferences: Bool = true, includeLocalProfile: Bool = false) {
        self.includePreferences = includePreferences
        self.includeLocalProfile = includeLocalProfile
    }
}

nonisolated struct GeneratedBackupArtifact: Equatable, Sendable {
    let fileURL: URL
    let filename: String
    let byteCount: Int
    let manifest: SlorunBackupArchive.Manifest
    let skippedUnreadableRecordCount: Int
}

nonisolated enum LocalBackupError: LocalizedError, Equatable, Sendable {
    case cancelled
    case activeSessionInProgress
    case unsafeFileReference
    case fileTooLarge(Int)
    case malformedOrTruncatedArchive
    case invalidFormatIdentifier
    case unsupportedVersion(Int)
    case unsupportedFutureVersion(Int)
    case manifestCountMismatch
    case countLimitExceeded(String)
    case duplicateIdentifier(String)
    case invalidRecordData(String)
    case invalidRelationship(String)
    case writeFailed
    case restoreTransactionFailed

    var errorDescription: String? {
        switch self {
        case .cancelled:
            String(localized: "Backup operation was canceled.")
        case .activeSessionInProgress:
            String(localized: "Finish and save your active run before creating or restoring a backup.")
        case .unsafeFileReference:
            String(localized: "The selected file path is unsafe or invalid.")
        case .fileTooLarge:
            String(localized: "Backup file exceeds the 50 MB safety limit.")
        case .malformedOrTruncatedArchive:
            String(localized: "Backup file is malformed, truncated, or contains non-finite values.")
        case .invalidFormatIdentifier:
            String(localized: "This file is not a valid SloRun local backup.")
        case .unsupportedVersion(let version):
            String(localized: "Backup format version \(version) is invalid or unsupported.")
        case .unsupportedFutureVersion(let version):
            String(localized: "This backup uses newer format version \(version). Update SloRun before restoring it.")
        case .manifestCountMismatch:
            String(localized: "Backup manifest counts do not match the archive contents. The file may be truncated.")
        case .countLimitExceeded(let detail):
            String(localized: "Backup exceeds supported safety bounds: \(detail).")
        case .duplicateIdentifier(let detail):
            String(localized: "Backup contains duplicate record identifiers: \(detail).")
        case .invalidRecordData(let detail):
            String(localized: "Backup contains invalid record measurements: \(detail).")
        case .invalidRelationship(let detail):
            String(localized: "Backup contains inconsistent record relationships: \(detail).")
        case .writeFailed:
            String(localized: "Backup file could not be written. Check available device storage.")
        case .restoreTransactionFailed:
            String(localized: "Restore could not be saved. Your existing local data was preserved without partial changes.")
        }
    }
}

// MARK: - Preview, Conflict Classification & Restore Options (Tasks 15 & 16)

nonisolated enum BackupOptionalSectionDisposition: String, Equatable, Sendable {
    case notIncluded
    case identicalToLocal
    case newLocalEmpty
    case differsFromLocal
}

nonisolated struct BackupConflictItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case run
        case trainingPlan
        case customWorkout
        case preferences
        case localProfile
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String
}

nonisolated struct BackupRestorePreview: Equatable, Sendable {
    let backupCreatedAt: Date
    let formatVersion: Int
    let manifest: SlorunBackupArchive.Manifest

    let newRunIDs: [UUID]
    let identicalRunIDs: [UUID]
    let conflictingRunIDs: [UUID]

    let newPlanIDs: [UUID]
    let identicalPlanIDs: [UUID]
    let conflictingPlanIDs: [UUID]
    let hasActivePlanCollision: Bool

    let newCustomWorkoutIDs: [UUID]
    let identicalCustomWorkoutIDs: [UUID]
    let conflictingCustomWorkoutIDs: [UUID]

    let unlinkedMissingReferenceNotes: [String]
    let preferencesDisposition: BackupOptionalSectionDisposition
    let profileDisposition: BackupOptionalSectionDisposition
    let conflicts: [BackupConflictItem]

    var totalNewCount: Int {
        newRunIDs.count + newPlanIDs.count + newCustomWorkoutIDs.count
    }

    var totalIdenticalSkippedCount: Int {
        identicalRunIDs.count + identicalPlanIDs.count + identicalCustomWorkoutIDs.count
    }

    var totalRecordConflictCount: Int {
        conflictingRunIDs.count + conflictingPlanIDs.count + conflictingCustomWorkoutIDs.count
    }

    var hasAnyMaterialConflict: Bool {
        !conflicts.isEmpty
    }
}

nonisolated struct BackupRestoreDecision: Equatable, Sendable {
    var applyBackupPreferences = false
    var applyBackupProfile = false
}

nonisolated struct BackupRestoreOutcome: Equatable, Sendable {
    let insertedRuns: Int
    let skippedRuns: Int
    let insertedPlans: Int
    let skippedPlans: Int
    let pausedCollidingActivePlans: Int
    let insertedCustomWorkouts: Int
    let skippedCustomWorkouts: Int
    let appliedPreferences: Bool
    let appliedProfile: Bool
}

// MARK: - Backup Creation, Untrusted Validation & Transactional Merge Service

nonisolated enum LocalBackupService {
    private static let backupTempFolderName = "SlorunOwnedBackups"

    // MARK: - 1. Backup Creation (Off-MainActor Capable)

    static func createBackupFile(
        container: ModelContainer,
        options: LocalBackupCreationOptions,
        preferencesSnapshot: PortablePreferencesSnapshot?,
        profileSnapshot: LocalProfile?,
        appVersion: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        isSessionInFlight: Bool = false,
        now: Date = .now
    ) async throws -> GeneratedBackupArtifact {
        if isSessionInFlight {
            throw LocalBackupError.activeSessionInProgress
        }

        return try await UserDataFileWork.run {
            try Task.checkCancellation()
            let built = try buildArchiveData(
                container: container,
                options: options,
                preferencesSnapshot: preferencesSnapshot,
                profileSnapshot: profileSnapshot,
                appVersion: appVersion,
                now: now
            )
            try Task.checkCancellation()

            let directory = try ownedBackupTemporaryDirectory()
            let expiredBefore = now.addingTimeInterval(-86_400)
            if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) {
                for file in files where file.pathExtension == SlorunBackupArchive.fileExtension {
                    if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < expiredBefore {
                        removeOwnedTemporaryBackupFile(at: file)
                    }
                }
            }
            let stamp = filenameTimestamp(now)
            let filename = "slorun-backup-\(stamp)-\(UUID().uuidString.prefix(8)).\(SlorunBackupArchive.fileExtension)"
            let url = directory.appendingPathComponent(filename)

            do {
                try built.data.write(
                    to: url,
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
            } catch {
                throw LocalBackupError.writeFailed
            }

            return GeneratedBackupArtifact(
                fileURL: url,
                filename: filename,
                byteCount: built.data.count,
                manifest: built.archive.manifest,
                skippedUnreadableRecordCount: built.skippedUnreadableRecords
            )
        }
    }

    static func removeOwnedTemporaryBackupFile(at url: URL) {
        guard let dir = try? ownedBackupTemporaryDirectory() else { return }
        let standardizedDir = dir.standardizedFileURL.path
        let standardizedTarget = url.standardizedFileURL.path
        guard standardizedTarget.hasPrefix(standardizedDir + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func ownedBackupTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(backupTempFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func buildArchiveData(
        container: ModelContainer,
        options: LocalBackupCreationOptions,
        preferencesSnapshot: PortablePreferencesSnapshot?,
        profileSnapshot: LocalProfile?,
        appVersion: String? = nil,
        now: Date = .now
    ) throws -> (archive: SlorunBackupArchive, data: Data, skippedUnreadableRecords: Int) {
        let context = ModelContext(container)
        context.autosaveEnabled = false

        let storedRuns = try context.fetch(
            FetchDescriptor<StoredRun>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        )
        var runRecords: [SlorunBackupArchive.RunRecord] = []
        var skippedRuns = 0
        var detailedPointCount = 0

        guard storedRuns.count <= SlorunBackupArchive.maximumRunCount else {
            throw LocalBackupError.countLimitExceeded(String(localized: "Too many runs"))
        }
        for row in storedRuns {
            if Task.isCancelled { throw LocalBackupError.cancelled }

            guard row.startedAt.timeIntervalSinceReferenceDate.isFinite,
                  row.endedAt.timeIntervalSinceReferenceDate.isFinite,
                  row.distanceMeters.isFinite, row.distanceMeters >= 0,
                  row.activeSeconds.isFinite, row.activeSeconds >= 0, row.activeSeconds < Double(Int.max / 2),
                  (row.elevationGainMeters.map { $0.isFinite && $0 >= 0 } ?? true),
                  let content = row.content,
                  let route = try? RunPayloadCodec.decodeRoute(content.routeData),
                  let splits = try? RunPayloadCodec.decodeSplits(content.splitData) else {
                skippedRuns += 1
                continue
            }

            detailedPointCount += route.count + splits.count
            guard detailedPointCount <= SlorunBackupArchive.maximumArchiveBytes / 90 else {
                throw LocalBackupError.countLimitExceeded(String(localized: "Too many route points or splits"))
            }

            if let kind = row.goalKindRaw, RunGoal(kind: kind, target: row.goalTarget) == nil {
                skippedRuns += 1
                continue
            }

            var workoutResult: StructuredWorkoutResult? = nil
            if let wData = content.workoutResultData {
                guard let decoded = try? RunPayloadCodec.decodeWorkoutResult(wData) else {
                    skippedRuns += 1
                    continue
                }
                workoutResult = decoded
            }

            var authTiming: AuthoritativeSessionTiming? = nil
            if let tData = content.sessionTimingData {
                if let decoded = try? RunPayloadCodec.decodeSessionTiming(tData),
                   abs(decoded.activeDurationSeconds - row.activeSeconds) <= 0.05 {
                    authTiming = decoded
                }
            }

            let validFastest = row.fastestKilometerSeconds.flatMap {
                $0.isFinite && $0 >= 0 && $0 < Double(Int.max / 2) ? $0 : nil
            }

            runRecords.append(SlorunBackupArchive.RunRecord(
                id: row.id,
                startedAt: row.startedAt,
                endedAt: row.endedAt,
                distanceMeters: row.distanceMeters,
                activeSeconds: row.activeSeconds,
                totalDurationSeconds: authTiming?.totalDurationSeconds ?? row.totalDurationSeconds,
                pausedDurationSeconds: authTiming?.pausedDurationSeconds ?? row.pausedDurationSeconds,
                elevationGainMeters: row.elevationGainMeters,
                elevationIsComplete: row.elevationIsComplete,
                fastestKilometerSeconds: validFastest,
                goalKindRaw: row.goalKindRaw,
                goalTarget: row.goalTarget,
                structuredWorkoutName: workoutResult?.snapshot.name ?? row.structuredWorkoutName,
                routePoints: route.map(SlorunBackupArchive.RoutePointDTO.init),
                splits: splits.map(SlorunBackupArchive.SplitDTO.init),
                structuredWorkoutResult: workoutResult,
                authoritativeTiming: authTiming
            ))
        }

        let planRows = try context.fetch(FetchDescriptor<StoredPlan>())
        let workoutRows = try context.fetch(FetchDescriptor<StoredWorkout>())
        let runRefCounts = Dictionary(grouping: workoutRows.compactMap(\.runID), by: { $0 })
        let duplicateRunIDs = Set(runRefCounts.filter { $0.value.count > 1 }.map(\.key))

        var planRecords: [SlorunBackupArchive.TrainingPlanRecord] = []
        var totalScheduledWorkouts = 0

        for row in planRows {
            guard row.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  row.generatorVersion == TrainingGenerator.version,
                  let config = try? JSONDecoder().decode(TrainingConfiguration.self, from: row.configuration),
                  let expected = try? TrainingGenerator.generate(config),
                  TrainingLifecycle(rawValue: row.lifecycleRaw) != nil else {
                continue
            }
            let items = workoutRows.filter { $0.planID == row.id }.sorted { $0.dayOffset < $1.dayOffset }
            guard items.count == expected.count,
                  zip(items, expected).allSatisfy({ item, generated in
                      (item.runID.map { !duplicateRunIDs.contains($0) } ?? true)
                          && item.dayOffset == generated.dayOffset
                          && item.kindRaw == generated.kind.rawValue
                          && item.targetMinutes == generated.targetMinutes
                          && !(item.skipped && item.runID != nil)
                          && (item.kindRaw != "rest" || (item.runID == nil && !item.skipped))
                  }) else {
                continue
            }

            let mappedItems = items.map { item in
                SlorunBackupArchive.ScheduledWorkoutRecord(
                    id: item.id,
                    planID: item.planID,
                    dayOffset: item.dayOffset,
                    kindRaw: item.kindRaw,
                    targetMinutes: item.targetMinutes,
                    runID: item.runID,
                    skipped: item.skipped,
                    structuredWorkoutID: item.structuredWorkoutID
                )
            }
            totalScheduledWorkouts += mappedItems.count

            planRecords.append(SlorunBackupArchive.TrainingPlanRecord(
                id: row.id,
                configuration: config,
                generatorVersion: row.generatorVersion,
                lifecycleRaw: row.lifecycleRaw,
                createdAt: row.createdAt,
                workouts: mappedItems
            ))
        }
        planRecords.sort { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt }

        let customRows = try context.fetch(FetchDescriptor<StoredStructuredWorkout>())
        var customRecords: [SlorunBackupArchive.CustomWorkoutRecord] = []
        for row in customRows {
            guard row.version == 1,
                  row.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  row.updatedAt.timeIntervalSinceReferenceDate.isFinite,
                  let decoded = try? RunPayloadCodec.decodeStructuredWorkout(row.payload),
                  decoded.id == row.id else {
                continue
            }
            customRecords.append(SlorunBackupArchive.CustomWorkoutRecord(
                id: row.id,
                version: row.version,
                createdAt: row.createdAt,
                updatedAt: row.updatedAt,
                workout: decoded
            ))
        }
        customRecords.sort { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }

        let includedPrefs = options.includePreferences ? preferencesSnapshot : nil
        let includedProfile = options.includeLocalProfile ? profileSnapshot : nil

        let manifest = SlorunBackupArchive.Manifest(
            runCount: runRecords.count,
            trainingPlanCount: planRecords.count,
            scheduledWorkoutCount: totalScheduledWorkouts,
            customWorkoutCount: customRecords.count,
            includesPreferences: includedPrefs != nil,
            includesProfile: includedProfile != nil
        )

        let archive = SlorunBackupArchive(
            formatIdentifier: SlorunBackupArchive.currentFormatIdentifier,
            formatVersion: SlorunBackupArchive.currentFormatVersion,
            persistenceSchemaVersion: SlorunBackupArchive.currentPersistenceSchemaVersion,
            isEncrypted: false,
            createdAt: now,
            appVersion: appVersion,
            manifest: manifest,
            runs: runRecords,
            trainingPlans: planRecords,
            customWorkouts: customRecords,
            preferences: includedPrefs,
            profile: includedProfile
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .deferredToDate
        try validateUntrustedArchive(archive)
        let data = try encoder.encode(archive)
        guard data.count <= SlorunBackupArchive.maximumArchiveBytes else { throw LocalBackupError.fileTooLarge(data.count) }
        return (archive, data, skippedRuns + planRows.count - planRecords.count + customRows.count - customRecords.count)
    }

    // MARK: - 2. Untrusted Input Validation & Restore Preview (Task 15)

    private struct FormatHeaderProbe: Decodable {
        let formatIdentifier: String?
        let formatVersion: Int?
    }

    static func validateAndPreviewFromFile(
        url: URL,
        container: ModelContainer,
        currentPreferences: PortablePreferencesSnapshot,
        currentProfile: LocalProfile?
    ) async throws -> (archive: SlorunBackupArchive, preview: BackupRestorePreview) {
        let filename = url.lastPathComponent
        guard !filename.isEmpty,
              !filename.contains(".."),
              !filename.contains("/"),
              !filename.contains("\\") else {
            throw LocalBackupError.unsafeFileReference
        }

        return try await UserDataFileWork.run {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }

            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == false {
                throw LocalBackupError.unsafeFileReference
            }
            if let size = values?.fileSize, size > SlorunBackupArchive.maximumArchiveBytes {
                throw LocalBackupError.fileTooLarge(size)
            }

            let data: Data
            do {
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                data = try file.read(upToCount: SlorunBackupArchive.maximumArchiveBytes + 1) ?? Data()
            } catch {
                throw LocalBackupError.malformedOrTruncatedArchive
            }

            return try validateAndPreview(
                data: data,
                container: container,
                currentPreferences: currentPreferences,
                currentProfile: currentProfile
            )
        }
    }

    static func validateAndPreview(
        data: Data,
        container: ModelContainer,
        currentPreferences: PortablePreferencesSnapshot,
        currentProfile: LocalProfile?
    ) throws -> (archive: SlorunBackupArchive, preview: BackupRestorePreview) {
        guard data.count <= SlorunBackupArchive.maximumArchiveBytes else {
            throw LocalBackupError.fileTooLarge(data.count)
        }
        guard !data.isEmpty else {
            throw LocalBackupError.malformedOrTruncatedArchive
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate

        // Probe format identifier & version BEFORE full decode so future versions report a specific error.
        let probe: FormatHeaderProbe
        do {
            probe = try decoder.decode(FormatHeaderProbe.self, from: data)
        } catch {
            throw LocalBackupError.malformedOrTruncatedArchive
        }

        guard probe.formatIdentifier == SlorunBackupArchive.currentFormatIdentifier else {
            throw LocalBackupError.invalidFormatIdentifier
        }
        guard let version = probe.formatVersion else {
            throw LocalBackupError.malformedOrTruncatedArchive
        }
        if version > SlorunBackupArchive.currentFormatVersion {
            throw LocalBackupError.unsupportedFutureVersion(version)
        }
        if version < 1 {
            throw LocalBackupError.unsupportedVersion(version)
        }

        let archive: SlorunBackupArchive
        do {
            archive = try decoder.decode(SlorunBackupArchive.self, from: data)
        } catch {
            throw LocalBackupError.malformedOrTruncatedArchive
        }

        try validateUntrustedArchive(archive)

        let preview = try buildRestorePreview(
            archive: archive,
            container: container,
            currentPreferences: currentPreferences,
            currentProfile: currentProfile
        )
        return (archive, preview)
    }

    static func validateUntrustedArchive(_ archive: SlorunBackupArchive) throws {
        guard archive.formatIdentifier == SlorunBackupArchive.currentFormatIdentifier else {
            throw LocalBackupError.invalidFormatIdentifier
        }
        if archive.formatVersion > SlorunBackupArchive.currentFormatVersion {
            throw LocalBackupError.unsupportedFutureVersion(archive.formatVersion)
        }
        guard archive.formatVersion == 1 else {
            throw LocalBackupError.unsupportedVersion(archive.formatVersion)
        }
        guard !archive.isEncrypted, archive.persistenceSchemaVersion == SlorunBackupArchive.currentPersistenceSchemaVersion,
              isPortableDate(archive.createdAt) else {
            throw LocalBackupError.invalidRecordData("Backup timestamp is invalid")
        }

        // Count bounds
        guard archive.runs.count <= SlorunBackupArchive.maximumRunCount else {
            throw LocalBackupError.countLimitExceeded("Too many runs")
        }
        guard archive.trainingPlans.count <= SlorunBackupArchive.maximumPlanCount else {
            throw LocalBackupError.countLimitExceeded("Too many training plans")
        }
        guard archive.customWorkouts.count <= SlorunBackupArchive.maximumCustomWorkoutCount else {
            throw LocalBackupError.countLimitExceeded("Too many custom workouts")
        }

        // Manifest integrity check
        let scheduledCount = archive.trainingPlans.reduce(0) { $0 + $1.workouts.count }
        guard archive.manifest.runCount == archive.runs.count,
              archive.manifest.trainingPlanCount == archive.trainingPlans.count,
              archive.manifest.scheduledWorkoutCount == scheduledCount,
              archive.manifest.customWorkoutCount == archive.customWorkouts.count,
              archive.manifest.includesPreferences == (archive.preferences != nil),
              archive.manifest.includesProfile == (archive.profile != nil) else {
            throw LocalBackupError.manifestCountMismatch
        }

        // Validate unique IDs and measurements across Runs
        var seenRunIDs = Set<UUID>()
        for run in archive.runs {
            if Task.isCancelled { throw LocalBackupError.cancelled }
            guard seenRunIDs.insert(run.id).inserted else {
                throw LocalBackupError.duplicateIdentifier("Run \(run.id.uuidString)")
            }
            guard isPortableDate(run.startedAt), isPortableDate(run.endedAt),
                  run.distanceMeters.isFinite, run.distanceMeters >= 0,
                  run.activeSeconds.isFinite, run.activeSeconds >= 0, run.activeSeconds < Double(Int.max / 2),
                  (run.elevationGainMeters.map { $0.isFinite && $0 >= 0 } ?? true),
                  (run.fastestKilometerSeconds.map { $0.isFinite && $0 >= 0 && $0 < Double(Int.max / 2) } ?? true) else {
                throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) summary metrics")
            }

            if let total = run.totalDurationSeconds {
                guard total.isFinite, total >= run.activeSeconds - 0.001 else {
                    throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) total duration")
                }
            }
            if let paused = run.pausedDurationSeconds {
                guard paused.isFinite, paused >= 0, let total = run.totalDurationSeconds,
                      abs(total - run.activeSeconds - paused) <= 0.05 else {
                    throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) paused duration")
                }
            }
            if let kind = run.goalKindRaw {
                guard RunGoal(kind: kind, target: run.goalTarget) != nil else {
                    throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) goal")
                }
            } else if run.goalTarget != nil {
                throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) orphaned goal target")
            }

            guard run.routePoints.count <= SlorunBackupArchive.maximumPointsPerRun,
                  run.routePoints.allSatisfy({ $0.isValid && isPortableDate($0.timestamp) }),
                  zip(run.routePoints, run.routePoints.dropFirst()).allSatisfy({
                      $0.activeSeconds <= $1.activeSeconds + 0.001 && $0.segment <= $1.segment
                  }) else {
                throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) route payload")
            }

            guard run.splits.count <= SlorunBackupArchive.maximumSplitsPerRun,
                  run.splits.allSatisfy(\.isValid),
                  run.splits.map(\.number) == run.splits.map(\.number).sorted(),
                  Set(run.splits.map(\.number)).count == run.splits.count else {
                throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) splits payload")
            }

            if let workoutResult = run.structuredWorkoutResult {
                guard workoutResult.isValid else {
                    throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) structured workout result")
                }
            }

            if let timing = run.authoritativeTiming {
                guard timing.isValid, timing.events.count <= 10_000,
                      timing.events.allSatisfy({ isPortableDate($0.occurredAt) }),
                      timing.wallClockStartedAt == run.startedAt, timing.wallClockEndedAt == run.endedAt,
                      timing.totalDurationSeconds == run.totalDurationSeconds,
                      timing.pausedDurationSeconds == run.pausedDurationSeconds,
                      abs(timing.activeDurationSeconds - run.activeSeconds) <= 0.05 else {
                    throw LocalBackupError.invalidRecordData("Run \(run.id.uuidString) session timing")
                }
            }
        }

        // Validate Custom Workouts
        var seenCustomWorkoutIDs = Set<UUID>()
        for custom in archive.customWorkouts {
            guard seenCustomWorkoutIDs.insert(custom.id).inserted else {
                throw LocalBackupError.duplicateIdentifier("Custom workout \(custom.id.uuidString)")
            }
            guard custom.version == 1,
                  custom.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  custom.updatedAt.timeIntervalSinceReferenceDate.isFinite,
                  custom.workout.id == custom.id,
                  custom.workout.isValid else {
                throw LocalBackupError.invalidRecordData("Custom workout \(custom.id.uuidString)")
            }
        }

        // Validate Training Plans & Scheduled Workouts + Relationships
        var seenPlanIDs = Set<UUID>()
        var seenScheduledWorkoutIDs = Set<UUID>()
        var linkedRunIDsInBackup = Set<UUID>()
        var activePlansInBackup = 0

        for plan in archive.trainingPlans {
            guard seenPlanIDs.insert(plan.id).inserted else {
                throw LocalBackupError.duplicateIdentifier("Training plan \(plan.id.uuidString)")
            }
            guard plan.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  plan.generatorVersion == TrainingGenerator.version,
                  let lifecycle = TrainingLifecycle(rawValue: plan.lifecycleRaw),
                  let expected = try? TrainingGenerator.generate(plan.configuration) else {
                throw LocalBackupError.invalidRecordData("Training plan \(plan.id.uuidString)")
            }
            if lifecycle == .active {
                activePlansInBackup += 1
                if activePlansInBackup > 1 {
                    throw LocalBackupError.invalidRelationship("Multiple active training plans in backup")
                }
            }

            let ordered = plan.workouts.sorted { $0.dayOffset < $1.dayOffset }
            guard ordered.count == expected.count else {
                throw LocalBackupError.invalidRecordData("Training plan \(plan.id.uuidString) workout schedule length")
            }

            for (item, generated) in zip(ordered, expected) {
                guard seenScheduledWorkoutIDs.insert(item.id).inserted else {
                    throw LocalBackupError.duplicateIdentifier("Scheduled workout \(item.id.uuidString)")
                }
                guard item.planID == plan.id else {
                    throw LocalBackupError.invalidRelationship("Scheduled workout \(item.id.uuidString) plan mismatch")
                }
                guard item.dayOffset == generated.dayOffset,
                      item.kindRaw == generated.kind.rawValue,
                      item.targetMinutes == generated.targetMinutes,
                      !(item.skipped && item.runID != nil),
                      (item.kindRaw != "rest" || (item.runID == nil && !item.skipped)) else {
                    throw LocalBackupError.invalidRecordData("Scheduled workout \(item.id.uuidString)")
                }
                if let rid = item.runID {
                    guard linkedRunIDsInBackup.insert(rid).inserted else {
                        throw LocalBackupError.invalidRelationship("Duplicate run association \(rid.uuidString)")
                    }
                }
            }
        }

        // Validate Optional Preferences
        if let prefs = archive.preferences {
            guard prefs.isValid else {
                throw LocalBackupError.invalidRecordData("Preferences snapshot")
            }
        }

        // Validate Optional Local Profile
        if let prof = archive.profile {
            guard Self.isValidBackupProfile(prof) else {
                throw LocalBackupError.invalidRecordData("Local profile")
            }
        }
    }

    private static func isPortableDate(_ date: Date) -> Bool {
        // Gregorian years 0001 through 9999, also representable by the export formats.
        (-62_135_596_800..<253_402_300_800).contains(date.timeIntervalSince1970)
    }

    private static func isValidBackupProfile(_ profile: LocalProfile) -> Bool {
        guard profile.version == 1 else { return false }
        if let name = profile.displayName {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed == name,
                  trimmed.count <= 60,
                  !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                return false
            }
        }
        if let photo = profile.photoJPEG {
            guard photo.count <= LocalProfileStore.maximumPhotoBytes,
                  let source = CGImageSourceCreateWithData(photo as CFData, nil),
                  CGImageSourceGetType(source) as String? == "public.jpeg",
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 512, height <= 512 else {
                return false
            }
        }
        return true
    }

    // MARK: - Preview Builder Against Local Database

    private static func buildRestorePreview(
        archive: SlorunBackupArchive,
        container: ModelContainer,
        currentPreferences: PortablePreferencesSnapshot,
        currentProfile: LocalProfile?
    ) throws -> BackupRestorePreview {
        let context = ModelContext(container)
        context.autosaveEnabled = false

        let localRuns = try context.fetch(FetchDescriptor<StoredRun>())
        let localRunsByID = Dictionary(uniqueKeysWithValues: localRuns.map { ($0.id, $0) })

        let localPlans = try context.fetch(FetchDescriptor<StoredPlan>())
        let localPlansByID = Dictionary(uniqueKeysWithValues: localPlans.map { ($0.id, $0) })
        let localScheduled = try context.fetch(FetchDescriptor<StoredWorkout>())
        let localCustom = try context.fetch(FetchDescriptor<StoredStructuredWorkout>())
        let localCustomByID = Dictionary(uniqueKeysWithValues: localCustom.map { ($0.id, $0) })

        var newRunIDs: [UUID] = []
        var identicalRunIDs: [UUID] = []
        var conflictingRunIDs: [UUID] = []
        var conflicts: [BackupConflictItem] = []

        for incomingRun in archive.runs {
            if let existing = localRunsByID[incomingRun.id] {
                if areRunsEquivalent(incoming: incomingRun, existing: existing) {
                    identicalRunIDs.append(incomingRun.id)
                } else {
                    conflictingRunIDs.append(incomingRun.id)
                    let dateLabel = incomingRun.startedAt.formatted(date: .abbreviated, time: .shortened)
                    conflicts.append(BackupConflictItem(
                        id: "run-\(incomingRun.id.uuidString)",
                        kind: .run,
                        title: String(localized: "Saved Run (\(dateLabel))"),
                        detail: String(localized: "A run with identifier \(incomingRun.id.uuidString.prefix(8)) already exists locally with different measurements or metadata.")
                    ))
                }
            } else {
                newRunIDs.append(incomingRun.id)
            }
        }

        var newCustomIDs: [UUID] = []
        var identicalCustomIDs: [UUID] = []
        var conflictingCustomIDs: [UUID] = []

        for incomingCustom in archive.customWorkouts {
            if let existing = localCustomByID[incomingCustom.id] {
                if areCustomWorkoutsEquivalent(incoming: incomingCustom, existing: existing) {
                    identicalCustomIDs.append(incomingCustom.id)
                } else {
                    conflictingCustomIDs.append(incomingCustom.id)
                    conflicts.append(BackupConflictItem(
                        id: "workout-\(incomingCustom.id.uuidString)",
                        kind: .customWorkout,
                        title: incomingCustom.workout.name,
                        detail: String(localized: "A custom workout with the same identifier exists locally with different steps or notes.")
                    ))
                }
            } else {
                newCustomIDs.append(incomingCustom.id)
            }
        }

        var newPlanIDs: [UUID] = []
        var identicalPlanIDs: [UUID] = []
        var conflictingPlanIDs: [UUID] = []
        let localActivePlanID = localPlans.first(where: { $0.lifecycleRaw == "active" })?.id
        var hasActiveCollision = false

        let knownRunIDsAfterMerge = Set(localRunsByID.keys).union(archive.runs.map(\.id))
        let templateIDs = Set(StructuredWorkoutTemplates.all.map(\.id))
        let knownCustomIDsAfterMerge = Set(localCustomByID.keys)
            .union(archive.customWorkouts.map(\.id))
            .union(templateIDs)

        let occupiedWorkoutIDs = Set(localScheduled.map(\.id))
        let claimedRunIDs = Set(localScheduled.compactMap(\.runID)).union(conflictingRunIDs)
        let differentCustomIDs = Set(conflictingCustomIDs)
        var unlinkedNotes: [String] = []

        for incomingPlan in archive.trainingPlans {
            if incomingPlan.lifecycleRaw == "active",
               let localActive = localActivePlanID,
               localActive != incomingPlan.id {
                hasActiveCollision = true
            }

            if localPlansByID[incomingPlan.id] == nil && incomingPlan.workouts.contains(where: { occupiedWorkoutIDs.contains($0.id) }) {
                conflictingPlanIDs.append(incomingPlan.id)
                conflicts.append(BackupConflictItem(
                    id: "plan-\(incomingPlan.id.uuidString)", kind: .trainingPlan,
                    title: incomingPlan.configuration.goal.title,
                    detail: String(localized: "A scheduled workout identifier is already used by a local plan. The imported plan will be skipped.")
                ))
                continue
            }
            for item in incomingPlan.workouts where localPlansByID[incomingPlan.id] == nil {
                if let rid = item.runID, !knownRunIDsAfterMerge.contains(rid) || claimedRunIDs.contains(rid) {
                    unlinkedNotes.append(String(localized: "Scheduled workout on day \(item.dayOffset + 1) has a missing or conflicting run link. The workout will be imported without that link."))
                }
                if let swID = item.structuredWorkoutID, !knownCustomIDsAfterMerge.contains(swID) || differentCustomIDs.contains(swID) {
                    unlinkedNotes.append(String(localized: "Scheduled workout on day \(item.dayOffset + 1) has a missing or conflicting custom workout link. The workout will be imported without that link."))
                }
            }

            if let existing = localPlansByID[incomingPlan.id] {
                let existingWorkouts = localScheduled.filter { $0.planID == existing.id }.sorted { $0.dayOffset < $1.dayOffset }
                if arePlansEquivalent(incoming: incomingPlan, existing: existing, existingWorkouts: existingWorkouts) {
                    identicalPlanIDs.append(incomingPlan.id)
                } else {
                    conflictingPlanIDs.append(incomingPlan.id)
                    conflicts.append(BackupConflictItem(
                        id: "plan-\(incomingPlan.id.uuidString)",
                        kind: .trainingPlan,
                        title: incomingPlan.configuration.goal.title,
                        detail: String(localized: "A training plan with the same identifier exists locally with different lifecycle or workout completion states.")
                    ))
                }
            } else {
                newPlanIDs.append(incomingPlan.id)
            }
        }

        let prefsDisposition: BackupOptionalSectionDisposition
        if let incomingPrefs = archive.preferences {
            if incomingPrefs == currentPreferences {
                prefsDisposition = .identicalToLocal
            } else {
                prefsDisposition = .differsFromLocal
                conflicts.append(BackupConflictItem(
                    id: "preferences",
                    kind: .preferences,
                    title: String(localized: "App Preferences"),
                    detail: String(localized: "Backup preferences differ from your current settings on this iPhone.")
                ))
            }
        } else {
            prefsDisposition = .notIncluded
        }

        let profDisposition: BackupOptionalSectionDisposition
        if let incomingProf = archive.profile {
            if currentProfile == nil {
                profDisposition = .newLocalEmpty
            } else if currentProfile == incomingProf {
                profDisposition = .identicalToLocal
            } else {
                profDisposition = .differsFromLocal
                conflicts.append(BackupConflictItem(
                    id: "profile",
                    kind: .localProfile,
                    title: String(localized: "Local Profile"),
                    detail: String(localized: "Backup profile differs from your current display name or photo.")
                ))
            }
        } else {
            profDisposition = .notIncluded
        }

        return BackupRestorePreview(
            backupCreatedAt: archive.createdAt,
            formatVersion: archive.formatVersion,
            manifest: archive.manifest,
            newRunIDs: newRunIDs,
            identicalRunIDs: identicalRunIDs,
            conflictingRunIDs: conflictingRunIDs,
            newPlanIDs: newPlanIDs,
            identicalPlanIDs: identicalPlanIDs,
            conflictingPlanIDs: conflictingPlanIDs,
            hasActivePlanCollision: hasActiveCollision,
            newCustomWorkoutIDs: newCustomIDs,
            identicalCustomWorkoutIDs: identicalCustomIDs,
            conflictingCustomWorkoutIDs: conflictingCustomIDs,
            unlinkedMissingReferenceNotes: unlinkedNotes,
            preferencesDisposition: prefsDisposition,
            profileDisposition: profDisposition,
            conflicts: conflicts
        )
    }

    // MARK: - 3. Safe Merge Restoration with Transactional Atomicity (Tasks 16 & 17)

    @MainActor
    static func performRestore(
        archive: SlorunBackupArchive,
        decision: BackupRestoreDecision,
        store: RunStore,
        preferences: RunPreferences,
        profileStore: LocalProfileStore,
        analytics: AnalyticsCoordinator? = nil,
        widgetSync: WidgetSyncCoordinator? = nil,
        reminders: TrainingReminderCoordinator? = nil,
        navigationRouter: AppNavigationRouter? = nil,
        beforeDatabaseCommit: (() throws -> Void)? = nil
    ) throws -> BackupRestoreOutcome {
        if navigationRouter?.isSessionInFlight == true || !store.health.exporting.isEmpty {
            throw LocalBackupError.activeSessionInProgress
        }

        // Always re-validate archive invariants immediately prior to database mutation.
        try validateUntrustedArchive(archive)

        let importPhoto: Data?
        if decision.applyBackupProfile, let photo = archive.profile?.photoJPEG {
            importPhoto = try LocalProfileStore.preparePhoto(photo)
        } else {
            importPhoto = nil
        }

        let txOutcome = try commitDatabaseMergeTransaction(
            archive: archive,
            context: store.context,
            beforeCommit: beforeDatabaseCommit
        )

        var appliedProfile = false
        if decision.applyBackupProfile, let incomingProfile = archive.profile {
            do {
                try profileStore.save(
                    name: incomingProfile.displayName ?? "",
                    photo: importPhoto
                )
                appliedProfile = true
            } catch {
                appliedProfile = false
            }
        }

        var appliedPreferences = false
        if decision.applyBackupPreferences, let incomingPrefs = archive.preferences {
            preferences.applyPortableSnapshot(incomingPrefs)
            appliedPreferences = true
        }

        // Refresh authoritative stores & invalidate/reconcile all downstream consumers (Task 17).
        store.refreshAfterExternalMutation()
        let validIDs = Set(store.history.compactMap { !$0.snapshot.isSample ? $0.id : nil })
        analytics?.pruneInvalidatedCaches(
            revision: store.dataRevision,
            validRunIDs: validIDs
        )
        widgetSync?.sync(store: store, preferences: preferences, forceReload: true)
        reminders?.scheduleReconcile(preferences: preferences.platform, store: store)
        sanitizeNavigationDestinationIfNeeded(router: navigationRouter, store: store)

        return BackupRestoreOutcome(
            insertedRuns: txOutcome.insertedRuns,
            skippedRuns: txOutcome.skippedRuns,
            insertedPlans: txOutcome.insertedPlans,
            skippedPlans: txOutcome.skippedPlans,
            pausedCollidingActivePlans: txOutcome.pausedCollidingActivePlans,
            insertedCustomWorkouts: txOutcome.insertedCustomWorkouts,
            skippedCustomWorkouts: txOutcome.skippedCustomWorkouts,
            appliedPreferences: appliedPreferences,
            appliedProfile: appliedProfile
        )
    }

    private struct DatabaseMergeSummary {
        var insertedRuns = 0
        var skippedRuns = 0
        var insertedPlans = 0
        var skippedPlans = 0
        var pausedCollidingActivePlans = 0
        var insertedCustomWorkouts = 0
        var skippedCustomWorkouts = 0
    }

    @MainActor private static func commitDatabaseMergeTransaction(
        archive: SlorunBackupArchive,
        context: ModelContext,
        beforeCommit: (() throws -> Void)?
    ) throws -> DatabaseMergeSummary {
        var summary = DatabaseMergeSummary()

        do {
            // 1. Merge Runs (never auto-export to Apple Health; preserve existing local Health receipt if keeping/matching)
            let existingRuns = try context.fetch(FetchDescriptor<StoredRun>())
            let existingRunsByID = Dictionary(uniqueKeysWithValues: existingRuns.map { ($0.id, $0) })
            var runsByID = existingRunsByID

            for incoming in archive.runs {
                if runsByID[incoming.id] != nil {
                    summary.skippedRuns += 1
                    continue
                }

                let routePoints = incoming.routePoints.map(\.domainPoint)
                let splits = incoming.splits.map(\.domainSplit)
                let routeData = try RunPayloadCodec.encodeRoute(routePoints)
                let splitData = try RunPayloadCodec.encodeSplits(splits)
                let workoutResultData = try incoming.structuredWorkoutResult.map {
                    try RunPayloadCodec.encodeWorkoutResult($0)
                }
                let timingData = try incoming.authoritativeTiming.map {
                    try RunPayloadCodec.encodeSessionTiming($0)
                }

                let domainRun = RecordedRun(
                    startedAt: incoming.startedAt,
                    endedAt: incoming.endedAt,
                    metrics: RunMetrics(
                        distanceMeters: incoming.distanceMeters,
                        activeSeconds: incoming.activeSeconds,
                        currentPaceSecondsPerKilometer: nil,
                        elevationGainMeters: incoming.elevationGainMeters,
                        elevationIsComplete: incoming.elevationIsComplete
                    ),
                    route: routePoints,
                    splits: splits
                )
                let content = StoredRunContent(
                    routeData: routeData,
                    splitData: splitData,
                    workoutResultData: workoutResultData,
                    sessionTimingData: timingData
                )
                let created = StoredRun(id: incoming.id, run: domainRun, content: content)
                created.totalDurationSeconds = incoming.authoritativeTiming?.totalDurationSeconds ?? incoming.totalDurationSeconds
                created.pausedDurationSeconds = incoming.authoritativeTiming?.pausedDurationSeconds ?? incoming.pausedDurationSeconds
                created.fastestKilometerSeconds = incoming.fastestKilometerSeconds
                created.goalKindRaw = incoming.goalKindRaw
                created.goalTarget = incoming.goalTarget
                created.structuredWorkoutName = incoming.structuredWorkoutResult?.snapshot.name ?? incoming.structuredWorkoutName
                created.healthStateRaw = HealthExportState.notConfigured.rawValue
                created.healthWorkoutID = nil
                context.insert(created)
                runsByID[created.id] = created
                summary.insertedRuns += 1
            }

            // 2. Merge Custom Structured Workouts
            let existingCustom = try context.fetch(FetchDescriptor<StoredStructuredWorkout>())
            let existingCustomByID = Dictionary(uniqueKeysWithValues: existingCustom.map { ($0.id, $0) })
            var customByID = existingCustomByID

            for incoming in archive.customWorkouts {
                if customByID[incoming.id] != nil {
                    summary.skippedCustomWorkouts += 1
                    continue
                }
                let created = StoredStructuredWorkout(
                    id: incoming.id, payload: try RunPayloadCodec.encodeStructuredWorkout(incoming.workout),
                    version: incoming.version, createdAt: incoming.createdAt, updatedAt: incoming.updatedAt
                )
                context.insert(created)
                customByID[created.id] = created
                summary.insertedCustomWorkouts += 1
            }

            // 3. Merge Training Plans & Scheduled Workouts (preserving active-plan uniqueness & run-link uniqueness)
            let existingPlans = try context.fetch(FetchDescriptor<StoredPlan>())
            let existingPlansByID = Dictionary(uniqueKeysWithValues: existingPlans.map { ($0.id, $0) })
            let existingWorkouts = try context.fetch(FetchDescriptor<StoredWorkout>())

            let incomingConflictingRuns = Set(archive.runs.compactMap { record -> UUID? in
                guard let existing = existingRunsByID[record.id], !areRunsEquivalent(incoming: record, existing: existing) else { return nil }
                return record.id
            })
            let validRunIDSet = Set(runsByID.keys).subtracting(incomingConflictingRuns)
            let conflictingCustomIDs = Set(archive.customWorkouts.compactMap { record -> UUID? in
                guard let existing = existingCustomByID[record.id],
                      !areCustomWorkoutsEquivalent(incoming: record, existing: existing) else { return nil }
                return record.id
            })
            let validStructuredIDSet = Set(customByID.keys).subtracting(conflictingCustomIDs)
                .union(StructuredWorkoutTemplates.all.map(\.id))

            var activePlanOwnerID = existingPlans.first(where: { $0.lifecycleRaw == "active" })?.id
            var claimedRunIDs = Set(existingWorkouts.compactMap(\.runID))
            var usedWorkoutPrimaryKeys = Set(existingWorkouts.map(\.id))

            for incoming in archive.trainingPlans {
                if existingPlansByID[incoming.id] != nil || incoming.workouts.contains(where: { usedWorkoutPrimaryKeys.contains($0.id) }) {
                    summary.skippedPlans += 1
                    continue
                }
                var effectiveLifecycle = incoming.lifecycleRaw
                if effectiveLifecycle == "active" {
                    if activePlanOwnerID != nil {
                        effectiveLifecycle = "paused"
                        summary.pausedCollidingActivePlans += 1
                    } else {
                        activePlanOwnerID = incoming.id
                    }
                }

                let createdPlan = StoredPlan(
                    id: incoming.id,
                    configuration: try JSONEncoder().encode(incoming.configuration),
                    createdAt: incoming.createdAt
                )
                createdPlan.generatorVersion = incoming.generatorVersion
                createdPlan.lifecycleRaw = effectiveLifecycle
                context.insert(createdPlan)

                for item in incoming.workouts.sorted(by: { $0.dayOffset < $1.dayOffset }) {
                    usedWorkoutPrimaryKeys.insert(item.id)

                    var resolvedRunID = item.runID
                    if let rid = resolvedRunID {
                        if !validRunIDSet.contains(rid) || claimedRunIDs.contains(rid) {
                            resolvedRunID = nil
                        } else {
                            claimedRunIDs.insert(rid)
                        }
                    }
                    let resolvedStructuredID = item.structuredWorkoutID.flatMap {
                        validStructuredIDSet.contains($0) ? $0 : nil
                    }
                    let createdItem = StoredWorkout(
                        id: item.id,
                        planID: incoming.id,
                        dayOffset: item.dayOffset,
                        kindRaw: item.kindRaw,
                        targetMinutes: item.targetMinutes,
                        structuredWorkoutID: resolvedStructuredID
                    )
                    createdItem.runID = resolvedRunID
                    createdItem.skipped = resolvedRunID == nil ? item.skipped : false
                    context.insert(createdItem)
                }
                summary.insertedPlans += 1
            }

            try beforeCommit?()
            try context.save()
            return summary
        } catch {
            context.rollback()
            throw LocalBackupError.restoreTransactionFailed
        }
    }

    @MainActor
    static func sanitizeNavigationDestinationIfNeeded(
        router: AppNavigationRouter?,
        store: RunStore
    ) {
        guard let router, let destination = router.presentedDestination else { return }
        switch destination {
        case .recordedRun(let runID):
            if !store.history.contains(where: { $0.id == runID && !$0.snapshot.isSample }) {
                router.presentedDestination = nil
            }
        case .trainingPlan(let planID):
            if !store.training.plans.contains(where: { $0.id == planID }) {
                router.presentedDestination = nil
            }
        case .scheduledWorkout(let planID, let workoutID):
            let exists = store.training.plans.first(where: { $0.id == planID })?
                .workouts.contains(where: { $0.id == workoutID }) ?? false
            if !exists {
                router.presentedDestination = nil
            }
        case .structuredWorkout(let workoutID):
            if store.workoutLibrary.workout(id: workoutID) == nil {
                router.presentedDestination = nil
            }
        case .interruptedRunRecovery:
            break
        }
    }

    // MARK: - Equivalence Helpers

    nonisolated private static func areRunsEquivalent(
        incoming: SlorunBackupArchive.RunRecord,
        existing: StoredRun
    ) -> Bool {
        guard incoming.startedAt == existing.startedAt,
              incoming.endedAt == existing.endedAt,
              incoming.distanceMeters == existing.distanceMeters,
              incoming.activeSeconds == existing.activeSeconds,
              incoming.totalDurationSeconds == existing.totalDurationSeconds,
              incoming.pausedDurationSeconds == existing.pausedDurationSeconds,
              incoming.elevationGainMeters == existing.elevationGainMeters,
              incoming.elevationIsComplete == existing.elevationIsComplete,
              incoming.fastestKilometerSeconds == existing.fastestKilometerSeconds,
              incoming.goalKindRaw == existing.goalKindRaw,
              incoming.goalTarget == existing.goalTarget,
              incoming.structuredWorkoutName == existing.structuredWorkoutName,
              let content = existing.content,
              let route = try? RunPayloadCodec.decodeRoute(content.routeData),
              let splits = try? RunPayloadCodec.decodeSplits(content.splitData),
              route.map(SlorunBackupArchive.RoutePointDTO.init) == incoming.routePoints,
              splits.map(SlorunBackupArchive.SplitDTO.init) == incoming.splits else {
            return false
        }
        if let blob = content.workoutResultData {
            guard let result = try? RunPayloadCodec.decodeWorkoutResult(blob),
                  result == incoming.structuredWorkoutResult else { return false }
        } else if incoming.structuredWorkoutResult != nil { return false }
        if let blob = content.sessionTimingData {
            guard let timing = try? RunPayloadCodec.decodeSessionTiming(blob),
                  timing == incoming.authoritativeTiming else { return false }
        } else if incoming.authoritativeTiming != nil { return false }
        return true
    }

    private static func areCustomWorkoutsEquivalent(
        incoming: SlorunBackupArchive.CustomWorkoutRecord, existing: StoredStructuredWorkout
    ) -> Bool {
        incoming.version == existing.version && incoming.createdAt == existing.createdAt
            && incoming.updatedAt == existing.updatedAt
            && (try? RunPayloadCodec.decodeStructuredWorkout(existing.payload)) == incoming.workout
    }

    nonisolated private static func arePlansEquivalent(
        incoming: SlorunBackupArchive.TrainingPlanRecord,
        existing: StoredPlan,
        existingWorkouts: [StoredWorkout]
    ) -> Bool {
        guard incoming.lifecycleRaw == existing.lifecycleRaw,
              incoming.generatorVersion == existing.generatorVersion,
              incoming.createdAt == existing.createdAt,
              let existingConfig = try? JSONDecoder().decode(TrainingConfiguration.self, from: existing.configuration),
              existingConfig == incoming.configuration,
              existingWorkouts.count == incoming.workouts.count else {
            return false
        }
        let sortedIncoming = incoming.workouts.sorted { $0.dayOffset < $1.dayOffset }
        let sortedExisting = existingWorkouts.sorted { $0.dayOffset < $1.dayOffset }
        for (inc, ext) in zip(sortedIncoming, sortedExisting) {
            if inc.id != ext.id || inc.dayOffset != ext.dayOffset
                || inc.kindRaw != ext.kindRaw
                || inc.targetMinutes != ext.targetMinutes
                || inc.runID != ext.runID
                || inc.skipped != ext.skipped
                || inc.structuredWorkoutID != ext.structuredWorkoutID {
                return false
            }
        }
        return true
    }

    nonisolated private static func filenameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
