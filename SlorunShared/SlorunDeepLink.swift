import Foundation

/// Validated Run Preparation configuration preset carried by safe deep links and App Intents.
/// Never starts GPS tracking automatically; always requires user confirmation and GPS readiness in Run Preparation.
nonisolated enum SlorunPreparationPreset: Equatable, Hashable, Sendable {
    case freeRun
    case distanceGoal(meters: Double)
    case durationGoal(seconds: TimeInterval)
    case nextScheduledWorkout
    case scheduledWorkout(planID: UUID, workoutID: UUID)

    /// Matches `RunGoalEditor` valid distance bounds (`0.5 km ... 100 km`).
    static let validDistanceMetersRange: ClosedRange<Double> = 500.0...100_000.0
    /// Matches `RunGoalEditor` valid duration bounds (`1 min ... 720 min`).
    static let validDurationSecondsRange: ClosedRange<TimeInterval> = 60.0...(720.0 * 60.0)

    var isValid: Bool {
        switch self {
        case .freeRun, .nextScheduledWorkout, .scheduledWorkout:
            return true
        case .distanceGoal(let meters):
            return meters.isFinite && Self.validDistanceMetersRange.contains(meters)
        case .durationGoal(let seconds):
            return seconds.isFinite && Self.validDurationSecondsRange.contains(seconds)
        }
    }
}

/// Centralized typed navigation routes for deep links, widgets, Live Activities, notifications, and App Intents.
nonisolated enum SlorunRoute: Equatable, Hashable, Sendable {
    static let scheme = "slorun"

    case home
    case runPreparation(preset: SlorunPreparationPreset?)
    case activeRun(sessionID: UUID?)
    case progress
    case trainingPlan(planID: UUID?)
    case recordedRun(runID: UUID)
    case scheduledWorkout(planID: UUID, workoutID: UUID)
    case structuredWorkout(workoutID: UUID)

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme

        switch self {
        case .home:
            components.host = "home"

        case .runPreparation(let preset):
            components.host = "run"
            components.path = "/prepare"
            if let preset {
                switch preset {
                case .freeRun:
                    components.queryItems = [URLQueryItem(name: "mode", value: "free")]
                case .distanceGoal(let meters):
                    components.queryItems = [
                        URLQueryItem(name: "mode", value: "distance"),
                        URLQueryItem(name: "meters", value: String(format: "%.2f", meters))
                    ]
                case .durationGoal(let seconds):
                    components.queryItems = [
                        URLQueryItem(name: "mode", value: "duration"),
                        URLQueryItem(name: "seconds", value: String(Int(seconds.rounded())))
                    ]
                case .nextScheduledWorkout:
                    components.queryItems = [URLQueryItem(name: "mode", value: "next-workout")]
                case .scheduledWorkout(let planID, let workoutID):
                    components.queryItems = [
                        URLQueryItem(name: "mode", value: "planned"),
                        URLQueryItem(name: "planID", value: planID.uuidString),
                        URLQueryItem(name: "workoutID", value: workoutID.uuidString)
                    ]
                }
            }

        case .activeRun(let sessionID):
            components.host = "run"
            components.path = "/active"
            if let sessionID {
                components.queryItems = [URLQueryItem(name: "sessionID", value: sessionID.uuidString)]
            }

        case .progress:
            components.host = "progress"

        case .trainingPlan(let planID):
            components.host = "plan"
            if let planID {
                components.path = "/\(planID.uuidString)"
            }

        case .recordedRun(let runID):
            components.host = "history"
            components.path = "/run/\(runID.uuidString)"

        case .scheduledWorkout(let planID, let workoutID):
            components.host = "plan"
            components.path = "/\(planID.uuidString)/workout/\(workoutID.uuidString)"

        case .structuredWorkout(let workoutID):
            components.host = "workout"
            components.path = "/\(workoutID.uuidString)"
        }

        return components.url ?? URL(string: "slorun://home")!
    }
}

nonisolated enum SlorunDeepLinkError: Error, Equatable, Sendable {
    case unsupportedScheme
    case missingHost
    case unsupportedRoute
    case forbiddenAction
    case invalidIdentifier
    case invalidParameter
}

