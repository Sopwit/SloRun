import Foundation
import SwiftData
import UniformTypeIdentifiers

nonisolated enum ActivityExportFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case json
    case csv
    case gpx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .json: "JSON"
        case .csv: "CSV"
        case .gpx: "GPX"
        }
    }

    var subtitle: String {
        switch self {
        case .json: String(localized: "Complete structured data (splits, goals, workouts, optional route)")
        case .csv: String(localized: "Spreadsheet table for Numbers, Excel, and analytics tools")
        case .gpx: String(localized: "Standard GPS route track with segment boundaries for a single run")
        }
    }

    var fileExtension: String { rawValue }

    var contentType: UTType {
        switch self {
        case .json: .json
        case .csv: .commaSeparatedText
        case .gpx: .xml
        }
    }
}

nonisolated enum ActivityExportScope: Equatable, Sendable {
    case singleRun(UUID)
    case dateRange(start: Date, end: Date)
    case allHistory
    case trainingAndWorkouts

    var kindIdentifier: String {
        switch self {
        case .singleRun: "single_run"
        case .dateRange: "date_range"
        case .allHistory: "all_history"
        case .trainingAndWorkouts: "training_and_workouts"
        }
    }
}

nonisolated struct ActivityExportOptions: Equatable, Sendable {
    var includeRouteCoordinates: Bool = false
    var includeTrainingContext: Bool = true
    var includeProfileDisplayName: Bool = false

    init(
        includeRouteCoordinates: Bool = false,
        includeTrainingContext: Bool = true,
        includeProfileDisplayName: Bool = false
    ) {
        self.includeRouteCoordinates = includeRouteCoordinates
        self.includeTrainingContext = includeTrainingContext
        self.includeProfileDisplayName = includeProfileDisplayName
    }
}

nonisolated enum ActivityExportError: LocalizedError, Equatable, Sendable {
    case cancelled
    case activeSessionInProgress
    case runNotFound
    case noMatchingActivities
    case unsupportedFormatForScope
    case routeConsentRequiredForGPX
    case noValidRouteForGPX
    case corruptRouteForGPX
    case writeFailed
    case sizeLimitExceeded

    var errorDescription: String? {
        switch self {
        case .cancelled:
            String(localized: "Export was canceled.")
        case .activeSessionInProgress:
            String(localized: "Finish or pause and save your active run before exporting data.")
        case .runNotFound:
            String(localized: "The selected run is no longer available.")
        case .noMatchingActivities:
            String(localized: "No saved activities match the selected export scope.")
        case .unsupportedFormatForScope:
            String(localized: "The selected format is not supported for this scope. GPX exports a single recorded run with a valid GPS route.")
        case .routeConsentRequiredForGPX:
            String(localized: "Confirm GPS route inclusion before exporting a GPX track.")
        case .noValidRouteForGPX:
            String(localized: "GPX route unavailable: this run does not contain recorded GPS coordinates.")
        case .corruptRouteForGPX:
            String(localized: "GPX route unavailable: stored route data for this run could not be read.")
        case .sizeLimitExceeded:
            String(localized: "This export is too large. Choose a smaller date range or exclude GPS routes.")
        case .writeFailed:
            String(localized: "Export file could not be written. Check available device storage and try again.")
        }
    }
}

nonisolated struct GeneratedExportArtifact: Equatable, Sendable {
    let fileURL: URL
    let filename: String
    let format: ActivityExportFormat
    let byteCount: Int
    let exportedRunCount: Int
    let includesRouteCoordinates: Bool
}

// MARK: - Versioned Structured JSON Export Contract (Task 10)

nonisolated struct ExportedMeasuredNumber: Codable, Equatable, Sendable {
    let value: Double?
    let quality: String

    static func exact(_ value: Double) -> Self {
        Self(value: value.isFinite ? value : nil, quality: value.isFinite ? "exact" : "unavailable")
    }

    static func derived(_ value: Double?) -> Self {
        guard let value, value.isFinite else { return .unavailable }
        return Self(value: value, quality: "derived")
    }

    static func approximate(_ value: Double?, complete: Bool) -> Self {
        guard let value, value.isFinite else { return .unavailable }
        return Self(value: value, quality: complete ? "approximate_complete" : "approximate_partial")
    }

    static var unavailable: Self {
        Self(value: nil, quality: "unavailable")
    }
}

