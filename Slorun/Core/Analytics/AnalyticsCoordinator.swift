import Foundation
import Observation
import SwiftData

/// Selective background-safe payload load request for a single persisted run.
nonisolated struct AnalyticsDetailLoadRequest: Equatable, Sendable {
    let runID: UUID
    let needRouteAndSplits: Bool
    let needWorkoutResult: Bool
}

/// Complete computed analytics snapshot for a selected time range and revision.
nonisolated struct AnalyticsDashboardSnapshot: Equatable, Sendable {
    let revision: UInt64
    let interval: AnalyticsResolvedInterval
    let granularity: AnalyticsBucketGranularity
    let allSummaries: [AnalyticsRunSummary]
    let periodSummaries: [AnalyticsRunSummary]
    let coreMetrics: AnalyticsCoreMetrics
    let comparison: AnalyticsPeriodComparison
    let buckets: [AnalyticsTimeBucket]
    let personalRecords: PersonalRecordReport
    let periodGoals: GoalAnalyticsReport
    let allTimeGoals: GoalAnalyticsReport
    let periodStructuredWorkouts: StructuredWorkoutAnalyticsReport
    let allTimeStructuredWorkouts: StructuredWorkoutAnalyticsReport
    let adherence: TrainingAdherenceOverview
    let isLoadingDetails: Bool
}

/// Bounded in-memory analytics cache & off-MainActor calculation coordinator (Task 17).
///
/// Performance guarantees:
/// - Summary metrics, period comparisons, calendar cells, and chart buckets compute directly from in-memory `StoredRun` summary fields without touching `StoredRunContent` blobs.
/// - Detailed payloads (`workoutResultData`, `routeData`, `splitData`) are loaded off the MainActor ONLY for runs that actually qualify (`isStructuredWorkout` or `distanceMeters >= 1_000` for PR verification).
/// - Decoded run details are cached in a bounded LRU map (`maxDetailEntries = 128`) and immediately evicted whenever a run ID is deleted from `RunStore`.
/// - Dashboard snapshots are cached in a bounded map (`maxSnapshotEntries = 12`) keyed by `dataRevision`, time range, granularity, and calendar configuration, eliminating redundant recalculations on unrelated SwiftUI updates.
@MainActor @Observable
final class AnalyticsCoordinator {
    static let defaultMaxDetailCacheEntries = 128
    static let defaultMaxSnapshotCacheEntries = 12

    private struct SnapshotCacheKey: Hashable {
        let revision: UInt64
        let range: AnalyticsTimeRange
        let granularityOverride: AnalyticsBucketGranularity?
        let dayAnchor: Date
        let calendarIdentifier: Calendar.Identifier
        let timeZoneIdentifier: String
        let firstWeekday: Int
    }

    private(set) var currentSnapshot: AnalyticsDashboardSnapshot?
    private(set) var isRefreshingDetails = false

    @ObservationIgnored private let maxDetailEntries: Int
    @ObservationIgnored private let maxSnapshotEntries: Int
    @ObservationIgnored private var detailCache: [UUID: AnalyticsRunDetail] = [:]
    @ObservationIgnored private var detailAccessOrder: [UUID] = []
    @ObservationIgnored private var snapshotCache: [SnapshotCacheKey: AnalyticsDashboardSnapshot] = [:]
    @ObservationIgnored private var snapshotAccessOrder: [SnapshotCacheKey] = []
    @ObservationIgnored private var lastKnownRevision: UInt64? = nil
    @ObservationIgnored private var activeTask: Task<Void, Never>? = nil

    init(
        maxDetailEntries: Int = AnalyticsCoordinator.defaultMaxDetailCacheEntries,
        maxSnapshotEntries: Int = AnalyticsCoordinator.defaultMaxSnapshotCacheEntries
    ) {
        self.maxDetailEntries = max(8, maxDetailEntries)
        self.maxSnapshotEntries = max(2, maxSnapshotEntries)
    }

    var cachedDetailCount: Int { detailCache.count }
    var cachedSnapshotCount: Int { snapshotCache.count }

    func cachedDetail(for id: UUID) -> AnalyticsRunDetail? {
        detailCache[id]
    }

    func cancelPendingWork() {
        activeTask?.cancel()
        activeTask = nil
    }

