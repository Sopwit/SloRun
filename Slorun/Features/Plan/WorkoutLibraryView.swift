import SwiftUI

struct WorkoutLibraryView: View {
    @Environment(RunStore.self) private var store
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    @Environment(\.distanceFormat) private var format
    @State private var creating = false

    private var library: WorkoutLibraryStore { store.workoutLibrary }

    var body: some View {
        List {
            if let error = library.error {
                Section {
                    SlorunFeedback(title: "Library unavailable", message: error, kind: .error)
                    Button("Retry") { library.refresh() }
                }
            }
            if library.invalidWorkoutCount > 0 {
                Section {
                    Text("\(library.invalidWorkoutCount) saved workout records could not be read. Your data has been retained.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button { creating = true } label: {
                    Label("Create Custom Workout", systemImage: "plus.circle")
                }
                .frame(minHeight: 44)
            }

            Section("Your workouts") {
                if library.workouts.isEmpty {
                    ContentUnavailableView(
                        "No custom workouts yet",
                        systemImage: "list.bullet.rectangle",
                        description: Text("Create a custom structured workout or duplicate an example template below.")
                    )
                } else {
                    ForEach(library.workouts) { workout in
                        NavigationLink {
                            StructuredWorkoutDetailView(workout: workout)
                        } label: {
                            WorkoutLibraryRow(workout: workout, format: format)
                        }
                    }
                }
            }

            Section {
                ForEach(library.templates) { template in
                    NavigationLink {
                        StructuredWorkoutDetailView(workout: template)
                    } label: {
                        WorkoutLibraryRow(workout: template, format: format)
                    }
                }
            } header: {
                Text("Example templates")
            } footer: {
                Text("Templates are editable configuration examples, not personalized medical or athletic prescriptions. Adjust durations, distances, and pace ranges to suit your own running.")
            }
        }
        .navigationTitle("Workout Library")
        .sheet(isPresented: $creating) {
            NavigationStack { WorkoutBuilderView() }
        }
        .task { library.refresh() }
    }
}

struct WorkoutLibraryRow: View {
    let workout: StructuredWorkout
    let format: DistanceFormat

