import Foundation

/// Presentation data for the prototype, not a recorded activity or domain entity.
struct RunSessionSnapshot {
    struct Split: Identifiable {
        let id: Int
        let distanceKilometers: Double
        let durationSeconds: Int
    }

    let date: Date
    let distanceKilometers: Double
    let currentPaceSecondsPerKilometer: Int
    let elapsedSeconds: Int
    let heartRate: Int?
    let splits: [Split]

    var distance: String { distanceKilometers.formatted(.number.precision(.fractionLength(2))) }
    var currentPace: String { Self.clock(currentPaceSecondsPerKilometer) }
    var averagePace: String {
        guard distanceKilometers > 0 else { return "—" }
        return Self.clock(Int((Double(elapsedSeconds) / distanceKilometers).rounded()))
    }
    var elapsedTime: String { Self.clock(elapsedSeconds) }

    static func clock(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainder = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }
}
