import Foundation

/// Minimal shared distance unit representation for WidgetKit and ActivityKit surfaces.
nonisolated enum SharedDistanceUnit: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case kilometers
    case miles

    var symbol: String {
        self == .kilometers ? "km" : "mi"
    }

    var paceSymbol: String {
        self == .kilometers ? "/km" : "/mi"
    }

    var fullPaceSymbol: String {
        self == .kilometers ? "min/km" : "min/mi"
    }

    var metersPerUnit: Double {
        self == .kilometers ? 1_000.0 : 1_609.344
    }
}

/// Controls detail redaction on Home Screen and Lock Screen widgets.
nonisolated enum WidgetPrivacyMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    /// Displays concise workout titles, distances, durations, and paces.
    case standard
    /// Redacts specific workout names, plan titles, and pace details on widgets and Lock Screen surfaces.
    case compactPrivate

    var title: String {
        switch self {
        case .standard:
            String(localized: "Standard summaries")
        case .compactPrivate:
            String(localized: "Hide workout names & pace")
        }
    }
}

/// Deterministic formatting helpers shared between the main app, Live Activities, and WidgetKit views.
nonisolated enum SharedMetricFormatter {
    static func distanceValue(meters: Double, unit: SharedDistanceUnit, locale: Locale = .current) -> String {
        guard meters.isFinite, meters >= 0 else { return "—" }
        let converted = meters / unit.metersPerUnit
        let style = FloatingPointFormatStyle<Double>.number.locale(locale).precision(.fractionLength(2))
        return converted.formatted(style)
    }

    static func compactDistanceValue(meters: Double, unit: SharedDistanceUnit, locale: Locale = .current) -> String {
        guard meters.isFinite, meters >= 0 else { return "—" }
        let converted = meters / unit.metersPerUnit
        let precision = converted >= 100 ? 0 : 1
        let style = FloatingPointFormatStyle<Double>.number.locale(locale).precision(.fractionLength(precision))
        return converted.formatted(style)
    }

    static func distance(meters: Double, unit: SharedDistanceUnit, locale: Locale = .current) -> String {
        let number = distanceValue(meters: meters, unit: unit, locale: locale)
        guard number != "—" else { return "—" }
        return "\(number) \(unit.symbol)"
    }

    static func compactDistance(meters: Double, unit: SharedDistanceUnit, locale: Locale = .current) -> String {
        let number = compactDistanceValue(meters: meters, unit: unit, locale: locale)
        guard number != "—" else { return "—" }
        return "\(number) \(unit.symbol)"
    }

    static func pace(secondsPerKilometer: Double?, unit: SharedDistanceUnit) -> String {
        guard let secondsPerKilometer,
              secondsPerKilometer.isFinite,
              secondsPerKilometer > 0 else {
            return "—"
        }
        let converted = secondsPerKilometer * unit.metersPerUnit / 1_000.0
        guard converted.isFinite, converted > 0, converted < Double(Int.max / 4) else {
            return "—"
        }
        let rounded = Int(converted.rounded())
        return "\(rounded / 60):\(String(format: "%02d", rounded % 60))"
    }

    static func paceWithUnit(secondsPerKilometer: Double?, unit: SharedDistanceUnit) -> String {
        let value = pace(secondsPerKilometer: secondsPerKilometer, unit: unit)
        guard value != "—" else { return "—" }
        return "\(value) \(unit.paceSymbol)"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let clamped = Int(min(seconds.rounded(.down), Double(Int.max / 4)))
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        let remainder = clamped % 60
        if hours > 0 {
            return "\(hours):\(String(format: "%02d:%02d", minutes, remainder))"
        }
        return "\(minutes):\(String(format: "%02d", remainder))"
    }
}
