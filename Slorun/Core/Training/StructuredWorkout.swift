import Foundation

// MARK: - Category & Segment Role

nonisolated enum StructuredWorkoutCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case easy
    case long
    case tempo
    case intervals
    case recovery
    case custom

    var title: String {
        switch self {
        case .easy: String(localized: "Easy Run")
        case .long: String(localized: "Long Run")
        case .tempo: String(localized: "Tempo Run")
        case .intervals: String(localized: "Intervals")
        case .recovery: String(localized: "Recovery Run")
        case .custom: String(localized: "Custom Workout")
        }
    }

    var systemImage: String {
        switch self {
        case .easy: "figure.run"
        case .long: "road.lanes"
        case .tempo: "gauge.with.needle"
        case .intervals: "repeat"
        case .recovery: "heart.circle"
        case .custom: "slider.horizontal.3"
        }
    }
}

nonisolated enum WorkoutSegmentRole: String, Codable, CaseIterable, Hashable, Sendable {
    case warmUp
    case work
    case easy
    case recovery
    case coolDown
    case openRun

    var title: String {
        switch self {
        case .warmUp: String(localized: "Warm-up")
        case .work: String(localized: "Work")
        case .easy: String(localized: "Easy")
        case .recovery: String(localized: "Recovery")
        case .coolDown: String(localized: "Cool-down")
        case .openRun: String(localized: "Open Run")
        }
    }

    var systemImage: String {
        switch self {
        case .warmUp: "sunrise"
        case .work: "flame"
        case .easy: "figure.run"
        case .recovery: "wind"
        case .coolDown: "sunset"
        case .openRun: "infinity"
        }
    }
}

// MARK: - Target & Pace Range

nonisolated enum WorkoutTarget: Codable, Equatable, Hashable, Sendable {
    case duration(seconds: TimeInterval)
    case distance(meters: Double)
    case manual

    static let maximumDurationSeconds: TimeInterval = 12 * 3600
    static let maximumDistanceMeters: Double = 200_000

    var kindTitle: String {
        switch self {
        case .duration: String(localized: "Duration")
        case .distance: String(localized: "Distance")
        case .manual: String(localized: "Manual")
        }
    }

    var isValid: Bool { validationIssue == nil }

    var validationIssue: String? {
        switch self {
        case .duration(let seconds):
            guard seconds.isFinite, seconds > 0, seconds <= Self.maximumDurationSeconds else {
                return String(localized: "Duration must be greater than 0 and at most 12 hours.")
            }
            return nil
        case .distance(let meters):
            guard meters.isFinite, meters > 0, meters <= Self.maximumDistanceMeters else {
                return String(localized: "Distance must be greater than 0 and at most 200 km.")
            }
            return nil
        case .manual:
            return nil
        }
    }
}

/// Optional user-configured pace range stored in canonical seconds per kilometer.
/// Note on pace vs speed semantics:
/// - Faster running speed corresponds to FEWER seconds per kilometer (`fasterSecondsPerKilometer`).
/// - Slower running speed corresponds to MORE seconds per kilometer (`slowerSecondsPerKilometer`).
/// Therefore, a valid range satisfies `fasterSecondsPerKilometer <= slowerSecondsPerKilometer`.
nonisolated struct TargetPaceRange: Codable, Equatable, Hashable, Sendable {
    static let validBoundsSecondsPerKilometer: ClosedRange<Double> = 120...1_200

    let fasterSecondsPerKilometer: Double
    let slowerSecondsPerKilometer: Double

    init(fasterSecondsPerKilometer: Double, slowerSecondsPerKilometer: Double) {
        self.fasterSecondsPerKilometer = fasterSecondsPerKilometer
        self.slowerSecondsPerKilometer = slowerSecondsPerKilometer
    }

    var isValid: Bool { validationIssue == nil }

    var validationIssue: String? {
        guard fasterSecondsPerKilometer.isFinite, slowerSecondsPerKilometer.isFinite else {
            return String(localized: "Target pace must use valid numeric values.")
        }
        guard Self.validBoundsSecondsPerKilometer.contains(fasterSecondsPerKilometer),
              Self.validBoundsSecondsPerKilometer.contains(slowerSecondsPerKilometer) else {
            return String(localized: "Target pace must be between 2:00/km and 20:00/km.")
        }
        guard fasterSecondsPerKilometer <= slowerSecondsPerKilometer else {
            return String(localized: "Faster pace must be less than or equal to slower pace.")
        }
        return nil
    }

    func formatted(using format: DistanceFormat) -> String {
        let fast = format.pace(secondsPerKilometer: fasterSecondsPerKilometer)
        let slow = format.pace(secondsPerKilometer: slowerSecondsPerKilometer)
        if fast == slow {
            return "\(fast) \(format.unit.paceSymbol)"
        }
        return "\(fast)–\(slow) \(format.unit.paceSymbol)"
    }
}

