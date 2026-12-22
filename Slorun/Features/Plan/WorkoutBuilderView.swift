import SwiftUI

/// Coherent draft-editing model for creating or editing a StructuredWorkout.
/// Editing a draft never mutates an existing saved workout until explicitly saved.
nonisolated struct WorkoutDraft: Equatable, Sendable {
    var id: UUID
    var name: String
    var category: StructuredWorkoutCategory
    var blocks: [WorkoutBlock]
    var notes: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String = "",
        category: StructuredWorkoutCategory = .custom,
        blocks: [WorkoutBlock] = [
            .segment(WorkoutSegment(role: .easy, target: .duration(seconds: 20 * 60)))
        ],
        notes: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.blocks = blocks
        self.notes = notes
        self.createdAt = createdAt
    }

    init(editing workout: StructuredWorkout) {
        self.id = workout.id
        self.name = workout.name
        self.category = workout.category
        self.blocks = workout.blocks
        self.notes = workout.notes ?? ""
        self.createdAt = workout.createdAt
    }

    func build(now: Date = .now) -> StructuredWorkout {
        StructuredWorkout(
            id: id,
            name: name,
            category: category,
            blocks: blocks,
            notes: notes,
            isTemplate: false,
            createdAt: createdAt,
            updatedAt: now
        )
    }

    var validationIssue: String? { build().validationIssue }
    var isValid: Bool { validationIssue == nil }
    var summary: StructuredWorkoutSummary { build().summary }
}

struct WorkoutBuilderView: View {
    @Environment(RunStore.self) private var store
    @Environment(\.distanceFormat) private var format
    @Environment(\.dismiss) private var dismiss

    @State private var draft: WorkoutDraft
    @State private var editingSegmentBlockID: UUID?
    @State private var editingGroupBlockID: UUID?
    @State private var saveError: String?
    private let isEditingExisting: Bool
    var onSaved: ((StructuredWorkout) -> Void)?

    init(editing workout: StructuredWorkout? = nil, onSaved: ((StructuredWorkout) -> Void)? = nil) {
        if let workout {
            _draft = State(initialValue: WorkoutDraft(editing: workout))
            isEditingExisting = !workout.isTemplate
        } else {
            _draft = State(initialValue: WorkoutDraft())
            isEditingExisting = false
        }
        self.onSaved = onSaved
    }

