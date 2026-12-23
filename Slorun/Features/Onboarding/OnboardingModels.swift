import Foundation
import SwiftUI

/// User-selected application appearance override.
/// Widgets and system Lock Screen / Dynamic Island surfaces continue following iOS system appearance.
nonisolated enum AppAppearancePreference: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: String(localized: "Follow System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Inspects supported app localizations and exposes native iOS per-app language metadata.
nonisolated enum AppLanguageSupport {
    struct LanguageDescriptor: Identifiable, Equatable, Sendable {
        let code: String
        let nativeName: String
        let localizedName: String
        var id: String { code }
    }

    static let supportedCodes: [String] = ["en", "tr"]

    static var supportedLanguages: [LanguageDescriptor] {
        [
            LanguageDescriptor(
                code: "en",
                nativeName: "English",
                localizedName: Locale.current.localizedString(forLanguageCode: "en") ?? "English"
            ),
            LanguageDescriptor(
                code: "tr",
                nativeName: "Türkçe",
                localizedName: Locale.current.localizedString(forLanguageCode: "tr") ?? "Türkçe"
            )
        ]
    }

    static func activeLanguageCode(bundle: Bundle = .main) -> String {
        let preferred = bundle.preferredLocalizations.first ?? Locale.current.language.languageCode?.identifier ?? "en"
        let normalized = preferred.lowercased()
        if normalized.hasPrefix("tr") { return "tr" }
        return "en"
    }

    static func activeLanguageDisplayName(bundle: Bundle = .main) -> String {
        let code = activeLanguageCode(bundle: bundle)
        switch code {
        case "tr": return "Türkçe"
        default: return "English"
        }
    }
}

/// Backward-compatible persisted onboarding state.
nonisolated struct OnboardingRecord: Codable, Equatable, Hashable, Sendable {
    enum Outcome: String, Codable, Equatable, Hashable, Sendable {
        case notCompleted
        case completed
        case skipped
        case upgradedExistingInstallation
    }

    static let totalStepCount = 3

    var version: Int = 1
    var outcome: Outcome = .notCompleted
    var lastStepIndex: Int = 0
    var updatedAt: Date? = nil

    var isFinished: Bool {
        outcome != .notCompleted
    }

    var clampedStepIndex: Int {
        min(Self.totalStepCount - 1, max(0, lastStepIndex))
    }

    init(
        version: Int = 1,
        outcome: Outcome = .notCompleted,
        lastStepIndex: Int = 0,
        updatedAt: Date? = nil
    ) {
        self.version = version
        self.outcome = outcome
        self.lastStepIndex = min(Self.totalStepCount - 1, max(0, lastStepIndex))
        self.updatedAt = updatedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard decodedVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "Unsupported OnboardingRecord version"
            )
        }
        version = 1
        outcome = try container.decodeIfPresent(Outcome.self, forKey: .outcome) ?? .notCompleted
        let step = try container.decodeIfPresent(Int.self, forKey: .lastStepIndex) ?? 0
        lastStepIndex = min(Self.totalStepCount - 1, max(0, step))
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

/// Pure policy evaluating whether first-run onboarding should be presented, deferred, or auto-satisfied for upgraded users.
nonisolated enum OnboardingPresentationPolicy {
    enum Decision: Equatable, Sendable {
        /// Onboarding was already completed, skipped, or auto-satisfied earlier.
        case alreadyCompleted
        /// Established user detected (saved runs, plans, custom workouts, profile, recovery checkpoint, or existing preferences):
        /// mark upgraded state automatically without presenting onboarding or resetting preferences.
        case autoSatisfyExistingInstallation
        /// Active recording session or interrupted-run checkpoint safeguard takes priority; do not cover or bypass it.
        case deferredForSafeguard
        /// Genuine fresh installation ready to present onboarding at `resumeStep`.
        case presentFirstRun(resumeStep: Int)
    }

    static func evaluate(
        onboarding: OnboardingRecord,
        hadPreExistingPreferences: Bool,
        hasSavedRunsOrIssues: Bool,
        hasTrainingPlansOrCustomWorkouts: Bool,
        hasLocalProfileOrIssue: Bool,
        hasRecoveryCheckpointOrIssue: Bool,
        isSessionInFlight: Bool
    ) -> Decision {
        if onboarding.isFinished {
            return .alreadyCompleted
        }

        // Never bypass an active recording session or interrupted-run checkpoint review.
        // If a recovery checkpoint exists on disk, this is also an established installation.
        if isSessionInFlight {
            return .deferredForSafeguard
        }

        let isEstablishedUser = hadPreExistingPreferences
            || hasSavedRunsOrIssues
            || hasTrainingPlansOrCustomWorkouts
            || hasLocalProfileOrIssue
            || hasRecoveryCheckpointOrIssue

        if isEstablishedUser {
            return .autoSatisfyExistingInstallation
        }

        return .presentFirstRun(resumeStep: onboarding.clampedStepIndex)
    }
}