// MARK: - Segments, Repetition Groups & Blocks

nonisolated struct WorkoutSegment: Identifiable, Codable, Equatable, Hashable, Sendable {
    static let maxLabelLength = 60

    let id: UUID
    var role: WorkoutSegmentRole
    var label: String?
    var target: WorkoutTarget
    var targetPace: TargetPaceRange?

    init(
        id: UUID = UUID(),
        role: WorkoutSegmentRole,
        label: String? = nil,
        target: WorkoutTarget,
        targetPace: TargetPaceRange? = nil
    ) {
        self.id = id
        self.role = role
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.target = target
        self.targetPace = targetPace
    }

    var displayTitle: String {
        if let label, !label.isEmpty { return label }
        return role.title
    }

    var isValid: Bool { validationIssue == nil }

    var validationIssue: String? {
        if let label, label.count > Self.maxLabelLength {
            return String(localized: "Segment label must be \(Self.maxLabelLength) characters or fewer.")
        }
        if let targetIssue = target.validationIssue {
            return targetIssue
        }
        if let paceIssue = targetPace?.validationIssue {
            return paceIssue
        }
        return nil
    }
}

/// Non-nested repetition group. Prevents unbounded nested repetition expansion.
nonisolated struct WorkoutRepeatGroup: Identifiable, Codable, Equatable, Hashable, Sendable {
    static let validRepetitionRange = 2...50
    static let maxSegmentsPerGroup = 10

    let id: UUID
    var repetitions: Int
    var segments: [WorkoutSegment]

    init(id: UUID = UUID(), repetitions: Int, segments: [WorkoutSegment]) {
        self.id = id
        self.repetitions = repetitions
        self.segments = segments
    }

    var isValid: Bool { validationIssue == nil }

    var validationIssue: String? {
        guard Self.validRepetitionRange.contains(repetitions) else {
            return String(localized: "Repetitions must be between \(Self.validRepetitionRange.lowerBound) and \(Self.validRepetitionRange.upperBound).")
        }
        guard !segments.isEmpty else {
            return String(localized: "A repetition group must contain at least one segment.")
        }
        guard segments.count <= Self.maxSegmentsPerGroup else {
            return String(localized: "A repetition group can contain at most \(Self.maxSegmentsPerGroup) segments.")
        }
        for segment in segments {
            if let issue = segment.validationIssue { return issue }
        }
        return nil
    }
}

nonisolated enum WorkoutBlock: Identifiable, Codable, Equatable, Hashable, Sendable {
    case segment(WorkoutSegment)
    case repeatGroup(WorkoutRepeatGroup)

    var id: UUID {
        switch self {
        case .segment(let segment): segment.id
        case .repeatGroup(let group): group.id
        }
    }

    var expandedStepCount: Int {
        switch self {
        case .segment: 1
        case .repeatGroup(let group): max(0, group.repetitions) * group.segments.count
        }
    }

    var isValid: Bool { validationIssue == nil }

    var validationIssue: String? {
        switch self {
        case .segment(let segment): segment.validationIssue
        case .repeatGroup(let group): group.validationIssue
        }
    }
}

// MARK: - Expanded Step & Summary

nonisolated struct ExpandedWorkoutStep: Identifiable, Codable, Equatable, Hashable, Sendable {
    let stepIndex: Int
    let totalSteps: Int
    let segmentID: UUID
    let repeatGroupID: UUID?
    let repetitionIndex: Int?
    let repetitionCount: Int?
    let role: WorkoutSegmentRole
    let label: String?
    let target: WorkoutTarget
    let targetPace: TargetPaceRange?

    var id: Int { stepIndex }

    var displayTitle: String {
        if let label, !label.isEmpty { return label }
        return role.title
    }

    var repetitionSummary: String? {
        guard let repetitionIndex, let repetitionCount, repetitionCount > 1 else { return nil }
        return String(localized: "Rep \(repetitionIndex) of \(repetitionCount)")
    }
}