    var body: some View {
        let summary = workout.summary
        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
            HStack {
                Label(workout.name, systemImage: workout.category.systemImage)
                    .font(.headline)
                if workout.isTemplate {
                    Spacer()
                    Text("Template")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(summaryLine(summary))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func summaryLine(_ summary: StructuredWorkoutSummary) -> String {
        var parts: [String] = [workout.category.title]
        if summary.knownDurationSeconds > 0 {
            parts.append(DistanceFormat.clock(summary.knownDurationSeconds))
        }
        if summary.knownDistanceMeters > 0 {
            parts.append(format.distance(meters: summary.knownDistanceMeters))
        }
        if summary.manualStepCount > 0 {
            parts.append(String(localized: "\(summary.manualStepCount) manual"))
        }
        parts.append(String(localized: "\(summary.stepCount) \(summary.stepCount == 1 ? "step" : "steps")"))
        return parts.joined(separator: " · ")
    }
}

struct StructuredWorkoutSummaryView: View {
    let summary: StructuredWorkoutSummary
    let format: DistanceFormat

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            LabeledContent("Total segments", value: "\(summary.stepCount)")
            if summary.repeatGroupCount > 0 {
                LabeledContent("Repetition groups", value: "\(summary.repeatGroupCount)")
            }
            if summary.knownDurationSeconds > 0 {
                LabeledContent(
                    summary.isPureDuration ? "Total duration" : "Known timed duration",
                    value: DistanceFormat.clock(summary.knownDurationSeconds)
                )
                .monospacedDigit()
            }
            if summary.knownDistanceMeters > 0 {
                LabeledContent(
                    summary.isPureDistance ? "Total distance" : "Known distance targets",
                    value: format.distance(meters: summary.knownDistanceMeters)
                )
                .monospacedDigit()
            }
            if summary.manualStepCount > 0 {
                LabeledContent("Manual segments", value: "\(summary.manualStepCount)")
            }
            if summary.isMixed || summary.distanceStepCount > 0 || summary.manualStepCount > 0 {
                Text("Total finish time depends on your actual running pace for distance and manual segments.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct StructuredWorkoutDetailView: View {
    @Environment(RunStore.self) private var store
    @Environment(AppNavigationRouter.self) private var router: AppNavigationRouter?
    @Environment(RunCheckpointStore.self) private var recovery: RunCheckpointStore?
    @Environment(TrainingRunIntent.self) private var trainingIntent: TrainingRunIntent?
    @Environment(\.distanceFormat) private var format
    @Environment(\.dismiss) private var dismiss

    let workout: StructuredWorkout
    @State private var editing = false
    @State private var editingCopy: StructuredWorkout?
    @State private var confirmsDelete = false
    @State private var actionError: String?

    private var liveWorkout: StructuredWorkout {
        store.workoutLibrary.workout(id: workout.id) ?? workout
    }

    var body: some View {
        let current = liveWorkout
        List {
            Section {
                Label(current.category.title, systemImage: current.category.systemImage)
                    .font(.headline)
                if current.isTemplate {
                    Text("Editable configuration example. Duplicate to customize, or prepare directly.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let notes = current.notes, !notes.isEmpty {
                    Text(notes)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Overview") {
                StructuredWorkoutSummaryView(summary: current.summary, format: format)
            }

            Section("Structure") {
                ForEach(current.blocks) { block in
                    WorkoutBlockRow(block: block, format: format)
                }
            }

            Section("Actions") {
                if trainingIntent != nil {
                    Button {
                        trainingIntent?.prepareStructuredWorkout(current)
                    } label: {
                        Label("Prepare Workout", systemImage: "figure.run")
                    }
                    .frame(minHeight: 44)
                }

                if current.isTemplate {
                    Button {
                        editingCopy = current.duplicated(newName: current.name)
                    } label: {
                        Label("Edit as Custom Copy", systemImage: "pencil")
                    }
                } else {
                    Button {
                        editing = true
                    } label: {
                        Label("Edit Workout", systemImage: "pencil")
                    }
                }

                Button {
                    do {
                        _ = try store.workoutLibrary.duplicate(current)
                        actionError = nil
                    } catch {
                        actionError = error.localizedDescription
                    }
                } label: {
                    Label("Duplicate Workout", systemImage: "doc.on.doc")
                }

                if !current.isTemplate {
                    Button(role: .destructive) {
                        confirmsDelete = true
                    } label: {
                        Label("Delete Workout", systemImage: "trash")
                    }.disabled(router?.isSessionInFlight == true || recovery?.blocksNewRun == true)
                }
            }

            if let actionError {
                Section {
                    SlorunFeedback(title: "Action failed", message: actionError, kind: .error)
                }
            }
        }
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) {
            NavigationStack { WorkoutBuilderView(editing: current) }
        }
        .sheet(item: $editingCopy) { copy in
            NavigationStack { WorkoutBuilderView(editing: copy) }
        }
        .confirmationDialog(
            "Delete \"\(current.name)\"? Completed runs that used this workout will keep their original snapshot.",
            isPresented: $confirmsDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Workout", role: .destructive) {
                guard router?.isSessionInFlight != true, recovery?.blocksNewRun != true else {
                    actionError = String(localized: "Finish the active run or review the interrupted run before managing stored activities.")
                    return
                }
                do {
                    try store.workoutLibrary.delete(current.id)
                    dismiss()
                } catch {
                    actionError = error.localizedDescription
                }
            }
        }
    }
}

struct StructuredWorkoutPickerSheet: View {
    @Environment(RunStore.self) private var store
    @Environment(\.distanceFormat) private var format
    @Environment(\.dismiss) private var dismiss
    let onSelect: (StructuredWorkout) -> Void

    var body: some View {
        List {
            if !store.workoutLibrary.workouts.isEmpty {
                Section("Your workouts") {
                    ForEach(store.workoutLibrary.workouts) { workout in
                        Button {
                            dismiss()
                            onSelect(workout)
                        } label: {
                            WorkoutLibraryRow(workout: workout, format: format)
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
            Section("Example templates") {
                ForEach(store.workoutLibrary.templates) { template in
                    Button {
                        dismiss()
                        onSelect(template)
                    } label: {
                        WorkoutLibraryRow(workout: template, format: format)
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .navigationTitle("Choose Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }
}