nonisolated struct SlorunActivityExportEnvelope: Codable, Equatable, Sendable {
    static let currentFormatIdentifier = "com.slorun.activity-export"
    static let currentFormatVersion = 1
    static let currentPersistenceSchemaVersion = 6

    struct ScopeDescriptor: Codable, Equatable, Sendable {
        let kind: String
        let rangeStart: Date?
        let rangeEnd: Date?
        let includesRouteCoordinates: Bool
        let includesTrainingContext: Bool
        let includesProfileDisplayName: Bool
    }

    struct ProfileDescriptor: Codable, Equatable, Sendable {
        let displayName: String?
    }

    struct GoalRecord: Codable, Equatable, Sendable {
        let kind: String
        let targetValue: Double?
        let targetUnit: String?
        let actualValue: Double?
        let reached: Bool?
        let status: String
    }

    struct PlanAssociationRecord: Codable, Equatable, Sendable {
        let planID: UUID
        let planTitle: String
        let workoutID: UUID
        let workoutKind: String
        let targetMinutes: Int
    }

    struct SplitRecord: Codable, Equatable, Sendable {
        let number: Int
        let distanceMeters: Double
        let durationSeconds: Double
        let paceSecondsPerKilometer: Double?
    }

    struct RoutePointRecord: Codable, Equatable, Sendable {
        let timestamp: Date
        let latitude: Double
        let longitude: Double
        let altitudeMeters: Double?
        let horizontalAccuracyMeters: Double
        let verticalAccuracyMeters: Double?
        let speedMetersPerSecond: Double?
        let courseDegrees: Double?
        let activeSeconds: Double
        let segmentIndex: Int
    }

    struct RunRecord: Codable, Equatable, Sendable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date
        let distanceMeters: Double
        let activeDurationSeconds: Double
        let elapsedDurationSeconds: ExportedMeasuredNumber
        let pausedDurationSeconds: ExportedMeasuredNumber
        let timingEvents: [RunSessionTimingEvent]?
        let isWallClockConsistent: Bool?
        let averagePaceSecondsPerKilometer: ExportedMeasuredNumber
        let elevationGainMeters: ExportedMeasuredNumber
        let fastestKilometerSeconds: Double?
        let goal: GoalRecord?
        let planAssociation: PlanAssociationRecord?
        let structuredWorkoutName: String?
        let structuredWorkoutResult: StructuredWorkoutResult?
        let structuredWorkoutStatus: String
        let splitsStatus: String
        let splits: [SplitRecord]?
        let routeStatus: String
        let acceptedRoutePointCount: Int?
        let routeSegmentCount: Int?
        let routePoints: [RoutePointRecord]?
    }

    struct TrainingPlanRecord: Codable, Equatable, Sendable {
        struct ScheduledWorkoutRecord: Codable, Equatable, Sendable {
            let id: UUID
            let dayOffset: Int
            let scheduledDate: Date
            let kind: String
            let targetMinutes: Int
            let linkedRunID: UUID?
            let skipped: Bool
            let structuredWorkoutID: UUID?
        }

        let id: UUID
        let title: String
        let lifecycle: String
        let createdAt: Date
        let configuration: TrainingConfiguration
        let workouts: [ScheduledWorkoutRecord]
    }

    let formatIdentifier: String
    let exportFormatVersion: Int
    let persistenceSchemaVersion: Int
    let exportedAt: Date
    let scope: ScopeDescriptor
    let profile: ProfileDescriptor?
    let runs: [RunRecord]
    let trainingPlans: [TrainingPlanRecord]?
    let customWorkouts: [StructuredWorkout]?
}

// MARK: - Internal Extracted Run Snapshot for Off-MainActor Formatting

nonisolated struct ExtractedExportRun: Sendable {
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
    let route: [RunTrackPoint]?
    let hasRouteIssue: Bool
    let splits: [RunSplit]?
    let hasSplitIssue: Bool
    let workoutResult: StructuredWorkoutResult?
    let hasWorkoutResultIssue: Bool
    let authoritativeTiming: AuthoritativeSessionTiming?
    let hasTimingIssue: Bool
    let planAssociation: SlorunActivityExportEnvelope.PlanAssociationRecord?
}

// MARK: - Pure Formatters & Exporters (JSON, CSV, GPX)

