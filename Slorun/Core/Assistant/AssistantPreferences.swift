import Foundation

nonisolated enum VoiceFeedbackMetric: String, CaseIterable, Codable, Hashable, Sendable {
    case distance
    case activeDuration
    case averagePace
    case currentPace
    case goalProgress

    var title: String {
        switch self {
        case .distance: String(localized: "Distance")
        case .activeDuration: String(localized: "Active duration")
        case .averagePace: String(localized: "Average pace")
        case .currentPace: String(localized: "Current pace")
        case .goalProgress: String(localized: "Goal progress")
        }
    }
}

nonisolated enum DistanceAnnouncementInterval: String, CaseIterable, Codable, Hashable, Sendable {
    case off
    case halfKilometer
    case eachKilometer
    case eachMile
    case twoKilometers

    var meters: Double? {
        switch self {
        case .off: nil
        case .halfKilometer: 500
        case .eachKilometer: 1_000
        case .eachMile: 1_609.344
        case .twoKilometers: 2_000
        }
    }

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .halfKilometer: String(localized: "Every 0.5 km")
        case .eachKilometer: String(localized: "Every 1 km")
        case .eachMile: String(localized: "Every 1 mi")
        case .twoKilometers: String(localized: "Every 2 km")
        }
    }
}

nonisolated enum TimeAnnouncementInterval: String, CaseIterable, Codable, Hashable, Sendable {
    case off
    case fiveMinutes
    case tenMinutes
    case fifteenMinutes
    case thirtyMinutes

    var seconds: TimeInterval? {
        switch self {
        case .off: nil
        case .fiveMinutes: 300
        case .tenMinutes: 600
        case .fifteenMinutes: 900
        case .thirtyMinutes: 1_800
        }
    }

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .fiveMinutes: String(localized: "Every 5 minutes")
        case .tenMinutes: String(localized: "Every 10 minutes")
        case .fifteenMinutes: String(localized: "Every 15 minutes")
        case .thirtyMinutes: String(localized: "Every 30 minutes")
        }
    }
}

nonisolated enum SpeechRatePreset: String, CaseIterable, Codable, Hashable, Sendable {
    case slow
    case normal
    case fast

    var title: String {
        switch self {
        case .slow: String(localized: "Slower")
        case .normal: String(localized: "Normal")
        case .fast: String(localized: "Faster")
        }
    }

    /// Relative multiplier applied around AVSpeechUtteranceDefaultSpeechRate.
    var avSpeechRate: Float {
        switch self {
        case .slow: 0.44
        case .normal: 0.50
        case .fast: 0.56
        }
    }
}

/// Backward-compatible running assistant configuration. Voice feedback defaults to off (opt-in).
nonisolated struct AssistantPreferences: Codable, Equatable, Sendable {
    var voiceEnabled: Bool = false
    var hapticsEnabled: Bool = true
    var distanceInterval: DistanceAnnouncementInterval = .eachKilometer
    var timeInterval: TimeAnnouncementInterval = .off
    var includedMetrics: Set<VoiceFeedbackMetric> = [.distance, .activeDuration, .averagePace]
    var goalProgressAnnouncements: Bool = true
    var goalCompletionAnnouncements: Bool = true
    var pauseResumeAnnouncements: Bool = true
    var gpsStatusAnnouncements: Bool = true
    var speechLanguageCode: String? = nil
    var speechRate: SpeechRatePreset = .normal
    var speechVolume: Double = 1.0

    static let volumeRange: ClosedRange<Double> = 0.2...1.0

    var clampedVolume: Float {
        let value = speechVolume.isFinite ? speechVolume : 1.0
        return Float(min(Self.volumeRange.upperBound, max(Self.volumeRange.lowerBound, value)))
    }

    init(
        voiceEnabled: Bool = false,
        hapticsEnabled: Bool = true,
        distanceInterval: DistanceAnnouncementInterval = .eachKilometer,
        timeInterval: TimeAnnouncementInterval = .off,
        includedMetrics: Set<VoiceFeedbackMetric> = [.distance, .activeDuration, .averagePace],
        goalProgressAnnouncements: Bool = true,
        goalCompletionAnnouncements: Bool = true,
        pauseResumeAnnouncements: Bool = true,
        gpsStatusAnnouncements: Bool = true,
        speechLanguageCode: String? = nil,
        speechRate: SpeechRatePreset = .normal,
        speechVolume: Double = 1.0
    ) {
        self.voiceEnabled = voiceEnabled
        self.hapticsEnabled = hapticsEnabled
        self.distanceInterval = distanceInterval
        self.timeInterval = timeInterval
        self.includedMetrics = includedMetrics
        self.goalProgressAnnouncements = goalProgressAnnouncements
        self.goalCompletionAnnouncements = goalCompletionAnnouncements
        self.pauseResumeAnnouncements = pauseResumeAnnouncements
        self.gpsStatusAnnouncements = gpsStatusAnnouncements
        self.speechLanguageCode = speechLanguageCode
        self.speechRate = speechRate
        self.speechVolume = speechVolume
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        voiceEnabled = try container.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? false
        hapticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        distanceInterval = try container.decodeIfPresent(DistanceAnnouncementInterval.self, forKey: .distanceInterval) ?? .eachKilometer
        timeInterval = try container.decodeIfPresent(TimeAnnouncementInterval.self, forKey: .timeInterval) ?? .off
        includedMetrics = try container.decodeIfPresent(Set<VoiceFeedbackMetric>.self, forKey: .includedMetrics) ?? [.distance, .activeDuration, .averagePace]
        goalProgressAnnouncements = try container.decodeIfPresent(Bool.self, forKey: .goalProgressAnnouncements) ?? true
        goalCompletionAnnouncements = try container.decodeIfPresent(Bool.self, forKey: .goalCompletionAnnouncements) ?? true
        pauseResumeAnnouncements = try container.decodeIfPresent(Bool.self, forKey: .pauseResumeAnnouncements) ?? true
        gpsStatusAnnouncements = try container.decodeIfPresent(Bool.self, forKey: .gpsStatusAnnouncements) ?? true
        speechLanguageCode = try container.decodeIfPresent(String.self, forKey: .speechLanguageCode)
        speechRate = try container.decodeIfPresent(SpeechRatePreset.self, forKey: .speechRate) ?? .normal
        speechVolume = try container.decodeIfPresent(Double.self, forKey: .speechVolume) ?? 1.0
    }
}
