import Foundation

/// Centralized App Group configuration shared between `Slorun` and `SlorunWidgets`.
nonisolated enum SlorunAppGroup {
    static let identifier = "group.slowrunnn.Slorun"
    static let snapshotDirectoryName = "WidgetSnapshots"
    static let snapshotFileName = "widget-snapshot-v1.json"
    static let maximumSnapshotByteCount = 32_768
}

/// Versioned, minimal, privacy-preserving snapshot consumed by Home Screen and Lock Screen widgets.
///
/// Generated strictly by the authoritative app stores (`RunStore` + `TrainingStore` + `RunPreferences`).
/// Never opens the production SwiftData database from inside the widget extension, and never contains
/// GPS coordinates, routes, HealthKit identifiers, or personal profile photos/names.
nonisolated struct SlorunWidgetSnapshot: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let maxTextLength = 64

    enum DataAvailability: String, Codable, Equatable, Hashable, Sendable {
        case ready
        case emptyHistory
        case storageUnavailable
    }

    struct DailyDistanceBucket: Codable, Equatable, Hashable, Identifiable, Sendable {
        /// 0-based index within the 7-day calendar week (`0..<7`).
        let index: Int
        /// Short weekday symbol (e.g. `"M"`, `"T"`).
        let shortLabel: String
        let dayStart: Date
        let distanceMeters: Double
        let isToday: Bool

        var id: Int { index }

        var isValid: Bool {
            (0..<7).contains(index)
                && !shortLabel.isEmpty
                && shortLabel.count <= 8
                && dayStart.timeIntervalSinceReferenceDate.isFinite
                && distanceMeters.isFinite
                && distanceMeters >= 0
        }
    }

    struct WeeklyProgressSnapshot: Codable, Equatable, Hashable, Sendable {
        let totalDistanceMeters: Double
        let runCount: Int
        let totalActiveSeconds: TimeInterval
        let dailyBuckets: [DailyDistanceBucket]

        static let zero = WeeklyProgressSnapshot(
            totalDistanceMeters: 0,
            runCount: 0,
            totalActiveSeconds: 0,
            dailyBuckets: []
        )

        var maxDailyDistanceMeters: Double {
            dailyBuckets.map(\.distanceMeters).max() ?? 0
        }

        var isValid: Bool {
            totalDistanceMeters.isFinite && totalDistanceMeters >= 0
                && runCount >= 0
                && totalActiveSeconds.isFinite && totalActiveSeconds >= 0
                && dailyBuckets.count <= 7
                && dailyBuckets.allSatisfy(\.isValid)
        }
    }

    struct NextWorkoutSnapshot: Codable, Equatable, Hashable, Sendable {
        let planID: UUID
        let workoutID: UUID
        let planTitle: String
        let workoutTitle: String
        let categoryTitle: String
        let targetDurationSeconds: TimeInterval?
        let targetDistanceMeters: Double?
        let scheduledDate: Date
        let timeZoneIdentifier: String

        var isValid: Bool {
            !planTitle.isEmpty && planTitle.count <= SlorunWidgetSnapshot.maxTextLength
                && !workoutTitle.isEmpty && workoutTitle.count <= SlorunWidgetSnapshot.maxTextLength
                && !categoryTitle.isEmpty && categoryTitle.count <= SlorunWidgetSnapshot.maxTextLength
                && scheduledDate.timeIntervalSinceReferenceDate.isFinite
                && (targetDurationSeconds.map { $0.isFinite && $0 > 0 } ?? true)
                && (targetDistanceMeters.map { $0.isFinite && $0 > 0 } ?? true)
        }

        func isScheduledToday(at now: Date, calendar: Calendar = .current) -> Bool {
            var planCal = Calendar(identifier: .gregorian)
            planCal.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? calendar.timeZone
            return planCal.isDate(scheduledDate, inSameDayAs: now)
        }

        func isPastScheduledDay(at now: Date, calendar: Calendar = .current) -> Bool {
            var planCal = Calendar(identifier: .gregorian)
            planCal.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? calendar.timeZone
            return planCal.startOfDay(for: scheduledDate) < planCal.startOfDay(for: now)
        }
    }

    struct LatestActivitySnapshot: Codable, Equatable, Hashable, Sendable {
        let runID: UUID
        let startedAt: Date
        let title: String
        let distanceMeters: Double
        let activeSeconds: TimeInterval
        let averagePaceSecondsPerKilometer: Double?

        var isValid: Bool {
            !title.isEmpty && title.count <= SlorunWidgetSnapshot.maxTextLength
                && startedAt.timeIntervalSinceReferenceDate.isFinite
                && distanceMeters.isFinite && distanceMeters >= 0
                && activeSeconds.isFinite && activeSeconds >= 0
                && (averagePaceSecondsPerKilometer.map { $0.isFinite && $0 > 0 } ?? true)
        }
    }

    let schemaVersion: Int
    let generatedAt: Date
    let weekStart: Date
    let weekEnd: Date
    let distanceUnit: SharedDistanceUnit
    let privacyMode: WidgetPrivacyMode
    let availability: DataAvailability
    let weeklyProgress: WeeklyProgressSnapshot
    let nextWorkout: NextWorkoutSnapshot?
    let latestActivity: LatestActivitySnapshot?

    var isValid: Bool {
        schemaVersion == Self.currentSchemaVersion
            && generatedAt.timeIntervalSinceReferenceDate.isFinite
            && weekStart.timeIntervalSinceReferenceDate.isFinite
            && weekEnd.timeIntervalSinceReferenceDate.isFinite
            && weekEnd >= weekStart
            && weeklyProgress.isValid
            && (nextWorkout?.isValid ?? true)
            && (latestActivity?.isValid ?? true)
    }

    /// True when the current date still falls inside `[weekStart, weekEnd)`.
    func coversCurrentWeek(at now: Date) -> Bool {
        now >= weekStart && now < weekEnd
    }

    /// Effective weekly progress for presentation at `now`: resets to 0 cleanly if the calendar week rolled over
    /// while SloRun has not yet been opened in the new week, avoiding showing last week's distance as "This Week".
    func effectiveWeeklyProgress(at now: Date) -> WeeklyProgressSnapshot {
        coversCurrentWeek(at: now) ? weeklyProgress : .zero
    }

    /// True when the snapshot was generated more than 24 hours ago.
    func isStale(at now: Date, thresholdSeconds: TimeInterval = 24 * 3_600) -> Bool {
        now.timeIntervalSince(generatedAt) > thresholdSeconds
    }
}

