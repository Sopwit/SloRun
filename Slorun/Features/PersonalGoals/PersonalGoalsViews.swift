import SwiftUI

/// Concise weekly personal target progress card displayed on Home and Progress when the user opted into at least one target.
struct PersonalWeeklyGoalsCard: View {
    @Environment(\.distanceFormat) private var format
    let report: PersonalWeeklyGoalProgressReport
    var showsConfigureLink: Bool = true

    var body: some View {
        if report.hasConfiguredTargets {
            SlorunCard {
                HStack(alignment: .firstTextBaseline) {
                    SlorunSectionHeading("Weekly Personal Targets")
                    Spacer()
                    Text("\(report.reachedTargetsCount) of \(report.configuredTargetsCount) reached")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if let distance = report.distanceProgress {
                    targetProgressRow(
                        title: String(localized: "Weekly distance"),
                        valueSummary: "\(format.distance(meters: distance.actual)) / \(format.distance(meters: distance.target))",
                        detail: distance.isReached
                            ? String(localized: "Target reached")
                            : String(localized: "\(format.distance(meters: distance.remaining)) remaining this week"),
                        fraction: distance.fraction,
                        isReached: distance.isReached
                    )
                }

                if let duration = report.durationProgress {
                    targetProgressRow(
                        title: String(localized: "Weekly active time"),
                        valueSummary: "\(DistanceFormat.clock(duration.actual)) / \(DistanceFormat.clock(duration.target))",
                        detail: duration.isReached
                            ? String(localized: "Target reached")
                            : String(localized: "\(DistanceFormat.clock(duration.remaining)) remaining this week"),
                        fraction: duration.fraction,
                        isReached: duration.isReached
                    )
                }

                if let count = report.runCountProgress {
                    targetProgressRow(
                        title: String(localized: "Weekly runs"),
                        valueSummary: "\(count.actual) / \(count.target)",
                        detail: count.isReached
                            ? String(localized: "Target reached")
                            : String(localized: "\(count.remaining) remaining this week"),
                        fraction: count.fraction,
                        isReached: count.isReached
                    )
                }

                if showsConfigureLink {
                    NavigationLink("Edit Personal Targets") {
                        PersonalGoalsSettingsView()
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private func targetProgressRow(
        title: String,
        valueSummary: String,
        detail: String,
        fraction: Double,
        isReached: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(valueSummary)
                    .font(.subheadline)
                    .monospacedDigit()
            }
            SwiftUI.ProgressView(value: fraction)
                .tint(isReached ? SlorunTheme.success : SlorunTheme.accent)
                .accessibilityLabel(title)
                .accessibilityValue("\(valueSummary), \(detail)")

            HStack(spacing: 4) {
                Image(systemName: isReached ? "checkmark.circle.fill" : "clock")
                    .font(.caption2)
                    .foregroundStyle(isReached ? SlorunTheme.success : .secondary)
                    .accessibilityHidden(true)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.top, 2)
    }
}

/// Weekly targets are saved only after the user enters and confirms values.
struct PersonalGoalsSettingsView: View {
    @Environment(RunStore.self) private var store
    @Environment(RunPreferences.self) private var preferences
    @Environment(\.distanceFormat) private var format
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @FocusState private var field: Field?
    @State private var distance = ""
    @State private var duration = ""
    @State private var count = ""
    @State private var error: LocalizedStringKey?
    @State private var loaded = false

    private enum Field { case distance, duration, count }

    var body: some View {
        Form {
            Section {
                Text("Weekly targets use your saved activities in the current calendar week. Each target is optional.")
            }
            if store.historyError == nil && preferences.personalGoals.hasAnyTarget {
                Section {
                    PersonalWeeklyGoalsCard(
                        report: PersonalGoalEvaluator.evaluateCurrentWeek(
                            goals: preferences.personalGoals, history: store.history,
                            plans: store.training.plans, calendar: calendar
                        ),
                        showsConfigureLink: false
                    )
                }
            }
            Section {
                TextField("Weekly distance (\(format.unit.symbol))", text: $distance)
                    .keyboardType(.decimalPad).focused($field, equals: .distance)
                TextField("Weekly active time (minutes)", text: $duration)
                    .keyboardType(.decimalPad).focused($field, equals: .duration)
                TextField("Weekly run count", text: $count)
                    .keyboardType(.numberPad).focused($field, equals: .count)
            } footer: {
                Text("Leave a field blank to clear its target. Use 1–500 km (or equivalent), 5–3,000 minutes, or 1–21 runs.")
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            Button("Save Weekly Targets", action: save)
        }
        .navigationTitle("Personal Targets")
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { field = nil } } }
        .onAppear(perform: load)
    }

    private var numberFormat: FloatingPointFormatStyle<Double> {
        .number.locale(locale).grouping(.never).precision(.fractionLength(0...6))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let saved = preferences.personalGoals
        distance = saved.weeklyDistanceMeters.map { ($0 / format.unit.meters).formatted(numberFormat) } ?? ""
        duration = saved.weeklyActiveDurationSeconds.map { ($0 / 60).formatted(numberFormat) } ?? ""
        count = saved.weeklyRunCount.map { $0.formatted(.number.locale(locale).grouping(.never)) } ?? ""
    }

    private func save() {
        let parse = numberFormat.parseStrategy
        let fields = [distance, duration, count].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let values = fields.map { try? parse.parse($0) }
        let rawCount = values[2].flatMap { Int(exactly: $0) }
        let previous = preferences.personalGoals
        let goal = PersonalRunningGoals(
            weeklyDistanceMeters: distance == previous.weeklyDistanceMeters.map { ($0 / format.unit.meters).formatted(numberFormat) }
                ? previous.weeklyDistanceMeters : values[0].map { $0 * format.unit.meters },
            weeklyActiveDurationSeconds: duration == previous.weeklyActiveDurationSeconds.map { ($0 / 60).formatted(numberFormat) }
                ? previous.weeklyActiveDurationSeconds : values[1].map { $0 * 60 },
            weeklyRunCount: rawCount
        )
        guard goal.activeTargetCount == fields.filter({ !$0.isEmpty }).count else {
            error = "Enter a value in the stated range for each target."
            return
        }
        preferences.personalGoals = goal
        error = nil
        field = nil
    }
}