nonisolated struct StructuredWorkoutSummary: Equatable, Sendable {
    let stepCount: Int
    let repeatGroupCount: Int
    let knownDurationSeconds: TimeInterval
    let knownDistanceMeters: Double
    let durationStepCount: Int
    let distanceStepCount: Int
    let manualStepCount: Int
    let hasTargetPace: Bool

    var isPureDuration: Bool { durationStepCount > 0 && distanceStepCount == 0 && manualStepCount == 0 }
    var isPureDistance: Bool { distanceStepCount > 0 && durationStepCount == 0 && manualStepCount == 0 }
    var isPureManual: Bool { manualStepCount > 0 && durationStepCount == 0 && distanceStepCount == 0 }
    var isMixed: Bool {
        let nonZeroKinds = [durationStepCount > 0, distanceStepCount > 0, manualStepCount > 0].filter { $0 }.count
        return nonZeroKinds > 1
    }
}

// MARK: - Workout Definition

nonisolated struct StructuredWorkout: Identifiable, Codable, Equatable, Hashable, Sendable {
    static let maxNameLength = 80
    static let maxNotesLength = 300
    static let maxBlocks = 30
    static let maxExpandedSteps = 100

    let id: UUID
    var name: String
    var category: StructuredWorkoutCategory
    var blocks: [WorkoutBlock]
    var notes: String?
    var isTemplate: Bool
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        category: StructuredWorkoutCategory,
        blocks: [WorkoutBlock],
        notes: String? = nil,
        isTemplate: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = category
        self.blocks = blocks
        let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = (trimmedNotes?.isEmpty ?? true) ? nil : trimmedNotes
        self.isTemplate = isTemplate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var isValid: Bool { validationIssue == nil }

    var validationIssue: String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return String(localized: "Enter a workout name.")
        }
        guard trimmed.count <= Self.maxNameLength else {
            return String(localized: "Workout name must be \(Self.maxNameLength) characters or fewer.")
        }
        if let notes, notes.count > Self.maxNotesLength {
            return String(localized: "Notes must be \(Self.maxNotesLength) characters or fewer.")
        }
        guard createdAt.timeIntervalSinceReferenceDate.isFinite,
              updatedAt.timeIntervalSinceReferenceDate.isFinite else {
            return String(localized: "Workout timestamps are invalid.")
        }
        guard !blocks.isEmpty else {
            return String(localized: "Add at least one segment to the workout.")
        }
        guard blocks.count <= Self.maxBlocks else {
            return String(localized: "A workout can contain at most \(Self.maxBlocks) blocks.")
        }
        var totalExpanded = 0
        for block in blocks {
            if let issue = block.validationIssue { return issue }
            let count = block.expandedStepCount
            if totalExpanded + count > Self.maxExpandedSteps {
                return String(localized: "Workout expands to more than \(Self.maxExpandedSteps) total segments. Reduce repetitions or segments.")
            }
            totalExpanded += count
        }
        guard totalExpanded > 0 else {
            return String(localized: "Add at least one segment to the workout.")
        }
        return nil
    }

    /// Deterministically expands blocks into a bounded ordered list of steps.
    /// Returns an empty array if the workout exceeds safety bounds.
    var expandedSteps: [ExpandedWorkoutStep] {
        var raw: [(segment: WorkoutSegment, groupID: UUID?, repIndex: Int?, repCount: Int?)] = []
        for block in blocks {
            switch block {
            case .segment(let segment):
                guard raw.count < Self.maxExpandedSteps else { return [] }
                raw.append((segment, nil, nil, nil))
            case .repeatGroup(let group):
                guard WorkoutRepeatGroup.validRepetitionRange.contains(group.repetitions),
                      !group.segments.isEmpty,
                      group.segments.count <= WorkoutRepeatGroup.maxSegmentsPerGroup else { return [] }
                for rep in 1...group.repetitions {
                    for segment in group.segments {
                        guard raw.count < Self.maxExpandedSteps else { return [] }
                        raw.append((segment, group.id, rep, group.repetitions))
                    }
                }
            }
        }
        let total = raw.count
        return raw.enumerated().map { index, item in
            ExpandedWorkoutStep(
                stepIndex: index,
                totalSteps: total,
                segmentID: item.segment.id,
                repeatGroupID: item.groupID,
                repetitionIndex: item.repIndex,
                repetitionCount: item.repCount,
                role: item.segment.role,
                label: item.segment.label,
                target: item.segment.target,
                targetPace: item.segment.targetPace
            )
        }
    }

    var summary: StructuredWorkoutSummary {
        let steps = expandedSteps
        var durationSeconds: TimeInterval = 0
        var distanceMeters: Double = 0
        var durationCount = 0
        var distanceCount = 0
        var manualCount = 0
        var hasPace = false
        for step in steps {
            switch step.target {
            case .duration(let seconds):
                durationSeconds += seconds
                durationCount += 1
            case .distance(let meters):
                distanceMeters += meters
                distanceCount += 1
            case .manual:
                manualCount += 1
            }
            if step.targetPace != nil { hasPace = true }
        }
        let groupCount = blocks.reduce(0) { count, block in
            if case .repeatGroup = block { return count + 1 }
            return count
        }
        return StructuredWorkoutSummary(
            stepCount: steps.count,
            repeatGroupCount: groupCount,
            knownDurationSeconds: durationSeconds,
            knownDistanceMeters: distanceMeters,
            durationStepCount: durationCount,
            distanceStepCount: distanceCount,
            manualStepCount: manualCount,
            hasTargetPace: hasPace
        )
    }

    /// Creates an immutable snapshot for an active or completed run session.
    func makeSnapshot(capturedAt: Date) -> StructuredWorkoutSnapshot? {
        guard isValid else { return nil }
        let steps = expandedSteps
        guard !steps.isEmpty else { return nil }
        return StructuredWorkoutSnapshot(
            workoutID: id,
            name: name,
            category: category,
            steps: steps,
            capturedAt: capturedAt
        )
    }

    /// Returns a user-owned editable duplicate with fresh identifiers.
    func duplicated(newName: String? = nil, now: Date = .now) -> StructuredWorkout {
        let copiedBlocks: [WorkoutBlock] = blocks.map { block in
            switch block {
            case .segment(let segment):
                return .segment(WorkoutSegment(
                    id: UUID(),
                    role: segment.role,
                    label: segment.label,
                    target: segment.target,
                    targetPace: segment.targetPace
                ))
            case .repeatGroup(let group):
                return .repeatGroup(WorkoutRepeatGroup(
                    id: UUID(),
                    repetitions: group.repetitions,
                    segments: group.segments.map { segment in
                        WorkoutSegment(
                            id: UUID(),
                            role: segment.role,
                            label: segment.label,
                            target: segment.target,
                            targetPace: segment.targetPace
                        )
                    }
                ))
            }
        }
        return StructuredWorkout(
            id: UUID(),
            name: newName ?? String(localized: "\(name) Copy"),
            category: category,
            blocks: copiedBlocks,
            notes: notes,
            isTemplate: false,
            createdAt: now,
            updatedAt: now
        )
    }
}