/// Read outcome distinguishing valid snapshots from missing containers, absent files, version mismatches, and corruption.
nonisolated enum WidgetSnapshotReadResult: Equatable, Sendable {
    enum StorageSource: String, Equatable, Sendable {
        case appGroupContainer
        case privateFallbackContainer
    }

    case available(snapshot: SlorunWidgetSnapshot, source: StorageSource)
    case absent(source: StorageSource)
    case incompatibleVersion(foundVersion: Int)
    case corrupt
    case containerUnavailable
}

/// Safe, atomic file store for `SlorunWidgetSnapshot` with automatic fallback when App Group provisioning is absent.
nonisolated struct WidgetSnapshotStore: Sendable {
    private struct VersionHeader: Decodable {
        let schemaVersion: Int
    }

    private let appGroupDirectoryProvider: @Sendable () -> URL?
    private let fallbackDirectoryProvider: @Sendable () -> URL?

    init(
        appGroupDirectoryProvider: @escaping @Sendable () -> URL? = {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SlorunAppGroup.identifier)
        },
        fallbackDirectoryProvider: @escaping @Sendable () -> URL? = { nil }
    ) {
        self.appGroupDirectoryProvider = appGroupDirectoryProvider
        self.fallbackDirectoryProvider = fallbackDirectoryProvider
    }

    /// Standard main-app configuration: prefers shared App Group container, falls back safely to private Application Support
    /// when App Group provisioning is not active on the current build.
    static func appDefault() -> Self {
        Self(
            appGroupDirectoryProvider: {
                FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SlorunAppGroup.identifier)
            },
            fallbackDirectoryProvider: {
                try? FileManager.default.url(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask,
                    appropriateFor: nil,
                    create: true
                )
            }
        )
    }

    /// Standard widget-extension configuration: reads strictly from the shared App Group container (never opens private app DB).
    static func widgetExtensionDefault() -> Self {
        Self(
            appGroupDirectoryProvider: {
                FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SlorunAppGroup.identifier)
            },
            fallbackDirectoryProvider: { nil }
        )
    }

    var isSharedContainerAvailable: Bool {
        appGroupDirectoryProvider() != nil
    }

    @discardableResult
    func write(_ snapshot: SlorunWidgetSnapshot) throws -> WidgetSnapshotReadResult.StorageSource {
        guard snapshot.isValid else {
            throw CocoaError(.coderInvalidValue)
        }
        let resolved = resolveBaseDirectory()
        guard let (baseURL, source) = resolved else {
            throw CocoaError(.fileNoSuchFile)
        }

        var dirURL = baseURL.appendingPathComponent(SlorunAppGroup.snapshotDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? dirURL.setResourceValues(resourceValues)

        let fileURL = dirURL.appendingPathComponent(SlorunAppGroup.snapshotFileName, isDirectory: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        guard data.count <= SlorunAppGroup.maximumSnapshotByteCount else {
            throw CocoaError(.fileWriteVolumeReadOnly)
        }
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return source
    }

    func read() -> WidgetSnapshotReadResult {
        guard let (baseURL, source) = resolveBaseDirectory() else {
            return .containerUnavailable
        }
        let fileURL = baseURL
            .appendingPathComponent(SlorunAppGroup.snapshotDirectoryName, isDirectory: true)
            .appendingPathComponent(SlorunAppGroup.snapshotFileName, isDirectory: false)

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .absent(source: source)
        }

        guard let data = try? Data(contentsOf: fileURL),
              !data.isEmpty,
              data.count <= SlorunAppGroup.maximumSnapshotByteCount else {
            return .corrupt
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let header = try? decoder.decode(VersionHeader.self, from: data),
           header.schemaVersion != SlorunWidgetSnapshot.currentSchemaVersion {
            return .incompatibleVersion(foundVersion: header.schemaVersion)
        }

        guard let snapshot = try? decoder.decode(SlorunWidgetSnapshot.self, from: data),
              snapshot.isValid else {
            return .corrupt
        }

        return .available(snapshot: snapshot, source: source)
    }

    func clear() {
        guard let (baseURL, _) = resolveBaseDirectory() else { return }
        let fileURL = baseURL
            .appendingPathComponent(SlorunAppGroup.snapshotDirectoryName, isDirectory: true)
            .appendingPathComponent(SlorunAppGroup.snapshotFileName, isDirectory: false)
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func resolveBaseDirectory() -> (URL, WidgetSnapshotReadResult.StorageSource)? {
        if let groupURL = appGroupDirectoryProvider() {
            return (groupURL, .appGroupContainer)
        }
        if let fallbackURL = fallbackDirectoryProvider() {
            return (fallbackURL, .privateFallbackContainer)
        }
        return nil
    }
}

/// Pure calendar-boundary and bounded periodic refresh schedule shared with WidgetKit `TimelineProvider`.
nonisolated enum WidgetTimelineRefreshPolicy {
    static let periodicRefreshIntervalSeconds: TimeInterval = 3 * 3_600

    static func nextCalendarBoundary(after now: Date, calendar: Calendar = .current) -> Date? {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
            return nil
        }
        return tomorrow.addingTimeInterval(5)
    }

    static func nextRefreshDate(after now: Date, calendar: Calendar = .current) -> Date {
        let periodic = now.addingTimeInterval(periodicRefreshIntervalSeconds)
        if let midnight = nextCalendarBoundary(after: now, calendar: calendar) {
            return min(periodic, midnight)
        }
        return periodic
    }
}
