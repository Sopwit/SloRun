import Foundation
import Observation
import WidgetKit

@MainActor
protocol WidgetTimelineReloading: AnyObject {
    func reloadAllTimelines()
}

@MainActor
final class SystemWidgetReloader: WidgetTimelineReloading {
    func reloadAllTimelines() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Pure, deterministic generator producing minimal versioned `SlorunWidgetSnapshot`s from authoritative local stores.
enum WidgetSnapshotGenerator {
    static func build(
        history: [RunHistoryEntry],
        historyError: String?,
        activePlan: TrainingPlan?,
        validRunIDs: Set<UUID>,
        structuredWorkouts: [StructuredWorkout],
        distanceUnit: DistanceUnit,
        privacyMode: WidgetPrivacyMode,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> SlorunWidgetSnapshot {
        let weekInterval = calendar.dateInterval(of: .weekOfYear, for: now)
            ?? DateInterval(
                start: calendar.startOfDay(for: now),
                duration: 7 * 86_400
            )
        let weekStart = weekInterval.start
        let weekEnd = weekInterval.end

        if historyError != nil {
            return SlorunWidgetSnapshot(
                schemaVersion: SlorunWidgetSnapshot.currentSchemaVersion,
                generatedAt: now,
                weekStart: weekStart,
                weekEnd: weekEnd,
                distanceUnit: distanceUnit.sharedUnit,
                privacyMode: privacyMode,
                availability: .storageUnavailable,
                weeklyProgress: .zero,
                nextWorkout: buildNextWorkout(
                    activePlan: activePlan,
                    validRunIDs: validRunIDs,
                    structuredWorkouts: structuredWorkouts,
                    now: now
                ),
                latestActivity: nil
            )
        }

        let validEntries = history.filter { entry in
            !entry.snapshot.isSample
                && entry.snapshot.storedID != nil
                && entry.snapshot.date <= now
        }

        let summaries = RunStatistics.summaries(
            from: validEntries,
            plans: activePlan.map { [$0] } ?? []
        ).filter { $0.startedAt <= now }

        let weeklyRuns = summaries.filter { $0.startedAt >= weekStart && $0.startedAt < weekEnd }
        let totalWeeklyDistance = weeklyRuns.reduce(0.0) { $0 + max(0, $1.distanceMeters) }
        let totalWeeklyActiveSeconds = weeklyRuns.reduce(0.0) { $0 + max(0, $1.activeSeconds) }

        let dailyBuckets = buildDailyBuckets(
            weekStart: weekStart,
            weeklyRuns: weeklyRuns,
            now: now,
            calendar: calendar
        )

        let weeklySnapshot = SlorunWidgetSnapshot.WeeklyProgressSnapshot(
            totalDistanceMeters: totalWeeklyDistance,
            runCount: weeklyRuns.count,
            totalActiveSeconds: totalWeeklyActiveSeconds,
            dailyBuckets: dailyBuckets
        )

        let nextWorkout = buildNextWorkout(
            activePlan: activePlan,
            validRunIDs: validRunIDs,
            structuredWorkouts: structuredWorkouts,
            now: now
        )

        let latestActivity = summaries.first.map { latest in
            SlorunWidgetSnapshot.LatestActivitySnapshot(
                runID: latest.id,
                startedAt: latest.startedAt,
                title: truncate(latest.primaryDisplayTitle),
                distanceMeters: max(0, latest.distanceMeters),
                activeSeconds: max(0, latest.activeSeconds),
                averagePaceSecondsPerKilometer: latest.averagePaceSecondsPerKilometer
            )
        }

        return SlorunWidgetSnapshot(
            schemaVersion: SlorunWidgetSnapshot.currentSchemaVersion,
            generatedAt: now,
            weekStart: weekStart,
            weekEnd: weekEnd,
            distanceUnit: distanceUnit.sharedUnit,
            privacyMode: privacyMode,
            availability: summaries.isEmpty ? .emptyHistory : .ready,
            weeklyProgress: weeklySnapshot,
            nextWorkout: nextWorkout,
            latestActivity: latestActivity
        )
    }

    private static func buildDailyBuckets(
        weekStart: Date,
        weeklyRuns: [AnalyticsRunSummary],
        now: Date,
        calendar: Calendar
    ) -> [SlorunWidgetSnapshot.DailyDistanceBucket] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        var buckets: [SlorunWidgetSnapshot.DailyDistanceBucket] = []
        buckets.reserveCapacity(7)

        for offset in 0..<7 {
            guard let dayStart = calendar.date(byAdding: .day, value: offset, to: weekStart),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                continue
            }
            let weekday = calendar.component(.weekday, from: dayStart)
            let label = symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : "\(offset + 1)"
            let dayDistance = weeklyRuns
                .filter { $0.startedAt >= dayStart && $0.startedAt < dayEnd }
                .reduce(0.0) { $0 + max(0, $1.distanceMeters) }

            buckets.append(SlorunWidgetSnapshot.DailyDistanceBucket(
                index: offset,
                shortLabel: String(label.prefix(4)),
                dayStart: dayStart,
                distanceMeters: dayDistance,
                isToday: calendar.isDate(dayStart, inSameDayAs: now)
            ))
        }
        return buckets
    }

