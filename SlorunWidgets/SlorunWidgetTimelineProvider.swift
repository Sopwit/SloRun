import Foundation
import WidgetKit

nonisolated struct SlorunWidgetEntry: TimelineEntry, Sendable {
    let date: Date
    let readResult: WidgetSnapshotReadResult
    let isPreviewPlaceholder: Bool

    var snapshot: SlorunWidgetSnapshot? {
        if case .available(let snap, _) = readResult {
            return snap
        }
        return nil
    }

    var distanceUnit: SharedDistanceUnit {
        snapshot?.distanceUnit ?? .kilometers
    }

    var isPrivateMode: Bool {
        snapshot?.privacyMode == .compactPrivate
    }

    static func placeholder(at now: Date = .now) -> Self {
        let cal = Calendar.current
        let week = cal.dateInterval(of: .weekOfYear, for: now)
            ?? DateInterval(start: cal.startOfDay(for: now), duration: 7 * 86_400)
        let placeholderSnap = SlorunWidgetSnapshot(
            schemaVersion: SlorunWidgetSnapshot.currentSchemaVersion,
            generatedAt: now,
            weekStart: week.start,
            weekEnd: week.end,
            distanceUnit: .kilometers,
            privacyMode: .standard,
            availability: .emptyHistory,
            weeklyProgress: .zero,
            nextWorkout: nil,
            latestActivity: nil
        )
        return Self(
            date: now,
            readResult: .available(snapshot: placeholderSnap, source: .appGroupContainer),
            isPreviewPlaceholder: true
        )
    }
}

/// Shared timeline provider reading minimal `SlorunWidgetSnapshot` files without opening SwiftData.
/// Schedules refreshes across both bounded intervals (`3 hours`) and the next local calendar midnight boundary
/// so weekly progress and scheduled workout relative day labels roll over accurately.
nonisolated struct SlorunSnapshotTimelineProvider: TimelineProvider {
    static let periodicRefreshIntervalSeconds: TimeInterval = 3 * 3_600

    private let store: WidgetSnapshotStore

    init(store: WidgetSnapshotStore = .widgetExtensionDefault()) {
        self.store = store
    }

    func placeholder(in context: Context) -> SlorunWidgetEntry {
        SlorunWidgetEntry.placeholder()
    }

    func getSnapshot(in context: Context, completion: @escaping (SlorunWidgetEntry) -> Void) {
        let now = Date.now
        let result = store.read()
        if context.isPreview, case .containerUnavailable = result {
            completion(SlorunWidgetEntry.placeholder(at: now))
            return
        }
        completion(SlorunWidgetEntry(date: now, readResult: result, isPreviewPlaceholder: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SlorunWidgetEntry>) -> Void) {
        let now = Date.now
        let calendar = Calendar.current
        let result = store.read()
        let currentEntry = SlorunWidgetEntry(date: now, readResult: result, isPreviewPlaceholder: false)

        let nextRefresh = WidgetTimelineRefreshPolicy.nextRefreshDate(after: now, calendar: calendar)

        // If the calendar day/week rolls over before `periodicRefreshIntervalSeconds`, also emit an entry at midnight
        // so `effectiveWeeklyProgress(at:)` and `isScheduledToday(at:)` transition right at the day boundary.
        var entries: [SlorunWidgetEntry] = [currentEntry]
        if let nextMidnight = WidgetTimelineRefreshPolicy.nextCalendarBoundary(after: now, calendar: calendar),
           nextMidnight <= now.addingTimeInterval(WidgetTimelineRefreshPolicy.periodicRefreshIntervalSeconds) {
            entries.append(SlorunWidgetEntry(date: nextMidnight, readResult: result, isPreviewPlaceholder: false))
        }

        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }
}
