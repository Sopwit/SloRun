import Foundation
import SwiftUI

struct TrainingWeekPresentation {
    let goal: String
    let start: Date
    let end: Date
    let target: Date
    let workouts: [WorkoutPresentation]
    var plannedMinutes: Int { workouts.reduce(0) { $0 + $1.durationMinutes } }
    var today: WorkoutPresentation? { workouts.first { $0.status == .today } }
}

enum PlanDemoData {
    // Dates are fixed at midday UTC to avoid changing the sample day in normal locales.
    static func date(_ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: 12))!
    }
    static let today = date(7)
    static let week = TrainingWeekPresentation(
        goal: String(localized: "5K improvement"), start: date(5), end: date(11), target: date(31),
        workouts: [
            .init(id: 1, date: date(5), title: "Easy Run", durationMinutes: 30, status: .completed,
                  purpose: "A relaxed session to build consistency.", effort: "Easy, conversational effort",
                  steps: ["5 min easy warm-up", "20 min relaxed running", "5 min cool-down"]),
            .init(id: 2, date: date(6), title: "Rest", durationMinutes: 0, status: .rest,
                  purpose: "A day without a planned run.", effort: "Rest", steps: []),
            .init(id: 3, date: date(7), title: "Intervals", durationMinutes: 38, status: .today,
                  purpose: "A sample session alternating faster running and recovery.", effort: "Faster but controlled",
                  steps: ["10 min easy warm-up", "4 × 3 min faster effort", "2 min easy recovery between repetitions", "10 min easy cool-down"]),
            .init(id: 4, date: date(8), title: "Recovery Run", durationMinutes: 20, status: .upcoming,
                  purpose: "Keep the session comfortable and unhurried.", effort: "Very easy effort", steps: ["20 min comfortable running"]),
            .init(id: 5, date: date(9), title: "Rest", durationMinutes: 0, status: .rest,
                  purpose: "A day without a planned run.", effort: "Rest", steps: []),
            .init(id: 6, date: date(10), title: "Long Run", durationMinutes: 45, status: .upcoming,
                  purpose: "A longer sample session at a comfortable effort.", effort: "Easy effort", steps: ["5 min warm-up", "35 min easy running", "5 min cool-down"]),
            .init(id: 7, date: date(11), title: "Optional Recovery", durationMinutes: 15, status: .upcoming,
                  purpose: "An optional short session; a rest day is also fine.", effort: "Very easy effort", steps: ["15 min relaxed running, or rest"])
        ]
    )
}