    private static func buildNextWorkout(
        activePlan: TrainingPlan?,
        validRunIDs: Set<UUID>,
        structuredWorkouts: [StructuredWorkout],
        now: Date
    ) -> SlorunWidgetSnapshot.NextWorkoutSnapshot? {
        guard let plan = activePlan,
              plan.lifecycle == .active,
              !plan.isEnded(now: now),
              let next = plan.next(validRunIDs: validRunIDs, now: now) else {
            return nil
        }

        let linkedStructured = next.structuredWorkoutID.flatMap { id in
            structuredWorkouts.first(where: { $0.id == id })
                ?? StructuredWorkoutTemplates.all.first(where: { $0.id == id })
        }

        let workoutTitle = truncate(linkedStructured?.name ?? next.kind.title)
        let categoryTitle = truncate(linkedStructured?.category.title ?? next.kind.title)
        let scheduledDate = plan.configuration.date(dayOffset: next.dayOffset)

        let targetDuration: TimeInterval?
        let targetDistance: Double?
        if let summary = linkedStructured?.summary {
            targetDuration = summary.knownDurationSeconds > 0
                ? summary.knownDurationSeconds
                : (next.targetMinutes > 0 ? TimeInterval(next.targetMinutes * 60) : nil)
            targetDistance = summary.knownDistanceMeters > 0 ? summary.knownDistanceMeters : nil
        } else {
            targetDuration = next.targetMinutes > 0 ? TimeInterval(next.targetMinutes * 60) : nil
            targetDistance = nil
        }

        return SlorunWidgetSnapshot.NextWorkoutSnapshot(
            planID: plan.id,
            workoutID: next.id,
            planTitle: truncate(plan.title),
            workoutTitle: workoutTitle,
            categoryTitle: categoryTitle,
            targetDurationSeconds: targetDuration,
            targetDistanceMeters: targetDistance,
            scheduledDate: scheduledDate,
            timeZoneIdentifier: plan.configuration.timeZoneID
        )
    }

    private static func truncate(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Run") }
        return String(trimmed.prefix(SlorunWidgetSnapshot.maxTextLength))
    }
}

/// Coalesces widget snapshot writes and `WidgetCenter` timeline reload requests.
/// Isolates all file/container errors so widget failures never affect core app behavior.
@MainActor @Observable
final class WidgetSyncCoordinator {
    private struct SemanticSignature: Equatable {
        let weekStart: Date
        let weekEnd: Date
        let distanceUnit: SharedDistanceUnit
        let privacyMode: WidgetPrivacyMode
        let availability: SlorunWidgetSnapshot.DataAvailability
        let weeklyProgress: SlorunWidgetSnapshot.WeeklyProgressSnapshot
        let nextWorkout: SlorunWidgetSnapshot.NextWorkoutSnapshot?
        let latestActivity: SlorunWidgetSnapshot.LatestActivitySnapshot?

        init(from snapshot: SlorunWidgetSnapshot) {
            weekStart = snapshot.weekStart
            weekEnd = snapshot.weekEnd
            distanceUnit = snapshot.distanceUnit
            privacyMode = snapshot.privacyMode
            availability = snapshot.availability
            weeklyProgress = snapshot.weeklyProgress
            nextWorkout = snapshot.nextWorkout
            latestActivity = snapshot.latestActivity
        }
    }

    @ObservationIgnored private let snapshotStore: WidgetSnapshotStore
    @ObservationIgnored private let reloader: any WidgetTimelineReloading
    @ObservationIgnored private var lastSignature: SemanticSignature?
    private(set) var lastWriteSource: WidgetSnapshotReadResult.StorageSource?
    private(set) var lastSyncedAt: Date?
    private(set) var lastIssue: String?
    private(set) var reloadCount: Int = 0

    init(
        snapshotStore: WidgetSnapshotStore? = nil,
        reloader: (any WidgetTimelineReloading)? = nil
    ) {
        let isTestOrPreview = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"

        if let snapshotStore {
            self.snapshotStore = snapshotStore
        } else if isTestOrPreview {
            let isolatedDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("slorun-widget-isolated-\(UUID().uuidString)", isDirectory: true)
            self.snapshotStore = WidgetSnapshotStore(
                appGroupDirectoryProvider: { nil },
                fallbackDirectoryProvider: { isolatedDir }
            )
        } else {
            self.snapshotStore = .appDefault()
        }

        self.reloader = reloader ?? (isTestOrPreview ? InertWidgetReloader() : SystemWidgetReloader())
    }

    var isSharedContainerAvailable: Bool {
        snapshotStore.isSharedContainerAvailable
    }

    func sync(
        store: RunStore,
        preferences: RunPreferences,
        forceReload: Bool = false,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let snapshot = WidgetSnapshotGenerator.build(
            history: store.history,
            historyError: store.historyError,
            activePlan: store.training.active,
            validRunIDs: store.training.validRunIDs,
            structuredWorkouts: store.workoutLibrary.workouts,
            distanceUnit: preferences.distanceUnit,
            privacyMode: preferences.platform.widgetPrivacyMode,
            now: now,
            calendar: calendar
        )

        let signature = SemanticSignature(from: snapshot)
        guard forceReload || signature != lastSignature else {
            return
        }

        do {
            let source = try snapshotStore.write(snapshot)
            lastSignature = signature
            lastWriteSource = source
            lastSyncedAt = now
            lastIssue = nil
            reloader.reloadAllTimelines()
            reloadCount += 1
        } catch {
            lastIssue = String(localized: "Widget snapshot could not be updated.")
        }
    }
}

@MainActor
private final class InertWidgetReloader: WidgetTimelineReloading {
    func reloadAllTimelines() {}
}