// MARK: - Immutable Session Snapshot & Execution Results

nonisolated struct StructuredWorkoutSnapshot: Codable, Equatable, Hashable, Sendable {
    var version: Int = 1
    let workoutID: UUID
    let name: String
    let category: StructuredWorkoutCategory
    let steps: [ExpandedWorkoutStep]
    let capturedAt: Date

    var isValid: Bool {
        version == 1
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !steps.isEmpty
            && steps.count <= StructuredWorkout.maxExpandedSteps
            && capturedAt.timeIntervalSinceReferenceDate.isFinite
            && steps.enumerated().allSatisfy { idx, step in
                step.stepIndex == idx && step.totalSteps == steps.count
                    && step.target.isValid && (step.targetPace?.isValid ?? true)
            }
    }
}

nonisolated enum WorkoutSegmentOutcome: String, Codable, Equatable, Hashable, Sendable {
    case completed
    case skipped
    case partial
    case notStarted

    var title: String {
        switch self {
        case .completed: String(localized: "Completed")
        case .skipped: String(localized: "Skipped")
        case .partial: String(localized: "Partial")
        case .notStarted: String(localized: "Not started")
        }
    }

    var systemImage: String {
        switch self {
        case .completed: "checkmark.circle.fill"
        case .skipped: "forward.end.circle"
        case .partial: "circle.lefthalf.filled"
        case .notStarted: "circle.dashed"
        }
    }
}