    /// Synchronously returns or computes the lightweight summary-based dashboard snapshot (zero blob I/O),
    /// and schedules cancellable off-MainActor loading for any missing qualifying PR / workout payloads.
    func refresh(
        store: RunStore,
        range: AnalyticsTimeRange,
        granularityOverride: AnalyticsBucketGranularity? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let revision = store.dataRevision
        let validIDs = Set(store.history.compactMap { !$0.snapshot.isSample ? $0.id : nil })
        pruneInvalidatedCaches(revision: revision, validRunIDs: validIDs)

        let key = SnapshotCacheKey(
            revision: revision,
            range: range,
            granularityOverride: granularityOverride,
            dayAnchor: calendar.startOfDay(for: now),
            calendarIdentifier: calendar.identifier,
            timeZoneIdentifier: calendar.timeZone.identifier,
            firstWeekday: calendar.firstWeekday
        )

        if let cached = snapshotCache[key], !cached.isLoadingDetails {
            touchSnapshotKey(key)
            currentSnapshot = cached
            isRefreshingDetails = false
            return
        }

        let allSummaries = RunStatistics.summaries(from: store.history, plans: store.training.plans)
        let plans = store.training.plans
        let trainValidIDs = store.training.validRunIDs

        // Identify all qualifying runs whose detail payloads are not yet in `detailCache`.
        // Do not impose a candidate cap here so faster rolling-track records inside slower-average runs are never omitted.
        let missingRequests = Self.pendingDetailRequests(
            for: allSummaries,
            cached: detailCache,
            limit: nil
        )

        // Publish immediate responsive snapshot using already-cached details (never blocks MainActor on disk blobs).
        let immediateDetails = detailCache
        let immediateSnapshot = Self.buildSnapshot(
            revision: revision,
            allSummaries: allSummaries,
            details: immediateDetails,
            plans: plans,
            validRunIDs: trainValidIDs,
            range: range,
            granularityOverride: granularityOverride,
            now: now,
            calendar: calendar,
            isLoadingDetails: !missingRequests.isEmpty
        )
        currentSnapshot = immediateSnapshot

        if missingRequests.isEmpty {
            storeSnapshot(immediateSnapshot, for: key)
            isRefreshingDetails = false
            return
        }

        // Cancel any superseded background calculation before starting a new one.
        activeTask?.cancel()
        isRefreshingDetails = true
        let container = store.modelContainer

        activeTask = Task { [weak self] in
            let loadedDetails = await Task.detached(priority: .userInitiated) {
                Self.loadDetailsOffMainActor(container: container, requests: missingRequests)
            }.value

            guard !Task.isCancelled else { return }
            guard let self else { return }
            // Verify store hasn't mutated to a newer revision while decoding.
            guard store.dataRevision == revision else { return }

            // Evaluate snapshot against the full union of previously cached and newly loaded qualifying details
            // before bounded LRU eviction trims `detailCache`, ensuring large histories (> maxDetailEntries) never omit a PR contender.
            var evaluationDetails = self.detailCache
            for (id, detail) in loadedDetails {
                evaluationDetails[id] = detail
                self.insertDetail(detail, for: id)
            }

            let fullSnapshot = await Task.detached(priority: .userInitiated) {
                Self.buildSnapshot(
                    revision: revision,
                    allSummaries: allSummaries,
                    details: evaluationDetails,
                    plans: plans,
                    validRunIDs: trainValidIDs,
                    range: range,
                    granularityOverride: granularityOverride,
                    now: now,
                    calendar: calendar,
                    isLoadingDetails: false
                )
            }.value

            guard !Task.isCancelled, store.dataRevision == revision else { return }
            self.storeSnapshot(fullSnapshot, for: key)
            self.currentSnapshot = fullSnapshot
            self.isRefreshingDetails = false
        }
    }

    /// Loads or returns cached `AnalyticsRunDetail` for explicit 2-run comparison without unnecessary full-history work.
    func loadComparisonDetails(
        for ids: [UUID],
        container: ModelContainer,
        validRunIDs: Set<UUID>
    ) async -> [UUID: AnalyticsRunDetail] {
        var result: [UUID: AnalyticsRunDetail] = [:]
        var missing: [AnalyticsDetailLoadRequest] = []

        for id in ids where validRunIDs.contains(id) {
            if let existing = detailCache[id],
               (existing.splits != nil || existing.hasSplitIssue) {
                touchDetailKey(id)
                result[id] = existing
            } else {
                missing.append(AnalyticsDetailLoadRequest(
                    runID: id,
                    needRouteAndSplits: true,
                    needWorkoutResult: true
                ))
            }
        }

        if !missing.isEmpty {
            let loaded = await Task.detached(priority: .userInitiated) {
                Self.loadDetailsOffMainActor(container: container, requests: missing)
            }.value
            for (id, detail) in loaded {
                insertDetail(detail, for: id)
                result[id] = detail
            }
        }
        return result
    }

