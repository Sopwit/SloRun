import Foundation

// MARK: - Personal Record Domain Models (Task 6)

nonisolated enum PersonalRecordKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case fastest1K
    case fastest1Mile
    case best5K
    case best10K
    case bestHalfMarathon
    case bestMarathon
    case longestDistance
    case longestDuration
    case highestElevationGain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fastest1K: String(localized: "Fastest 1 km")
        case .fastest1Mile: String(localized: "Fastest 1 mile")
        case .best5K: String(localized: "Best 5K Effort")
        case .best10K: String(localized: "Best 10K Effort")
        case .bestHalfMarathon: String(localized: "Half Marathon")
        case .bestMarathon: String(localized: "Marathon")
        case .longestDistance: String(localized: "Longest Run")
        case .longestDuration: String(localized: "Longest Active Duration")
        case .highestElevationGain: String(localized: "Highest Elevation Gain")
        }
    }

    var targetDistanceMeters: Double? {
        switch self {
        case .fastest1K: 1_000.0
        case .fastest1Mile: 1_609.344
        case .best5K: 5_000.0
        case .best10K: 10_000.0
        case .bestHalfMarathon: 21_097.5
        case .bestMarathon: 42_195.0
        case .longestDistance, .longestDuration, .highestElevationGain: nil
        }
    }

    var isTimeEffort: Bool { targetDistanceMeters != nil }
}

nonisolated enum PersonalRecordBasis: String, Codable, Equatable, Hashable, Sendable {
    case wholeActivity
    case completeSplit
    case rollingTrackEffort
    case approximate
    case unsupported

    var title: String {
        switch self {
        case .wholeActivity: String(localized: "Whole activity")
        case .completeSplit: String(localized: "Recorded 1 km split")
        case .rollingTrackEffort: String(localized: "Continuous GPS track")
        case .approximate: String(localized: "Approximate effort")
        case .unsupported: String(localized: "Unsupported resolution")
        }
    }

    var isVerifiedPersonalBest: Bool {
        switch self {
        case .wholeActivity, .completeSplit, .rollingTrackEffort: true
        case .approximate, .unsupported: false
        }
    }
}

/// Verified measured personal record tied to an existing persisted run.
nonisolated struct PersonalRecordEntry: Identifiable, Equatable, Sendable {
    let kind: PersonalRecordKind
    let runID: UUID
    let achievedAt: Date
    /// Seconds for timed distance efforts or `.longestDuration`; meters for `.longestDistance` and `.highestElevationGain`.
    let value: Double
    /// Actual measured distance covered for the effort (equals `targetDistanceMeters` for rolling/split efforts, or full run distance for whole-activity matches).
    let measuredDistanceMeters: Double?
    let basis: PersonalRecordBasis
    let quality: AnalyticsMeasurementQuality
    let explanation: String

    var id: PersonalRecordKind { kind }

    var derivedPaceSecondsPerKilometer: Double? {
        guard kind.isTimeEffort, let distance = kind.targetDistanceMeters, distance > 0, value > 0 else {
            return nil
        }
        let pace = value / (distance / 1_000)
        return pace.isFinite && pace > 0 ? pace : nil
    }
}

/// Explicitly labeled approximate effort surfaced ONLY when no verified personal record exists,
/// or as transparent context — NEVER labeled or counted as a verified Personal Best.
nonisolated struct PersonalRecordApproximateEffort: Equatable, Sendable {
    let kind: PersonalRecordKind
    let runID: UUID
    let achievedAt: Date
    let activeDurationSeconds: TimeInterval
    let limitationExplanation: String
}

nonisolated enum PersonalRecordAvailability: Equatable, Sendable {
    case verified(PersonalRecordEntry)
    case noQualifyingActivity(reason: String)
    case unsupportedResolution(reason: String, approximateAlternative: PersonalRecordApproximateEffort?)
}