nonisolated struct SegmentExecutionResult: Identifiable, Codable, Equatable, Hashable, Sendable {
    let stepIndex: Int
    let segmentID: UUID
    let role: WorkoutSegmentRole
    let label: String?
    let repetitionIndex: Int?
    let repetitionCount: Int?
    let target: WorkoutTarget
    let targetPace: TargetPaceRange?
    let outcome: WorkoutSegmentOutcome
    let activeDurationSeconds: TimeInterval?
    let recordedDistanceMeters: Double?
    let isMeasurementApproximate: Bool

    var id: Int { stepIndex }

    var displayTitle: String {
        if let label, !label.isEmpty { return label }
        return role.title
    }

    var repetitionSummary: String? {
        guard let repetitionIndex, let repetitionCount, repetitionCount > 1 else { return nil }
        return String(localized: "Rep \(repetitionIndex) of \(repetitionCount)")
    }

    /// Derived average pace only when both duration and distance are strictly positive and finite.
    var averagePaceSecondsPerKilometer: Double? {
        guard let duration = activeDurationSeconds, let distance = recordedDistanceMeters,
              duration.isFinite, distance.isFinite, duration > 0, distance > 0 else { return nil }
        let pace = duration / (distance / 1000)
        return pace.isFinite && pace > 0 ? pace : nil
    }

    var isValid: Bool {
        stepIndex >= 0
            && target.isValid
            && (targetPace?.isValid ?? true)
            && (activeDurationSeconds.map { $0.isFinite && $0 >= 0 && $0 < Double(Int.max / 2) } ?? true)
            && (recordedDistanceMeters.map { $0.isFinite && $0 >= 0 } ?? true)
    }
}

nonisolated enum StructuredWorkoutCompletionStatus: String, Codable, Equatable, Hashable, Sendable {
    case completed
    case completedWithSkips
    case partial
    case notStarted

    var title: String {
        switch self {
        case .completed: String(localized: "Workout Completed")
        case .completedWithSkips: String(localized: "Completed (with skipped segments)")
        case .partial: String(localized: "Partially Completed")
        case .notStarted: String(localized: "Not Started")
        }
    }

    var systemImage: String {
        switch self {
        case .completed: "checkmark.seal.fill"
        case .completedWithSkips: "checkmark.circle"
        case .partial: "circle.lefthalf.filled"
        case .notStarted: "circle.dashed"
        }
    }
}

nonisolated struct StructuredWorkoutResult: Codable, Equatable, Hashable, Sendable {
    var version: Int = 1
    let snapshot: StructuredWorkoutSnapshot
    let status: StructuredWorkoutCompletionStatus
    let segmentResults: [SegmentExecutionResult]

    var completedSegmentCount: Int { segmentResults.filter { $0.outcome == .completed }.count }
    var skippedSegmentCount: Int { segmentResults.filter { $0.outcome == .skipped }.count }
    var partialSegmentCount: Int { segmentResults.filter { $0.outcome == .partial }.count }
    var notStartedSegmentCount: Int { segmentResults.filter { $0.outcome == .notStarted }.count }

    var isValid: Bool {
        version == 1
            && snapshot.isValid
            && segmentResults.count == snapshot.steps.count
            && segmentResults.allSatisfy(\.isValid)
    }
}

// MARK: - Editable Built-in Templates (Examples Only, Never Prescriptions)