    // MARK: - Cache Bounding & Invalidation

    func pruneInvalidatedCaches(revision: UInt64, validRunIDs: Set<UUID>) {
        // Evict any deleted run IDs immediately so deleted activities can never contribute to PRs or analytics.
        let obsoleteIDs = detailCache.keys.filter { !validRunIDs.contains($0) }
        if !obsoleteIDs.isEmpty {
            for id in obsoleteIDs {
                detailCache.removeValue(forKey: id)
            }
            detailAccessOrder.removeAll { !validRunIDs.contains($0) }
        }

        if !obsoleteIDs.isEmpty || lastKnownRevision != revision {
            snapshotCache.removeAll()
            snapshotAccessOrder.removeAll()
            lastKnownRevision = revision
            if currentSnapshot?.revision != revision {
                cancelPendingWork()
                currentSnapshot = nil
                isRefreshingDetails = false
            }
        }
    }

    private func insertDetail(_ detail: AnalyticsRunDetail, for id: UUID) {
        detailCache[id] = detail
        touchDetailKey(id)
        while detailCache.count > maxDetailEntries, let oldest = detailAccessOrder.first {
            detailAccessOrder.removeFirst()
            detailCache.removeValue(forKey: oldest)
        }
    }

    private func touchDetailKey(_ id: UUID) {
        detailAccessOrder.removeAll { $0 == id }
        detailAccessOrder.append(id)
    }

    private func storeSnapshot(_ snapshot: AnalyticsDashboardSnapshot, for key: SnapshotCacheKey) {
        snapshotCache[key] = snapshot
        touchSnapshotKey(key)
        while snapshotCache.count > maxSnapshotEntries, let oldest = snapshotAccessOrder.first {
            snapshotAccessOrder.removeFirst()
            snapshotCache.removeValue(forKey: oldest)
        }
    }

    private func touchSnapshotKey(_ key: SnapshotCacheKey) {
        snapshotAccessOrder.removeAll { $0 == key }
        snapshotAccessOrder.append(key)
    }

    // MARK: - Selective Detail Eligibility & Off-MainActor Decoding

    /// Avoids decoding route/split blobs for non-qualifying short free runs (`< 1,000 m`) while ensuring
    /// every saved run capable of containing a timed distance effort (`>= 1,000 m` with positive active duration)
    /// or structured workout result is evaluated without arbitrary whole-run average-pace cutoffs.
    nonisolated static func pendingDetailRequests(
        for summaries: [AnalyticsRunSummary],
        cached: [UUID: AnalyticsRunDetail],
        limit: Int? = nil
    ) -> [AnalyticsDetailLoadRequest] {
        if let limit, limit <= 0 { return [] }
        let minimumTimedEffortMeters = 1_000.0

        var requests: [AnalyticsDetailLoadRequest] = []
        for run in summaries {
            let wantRoute = run.distanceMeters + 0.001 >= minimumTimedEffortMeters && run.activeSeconds > 0
            let wantWorkout = run.isStructuredWorkout
            guard wantRoute || wantWorkout else { continue }

            if let existing = cached[run.id] {
                let hasNeededRoute = !wantRoute || existing.route != nil || existing.hasRouteIssue
                let hasNeededWorkout = !wantWorkout || existing.workoutResult != nil || existing.hasWorkoutResultIssue
                if hasNeededRoute && hasNeededWorkout {
                    continue
                }
            }

            requests.append(AnalyticsDetailLoadRequest(
                runID: run.id,
                needRouteAndSplits: wantRoute,
                needWorkoutResult: wantWorkout
            ))
            if let limit, requests.count >= limit { break }
        }
        return requests
    }

