import Foundation

struct DistanceSample: Identifiable {
    let date: Date
    let kilometers: Double
    var id: Date { date }
}

struct ProgressPeriodPresentation {
    let start: Date
    let end: Date
    let priorDistance: Double
    let comparison: String
    let runs: [RunSessionSnapshot]
    let distances: [DistanceSample]
    var totalDistance: Double { runs.reduce(0) { $0 + $1.distanceKilometers } }
    var change: Double { totalDistance - priorDistance }
}

enum ProgressPeriod: CaseIterable {
    case week, month
    var title: String { self == .week ? String(localized: "Week") : String(localized: "Month") }
}

enum ProgressDemoData {
    static let weeklyGoalKilometers = 20.0
    static func period(_ period: ProgressPeriod) -> ProgressPeriodPresentation {
        let start = PlanDemoData.date(period == .week ? 5 : 1)
        let runs = RunDemoData.recent.filter { $0.date >= start && $0.date <= PlanDemoData.today }
        let days = period == .week ? Array(5...7) : Array(1...7)
        let distances = days.map { day in
            let date = PlanDemoData.date(day)
            return DistanceSample(date: date, kilometers: runs.filter { $0.date == date }.reduce(0) { $0 + $1.distanceKilometers })
        }
        return .init(start: start, end: PlanDemoData.today,
                     priorDistance: period == .week ? 6 : 13,
                     comparison: period == .week ? String(localized: "Compared with the previous Monday–Wednesday.") : String(localized: "Compared with September 1–7."),
                     runs: runs, distances: distances)
    }
    // Historical demonstration records; not detected by an analytics engine.
    static let records: [(title: String, value: String)] = [
        (String(localized: "Fastest 1K"), "5:18"),
        (String(localized: "Fastest 5K"), "30:00"),
        (String(localized: "Longest Run"), "7 km")
    ]
}