nonisolated enum StructuredWorkoutTemplates {
    /// Clearly identified editable configuration examples. Never written to run history or prescribed.
    static let all: [StructuredWorkout] = [
        easyRunTemplate,
        longRunTemplate,
        tempoRunTemplate,
        intervalsTemplate,
        recoveryRunTemplate
    ]

    private static let templateEpoch = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z

    static let easyRunTemplate = StructuredWorkout(
        id: UUID(uuidString: "A1000001-0000-4000-8000-000000000001")!,
        name: String(localized: "Easy Run with Warm-up"),
        category: .easy,
        blocks: [
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000001-0001-4000-8000-000000000001")!,
                role: .warmUp,
                target: .duration(seconds: 5 * 60)
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000001-0002-4000-8000-000000000001")!,
                role: .easy,
                target: .duration(seconds: 20 * 60)
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000001-0003-4000-8000-000000000001")!,
                role: .coolDown,
                target: .duration(seconds: 5 * 60)
            ))
        ],
        notes: String(localized: "Example structure: 5 min warm-up, 20 min easy running, 5 min cool-down."),
        isTemplate: true,
        createdAt: templateEpoch,
        updatedAt: templateEpoch
    )

    static let longRunTemplate = StructuredWorkout(
        id: UUID(uuidString: "A1000002-0000-4000-8000-000000000002")!,
        name: String(localized: "Steady Long Run"),
        category: .long,
        blocks: [
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000002-0001-4000-8000-000000000002")!,
                role: .warmUp,
                target: .duration(seconds: 5 * 60)
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000002-0002-4000-8000-000000000002")!,
                role: .easy,
                label: String(localized: "Steady Distance"),
                target: .distance(meters: 8_000)
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000002-0003-4000-8000-000000000002")!,
                role: .coolDown,
                target: .duration(seconds: 5 * 60)
            ))
        ],
        notes: String(localized: "Example structure combining timed warm-up/cool-down with a distance main segment."),
        isTemplate: true,
        createdAt: templateEpoch,
        updatedAt: templateEpoch
    )

    static let tempoRunTemplate = StructuredWorkout(
        id: UUID(uuidString: "A1000003-0000-4000-8000-000000000003")!,
        name: String(localized: "Tempo Intervals (2 × 10 min)"),
        category: .tempo,
        blocks: [
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000003-0001-4000-8000-000000000003")!,
                role: .warmUp,
                target: .duration(seconds: 10 * 60)
            )),
            .repeatGroup(WorkoutRepeatGroup(
                id: UUID(uuidString: "A1000003-0002-4000-8000-000000000003")!,
                repetitions: 2,
                segments: [
                    WorkoutSegment(
                        id: UUID(uuidString: "A1000003-0003-4000-8000-000000000003")!,
                        role: .work,
                        label: String(localized: "Tempo Effort"),
                        target: .duration(seconds: 10 * 60)
                    ),
                    WorkoutSegment(
                        id: UUID(uuidString: "A1000003-0004-4000-8000-000000000003")!,
                        role: .recovery,
                        target: .duration(seconds: 3 * 60)
                    )
                ]
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000003-0005-4000-8000-000000000003")!,
                role: .coolDown,
                target: .duration(seconds: 5 * 60)
            ))
        ],
        notes: String(localized: "Example tempo structure with no automatic pace prescription. Add a target pace range if desired."),
        isTemplate: true,
        createdAt: templateEpoch,
        updatedAt: templateEpoch
    )

    static let intervalsTemplate = StructuredWorkout(
        id: UUID(uuidString: "A1000004-0000-4000-8000-000000000004")!,
        name: String(localized: "4 × 400m Intervals"),
        category: .intervals,
        blocks: [
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000004-0001-4000-8000-000000000004")!,
                role: .warmUp,
                target: .duration(seconds: 10 * 60)
            )),
            .repeatGroup(WorkoutRepeatGroup(
                id: UUID(uuidString: "A1000004-0002-4000-8000-000000000004")!,
                repetitions: 4,
                segments: [
                    WorkoutSegment(
                        id: UUID(uuidString: "A1000004-0003-4000-8000-000000000004")!,
                        role: .work,
                        target: .distance(meters: 400)
                    ),
                    WorkoutSegment(
                        id: UUID(uuidString: "A1000004-0004-4000-8000-000000000004")!,
                        role: .recovery,
                        target: .duration(seconds: 90)
                    )
                ]
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000004-0005-4000-8000-000000000004")!,
                role: .coolDown,
                target: .duration(seconds: 5 * 60)
            ))
        ],
        notes: String(localized: "Example distance-based interval template. Edit repetitions, distance, or rest duration as needed."),
        isTemplate: true,
        createdAt: templateEpoch,
        updatedAt: templateEpoch
    )

    static let recoveryRunTemplate = StructuredWorkout(
        id: UUID(uuidString: "A1000005-0000-4000-8000-000000000005")!,
        name: String(localized: "Gentle Recovery Run"),
        category: .recovery,
        blocks: [
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000005-0001-4000-8000-000000000005")!,
                role: .recovery,
                target: .duration(seconds: 20 * 60)
            )),
            .segment(WorkoutSegment(
                id: UUID(uuidString: "A1000005-0002-4000-8000-000000000005")!,
                role: .coolDown,
                target: .manual
            ))
        ],
        notes: String(localized: "Example light recovery structure with a manual cool-down step."),
        isTemplate: true,
        createdAt: templateEpoch,
        updatedAt: templateEpoch
    )
}
