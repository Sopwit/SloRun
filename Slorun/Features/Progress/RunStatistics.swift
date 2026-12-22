import Foundation

struct DistanceSample: Identifiable, Equatable {
    let date: Date
    let kilometers: Double
    var id: Date { date }
}

enum ProgressPeriod: CaseIterable {
    case week, month
    var title: String { self == .week ? String(localized: "Week") : String(localized: "Month") }
}

struct RunPeriodSummary {
    let start: Date
    let end: Date
    let runs: [RunHistoryEntry]
    let distances: [DistanceSample]
    let comparisonDistance: Double?
    var totalDistance: Double { runs.reduce(0) { $0 + $1.snapshot.distanceKilometers } }
}

/// Calendar-aware summary calculations. Never reads stored route/split payloads.
enum RunStatistics {
    static func period(_ period: ProgressPeriod, history: [RunHistoryEntry], now: Date = .now,
                       calendar: Calendar = .current) -> RunPeriodSummary {
        let component: Calendar.Component = period == .week ? .weekOfYear : .month
        guard let interval = calendar.dateInterval(of: component, for: now) else {
            return RunPeriodSummary(start: now, end: now, runs: [], distances: [], comparisonDistance: nil)
        }
        let real = history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil && $0.snapshot.date <= now }
        let runs = real.filter { $0.snapshot.date >= interval.start && $0.snapshot.date < interval.end }
        let buckets = Dictionary(grouping: runs, by: { calendar.startOfDay(for: $0.snapshot.date) })
            .mapValues { $0.reduce(0) { $0 + $1.snapshot.distanceKilometers } }
        var distances: [DistanceSample] = []
        var day = interval.start
        let today = calendar.startOfDay(for: now)
        while day <= today, day < interval.end {
            distances.append(DistanceSample(date: day, kilometers: buckets[day] ?? 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        var comparison: Double?
        let offset = period == .week ? -7 : -1
        let offsetComponent: Calendar.Component = period == .week ? .day : .month
        if let previousDate = calendar.date(byAdding: offsetComponent, value: offset, to: interval.start),
           let prior = calendar.dateInterval(of: component, for: previousDate),
           let earliest = real.map(\.snapshot.date).min(), earliest <= prior.start {
            let elapsedDays = calendar.dateComponents([.day], from: interval.start, to: today).day ?? 0
            if let matchedDay = calendar.date(byAdding: .day, value: elapsedDays, to: prior.start) {
                let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: now)
                let matchedNow = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                              second: time.second ?? 0, of: matchedDay) ?? matchedDay
                let cutoff = min(prior.end, matchedNow)
                let priorRuns = real.filter { $0.snapshot.date >= prior.start && $0.snapshot.date < cutoff }
                if !priorRuns.isEmpty, !runs.isEmpty {
                    comparison = priorRuns.reduce(0) { $0 + $1.snapshot.distanceKilometers }
                }
            }
        }
        return RunPeriodSummary(start: interval.start, end: now, runs: runs, distances: distances, comparisonDistance: comparison)
    }

    static func preparationEstimate(targetMeters: Double, history: [RunHistoryEntry], now: Date) -> TimeInterval? {
        guard targetMeters.isFinite, targetMeters >= 1000 else { return nil }
        let paces = history.prefix(30).lazy.compactMap { entry -> Double? in
            let snapshot = entry.snapshot
            guard !snapshot.isSample, snapshot.storedID != nil, let run = snapshot.recordedRun,
                  (0...60 * 86_400).contains(now.timeIntervalSince(run.startedAt)),
                  (max(1000, targetMeters * 0.67)...(targetMeters * 1.5)).contains(run.metrics.distanceMeters),
                  let pace = run.metrics.averagePaceSecondsPerKilometer,
                  RunGoalEstimate.validPace.contains(pace) else { return nil }
            return pace
        }.prefix(3).sorted()
        guard paces.count == 3 else { return nil }
        return RunGoalEstimate(seconds: paces[1] * targetMeters / 1000, from: now)?.remainingSeconds
    }

    static func longestRun(_ history: [RunHistoryEntry]) -> Double? {
        history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil }
            .map(\.snapshot.distanceKilometers).filter { $0 > 0 }.max()
    }
    static func fastestKilometer(_ history: [RunHistoryEntry]) -> Double? {
        history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil }
            .compactMap(\.fastestKilometerSeconds).filter { $0 > 0 }.min()
    }
}