nonisolated struct PersonalRecordEvaluation: Identifiable, Equatable, Sendable {
    let kind: PersonalRecordKind
    let availability: PersonalRecordAvailability

    var id: PersonalRecordKind { kind }

    var verifiedRecord: PersonalRecordEntry? {
        if case .verified(let entry) = availability { return entry }
        return nil
    }

    var approximateAlternative: PersonalRecordApproximateEffort? {
        if case .unsupportedResolution(_, let approx) = availability { return approx }
        return nil
    }
}

nonisolated struct PersonalRecordReport: Equatable, Sendable {
    let evaluations: [PersonalRecordEvaluation]

    var verifiedRecords: [PersonalRecordEntry] {
        evaluations.compactMap(\.verifiedRecord)
    }

    func evaluation(for kind: PersonalRecordKind) -> PersonalRecordEvaluation? {
        evaluations.first { $0.kind == kind }
    }

    func verifiedRecords(heldBy runID: UUID) -> [PersonalRecordEntry] {
        verifiedRecords.filter { $0.runID == runID }
    }
}

// MARK: - Centralized Personal Record Calculation Engine

nonisolated enum PersonalRecordEngine {
    /// Sanity bounds for valid human running efforts (1:30/km to 30:00/km).
    static let validEffortPaceRange: ClosedRange<Double> = 90...1_800
    private static let tieEpsilon: Double = 1e-6

    struct TrackCheckpoint: Equatable, Sendable {
        let distanceMeters: Double
        let activeSeconds: TimeInterval
        let wallTimestamp: Date
        let segment: Int
    }

    static func evaluateAll(
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail]
    ) -> PersonalRecordReport {
        let evaluations = PersonalRecordKind.allCases.map { kind in
            evaluate(kind: kind, summaries: summaries, details: details)
        }
        return PersonalRecordReport(evaluations: evaluations)
    }

    static func evaluate(
        kind: PersonalRecordKind,
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail]
    ) -> PersonalRecordEvaluation {
        switch kind {
        case .longestDistance:
            return evaluateLongestDistance(summaries: summaries)
        case .longestDuration:
            return evaluateLongestDuration(summaries: summaries)
        case .highestElevationGain:
            return evaluateHighestElevation(summaries: summaries)
        case .fastest1K, .fastest1Mile, .best5K, .best10K, .bestHalfMarathon, .bestMarathon:
            return evaluateDistanceEffort(kind: kind, summaries: summaries, details: details)
        }
    }

    // MARK: - Whole-Activity Magnitude Records

    private static func evaluateLongestDistance(summaries: [AnalyticsRunSummary]) -> PersonalRecordEvaluation {
        var best: PersonalRecordEntry?
        for run in summaries where run.distanceMeters.isFinite && run.distanceMeters > 0 {
            let candidate = PersonalRecordEntry(
                kind: .longestDistance,
                runID: run.id,
                achievedAt: run.startedAt,
                value: run.distanceMeters,
                measuredDistanceMeters: run.distanceMeters,
                basis: .wholeActivity,
                quality: .exact,
                explanation: String(localized: "Total accepted GPS distance recorded during a single saved run.")
            )
            if isBetterMagnitude(candidate, than: best) {
                best = candidate
            }
        }
        if let best {
            return PersonalRecordEvaluation(kind: .longestDistance, availability: .verified(best))
        }
        return PersonalRecordEvaluation(
            kind: .longestDistance,
            availability: .noQualifyingActivity(reason: String(localized: "Record a run with positive distance to establish your longest run."))
        )
    }

    private static func evaluateLongestDuration(summaries: [AnalyticsRunSummary]) -> PersonalRecordEvaluation {
        var best: PersonalRecordEntry?
        for run in summaries where run.activeSeconds.isFinite && run.activeSeconds > 0 {
            let candidate = PersonalRecordEntry(
                kind: .longestDuration,
                runID: run.id,
                achievedAt: run.startedAt,
                value: run.activeSeconds,
                measuredDistanceMeters: run.distanceMeters,
                basis: .wholeActivity,
                quality: .exact,
                explanation: String(localized: "Total monotonic active running duration (excluding paused intervals).")
            )
            if isBetterMagnitude(candidate, than: best) {
                best = candidate
            }
        }
        if let best {
            return PersonalRecordEvaluation(kind: .longestDuration, availability: .verified(best))
        }
        return PersonalRecordEvaluation(
            kind: .longestDuration,
            availability: .noQualifyingActivity(reason: String(localized: "Record a run to establish your longest active duration."))
        )
    }

    private static func evaluateHighestElevation(summaries: [AnalyticsRunSummary]) -> PersonalRecordEvaluation {
        var best: PersonalRecordEntry?
        var hasIncompleteCandidate = false

        for run in summaries {
            guard let gain = run.elevationGainMeters, gain.isFinite, gain > 0 else { continue }
            guard run.elevationIsComplete else {
                hasIncompleteCandidate = true
                continue
            }
            let candidate = PersonalRecordEntry(
                kind: .highestElevationGain,
                runID: run.id,
                achievedAt: run.startedAt,
                value: gain,
                measuredDistanceMeters: run.distanceMeters,
                basis: .wholeActivity,
                quality: .approximate,
                explanation: String(localized: "Complete-coverage GPS altitude estimate (3 m hysteresis threshold, ≤10 m vertical accuracy).")
            )
            if isBetterMagnitude(candidate, than: best) {
                best = candidate
            }
        }

        if let best {
            return PersonalRecordEvaluation(kind: .highestElevationGain, availability: .verified(best))
        }
        if hasIncompleteCandidate {
            return PersonalRecordEvaluation(
                kind: .highestElevationGain,
                availability: .unsupportedResolution(
                    reason: String(localized: "Saved runs contain only partial GPS elevation estimates with signal or accuracy gaps."),
                    approximateAlternative: nil
                )
            )
        }
        return PersonalRecordEvaluation(
            kind: .highestElevationGain,
            availability: .noQualifyingActivity(reason: String(localized: "Requires a saved run with complete, positive GPS elevation gain."))
        )
    }

    // MARK: - Distance-Time Effort Records

    private static func evaluateDistanceEffort(
        kind: PersonalRecordKind,
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail]
    ) -> PersonalRecordEvaluation {
        guard let targetMeters = kind.targetDistanceMeters else {
            return PersonalRecordEvaluation(
                kind: kind,
                availability: .noQualifyingActivity(reason: String(localized: "Not applicable."))
            )
        }

        var bestVerified: PersonalRecordEntry?
        var bestApproximate: PersonalRecordApproximateEffort?
        var reachedTargetCount = 0

        for run in summaries {
            // For 1K, a summary index may exist even if total distance is slightly above 1,000m.
            let reachesTarget = run.distanceMeters + 0.001 >= targetMeters
                || (kind == .fastest1K && (run.fastestKilometerSeconds ?? 0) > 0)
            guard reachesTarget else { continue }
            reachedTargetCount += 1

            let detail = details[run.id]

            // 1. Attempt verified continuous rolling GPS track calculation when route payload is available and consistent.
            if let route = detail?.route, !route.isEmpty {
                let trackResult = rollingEffort(
                    targetMeters: targetMeters,
                    route: route,
                    expectedTotalMeters: run.distanceMeters
                )
                if let continuousSeconds = trackResult.verifiedContinuousSeconds,
                   isValidEffortPace(durationSeconds: continuousSeconds, distanceMeters: targetMeters) {
                    let entry = PersonalRecordEntry(
                        kind: kind,
                        runID: run.id,
                        achievedAt: run.startedAt,
                        value: continuousSeconds,
                        measuredDistanceMeters: targetMeters,
                        basis: .rollingTrackEffort,
                        quality: .approximate,
                        explanation: String(localized: "Fastest continuous unpaused \(formattedTargetLabel(kind)) GPS-derived window (interpolated across accepted GPS track points).")
                    )
                    if isBetterTime(entry, than: bestVerified) {
                        bestVerified = entry
                    }
                } else if let pausedActiveSeconds = trackResult.pausedOrMultiSegmentActiveSeconds,
                          isValidEffortPace(durationSeconds: pausedActiveSeconds, distanceMeters: targetMeters) {
                    let approx = PersonalRecordApproximateEffort(
                        kind: kind,
                        runID: run.id,
                        achievedAt: run.startedAt,
                        activeDurationSeconds: pausedActiveSeconds,
                        limitationExplanation: String(localized: "Active time across a multi-segment GPS track containing pauses or signal breaks; excluded from verified personal bests.")
                    )
                    if isBetterApproximate(approx, than: bestApproximate) {
                        bestApproximate = approx
                    }
                }
            }

            // 2. For Fastest 1K, check authoritative completed 1,000 m split records (summary index or decoded splits).
            if kind == .fastest1K {
                let splitSeconds = bestSingleKilometerSplit(summary: run, detail: detail)
                if let splitSeconds,
                   isValidEffortPace(durationSeconds: splitSeconds, distanceMeters: 1_000) {
                    let entry = PersonalRecordEntry(
                        kind: .fastest1K,
                        runID: run.id,
                        achievedAt: run.startedAt,
                        value: splitSeconds,
                        measuredDistanceMeters: 1_000,
                        basis: .completeSplit,
                        quality: .exact,
                        explanation: String(localized: "Fastest completed 1,000 m split recorded by the run engine.")
                    )
                    if isBetterTime(entry, than: bestVerified) {
                        bestVerified = entry
                    }
                }
            }

            // 3. Unscaled whole-activity exact-distance effort:
            // If an unpaused run covered `[targetMeters, targetMeters * 1.015]`, its total unscaled active duration
            // is a strict upper bound on covering `targetMeters` without extrapolating or scaling average pace.
            if run.distanceMeters >= targetMeters,
               run.distanceMeters <= targetMeters * 1.015,
               let paused = run.validPausedSeconds,
               paused <= 5.0,
               isValidEffortPace(durationSeconds: run.activeSeconds, distanceMeters: targetMeters) {
                let isExactTargetMatch = abs(run.distanceMeters - targetMeters) <= 1.0
                let entry = PersonalRecordEntry(
                    kind: kind,
                    runID: run.id,
                    achievedAt: run.startedAt,
                    value: run.activeSeconds,
                    measuredDistanceMeters: run.distanceMeters,
                    basis: .wholeActivity,
                    quality: isExactTargetMatch ? .exact : .approximate,
                    explanation: String(localized: "Unscaled whole-run duration over a continuous target-distance run.")
                )
                if isBetterTime(entry, than: bestVerified) {
                    bestVerified = entry
                }
            }

            // 4. Explicit approximate alternative (never promoted to verified PR) for 5K / 10K from contiguous 1,000 m splits
            // when continuous GPS track data is absent. Never scales average pace of longer runs.
            if let splits = detail?.splits {
                let requiredSplits: Int? = switch kind {
                case .best5K: 5
                case .best10K: 10
                default: nil
                }
                if let requiredSplits,
                   let contiguousSplitSeconds = fastestContiguousKilometerSplits(count: requiredSplits, in: splits),
                   isValidEffortPace(durationSeconds: contiguousSplitSeconds, distanceMeters: targetMeters) {
                    let approx = PersonalRecordApproximateEffort(
                        kind: kind,
                        runID: run.id,
                        achievedAt: run.startedAt,
                        activeDurationSeconds: contiguousSplitSeconds,
                        limitationExplanation: String(localized: "Sum of \(requiredSplits) contiguous 1 km active splits without continuous unpaused GPS track verification.")
                    )
                    if isBetterApproximate(approx, than: bestApproximate) {
                        bestApproximate = approx
                    }
                }
            }
        }

        if let bestVerified {
            return PersonalRecordEvaluation(kind: kind, availability: .verified(bestVerified))
        }

        if reachedTargetCount > 0 {
            return PersonalRecordEvaluation(
                kind: kind,
                availability: .unsupportedResolution(
                    reason: String(localized: "Saved runs reach \(formattedTargetLabel(kind)), but lack continuous unpaused GPS track resolution to verify an exact effort."),
                    approximateAlternative: bestApproximate
                )
            )
        }

        return PersonalRecordEvaluation(
            kind: kind,
            availability: .noQualifyingActivity(
                reason: String(localized: "Requires a saved run of at least \(formattedTargetLabel(kind)).")
            )
        )
    }

    // MARK: - Deterministic Rolling GPS Track Evaluation

    struct RollingTrackResult: Sendable {
        let verifiedContinuousSeconds: TimeInterval?
        let pausedOrMultiSegmentActiveSeconds: TimeInterval?
    }

    /// Reconstructs `RunTracker`'s exact anchored cumulative distance series from accepted `RunTrackPoint`s
    /// and finds the minimum duration to cover `targetMeters`.
    static func checkpoints(from route: [RunTrackPoint]) -> [TrackCheckpoint] {
        guard !route.isEmpty else { return [] }
        var result: [TrackCheckpoint] = []
        result.reserveCapacity(route.count)

        var cumulativeMeters: Double = 0
        var currentSegment: Int? = nil
        var distanceAnchor: LocationSample? = nil

        for point in route {
            guard point.activeSeconds.isFinite, point.activeSeconds >= 0 else { continue }
            // Monotonicity guard on activeSeconds
            if let last = result.last, point.activeSeconds < last.activeSeconds - 1e-6 {
                return []
            }
            if currentSegment != point.segment {
                currentSegment = point.segment
                distanceAnchor = point.sample
                result.append(TrackCheckpoint(
                    distanceMeters: cumulativeMeters,
                    activeSeconds: point.activeSeconds,
                    wallTimestamp: point.sample.timestamp,
                    segment: point.segment
                ))
                continue
            }

            guard let anchor = distanceAnchor else {
                distanceAnchor = point.sample
                result.append(TrackCheckpoint(
                    distanceMeters: cumulativeMeters,
                    activeSeconds: point.activeSeconds,
                    wallTimestamp: point.sample.timestamp,
                    segment: point.segment
                ))
                continue
            }

            let stepDistance = anchor.distance(to: point.sample)
            let noiseFloor = max(3.0, min(anchor.horizontalAccuracy, point.sample.horizontalAccuracy) * 0.5)
            if stepDistance.isFinite, stepDistance >= noiseFloor {
                cumulativeMeters += stepDistance
                distanceAnchor = point.sample
                result.append(TrackCheckpoint(
                    distanceMeters: cumulativeMeters,
                    activeSeconds: point.activeSeconds,
                    wallTimestamp: point.sample.timestamp,
                    segment: point.segment
                ))
            } else if result.isEmpty {
                result.append(TrackCheckpoint(
                    distanceMeters: cumulativeMeters,
                    activeSeconds: point.activeSeconds,
                    wallTimestamp: point.sample.timestamp,
                    segment: point.segment
                ))
            }
        }
        return result
    }

    static func rollingEffort(
        targetMeters: Double,
        route: [RunTrackPoint],
        expectedTotalMeters: Double
    ) -> RollingTrackResult {
        let series = checkpoints(from: route)
        guard series.count >= 2, let last = series.last, last.distanceMeters + 0.001 >= targetMeters else {
            return RollingTrackResult(verifiedContinuousSeconds: nil, pausedOrMultiSegmentActiveSeconds: nil)
        }

        // Verify reconstructed route matches authoritative RunTracker total within 2% or 15 m.
        let tolerance = max(15.0, expectedTotalMeters * 0.02)
        guard abs(last.distanceMeters - expectedTotalMeters) <= tolerance else {
            return RollingTrackResult(verifiedContinuousSeconds: nil, pausedOrMultiSegmentActiveSeconds: nil)
        }

        let maxBoundaryInterpolationStep = min(100.0, max(60.0, targetMeters * 0.015))
        let maxInternalStepJump = 200.0

        // Precompute cumulative count of oversized steps (> 200 m) to query any window [i, j] in O(1).
        var oversizedPrefix = Array(repeating: 0, count: series.count)
        for idx in 1..<series.count {
            let step = series[idx].distanceMeters - series[idx - 1].distanceMeters
            oversizedPrefix[idx] = oversizedPrefix[idx - 1] + (step > maxInternalStepJump ? 1 : 0)
        }

        var bestContinuous: TimeInterval?
        var bestMultiSegment: TimeInterval?
        var left = 0

        for right in 1..<series.count {
            let endDist = series[right].distanceMeters
            guard endDist >= targetMeters else { continue }
            let requiredStartDist = endDist - targetMeters

            while left + 1 < right && series[left + 1].distanceMeters <= requiredStartDist {
                left += 1
            }

            let c0 = series[left]
            let c1 = series[left + 1]
            let stepDist = c1.distanceMeters - c0.distanceMeters
            guard stepDist > 0 else { continue }

            // Ensure no huge missing GPS distance jump occurred inside this window.
            let hasOversizedJump = (oversizedPrefix[right] - oversizedPrefix[left]) > 0
            if hasOversizedJump || stepDist > maxBoundaryInterpolationStep {
                continue
            }

            let fraction = min(1.0, max(0.0, (requiredStartDist - c0.distanceMeters) / stepDist))
            let startActive = c0.activeSeconds + (c1.activeSeconds - c0.activeSeconds) * fraction
            let activeDuration = series[right].activeSeconds - startActive
            guard activeDuration.isFinite, activeDuration > 0 else { continue }

            let isSingleSegment = (c0.segment == series[right].segment) && (c1.segment == series[right].segment)
            let startWall = c0.wallTimestamp.addingTimeInterval(
                c1.wallTimestamp.timeIntervalSince(c0.wallTimestamp) * fraction
            )
            let wallDuration = series[right].wallTimestamp.timeIntervalSince(startWall)
            let hasNoPausedRest = isSingleSegment
                || (wallDuration.isFinite && wallDuration >= activeDuration - 1.0 && (wallDuration - activeDuration) <= 5.0)

            if hasNoPausedRest {
                if bestContinuous == nil || activeDuration < bestContinuous! {
                    bestContinuous = activeDuration
                }
            } else {
                if bestMultiSegment == nil || activeDuration < bestMultiSegment! {
                    bestMultiSegment = activeDuration
                }
            }
        }

        return RollingTrackResult(
            verifiedContinuousSeconds: bestContinuous,
            pausedOrMultiSegmentActiveSeconds: bestMultiSegment
        )
    }

    // MARK: - Split Helpers & Deterministic Tie-Breaking

    private static func bestSingleKilometerSplit(
        summary: AnalyticsRunSummary,
        detail: AnalyticsRunDetail?
    ) -> TimeInterval? {
        var candidates: [TimeInterval] = []
        if let fastest = summary.fastestKilometerSeconds, fastest.isFinite, fastest > 0 {
            candidates.append(fastest)
        }
        if let splits = detail?.splits {
            let validSplitMin = splits
                .filter { abs($0.distanceMeters - 1_000) < 0.001 && $0.durationSeconds.isFinite && $0.durationSeconds > 0 }
                .map(\.durationSeconds)
                .min()
            if let validSplitMin {
                candidates.append(validSplitMin)
            }
        }
        return candidates.min()
    }

    private static func fastestContiguousKilometerSplits(count: Int, in splits: [RunSplit]) -> TimeInterval? {
        guard count > 0, splits.count >= count else { return nil }
        let ordered = splits.sorted { $0.number < $1.number }
        var best: TimeInterval?

        for startIdx in 0...(ordered.count - count) {
            let slice = ordered[startIdx..<(startIdx + count)]
            // Require strictly consecutive split numbers (e.g. 1,2,3,4,5) and exact 1,000 m split lengths.
            var isContiguous = true
            var sum: TimeInterval = 0
            var expectedNumber = slice.first?.number ?? 0
            for split in slice {
                if split.number != expectedNumber
                    || abs(split.distanceMeters - 1_000) >= 0.001
                    || !split.durationSeconds.isFinite
                    || split.durationSeconds <= 0 {
                    isContiguous = false
                    break
                }
                sum += split.durationSeconds
                expectedNumber += 1
            }
            if isContiguous {
                if best == nil || sum < best! {
                    best = sum
                }
            }
        }
        return best
    }

    private static func isValidEffortPace(durationSeconds: TimeInterval, distanceMeters: Double) -> Bool {
        guard durationSeconds.isFinite, durationSeconds > 0, distanceMeters > 0 else { return false }
        let pace = durationSeconds / (distanceMeters / 1_000)
        return pace.isFinite && validEffortPaceRange.contains(pace)
    }

    /// Deterministic tie-breaking for fastest-time records:
    /// 1. Smaller duration wins (beyond `1e-6` s).
    /// 2. Earlier `achievedAt` date wins (original record holder retains tie).
    /// 3. Lexicographically smaller `runID.uuidString` wins.
    private static func isBetterTime(_ candidate: PersonalRecordEntry, than existing: PersonalRecordEntry?) -> Bool {
        guard let existing else { return true }
        if abs(candidate.value - existing.value) > tieEpsilon {
            return candidate.value < existing.value
        }
        // Prefer higher measurement quality / recorded split authority on exact numeric tie within the same run.
        if candidate.runID == existing.runID && candidate.basis != existing.basis {
            return basisPriority(candidate.basis) > basisPriority(existing.basis)
        }
        if candidate.achievedAt != existing.achievedAt {
            return candidate.achievedAt < existing.achievedAt
        }
        return candidate.runID.uuidString < existing.runID.uuidString
    }

    private static func basisPriority(_ basis: PersonalRecordBasis) -> Int {
        switch basis {
        case .completeSplit: 3
        case .wholeActivity: 2
        case .rollingTrackEffort: 1
        case .approximate, .unsupported: 0
        }
    }

    /// Deterministic tie-breaking for largest-magnitude records:
    /// 1. Larger value wins (beyond `1e-6`).
    /// 2. Earlier `achievedAt` date wins.
    /// 3. Lexicographically smaller `runID.uuidString` wins.
    private static func isBetterMagnitude(_ candidate: PersonalRecordEntry, than existing: PersonalRecordEntry?) -> Bool {
        guard let existing else { return true }
        if abs(candidate.value - existing.value) > tieEpsilon {
            return candidate.value > existing.value
        }
        if candidate.achievedAt != existing.achievedAt {
            return candidate.achievedAt < existing.achievedAt
        }
        return candidate.runID.uuidString < existing.runID.uuidString
    }

    private static func isBetterApproximate(
        _ candidate: PersonalRecordApproximateEffort,
        than existing: PersonalRecordApproximateEffort?
    ) -> Bool {
        guard let existing else { return true }
        if abs(candidate.activeDurationSeconds - existing.activeDurationSeconds) > tieEpsilon {
            return candidate.activeDurationSeconds < existing.activeDurationSeconds
        }
        if candidate.achievedAt != existing.achievedAt {
            return candidate.achievedAt < existing.achievedAt
        }
        return candidate.runID.uuidString < existing.runID.uuidString
    }

    private static func formattedTargetLabel(_ kind: PersonalRecordKind) -> String {
        switch kind {
        case .fastest1K: "1.00 km"
        case .fastest1Mile: "1 mile (1.61 km)"
        case .best5K: "5.00 km"
        case .best10K: "10.00 km"
        case .bestHalfMarathon: "21.10 km"
        case .bestMarathon: "42.20 km"
        default: kind.title
        }
    }
}