    nonisolated static func loadDetailsOffMainActor(
        container: ModelContainer,
        requests: [AnalyticsDetailLoadRequest]
    ) -> [UUID: AnalyticsRunDetail] {
        guard !requests.isEmpty else { return [:] }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var loaded: [UUID: AnalyticsRunDetail] = [:]

        for req in requests {
            if Task.isCancelled { break }
            let targetID = req.runID
            var descriptor = FetchDescriptor<StoredRun>(predicate: #Predicate { $0.id == targetID })
            descriptor.fetchLimit = 1
            guard let row = try? context.fetch(descriptor).first else { continue }

            guard let content = row.content else {
                loaded[targetID] = AnalyticsRunDetail(
                    id: targetID,
                    route: nil,
                    splits: nil,
                    workoutResult: nil,
                    hasRouteIssue: req.needRouteAndSplits,
                    hasSplitIssue: req.needRouteAndSplits,
                    hasWorkoutResultIssue: req.needWorkoutResult && row.structuredWorkoutName != nil
                )
                continue
            }

            var route: [RunTrackPoint]? = nil
            var splits: [RunSplit]? = nil
            var routeIssue = false
            var splitIssue = false

            if req.needRouteAndSplits {
                do { route = try RunPayloadCodec.decodeRoute(content.routeData) }
                catch { routeIssue = true }
                do { splits = try RunPayloadCodec.decodeSplits(content.splitData) }
                catch { splitIssue = true }
            }

            var workoutResult: StructuredWorkoutResult? = nil
            var workoutIssue = false
            if req.needWorkoutResult || content.workoutResultData != nil {
                if let data = content.workoutResultData {
                    do { workoutResult = try RunPayloadCodec.decodeWorkoutResult(data) }
                    catch { workoutIssue = true }
                }
            }

            loaded[targetID] = AnalyticsRunDetail(
                id: targetID,
                route: route,
                splits: splits,
                workoutResult: workoutResult,
                hasRouteIssue: routeIssue,
                hasSplitIssue: splitIssue,
                hasWorkoutResultIssue: workoutIssue
            )
        }
        return loaded
    }

    nonisolated static func buildSnapshot(
        revision: UInt64,
        allSummaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail],
        plans: [TrainingPlan],
        validRunIDs: Set<UUID>,
        range: AnalyticsTimeRange,
        granularityOverride: AnalyticsBucketGranularity?,
        now: Date,
        calendar: Calendar,
        isLoadingDetails: Bool
    ) -> AnalyticsDashboardSnapshot {
        let interval = RunStatistics.resolveInterval(
            for: range,
            summaries: allSummaries,
            now: now,
            calendar: calendar
        )
        let allowed = interval.availableGranularities
        let granularity: AnalyticsBucketGranularity
        if let override = granularityOverride, allowed.contains(override) {
            granularity = override
        } else {
            granularity = interval.defaultGranularity
        }

        let periodSummaries = RunStatistics.runs(in: interval, from: allSummaries, now: now)
        let coreMetrics = RunStatistics.coreMetrics(for: periodSummaries, details: details, calendar: calendar)
        let comparison = RunStatistics.comparePeriod(for: interval, allSummaries: allSummaries, now: now, calendar: calendar)
        let buckets = RunStatistics.buckets(
            for: allSummaries,
            in: interval,
            granularity: granularity,
            now: now,
            calendar: calendar
        )
        let eligibleAllTime = allSummaries.filter { $0.startedAt <= now }
        let personalRecords = RunStatistics.personalRecords(summaries: eligibleAllTime, details: details)
        let periodGoals = RunStatistics.goalAnalytics(summaries: periodSummaries)
        let allTimeGoals = RunStatistics.goalAnalytics(summaries: eligibleAllTime)
        let periodWorkouts = RunStatistics.structuredWorkoutAnalytics(summaries: periodSummaries, details: details)
        let allTimeWorkouts = RunStatistics.structuredWorkoutAnalytics(summaries: eligibleAllTime, details: details)
        let adherence = RunStatistics.trainingAdherence(
            plans: plans,
            summaries: eligibleAllTime,
            details: details,
            validRunIDs: validRunIDs,
            now: now
        )

        return AnalyticsDashboardSnapshot(
            revision: revision,
            interval: interval,
            granularity: granularity,
            allSummaries: allSummaries,
            periodSummaries: periodSummaries,
            coreMetrics: coreMetrics,
            comparison: comparison,
            buckets: buckets,
            personalRecords: personalRecords,
            periodGoals: periodGoals,
            allTimeGoals: allTimeGoals,
            periodStructuredWorkouts: periodWorkouts,
            allTimeStructuredWorkouts: allTimeWorkouts,
            adherence: adherence,
            isLoadingDetails: isLoadingDetails
        )
    }
}