nonisolated enum ActivityExportService {
    private static let exportFolderName = "SlorunOwnedExports"
    private static let staleExportThresholdSeconds: TimeInterval = 24 * 3_600

    /// Generates an export artifact off the MainActor and writes it to application-owned temporary storage.
    static func exportToTemporaryFile(
        container: ModelContainer,
        format: ActivityExportFormat,
        scope: ActivityExportScope,
        options: ActivityExportOptions,
        profileDisplayName: String? = nil,
        isSessionInFlight: Bool = false,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> GeneratedExportArtifact {
        if isSessionInFlight {
            throw ActivityExportError.activeSessionInProgress
        }

        return try await UserDataFileWork.run {
            try Task.checkCancellation()
            cleanupStaleOwnedTemporaryExports(now: now)

            let payload = try buildExportData(
                container: container,
                format: format,
                scope: scope,
                options: options,
                profileDisplayName: profileDisplayName,
                now: now,
                calendar: calendar
            )

            try Task.checkCancellation()
            let directory = try ownedTemporaryDirectory()
            let uniqueName = "\(UUID().uuidString.prefix(8))-\(payload.filename)"
            let fileURL = directory.appendingPathComponent(uniqueName)
            do {
                try payload.data.write(
                    to: fileURL,
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
            } catch {
                throw ActivityExportError.writeFailed
            }

            return GeneratedExportArtifact(
                fileURL: fileURL,
                filename: uniqueName,
                format: format,
                byteCount: payload.data.count,
                exportedRunCount: payload.runCount,
                includesRouteCoordinates: format == .gpx || options.includeRouteCoordinates
            )
        }
    }

    /// Removes a specific temporary export file ONLY if it resides inside SloRun's owned temporary directory.
    static func removeOwnedTemporaryFile(at url: URL) {
        guard let dir = try? ownedTemporaryDirectory() else { return }
        let standardizedDir = dir.standardizedFileURL.path
        let standardizedTarget = url.standardizedFileURL.path
        guard standardizedTarget.hasPrefix(standardizedDir + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func cleanupStaleOwnedTemporaryExports(now: Date = .now) {
        guard let dir = try? ownedTemporaryDirectory(),
              let items = try? FileManager.default.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }
        for url in items {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) >= staleExportThresholdSeconds {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func ownedTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(exportFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Synchronous Pure Payload Builder (Testable Directly)

    struct RawExportPayload: Equatable, Sendable {
        let data: Data
        let filename: String
        let runCount: Int
    }

    static func buildExportData(
        container: ModelContainer,
        format: ActivityExportFormat,
        scope: ActivityExportScope,
        options: ActivityExportOptions,
        profileDisplayName: String? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) throws -> RawExportPayload {
        if Task.isCancelled { throw ActivityExportError.cancelled }

        switch (format, scope) {
        case (.gpx, .singleRun(let runID)):
            guard options.includeRouteCoordinates else {
                throw ActivityExportError.routeConsentRequiredForGPX
            }
            let dataset = try fetchDataset(container: container, scope: .singleRun(runID), needRoutes: true, calendar: calendar)
            guard let run = dataset.runs.first else {
                throw ActivityExportError.runNotFound
            }
            let gpxData = try encodeGPX(for: run)
            let stamp = filenameTimestamp(run.startedAt)
            return RawExportPayload(
                data: gpxData,
                filename: "slorun-route-\(stamp).gpx",
                runCount: 1
            )

        case (.gpx, _):
            throw ActivityExportError.unsupportedFormatForScope

        case (.csv, .trainingAndWorkouts):
            throw ActivityExportError.unsupportedFormatForScope

        case (.csv, _):
            let dataset = try fetchDataset(container: container, scope: scope, needRoutes: false, calendar: calendar)
            if case .singleRun = scope, dataset.runs.isEmpty {
                throw ActivityExportError.runNotFound
            }
            let csvData = try encodeCSV(runs: dataset.runs, includeTraining: options.includeTrainingContext)
            guard !dataset.runs.isEmpty else { throw ActivityExportError.noMatchingActivities }
            let stamp = filenameTimestamp(now)
            return RawExportPayload(
                data: csvData,
                filename: "slorun-activities-\(stamp).csv",
                runCount: dataset.runs.count
            )

        case (.json, _):
            let dataset = try fetchDataset(
                container: container,
                scope: scope,
                needRoutes: options.includeRouteCoordinates,
                calendar: calendar
            )
            if case .singleRun = scope, dataset.runs.isEmpty {
                throw ActivityExportError.runNotFound
            }
            if case .dateRange = scope, dataset.runs.isEmpty { throw ActivityExportError.noMatchingActivities }
            if case .allHistory = scope, dataset.runs.isEmpty { throw ActivityExportError.noMatchingActivities }
            let jsonData = try encodeJSON(
                dataset: dataset,
                scope: scope,
                options: options,
                profileDisplayName: profileDisplayName,
                exportedAt: now
            )
            let stamp = filenameTimestamp(now)
            return RawExportPayload(
                data: jsonData,
                filename: "slorun-export-\(stamp).json",
                runCount: dataset.runs.count
            )
        }
    }

    // MARK: - Dataset Extraction from Isolated ModelContext

    struct ExtractedDataset: Sendable {
        let runs: [ExtractedExportRun]
        let plans: [SlorunActivityExportEnvelope.TrainingPlanRecord]
        let customWorkouts: [StructuredWorkout]
        let resolvedStart: Date?
        let resolvedEnd: Date?
    }

    private static func fetchDataset(
        container: ModelContainer,
        scope: ActivityExportScope,
        needRoutes: Bool,
        calendar: Calendar
    ) throws -> ExtractedDataset {
        let context = ModelContext(container)
        context.autosaveEnabled = false

        let planRows = try context.fetch(FetchDescriptor<StoredPlan>())
        let workoutRows = try context.fetch(FetchDescriptor<StoredWorkout>())
        let customRows = try context.fetch(FetchDescriptor<StoredStructuredWorkout>())

        let customWorkouts: [StructuredWorkout] = customRows.compactMap { row in
            guard row.version == 1,
                  row.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  row.updatedAt.timeIntervalSinceReferenceDate.isFinite,
                  let decoded = try? RunPayloadCodec.decodeStructuredWorkout(row.payload),
                  decoded.id == row.id else {
                return nil
            }
            return decoded
        }.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt
        }

        // Build validated training plan records and run association lookup.
        let runRefCounts = Dictionary(grouping: workoutRows.compactMap(\.runID), by: { $0 })
        let duplicateRunIDs = Set(runRefCounts.filter { $0.value.count > 1 }.map(\.key))

        var planRecords: [SlorunActivityExportEnvelope.TrainingPlanRecord] = []
        var associationByRunID: [UUID: SlorunActivityExportEnvelope.PlanAssociationRecord] = [:]

        for row in planRows {
            guard row.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  row.generatorVersion == TrainingGenerator.version,
                  let config = try? JSONDecoder().decode(TrainingConfiguration.self, from: row.configuration),
                  let expected = try? TrainingGenerator.generate(config),
                  let lifecycle = TrainingLifecycle(rawValue: row.lifecycleRaw) else {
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

            let scheduledRecords = items.map { item in
                SlorunActivityExportEnvelope.TrainingPlanRecord.ScheduledWorkoutRecord(
                    id: item.id,
                    dayOffset: item.dayOffset,
                    scheduledDate: config.date(dayOffset: item.dayOffset),
                    kind: item.kindRaw,
                    targetMinutes: item.targetMinutes,
                    linkedRunID: item.runID,
                    skipped: item.skipped,
                    structuredWorkoutID: item.structuredWorkoutID
                )
            }

            if lifecycle != .draft {
                for item in items where item.kindRaw != "rest" {
                    if let rid = item.runID {
                        let assoc = SlorunActivityExportEnvelope.PlanAssociationRecord(
                            planID: row.id,
                            planTitle: config.goal.title,
                            workoutID: item.id,
                            workoutKind: item.kindRaw,
                            targetMinutes: item.targetMinutes
                        )
                        if associationByRunID[rid] == nil || lifecycle == .active {
                            associationByRunID[rid] = assoc
                        }
                    }
                }
            }

            planRecords.append(SlorunActivityExportEnvelope.TrainingPlanRecord(
                id: row.id,
                title: config.goal.title,
                lifecycle: lifecycle.rawValue,
                createdAt: row.createdAt,
                configuration: config,
                workouts: scheduledRecords
            ))
        }
        planRecords.sort { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt }

        if case .trainingAndWorkouts = scope {
            return ExtractedDataset(
                runs: [],
                plans: planRecords,
                customWorkouts: customWorkouts,
                resolvedStart: nil,
                resolvedEnd: nil
            )
        }

        let storedRuns = try context.fetch(
            FetchDescriptor<StoredRun>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        )

        var resolvedStart: Date? = nil
        var resolvedEnd: Date? = nil
        if case .dateRange(let rawStart, let rawEnd) = scope {
            let orderedStart = min(rawStart, rawEnd)
            let orderedEnd = max(rawStart, rawEnd)
            let startDay = calendar.startOfDay(for: orderedStart)
            let endDayStart = calendar.startOfDay(for: orderedEnd)
            let endExclusive = calendar.date(byAdding: .day, value: 1, to: endDayStart) ?? orderedEnd
            resolvedStart = startDay
            resolvedEnd = endExclusive
        }

        var extractedRuns: [ExtractedExportRun] = []
        var detailCount = 0
        for row in storedRuns {
            if Task.isCancelled { throw ActivityExportError.cancelled }

            guard row.startedAt.timeIntervalSinceReferenceDate.isFinite,
                  row.endedAt.timeIntervalSinceReferenceDate.isFinite,
                  row.distanceMeters.isFinite, row.distanceMeters >= 0,
                  row.activeSeconds.isFinite, row.activeSeconds >= 0, row.activeSeconds < Double(Int.max) / 2,
                  (row.elevationGainMeters.map { $0.isFinite && $0 >= 0 } ?? true) else {
                continue
            }

            switch scope {
            case .singleRun(let targetID):
                guard row.id == targetID else { continue }
            case .dateRange:
                if let s = resolvedStart, let e = resolvedEnd {
                    guard row.startedAt >= s && row.startedAt < e else { continue }
                }
            case .allHistory:
                break
            case .trainingAndWorkouts:
                continue
            }

            var route: [RunTrackPoint]? = nil
            var hasRouteIssue = false
            var splits: [RunSplit]? = nil
            var hasSplitIssue = false
            var workoutResult: StructuredWorkoutResult? = nil
            var hasWorkoutResultIssue = false
            var authTiming: AuthoritativeSessionTiming? = nil
            var hasTimingIssue = false

            if let content = row.content {
                do {
                    let decodedRoute = try RunPayloadCodec.decodeRoute(content.routeData)
                    route = needRoutes ? decodedRoute : decodedRoute
                } catch {
                    hasRouteIssue = true
                }

                do {
                    splits = try RunPayloadCodec.decodeSplits(content.splitData)
                } catch {
                    hasSplitIssue = true
                }

                if let wData = content.workoutResultData {
                    do {
                        workoutResult = try RunPayloadCodec.decodeWorkoutResult(wData)
                    } catch {
                        hasWorkoutResultIssue = true
                    }
                }

                if let tData = content.sessionTimingData {
                    do {
                        let decoded = try RunPayloadCodec.decodeSessionTiming(tData)
                        if abs(decoded.activeDurationSeconds - row.activeSeconds) <= 0.05 {
                            authTiming = decoded
                        } else {
                            hasTimingIssue = true
                        }
                    } catch {
                        hasTimingIssue = true
                    }
                }
            } else {
                hasRouteIssue = true
                hasSplitIssue = true
            }

            detailCount += (route?.count ?? 0) + (splits?.count ?? 0)
            guard extractedRuns.count < 10_000, detailCount <= 500_000 else {
                throw ActivityExportError.sizeLimitExceeded
            }

            let validFastest = row.fastestKilometerSeconds.flatMap {
                $0.isFinite && $0 >= 0 && $0 < Double(Int.max) / 2 ? $0 : nil
            }

            extractedRuns.append(ExtractedExportRun(
                id: row.id,
                startedAt: row.startedAt,
                endedAt: row.endedAt,
                distanceMeters: row.distanceMeters,
                activeSeconds: row.activeSeconds,
                totalDurationSeconds: row.totalDurationSeconds,
                pausedDurationSeconds: row.pausedDurationSeconds,
                elevationGainMeters: row.elevationGainMeters,
                elevationIsComplete: row.elevationIsComplete,
                fastestKilometerSeconds: validFastest,
                goalKindRaw: row.goalKindRaw,
                goalTarget: row.goalTarget,
                structuredWorkoutName: workoutResult?.snapshot.name ?? row.structuredWorkoutName,
                route: route,
                hasRouteIssue: hasRouteIssue,
                splits: splits,
                hasSplitIssue: hasSplitIssue,
                workoutResult: workoutResult,
                hasWorkoutResultIssue: hasWorkoutResultIssue,
                authoritativeTiming: authTiming,
                hasTimingIssue: hasTimingIssue,
                planAssociation: associationByRunID[row.id]
            ))
        }

        extractedRuns.sort {
            $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt > $1.startedAt
        }

        return ExtractedDataset(
            runs: extractedRuns,
            plans: planRecords,
            customWorkouts: customWorkouts,
            resolvedStart: resolvedStart,
            resolvedEnd: resolvedEnd
        )
    }

    // MARK: - JSON Encoding (Task 10)

    static func encodeJSON(
        dataset: ExtractedDataset,
        scope: ActivityExportScope,
        options: ActivityExportOptions,
        profileDisplayName: String?,
        exportedAt: Date
    ) throws -> Data {
        let runRecords: [SlorunActivityExportEnvelope.RunRecord] = dataset.runs.map { run in
            // Elapsed & Paused Duration (distinguishing authoritative V6, derived wall-clock, and unavailable)
            let elapsedRecord: ExportedMeasuredNumber
            let pausedRecord: ExportedMeasuredNumber
            if let auth = run.authoritativeTiming {
                elapsedRecord = ExportedMeasuredNumber(value: auth.totalDurationSeconds, quality: "exact_monotonic")
                pausedRecord = ExportedMeasuredNumber(value: auth.pausedDurationSeconds, quality: "exact_monotonic")
            } else if let storedTotal = run.totalDurationSeconds,
                      let timing = RunTiming(totalSeconds: storedTotal, activeSeconds: run.activeSeconds) {
                elapsedRecord = ExportedMeasuredNumber(value: timing.totalSeconds, quality: "exact_monotonic")
                pausedRecord = ExportedMeasuredNumber(value: timing.pausedSeconds, quality: "exact_monotonic")
            } else {
                let span = run.endedAt.timeIntervalSince(run.startedAt)
                if let wallTiming = RunTiming(totalSeconds: span, activeSeconds: run.activeSeconds) {
                    elapsedRecord = ExportedMeasuredNumber(value: wallTiming.totalSeconds, quality: "derived_wall_clock")
                } else {
                    elapsedRecord = .unavailable
                }
                // Historical V1–V5 records lack authoritative paused duration; never invent 0.
                pausedRecord = .unavailable
            }

            // Average pace
            let paceValue: Double? = (run.distanceMeters > 0 && run.activeSeconds > 0)
                ? (run.activeSeconds / (run.distanceMeters / 1_000))
                : nil
            let paceRecord = ExportedMeasuredNumber.derived(paceValue)

            // Elevation gain (never 0 when unmeasured)
            let elevRecord: ExportedMeasuredNumber
            if let gain = run.elevationGainMeters, gain.isFinite, gain >= 0 {
                elevRecord = .approximate(gain, complete: run.elevationIsComplete)
            } else {
                elevRecord = .unavailable
            }

            // Goal
            let goalRecord: SlorunActivityExportEnvelope.GoalRecord?
            if let kind = run.goalKindRaw {
                if let parsedGoal = RunGoal(kind: kind, target: run.goalTarget) {
                    switch parsedGoal {
                    case .open:
                        goalRecord = .init(kind: "open", targetValue: nil, targetUnit: nil, actualValue: nil, reached: nil, status: "open_run")
                    case .distance(let targetMeters):
                        let progress = parsedGoal.progress(distanceMeters: run.distanceMeters, activeSeconds: run.activeSeconds)
                        goalRecord = .init(
                            kind: "distance",
                            targetValue: targetMeters,
                            targetUnit: "meters",
                            actualValue: progress?.actual,
                            reached: progress?.reached,
                            status: progress?.reached == true ? "reached" : "not_reached"
                        )
                    case .duration(let targetSeconds):
                        let progress = parsedGoal.progress(distanceMeters: run.distanceMeters, activeSeconds: run.activeSeconds)
                        goalRecord = .init(
                            kind: "duration",
                            targetValue: targetSeconds,
                            targetUnit: "seconds",
                            actualValue: progress?.actual,
                            reached: progress?.reached,
                            status: progress?.reached == true ? "reached" : "not_reached"
                        )
                    }
                } else {
                    goalRecord = .init(kind: kind, targetValue: nil, targetUnit: nil, actualValue: nil, reached: nil, status: "corrupt_unavailable")
                }
            } else if run.goalTarget != nil {
                goalRecord = .init(kind: "unknown", targetValue: nil, targetUnit: nil, actualValue: nil, reached: nil, status: "corrupt_unavailable")
            } else {
                goalRecord = nil
            }

            // Structured workout status
            let workoutStatus: String
            if run.hasWorkoutResultIssue {
                workoutStatus = "corrupt_unavailable"
            } else if let result = run.workoutResult {
                workoutStatus = result.status.rawValue
            } else if run.structuredWorkoutName != nil {
                workoutStatus = "summary_only"
            } else {
                workoutStatus = "none"
            }

            // Splits
            let splitsStatus: String
            let splitRecords: [SlorunActivityExportEnvelope.SplitRecord]?
            if run.hasSplitIssue {
                splitsStatus = "corrupt_unavailable"
                splitRecords = nil
            } else if let splits = run.splits {
                splitsStatus = splits.isEmpty ? "empty" : "available"
                splitRecords = splits.map { split in
                    let pace = split.distanceMeters > 0 ? (split.durationSeconds / (split.distanceMeters / 1_000)) : nil
                    return .init(
                        number: split.number,
                        distanceMeters: split.distanceMeters,
                        durationSeconds: split.durationSeconds,
                        paceSecondsPerKilometer: (pace?.isFinite == true && (pace ?? 0) > 0) ? pace : nil
                    )
                }
            } else {
                splitsStatus = "unavailable"
                splitRecords = nil
            }

            // Route
            let routeStatus: String
            let pointCount: Int?
            let segmentCount: Int?
            let routePoints: [SlorunActivityExportEnvelope.RoutePointRecord]?

            if run.hasRouteIssue {
                routeStatus = "corrupt_unavailable"
                pointCount = nil
                segmentCount = nil
                routePoints = nil
            } else if let route = run.route {
                pointCount = route.count
                segmentCount = countRouteSegments(route)
                if route.isEmpty {
                    routeStatus = "empty"
                    routePoints = options.includeRouteCoordinates ? [] : nil
                } else if options.includeRouteCoordinates {
                    routeStatus = "included"
                    routePoints = route.map { pt in
                        let s = pt.sample
                        return .init(
                            timestamp: s.timestamp,
                            latitude: s.latitude,
                            longitude: s.longitude,
                            altitudeMeters: s.altitude.isFinite ? s.altitude : nil,
                            horizontalAccuracyMeters: s.horizontalAccuracy,
                            verticalAccuracyMeters: (s.verticalAccuracy.isFinite && s.verticalAccuracy >= 0) ? s.verticalAccuracy : nil,
                            speedMetersPerSecond: (s.speed.isFinite && s.speed >= 0) ? s.speed : nil,
                            courseDegrees: (s.course.isFinite && s.course >= 0) ? s.course : nil,
                            activeSeconds: pt.activeSeconds,
                            segmentIndex: pt.segment
                        )
                    }
                } else {
                    routeStatus = "omitted_by_user_choice"
                    routePoints = nil
                }
            } else {
                routeStatus = "unavailable"
                pointCount = nil
                segmentCount = nil
                routePoints = nil
            }

            return SlorunActivityExportEnvelope.RunRecord(
                id: run.id,
                startedAt: run.startedAt,
                endedAt: run.endedAt,
                distanceMeters: run.distanceMeters,
                activeDurationSeconds: run.activeSeconds,
                elapsedDurationSeconds: elapsedRecord,
                pausedDurationSeconds: pausedRecord,
                timingEvents: run.authoritativeTiming?.events,
                isWallClockConsistent: run.authoritativeTiming?.isWallClockConsistent,
                averagePaceSecondsPerKilometer: paceRecord,
                elevationGainMeters: elevRecord,
                fastestKilometerSeconds: run.fastestKilometerSeconds,
                goal: goalRecord,
                planAssociation: options.includeTrainingContext ? run.planAssociation : nil,
                structuredWorkoutName: run.structuredWorkoutName,
                structuredWorkoutResult: run.workoutResult,
                structuredWorkoutStatus: workoutStatus,
                splitsStatus: splitsStatus,
                splits: splitRecords,
                routeStatus: routeStatus,
                acceptedRoutePointCount: pointCount,
                routeSegmentCount: segmentCount,
                routePoints: routePoints
            )
        }

        let includePlansAndWorkouts = (scope == .trainingAndWorkouts)
            || (options.includeTrainingContext && scope == .allHistory)

        let profileBlock: SlorunActivityExportEnvelope.ProfileDescriptor? = options.includeProfileDisplayName
            ? .init(displayName: profileDisplayName)
            : nil

        let envelope = SlorunActivityExportEnvelope(
            formatIdentifier: SlorunActivityExportEnvelope.currentFormatIdentifier,
            exportFormatVersion: SlorunActivityExportEnvelope.currentFormatVersion,
            persistenceSchemaVersion: SlorunActivityExportEnvelope.currentPersistenceSchemaVersion,
            exportedAt: exportedAt,
            scope: .init(
                kind: scope.kindIdentifier,
                rangeStart: dataset.resolvedStart,
                rangeEnd: dataset.resolvedEnd,
                includesRouteCoordinates: options.includeRouteCoordinates,
                includesTrainingContext: options.includeTrainingContext,
                includesProfileDisplayName: options.includeProfileDisplayName
            ),
            profile: profileBlock,
            runs: runRecords,
            trainingPlans: includePlansAndWorkouts ? dataset.plans : nil,
            customWorkouts: includePlansAndWorkouts ? dataset.customWorkouts : nil
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var value = encoder.singleValueContainer()
            try value.encode(iso8601Timestamp(date))
        }
        return try encoder.encode(envelope)
    }

    // MARK: - CSV Encoding with RFC-4180 Escaping & Formula-Injection Protection (Task 11)

    static let csvHeaderColumns: [String] = [
        "run_id",
        "started_at_iso8601",
        "ended_at_iso8601",
        "distance_meters",
        "active_duration_seconds",
        "elapsed_duration_seconds",
        "paused_duration_seconds",
        "average_pace_sec_per_km",
        "goal_type",
        "goal_target_value",
        "goal_target_unit",
        "goal_outcome",
        "structured_workout_name",
        "structured_workout_status",
        "associated_plan_title",
        "associated_workout_kind",
        "elevation_gain_meters",
        "elevation_quality",
        "timing_quality",
        "completed_splits_count",
        "accepted_route_points_count"
    ]

    static func encodeCSV(runs: [ExtractedExportRun], includeTraining: Bool = true) throws -> Data {
        var lines: [String] = [csvHeaderColumns.joined(separator: ",")]
        lines.reserveCapacity(runs.count + 1)

        for run in runs {
            if Task.isCancelled { throw ActivityExportError.cancelled }

            let elapsedVal: Double?
            let pausedVal: Double?
            let timingQuality: String
            if let auth = run.authoritativeTiming {
                elapsedVal = auth.totalDurationSeconds
                pausedVal = auth.pausedDurationSeconds
                timingQuality = "exact_monotonic"
            } else if let total = run.totalDurationSeconds,
                      let t = RunTiming(totalSeconds: total, activeSeconds: run.activeSeconds) {
                elapsedVal = t.totalSeconds
                pausedVal = t.pausedSeconds
                timingQuality = "exact_monotonic"
            } else {
                let span = run.endedAt.timeIntervalSince(run.startedAt)
                if let wall = RunTiming(totalSeconds: span, activeSeconds: run.activeSeconds) {
                    elapsedVal = wall.totalSeconds
                    timingQuality = "derived_wall_clock"
                } else {
                    elapsedVal = nil
                    timingQuality = "unavailable"
                }
                pausedVal = nil
            }

            let avgPace: Double?
            if run.distanceMeters > 0 && run.activeSeconds > 0 {
                let p = run.activeSeconds / (run.distanceMeters / 1_000)
                avgPace = (p.isFinite && p > 0) ? p : nil
            } else {
                avgPace = nil
            }

            var goalType = ""
            var goalTargetVal: Double? = nil
            var goalUnit = ""
            var goalOutcome = ""
            if let kind = run.goalKindRaw {
                if let parsed = RunGoal(kind: kind, target: run.goalTarget) {
                    goalType = parsed.kind
                    switch parsed {
                    case .open:
                        goalOutcome = "open"
                    case .distance(let m):
                        goalTargetVal = m
                        goalUnit = "meters"
                        let reached = parsed.progress(distanceMeters: run.distanceMeters, activeSeconds: run.activeSeconds)?.reached
                        goalOutcome = reached == true ? "reached" : "not_reached"
                    case .duration(let s):
                        goalTargetVal = s
                        goalUnit = "seconds"
                        let reached = parsed.progress(distanceMeters: run.distanceMeters, activeSeconds: run.activeSeconds)?.reached
                        goalOutcome = reached == true ? "reached" : "not_reached"
                    }
                } else {
                    goalType = "unavailable"
                    goalOutcome = "corrupt_unavailable"
                }
            }

            let workoutStatus: String
            if run.hasWorkoutResultIssue {
                workoutStatus = "corrupt_unavailable"
            } else if let res = run.workoutResult {
                workoutStatus = res.status.rawValue
            } else if run.structuredWorkoutName != nil {
                workoutStatus = "summary_only"
            } else {
                workoutStatus = ""
            }

            let elevGain: Double?
            let elevQuality: String
            if let g = run.elevationGainMeters, g.isFinite, g >= 0 {
                elevGain = g
                elevQuality = run.elevationIsComplete ? "approximate_complete" : "approximate_partial"
            } else {
                elevGain = nil
                elevQuality = "unavailable"
            }

            let splitsCount: Int? = run.hasSplitIssue ? nil : run.splits?.count
            let routeCount: Int? = run.hasRouteIssue ? nil : run.route?.count

            let fields: [String] = [
                escapeCSVField(run.id.uuidString, protectFormula: false),
                escapeCSVField(iso8601Timestamp(run.startedAt), protectFormula: false),
                escapeCSVField(iso8601Timestamp(run.endedAt), protectFormula: false),
                formatCSVNumber(run.distanceMeters, fractionDigits: 2),
                formatCSVNumber(run.activeSeconds, fractionDigits: 3),
                formatCSVNumber(elapsedVal, fractionDigits: 3),
                formatCSVNumber(pausedVal, fractionDigits: 3),
                formatCSVNumber(avgPace, fractionDigits: 2),
                escapeCSVField(goalType, protectFormula: false),
                formatCSVNumber(goalTargetVal, fractionDigits: 2),
                escapeCSVField(goalUnit, protectFormula: false),
                escapeCSVField(goalOutcome, protectFormula: false),
                escapeCSVField(run.structuredWorkoutName ?? "", protectFormula: true),
                escapeCSVField(workoutStatus, protectFormula: false),
                escapeCSVField(includeTraining ? run.planAssociation?.planTitle ?? "" : "", protectFormula: true),
                escapeCSVField(includeTraining ? run.planAssociation?.workoutKind ?? "" : "", protectFormula: false),
                formatCSVNumber(elevGain, fractionDigits: 2),
                escapeCSVField(elevQuality, protectFormula: false),
                escapeCSVField(timingQuality, protectFormula: false),
                splitsCount.map(String.init) ?? "",
                routeCount.map(String.init) ?? ""
            ]
            lines.append(fields.joined(separator: ","))
        }

        let joined = lines.joined(separator: "\r\n") + "\r\n"
        return Data(joined.utf8)
    }

    /// Defends user-controlled text against spreadsheet formula interpretation (`=`, `+`, `-`, `@`, `\t`, `\r`)
    /// and applies RFC-4180 quoting for commas, double quotes, and multiline breaks.
    static func escapeCSVField(_ raw: String, protectFormula: Bool) -> String {
        guard !raw.isEmpty else { return "" }
        var value = raw
        if protectFormula {
            value = sanitizeSpreadsheetFormula(value)
        }
        let needsQuotes = value.contains(",")
            || value.contains("\"")
            || value.contains("\n")
            || value.contains("\r")
        if needsQuotes {
            let doubledQuotes = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(doubledQuotes)\""
        }
        return value
    }

    static func sanitizeSpreadsheetFormula(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let dangerousTriggers: Set<Character> = ["=", "+", "-", "@", "\t", "\r", "\n"]
        if let first = text.first, dangerousTriggers.contains(first) {
            return "'" + text
        }
        let trimmedLeading = text.drop(while: \.isWhitespace)
        if let firstNonSpace = trimmedLeading.first, dangerousTriggers.contains(firstNonSpace) {
            return "'" + text
        }
        return text
    }

    private static func formatCSVNumber(_ value: Double?, fractionDigits: Int) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(fractionDigits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: - GPX 1.1 Route Encoding (Task 12)

    static func encodeGPX(for run: ExtractedExportRun) throws -> Data {
        if run.hasRouteIssue {
            throw ActivityExportError.corruptRouteForGPX
        }
        guard let route = run.route, !route.isEmpty else {
            throw ActivityExportError.noValidRouteForGPX
        }

        // Partition strictly by consecutive segment IDs so paused or signal-lost gaps are NEVER bridged.
        var segments: [[RunTrackPoint]] = []
        var previousSegmentID: Int? = nil
        for point in route {
            let s = point.sample
            guard s.latitude.isFinite, (-90...90).contains(s.latitude),
                  s.longitude.isFinite, (-180...180).contains(s.longitude),
                  s.timestamp.timeIntervalSinceReferenceDate.isFinite else {
                previousSegmentID = nil
                continue
            }
            if previousSegmentID != point.segment {
                segments.append([])
                previousSegmentID = point.segment
            }
            segments[segments.count - 1].append(point)
        }

        let nonEmptySegments = segments.filter { !$0.isEmpty }
        guard !nonEmptySegments.isEmpty else {
            throw ActivityExportError.noValidRouteForGPX
        }

        let trackTitle = "SloRun Outdoor Run"
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="SloRun iOS" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata>
            <name>\(trackTitle)</name>
            <time>\(iso8601Timestamp(run.startedAt))</time>
          </metadata>
          <trk>
            <name>\(trackTitle)</name>
            <type>running</type>

        """

        let posix = Locale(identifier: "en_US_POSIX")
        for segment in nonEmptySegments {
            if Task.isCancelled { throw ActivityExportError.cancelled }
            xml.append("    <trkseg>\n")
            for point in segment {
                let sample = point.sample
                let lat = String(format: "%.15f", locale: posix, sample.latitude)
                let lon = String(format: "%.15f", locale: posix, sample.longitude)
                xml.append("      <trkpt lat=\"\(lat)\" lon=\"\(lon)\">\n")
                if sample.altitude.isFinite && sample.verticalAccuracy.isFinite && sample.verticalAccuracy >= 0 {
                    let ele = String(format: "%.9f", locale: posix, sample.altitude)
                    xml.append("        <ele>\(ele)</ele>\n")
                }
                xml.append("        <time>\(iso8601Timestamp(sample.timestamp))</time>\n")
                xml.append("      </trkpt>\n")
            }
            xml.append("    </trkseg>\n")
        }

        xml.append("""
          </trk>
        </gpx>
        """)
        return Data(xml.utf8)
    }

    // MARK: - Helpers

    private static func countRouteSegments(_ route: [RunTrackPoint]) -> Int {
        guard !route.isEmpty else { return 0 }
        var count = 0
        var prev: Int? = nil
        for pt in route {
            if pt.segment != prev {
                count += 1
                prev = pt.segment
            }
        }
        return count
    }

    static func iso8601Timestamp(_ date: Date) -> String {
        date.ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))
    }

    private static func filenameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}


// File preparation runs off the UI actor. Cancellation propagates to the worker
// but cleanup still uses the returned file URL if writing finished first.
nonisolated enum UserDataFileWork {
    static func run<Result: Sendable>(
        _ operation: @escaping @Sendable () throws -> Result
    ) async throws -> Result {
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
