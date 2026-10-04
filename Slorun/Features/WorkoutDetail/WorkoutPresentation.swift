import SwiftUI

struct WorkoutPresentation: Identifiable {
    enum Status {
        case completed, today, upcoming, rest
        var title: LocalizedStringKey {
            switch self {
            case .completed: "Completed"
            case .today: "Today"
            case .upcoming: "Upcoming"
            case .rest: "Rest day"
            }
        }
        var symbol: String {
            switch self {
            case .completed: "checkmark.circle"
            case .today: "sun.max"
            case .upcoming: "clock"
            case .rest: "moon"
            }
        }
    }
    let id: Int
    let date: Date
    let title: LocalizedStringKey
    let durationMinutes: Int
    let status: Status
    let purpose: LocalizedStringKey
    let effort: LocalizedStringKey
    let steps: [LocalizedStringKey]
}