    var body: some View {
        Form {
            Section("Workout details") {
                TextField("Workout name", text: $draft.name)
                    .textInputAutocapitalization(.words)
                Picker("Category", selection: $draft.category) {
                    ForEach(StructuredWorkoutCategory.allCases, id: \.self) { category in
                        Label(category.title, systemImage: category.systemImage).tag(category)
                    }
                }
                TextField("Notes (optional)", text: $draft.notes, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section("Summary") {
                StructuredWorkoutSummaryView(summary: draft.summary, format: format)
            }

            Section {
                if draft.blocks.isEmpty {
                    Text("No segments added yet. Add a segment or repetition group below.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(draft.blocks) { block in
                        Button {
                            switch block {
                            case .segment(let segment): editingSegmentBlockID = segment.id
                            case .repeatGroup(let group): editingGroupBlockID = group.id
                            }
                        } label: {
                            WorkoutBlockRow(block: block, format: format)
                                .foregroundStyle(.primary)
                        }
                    }
                    .onDelete { offsets in
                        draft.blocks.remove(atOffsets: offsets)
                    }
                    .onMove { source, destination in
                        draft.blocks.move(fromOffsets: source, toOffset: destination)
                    }
                }
            } header: {
                HStack {
                    Text("Segments")
                    Spacer()
                    if !draft.blocks.isEmpty {
                        EditButton()
                            .font(.subheadline)
                    }
                }
            }

            Section("Add to workout") {
                Button {
                    let segment = WorkoutSegment(role: .warmUp, target: .duration(seconds: 5 * 60))
                    draft.blocks.insert(.segment(segment), at: 0)
                } label: {
                    Label("Add Warm-up (5 min)", systemImage: WorkoutSegmentRole.warmUp.systemImage)
                }

                Button {
                    let segment = WorkoutSegment(role: .work, target: .duration(seconds: 5 * 60))
                    draft.blocks.append(.segment(segment))
                    editingSegmentBlockID = segment.id
                } label: {
                    Label("Add Segment", systemImage: "plus.circle")
                }

                Button {
                    let group = WorkoutRepeatGroup(
                        repetitions: 4,
                        segments: [
                            WorkoutSegment(role: .work, target: .distance(meters: 400)),
                            WorkoutSegment(role: .recovery, target: .duration(seconds: 90))
                        ]
                    )
                    draft.blocks.append(.repeatGroup(group))
                    editingGroupBlockID = group.id
                } label: {
                    Label("Add Repetition Group", systemImage: "repeat")
                }

                Button {
                    let segment = WorkoutSegment(role: .coolDown, target: .duration(seconds: 5 * 60))
                    draft.blocks.append(.segment(segment))
                } label: {
                    Label("Add Cool-down (5 min)", systemImage: WorkoutSegmentRole.coolDown.systemImage)
                }
            }

            if let issue = draft.validationIssue {
                Section {
                    SlorunFeedback(title: "Check workout", message: issue, kind: .warning)
                }
            }

            if let saveError {
                Section {
                    SlorunFeedback(title: "Could not save workout", message: saveError, kind: .error)
                }
            }
        }
        .navigationTitle(isEditingExisting ? "Edit Workout" : "New Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { saveWorkout() }
                    .disabled(!draft.isValid)
            }
        }
        .sheet(item: segmentSheetBinding) { segment in
            NavigationStack {
                SegmentEditorView(segment: segment) { updated in
                    if let idx = draft.blocks.firstIndex(where: { $0.id == updated.id }) {
                        draft.blocks[idx] = .segment(updated)
                    }
                }
            }
        }
        .sheet(item: groupSheetBinding) { group in
            NavigationStack {
                RepeatGroupEditorView(group: group) { updated in
                    if let idx = draft.blocks.firstIndex(where: { $0.id == updated.id }) {
                        draft.blocks[idx] = .repeatGroup(updated)
                    }
                }
            }
        }
    }

    private var segmentSheetBinding: Binding<WorkoutSegment?> {
        Binding(
            get: {
                guard let id = editingSegmentBlockID else { return nil }
                for block in draft.blocks {
                    if case .segment(let seg) = block, seg.id == id { return seg }
                }
                return nil
            },
            set: { if $0 == nil { editingSegmentBlockID = nil } }
        )
    }

    private var groupSheetBinding: Binding<WorkoutRepeatGroup?> {
        Binding(
            get: {
                guard let id = editingGroupBlockID else { return nil }
                for block in draft.blocks {
                    if case .repeatGroup(let group) = block, group.id == id { return group }
                }
                return nil
            },
            set: { if $0 == nil { editingGroupBlockID = nil } }
        )
    }

    private func saveWorkout() {
        let built = draft.build()
        do {
            let saved = try store.workoutLibrary.save(built)
            saveError = nil
            onSaved?(saved)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Block Row

struct WorkoutBlockRow: View {
    let block: WorkoutBlock
    let format: DistanceFormat

    var body: some View {
        switch block {
        case .segment(let segment):
            VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                HStack {
                    Label(segment.displayTitle, systemImage: segment.role.systemImage)
                        .font(.headline)
                    Spacer()
                    Text(format.workoutTargetDescription(segment.target))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let pace = segment.targetPace {
                    Label("Target pace: \(pace.formatted(using: format))", systemImage: "gauge.with.needle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

        case .repeatGroup(let group):
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                Label("Repeat \(group.repetitions) ×", systemImage: "repeat")
                    .font(.headline)
                ForEach(group.segments) { segment in
                    HStack {
                        Label(segment.displayTitle, systemImage: segment.role.systemImage)
                            .font(.subheadline)
                        Spacer()
                        Text(format.workoutTargetDescription(segment.target))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.leading, SlorunSpacing.medium)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Segment Editor

struct SegmentEditorView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dismiss) private var dismiss

    private enum TargetKind: String, CaseIterable {
        case duration = "Duration"
        case distance = "Distance"
        case manual = "Manual"
    }

    private let segmentID: UUID
    @State private var role: WorkoutSegmentRole
    @State private var label: String
    @State private var targetKind: TargetKind
    @State private var durationMinutes: Int
    @State private var durationSeconds: Int
    @State private var distanceMeters: Double
    @State private var useTargetPace: Bool
    @State private var fasterPaceSecondsPerUnit: Int
    @State private var slowerPaceSecondsPerUnit: Int
    let onDone: (WorkoutSegment) -> Void

    init(segment: WorkoutSegment, onDone: @escaping (WorkoutSegment) -> Void) {
        self.segmentID = segment.id
        self.onDone = onDone
        _role = State(initialValue: segment.role)
        _label = State(initialValue: segment.label ?? "")

        switch segment.target {
        case .duration(let seconds):
            let total = max(10, Int(seconds.rounded()))
            _targetKind = State(initialValue: .duration)
            _durationMinutes = State(initialValue: total / 60)
            _durationSeconds = State(initialValue: total % 60)
            _distanceMeters = State(initialValue: 1_000)
        case .distance(let meters):
            _targetKind = State(initialValue: .distance)
            _durationMinutes = State(initialValue: 5)
            _durationSeconds = State(initialValue: 0)
            _distanceMeters = State(initialValue: max(100, meters))
        case .manual:
            _targetKind = State(initialValue: .manual)
            _durationMinutes = State(initialValue: 5)
            _durationSeconds = State(initialValue: 0)
            _distanceMeters = State(initialValue: 1_000)
        }

        if let pace = segment.targetPace {
            _useTargetPace = State(initialValue: true)
            _fasterPaceSecondsPerUnit = State(initialValue: Int(pace.fasterSecondsPerKilometer.rounded()))
            _slowerPaceSecondsPerUnit = State(initialValue: Int(pace.slowerSecondsPerKilometer.rounded()))
        } else {
            _useTargetPace = State(initialValue: false)
            _fasterPaceSecondsPerUnit = State(initialValue: 300) // 5:00/km
            _slowerPaceSecondsPerUnit = State(initialValue: 345) // 5:45/km
        }
    }

    private var builtSegment: WorkoutSegment {
        let target: WorkoutTarget
        switch targetKind {
        case .duration:
            target = .duration(seconds: TimeInterval(durationMinutes * 60 + durationSeconds))
        case .distance:
            target = .distance(meters: distanceMeters)
        case .manual:
            target = .manual
        }

        let paceRange: TargetPaceRange? = useTargetPace
            ? TargetPaceRange(
                fasterSecondsPerKilometer: Double(fasterPaceSecondsPerUnit),
                slowerSecondsPerKilometer: Double(slowerPaceSecondsPerUnit)
            )
            : nil

        return WorkoutSegment(
            id: segmentID,
            role: role,
            label: label,
            target: target,
            targetPace: paceRange
        )
    }

    var body: some View {
        Form {
            Section("Segment") {
                Picker("Role", selection: $role) {
                    ForEach(WorkoutSegmentRole.allCases, id: \.self) { role in
                        Label(role.title, systemImage: role.systemImage).tag(role)
                    }
                }
                TextField("Custom label (optional)", text: $label)
            }

            Section("Target") {
                Picker("Target type", selection: $targetKind) {
                    ForEach(TargetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                switch targetKind {
                case .duration:
                    Stepper("Minutes: \(durationMinutes)", value: $durationMinutes, in: 0...360)
                    Stepper("Seconds: \(durationSeconds)", value: $durationSeconds, in: 0...55, step: 5)
                    Text("Total: \(DistanceFormat.clock(TimeInterval(durationMinutes * 60 + durationSeconds)))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                case .distance:
                    Stepper(
                        "Distance: \(format.distance(meters: distanceMeters))",
                        value: $distanceMeters,
                        in: 100...50_000,
                        step: distanceMeters < 1_000 ? 100 : 200
                    )
                    .monospacedDigit()
                    Text("Distance targets advance from accepted outdoor GPS distance.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .manual:
                    Text("Manual segments stay active until you choose Complete Step or finish your run.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Optional target pace range") {
                Toggle("Use target pace range", isOn: $useTargetPace)
                if useTargetPace {
                    Stepper(
                        "Faster limit: \(format.pace(secondsPerKilometer: Double(fasterPaceSecondsPerUnit))) \(format.unit.paceSymbol)",
                        value: $fasterPaceSecondsPerUnit,
                        in: 150...1_200,
                        step: 5
                    )
                    .monospacedDigit()
                    Stepper(
                        "Slower limit: \(format.pace(secondsPerKilometer: Double(slowerPaceSecondsPerUnit))) \(format.unit.paceSymbol)",
                        value: $slowerPaceSecondsPerUnit,
                        in: 150...1_200,
                        step: 5
                    )
                    .monospacedDigit()
                    Text("Pace is measured as time per unit distance: a smaller number is a faster pace.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let issue = builtSegment.validationIssue {
                Section {
                    SlorunFeedback(title: "Check segment", message: issue, kind: .warning)
                }
            }
        }
        .navigationTitle("Edit Segment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    onDone(builtSegment)
                    dismiss()
                }
                .disabled(!builtSegment.isValid)
            }
        }
    }
}

// MARK: - Repeat Group Editor

struct RepeatGroupEditorView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dismiss) private var dismiss

    @State private var group: WorkoutRepeatGroup
    @State private var editingSegmentID: UUID?
    let onDone: (WorkoutRepeatGroup) -> Void

    init(group: WorkoutRepeatGroup, onDone: @escaping (WorkoutRepeatGroup) -> Void) {
        _group = State(initialValue: group)
        self.onDone = onDone
    }

    var body: some View {
        Form {
            Section("Repetitions") {
                Stepper(
                    "Repeat \(group.repetitions) times",
                    value: $group.repetitions,
                    in: WorkoutRepeatGroup.validRepetitionRange
                )
            }

            Section {
                ForEach(group.segments) { segment in
                    Button {
                        editingSegmentID = segment.id
                    } label: {
                        WorkoutBlockRow(block: .segment(segment), format: format)
                            .foregroundStyle(.primary)
                    }
                }
                .onDelete { offsets in
                    group.segments.remove(atOffsets: offsets)
                }
                .onMove { source, destination in
                    group.segments.move(fromOffsets: source, toOffset: destination)
                }

                Button {
                    let segment = WorkoutSegment(role: .recovery, target: .duration(seconds: 60))
                    group.segments.append(segment)
                    editingSegmentID = segment.id
                } label: {
                    Label("Add Segment to Group", systemImage: "plus.circle")
                }
                .disabled(group.segments.count >= WorkoutRepeatGroup.maxSegmentsPerGroup)
            } header: {
                HStack {
                    Text("Repeated segments")
                    Spacer()
                    EditButton().font(.subheadline)
                }
            }

            if let issue = group.validationIssue {
                Section {
                    SlorunFeedback(title: "Check repetition group", message: issue, kind: .warning)
                }
            }
        }
        .navigationTitle("Repetition Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    onDone(group)
                    dismiss()
                }
                .disabled(!group.isValid)
            }
        }
        .sheet(item: segmentBinding) { segment in
            NavigationStack {
                SegmentEditorView(segment: segment) { updated in
                    if let idx = group.segments.firstIndex(where: { $0.id == updated.id }) {
                        group.segments[idx] = updated
                    }
                }
            }
        }
    }

    private var segmentBinding: Binding<WorkoutSegment?> {
        Binding(
            get: { group.segments.first(where: { $0.id == editingSegmentID }) },
            set: { if $0 == nil { editingSegmentID = nil } }
        )
    }
}

// MARK: - Formatting Helpers

extension DistanceFormat {
    func workoutTargetDescription(_ target: WorkoutTarget) -> String {
        switch target {
        case .duration(let seconds):
            return DistanceFormat.clock(seconds)
        case .distance(let meters):
            if unit == .kilometers && meters < 1_000 {
                return "\(Int(meters.rounded())) m"
            }
            return distance(meters: meters)
        case .manual:
            return String(localized: "Manual")
        }
    }
}
