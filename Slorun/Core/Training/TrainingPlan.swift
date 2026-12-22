import Foundation

nonisolated enum TrainingExperience: String, Codable, CaseIterable, Sendable {
    case beginner, intermediate, advanced
    var title: String { rawValue.capitalized }
}
nonisolated enum TrainingGoal: String, Codable, CaseIterable, Sendable {
    case consistency, fiveK, tenK, endurance
    var title: String {
        switch self { case .consistency: "Build consistency"; case .fiveK: "Run 5K"
        case .tenK: "Run 10K"; case .endurance: "Improve endurance" }
    }
}
nonisolated struct TrainingConfiguration: Codable, Equatable, Sendable {
    var experience: TrainingExperience = .beginner
    var goal: TrainingGoal = .consistency
    var daysPerWeek = 3
    var weeks = 4
    var preferredDays: [Int] = [2, 4, 7] // Calendar weekday: Sunday = 1.
    var startDate: Date = .now
    var timeZoneID: String = TimeZone.current.identifier
    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: timeZoneID) ?? TimeZone(secondsFromGMT: 0)!
        result.firstWeekday = 2
        return result
    }
    var validationIssue: String? {
        guard TimeZone(identifier: timeZoneID) != nil, startDate.timeIntervalSinceReferenceDate.isFinite,
              calendar.component(.year, from: startDate) >= 2000,
              calendar.component(.year, from: startDate) <= 2100 else { return "Choose a valid start date and time zone." }
        guard (2...5).contains(daysPerWeek), [4, 6, 8, 12].contains(weeks) else { return "Choose 2–5 days and 4, 6, 8 or 12 weeks." }
        guard Set(preferredDays).count == daysPerWeek, preferredDays.count == daysPerWeek,
              preferredDays.allSatisfy({ (1...7).contains($0) }) else { return "Choose exactly \(daysPerWeek) different training days." }
        // No more than two consecutive days (three for five-day schedules), including week boundaries.
        let days = Set(preferredDays)
        let maximum = daysPerWeek == 5 ? 3 : 2
        guard !(1...7).contains(where: { start in (0...maximum).allSatisfy { days.contains((start - 1 + $0) % 7 + 1) } }) else {
            return "Leave a rest day after at most \(maximum) consecutive running days."
        }
        if goal == .tenK && experience == .beginner { return "Beginner 10K plans are not supported. Choose consistency or a gradual 5K plan first." }
        if goal == .fiveK && experience == .beginner && (weeks < 8 || daysPerWeek < 3) {
            return "Beginner 5K plans require at least 8 weeks and 3 training days."
        }
        if goal == .tenK && (daysPerWeek < 3 || weeks < (experience == .advanced ? 6 : 8)) {
            return "10K plans require 3–5 days and at least \(experience == .advanced ? 6 : 8) weeks."
        }
        if goal == .endurance && (weeks < 6 || daysPerWeek < 3) { return "Endurance plans require at least 6 weeks and 3 training days." }
        return nil
    }
    func date(dayOffset: Int) -> Date {
        calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: startDate))!
    }
}
nonisolated enum TrainingWorkoutKind: String, Codable, Sendable {
    case easy, long, recovery, rest
    var title: String {
        switch self { case .easy: "Easy Run"; case .long: "Long Run"; case .recovery: "Recovery Run"; case .rest: "Rest Day" }
    }
}
nonisolated struct GeneratedWorkout: Equatable, Sendable {
    let dayOffset: Int
    let kind: TrainingWorkoutKind
    let targetMinutes: Int
}
nonisolated enum TrainingGenerator {
    static let version = 1
    struct Invalid: LocalizedError { let message: String; var errorDescription: String? { message } }
    static func generate(_ config: TrainingConfiguration) throws -> [GeneratedWorkout] {
        if let issue = config.validationIssue { throw Invalid(message: issue) }
        let base = switch config.experience { case .beginner: 15; case .intermediate: 20; case .advanced: 25 }
        return (0..<config.weeks).flatMap { week in
            let offsets = (0..<7).filter { config.preferredDays.contains(config.calendar.component(.weekday, from: config.date(dayOffset: week * 7 + $0))) }
            return (0..<7).map { day in
                let offset = week * 7 + day
                guard let index = offsets.firstIndex(of: day) else { return GeneratedWorkout(dayOffset: offset, kind: .rest, targetMinutes: 0) }
                // Small duration increases, every fourth week easier; final week tapers.
                let build = base + min(week, 8)
                let easier = (week + 1).isMultiple(of: 4) || week == config.weeks - 1
                let minutes = easier ? max(10, build * 4 / 5) : build
                let kind: TrainingWorkoutKind = index == offsets.count - 1 && config.goal != .consistency ? .long
                    : (offsets.count >= 4 && index == 1 ? .recovery : .easy)
                let target = kind == .long ? min(50, minutes + (config.experience == .beginner ? 5 : 10))
                    : (kind == .recovery ? max(10, minutes - 5) : minutes)
                return GeneratedWorkout(dayOffset: offset, kind: kind, targetMinutes: target)
            }
        }
    }
}
nonisolated enum TrainingLifecycle: String, Codable, Sendable { case draft, active, paused, archived }
nonisolated enum TrainingWorkoutStatus: String, Sendable {
    case upcoming = "Upcoming", today = "Available today", completed = "Completed", missed = "Missed", skipped = "Skipped", rest = "Rest day"
}
nonisolated struct TrainingWorkout: Identifiable, Sendable {
    let id: UUID
    let planID: UUID
    let dayOffset: Int
    let kind: TrainingWorkoutKind
    let targetMinutes: Int
    let runID: UUID?
    let skipped: Bool
    let structuredWorkoutID: UUID?

    init(
        id: UUID,
        planID: UUID,
        dayOffset: Int,
        kind: TrainingWorkoutKind,
        targetMinutes: Int,
        runID: UUID?,
        skipped: Bool,
        structuredWorkoutID: UUID? = nil
    ) {
        self.id = id
        self.planID = planID
        self.dayOffset = dayOffset
        self.kind = kind
        self.targetMinutes = targetMinutes
        self.runID = runID
        self.skipped = skipped
        self.structuredWorkoutID = structuredWorkoutID
    }
    func status(configuration: TrainingConfiguration, validRunIDs: Set<UUID>, now: Date) -> TrainingWorkoutStatus {
        if kind == .rest { return .rest }
        if let runID, validRunIDs.contains(runID) { return .completed }
        if skipped { return .skipped }
        let day = configuration.date(dayOffset: dayOffset)
        let today = configuration.calendar.startOfDay(for: now)
        return day < today ? .missed : (day == today ? .today : .upcoming)
    }
}
nonisolated struct TrainingPlan: Identifiable, Sendable {
    let id: UUID
    let configuration: TrainingConfiguration
    let lifecycle: TrainingLifecycle
    let createdAt: Date
    let workouts: [TrainingWorkout]
    var title: String { configuration.goal.title }
    func isEnded(now: Date) -> Bool { now >= configuration.date(dayOffset: configuration.weeks * 7) }
    func week(now: Date) -> Int {
        let days = configuration.calendar.dateComponents([.day], from: configuration.date(dayOffset: 0), to: configuration.calendar.startOfDay(for: now)).day ?? 0
        return min(configuration.weeks, max(1, days / 7 + 1))
    }
    func next(validRunIDs: Set<UUID>, now: Date) -> TrainingWorkout? {
        workouts.first { [.today, .upcoming].contains($0.status(configuration: configuration, validRunIDs: validRunIDs, now: now)) }
    }
    func completed(validRunIDs: Set<UUID>, now: Date) -> Int {
        workouts.filter { $0.status(configuration: configuration, validRunIDs: validRunIDs, now: now) == .completed }.count
    }
}