/// Pure, strict URL parser and validator for incoming `slorun://` deep links.
/// Rejects unknown schemes, malformed UUIDs, out-of-range numeric targets, and any destructive or silent-start route.
nonisolated enum SlorunDeepLinkParser {
    private static let forbiddenSegments: Set<String> = [
        "start", "record", "finish", "stop", "discard", "delete", "archive", "skip", "export"
    ]

    static func parse(_ url: URL) -> Result<SlorunRoute, SlorunDeepLinkError> {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased() else {
            return .failure(.unsupportedScheme)
        }
        guard scheme == SlorunRoute.scheme else {
            return .failure(.unsupportedScheme)
        }
        guard let rawHost = components.host?.lowercased(), !rawHost.isEmpty else {
            return .failure(.missingHost)
        }
        if forbiddenSegments.contains(rawHost) {
            return .failure(.forbiddenAction)
        }

        let segments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        if segments.contains(where: { forbiddenSegments.contains($0.lowercased()) }) {
            return .failure(.forbiddenAction)
        }

        let queryMap = queryDictionary(from: components.queryItems)
        if queryMap == nil {
            return .failure(.invalidParameter)
        }
        let params = queryMap ?? [:]

        switch rawHost {
        case "home":
            guard segments.isEmpty, params.isEmpty else { return .failure(.unsupportedRoute) }
            return .success(.home)

        case "progress":
            guard segments.isEmpty, params.isEmpty else { return .failure(.unsupportedRoute) }
            return .success(.progress)

        case "run":
            return parseRunRoute(segments: segments, params: params)

        case "plan":
            return parsePlanRoute(segments: segments, params: params)

        case "history":
            return parseHistoryRoute(segments: segments, params: params)

        case "workout":
            guard segments.count == 1, params.isEmpty else { return .failure(.unsupportedRoute) }
            guard let id = UUID(uuidString: segments[0]) else { return .failure(.invalidIdentifier) }
            return .success(.structuredWorkout(workoutID: id))

        default:
            return .failure(.unsupportedRoute)
        }
    }

    private static func queryDictionary(from items: [URLQueryItem]?) -> [String: String]? {
        guard let items, !items.isEmpty else { return [:] }
        var dict: [String: String] = [:]
        for item in items {
            let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            // Reject duplicate query keys or missing values to prevent parameter smuggling.
            guard !key.isEmpty, dict[key] == nil, let value = item.value else {
                return nil
            }
            dict[key] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return dict
    }

    private static func parseRunRoute(
        segments: [String],
        params: [String: String]
    ) -> Result<SlorunRoute, SlorunDeepLinkError> {
        if segments.isEmpty {
            guard params.isEmpty else { return .failure(.unsupportedRoute) }
            return .success(.runPreparation(preset: nil))
        }
        guard segments.count == 1 else { return .failure(.unsupportedRoute) }

        switch segments[0].lowercased() {
        case "prepare":
            guard let mode = params["mode"]?.lowercased() else {
                guard params.isEmpty else { return .failure(.invalidParameter) }
                return .success(.runPreparation(preset: nil))
            }
            switch mode {
            case "free":
                guard params.count == 1 else { return .failure(.invalidParameter) }
                return .success(.runPreparation(preset: .freeRun))

            case "distance":
                guard params.count == 2,
                      let rawMeters = params["meters"],
                      let meters = Double(rawMeters) else {
                    return .failure(.invalidParameter)
                }
                let preset = SlorunPreparationPreset.distanceGoal(meters: meters)
                guard preset.isValid else { return .failure(.invalidParameter) }
                return .success(.runPreparation(preset: preset))

            case "duration":
                guard params.count == 2,
                      let rawSeconds = params["seconds"],
                      let seconds = Double(rawSeconds) else {
                    return .failure(.invalidParameter)
                }
                let preset = SlorunPreparationPreset.durationGoal(seconds: seconds)
                guard preset.isValid else { return .failure(.invalidParameter) }
                return .success(.runPreparation(preset: preset))

            case "next-workout":
                guard params.count == 1 else { return .failure(.invalidParameter) }
                return .success(.runPreparation(preset: .nextScheduledWorkout))

            case "planned":
                guard params.count == 3,
                      let rawPlanID = params["planID"],
                      let rawWorkoutID = params["workoutID"] else {
                    return .failure(.invalidParameter)
                }
                guard let planID = UUID(uuidString: rawPlanID),
                      let workoutID = UUID(uuidString: rawWorkoutID) else {
                    return .failure(.invalidIdentifier)
                }
                return .success(.runPreparation(preset: .scheduledWorkout(planID: planID, workoutID: workoutID)))

            default:
                return .failure(.invalidParameter)
            }

        case "active":
            if params.isEmpty {
                return .success(.activeRun(sessionID: nil))
            }
            guard params.count == 1, let rawSession = params["sessionID"] else {
                return .failure(.invalidParameter)
            }
            guard let sessionID = UUID(uuidString: rawSession) else {
                return .failure(.invalidIdentifier)
            }
            return .success(.activeRun(sessionID: sessionID))

        default:
            return .failure(.unsupportedRoute)
        }
    }

    private static func parsePlanRoute(
        segments: [String],
        params: [String: String]
    ) -> Result<SlorunRoute, SlorunDeepLinkError> {
        guard params.isEmpty else { return .failure(.invalidParameter) }
        switch segments.count {
        case 0:
            return .success(.trainingPlan(planID: nil))
        case 1:
            guard let planID = UUID(uuidString: segments[0]) else {
                return .failure(.invalidIdentifier)
            }
            return .success(.trainingPlan(planID: planID))
        case 3:
            guard segments[1].lowercased() == "workout" else {
                return .failure(.unsupportedRoute)
            }
            guard let planID = UUID(uuidString: segments[0]),
                  let workoutID = UUID(uuidString: segments[2]) else {
                return .failure(.invalidIdentifier)
            }
            return .success(.scheduledWorkout(planID: planID, workoutID: workoutID))
        default:
            return .failure(.unsupportedRoute)
        }
    }

    private static func parseHistoryRoute(
        segments: [String],
        params: [String: String]
    ) -> Result<SlorunRoute, SlorunDeepLinkError> {
        guard params.isEmpty, segments.count == 2, segments[0].lowercased() == "run" else {
            return .failure(.unsupportedRoute)
        }
        guard let runID = UUID(uuidString: segments[1]) else {
            return .failure(.invalidIdentifier)
        }
        return .success(.recordedRun(runID: runID))
    }
}
