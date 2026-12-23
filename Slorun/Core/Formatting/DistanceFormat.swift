import Foundation

nonisolated enum DistanceUnit: String, CaseIterable, Codable, Sendable {
    case kilometers, miles
    var title: String { self == .kilometers ? String(localized: "Kilometers") : String(localized: "Miles") }
    var symbol: String { self == .kilometers ? "km" : "mi" }
    var paceSymbol: String { self == .kilometers ? "min/km" : "min/mi" }
    var meters: Double { self == .kilometers ? 1000 : 1609.344 }
    var paceDescription: String { self == .kilometers ? String(localized: "minutes per kilometer") : String(localized: "minutes per mile") }
    var sharedUnit: SharedDistanceUnit { self == .kilometers ? .kilometers : .miles }
}
/// Presentation only. Domain distances, goals and kilometer boundaries are never converted in storage.
nonisolated struct DistanceFormat: Equatable, Sendable {
    var unit: DistanceUnit = .kilometers
    var locale: Locale = .current
    func value(meters: Double) -> Double { meters / unit.meters }
    func number(meters: Double, signed: Bool = false) -> String {
        guard meters.isFinite else { return "—" }
        let style = FloatingPointFormatStyle<Double>.number.locale(locale).precision(.fractionLength(2))
        return value(meters: meters).formatted(signed ? style.sign(strategy: .always()) : style)
    }
    func distance(meters: Double) -> String { "\(number(meters: meters)) \(unit.symbol)" }
    func pace(secondsPerKilometer: Double?) -> String {
        guard let seconds = secondsPerKilometer, seconds.isFinite, seconds > 0 else { return "—" }
        let converted = seconds * unit.meters / 1000
        guard converted.isFinite, converted < Double(Int.max / 2) else { return "—" }
        let rounded = Int(converted.rounded())
        return "\(rounded / 60):\(String(format: "%02d", rounded % 60))"
    }
    func goalTitle(_ goal: RunGoal) -> String {
        switch goal {
        case .open: String(localized: "Open run")
        case .distance(let meters): String(localized: "Distance goal · \(distance(meters: meters))")
        case .duration(let seconds): String(localized: "Duration goal · \((seconds / 60).formatted()) min")
        }
    }
    func goalDetail(_ progress: RunGoalProgress) -> String {
        if progress.goal.kind == "distance" {
            return String(localized: "\(number(meters: progress.actual)) of \(distance(meters: progress.target))")
        }
        return String(localized: "\(Self.clock(progress.actual)) of \(Self.clock(progress.target)) active time")
    }
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let value = Int(min(seconds, Double(Int.max / 2)))
        let hours = value / 3600, minutes = value % 3600 / 60, remainder = value % 60
        return hours > 0 ? "\(hours):\(String(format: "%02d:%02d", minutes, remainder))" : "\(minutes):\(String(format: "%02d", remainder))"
    }
}
