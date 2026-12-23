import SwiftUI

struct RunHistoryView: View {
    @Environment(RunStore.self) private var store
    @Environment(\.distanceFormat) private var format
    @Environment(\.calendar) private var environmentCalendar

    @State private var query = RunHistoryFilterQuery()
    @State private var showingFilterSheet = false
    @State private var now: Date = .now

    private var filteredEntries: [RunHistoryEntry] {
        RunStatistics.filterHistory(
            store.history,
            query: query,
            plans: store.training.plans,
            format: format,
            now: now,
            calendar: environmentCalendar
        )
    }

    private var associationLabelByRunID: [UUID: String] {
        var result: [UUID: String] = [:]
        for plan in store.training.plans where plan.lifecycle != .draft {
            for workout in plan.workouts where workout.kind != .rest {
                if let rid = workout.runID {
                    result[rid] = String(localized: "Planned · \(plan.title) (\(workout.kind.title))")
                }
            }
        }
        return result
    }

    var body: some View {
        List {
            RunStoreNotice()

            if !store.history.isEmpty && !query.isDefault {
                activeFilterBannerSection
            }

            if store.history.isEmpty, store.historyError == nil {
                ContentUnavailableView(
                    "No saved runs",
                    systemImage: "figure.run",
                    description: Text("Start a run from the Run tab. Completed runs will appear here.")
                )
            } else if filteredEntries.isEmpty, store.historyError == nil {
                ContentUnavailableView {
                    Label("No matching runs", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("No saved runs match your active filters or metadata search.")
                } actions: {
                    Button("Reset Filters") {
                        query.reset()
                    }
                    .buttonStyle(SlorunSecondaryButtonStyle())
                }
            } else {
                Section {
                    ForEach(filteredEntries) { entry in
                        NavigationLink {
                            StoredRunDetailView(id: entry.id)
                        } label: {
                            RunSummaryRow(
                                run: entry.snapshot,
                                associatedPlanTitle: associationLabelByRunID[entry.id]
                            )
                        }
                    }
                } footer: {
                    if !store.history.isEmpty {
                        Text("Search matches recorded workout names, linked training plans, goal categories, and calendar dates.")
                    }
                }
            }
        }
        .navigationTitle("Run History")
        .searchable(
            text: $query.metadataSearchText,
            prompt: Text("Workout name, plan, or date")
        )
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if store.history.count >= 2 {
                    NavigationLink {
                        RunComparisonView()
                    } label: {
                        Label("Compare Runs", systemImage: "arrow.left.arrow.right")
                    }
                }

                Menu {
                    Picker("Sort By", selection: $query.sortOrder) {
                        ForEach(RunHistorySortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .disabled(store.history.isEmpty)

                Button {
                    showingFilterSheet = true
                } label: {
                    Label(
                        "Filter",
                        systemImage: query.hasActiveFilters
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle"
                    )
                }
                .disabled(store.history.isEmpty)
            }
        }
        .sheet(isPresented: $showingFilterSheet) {
            NavigationStack {
                RunHistoryFilterSheet(query: $query)
            }
        }
        .refreshable {
            now = .now
            store.refresh()
        }
        .onAppear {
            now = .now
        }
    }

    private var activeFilterBannerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                HStack {
                    Text("Showing \(filteredEntries.count) of \(store.history.count) saved runs")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    Button("Reset") {
                        query.reset()
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                }

                Text(activeFilterDescriptions.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, SlorunSpacing.extraSmall)
        }
    }

    private var activeFilterDescriptions: [String] {
        var tags: [String] = []
        if query.sortOrder != .mostRecent {
            tags.append(String(localized: "Sorted by \(query.sortOrder.title)"))
        }
        if query.dateFilter != .allDates {
            tags.append(query.dateFilter.title)
        }
        if let cat = query.category {
            tags.append(cat.title)
        }
        if query.distanceFilter != .any {
            tags.append(query.distanceFilter.title(using: format))
        }
        if query.goalOutcome != .any {
            tags.append(query.goalOutcome.title)
        }
        let trimmed = query.metadataSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            tags.append("\"\(trimmed)\"")
        }
        return tags
    }
}

// MARK: - Filter Sheet (Task 10)

private struct RunHistoryFilterSheet: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dismiss) private var dismiss
    @Binding var query: RunHistoryFilterQuery

    private enum DatePreset: String, CaseIterable, Identifiable {
        case allDates
        case thisWeek
        case thisMonth
        case thisYear
        case custom

        var id: String { rawValue }
        var title: String {
            switch self {
            case .allDates: String(localized: "All Dates")
            case .thisWeek: String(localized: "This Week")
            case .thisMonth: String(localized: "This Month")
            case .thisYear: String(localized: "This Year")
            case .custom: String(localized: "Custom Range")
            }
        }
    }

    @State private var datePreset: DatePreset = .allDates
    @State private var customStart: Date = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
    @State private var customEnd: Date = .now
    @State private var minDistanceText: String = ""
    @State private var maxDistanceText: String = ""

    var body: some View {
        Form {
            Section("Date Range") {
                Picker("Period", selection: $datePreset) {
                    ForEach(DatePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                if datePreset == .custom {
                    DatePicker("From", selection: $customStart, displayedComponents: .date)
                    DatePicker("To", selection: $customEnd, displayedComponents: .date)
                }
            }

            Section("Run Category") {
                Picker("Category", selection: $query.category) {
                    Text("All Categories").tag(AnalyticsRunCategory?.none)
                    ForEach(AnalyticsRunCategory.allCases, id: \.self) { category in
                        Text(category.title).tag(Optional(category))
                    }
                }
            }

            Section("Distance (\(format.unit.symbol))") {
                Picker("Distance Range", selection: $query.distanceFilter) {
                    ForEach(RunHistoryDistanceFilter.allCases) { distFilter in
                        Text(distFilter.title(using: format)).tag(distFilter)
                    }
                }
                if query.distanceFilter == .custom {
                    TextField("Minimum (\(format.unit.symbol))", text: $minDistanceText)
                        .keyboardType(.decimalPad)
                    TextField("Maximum (\(format.unit.symbol))", text: $maxDistanceText)
                        .keyboardType(.decimalPad)
                }
            }

            Section("Goal Outcome") {
                Picker("Outcome", selection: $query.goalOutcome) {
                    ForEach(RunHistoryGoalOutcomeFilter.allCases) { outcome in
                        Text(outcome.title).tag(outcome)
                    }
                }
            }

            Section("Sort Order") {
                Picker("Sort By", selection: $query.sortOrder) {
                    ForEach(RunHistorySortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
            }

            Section {
                Button("Reset All Filters", role: .destructive) {
                    query.reset()
                    datePreset = .allDates
                    minDistanceText = ""
                    maxDistanceText = ""
                }
                .disabled(query.isDefault)
            }
        }
        .navigationTitle("Filter History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    applyTransientFields()
                    dismiss()
                }
            }
        }
        .onAppear {
            hydrateFromQuery()
        }
        .onChange(of: datePreset) { _, _ in applyTransientFields() }
        .onChange(of: customStart) { _, _ in applyTransientFields() }
        .onChange(of: customEnd) { _, _ in applyTransientFields() }
        .onChange(of: minDistanceText) { _, _ in applyTransientFields() }
        .onChange(of: maxDistanceText) { _, _ in applyTransientFields() }
    }

    private func hydrateFromQuery() {
        switch query.dateFilter {
        case .allDates: datePreset = .allDates
        case .thisWeek: datePreset = .thisWeek
        case .thisMonth: datePreset = .thisMonth
        case .thisYear: datePreset = .thisYear
        case .custom(let s, let e):
            datePreset = .custom
            customStart = s
            customEnd = e
        }
        if let minM = query.customMinDistanceMeters {
            minDistanceText = format.value(meters: minM).formatted(.number.precision(.fractionLength(0...2)))
        }
        if let maxM = query.customMaxDistanceMeters {
            maxDistanceText = format.value(meters: maxM).formatted(.number.precision(.fractionLength(0...2)))
        }
    }

    private func applyTransientFields() {
        switch datePreset {
        case .allDates: query.dateFilter = .allDates
        case .thisWeek: query.dateFilter = .thisWeek
        case .thisMonth: query.dateFilter = .thisMonth
        case .thisYear: query.dateFilter = .thisYear
        case .custom: query.dateFilter = .custom(start: customStart, end: customEnd)
        }

        if query.distanceFilter == .custom {
            query.customMinDistanceMeters = parseUnitDistance(minDistanceText)
            query.customMaxDistanceMeters = parseUnitDistance(maxDistanceText)
        } else {
            query.customMinDistanceMeters = nil
            query.customMaxDistanceMeters = nil
        }
    }

    private func parseUnitDistance(_ raw: String) -> Double? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty, let value = Double(normalized), value.isFinite, value >= 0 else { return nil }
        return value * format.unit.meters
    }
}

// MARK: - Store Notice & Stored Detail View

struct RunStoreNotice: View {
    @Environment(RunStore.self) private var store
    var body: some View {
        if store.historyError != nil || store.invalidSummaryCount > 0 {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                if let message = store.historyError {
                    SlorunFeedback(title: "History unavailable", message: message, kind: .error)
                    Button("Retry History") { store.refresh() }.buttonStyle(SlorunSecondaryButtonStyle())
                }
                if store.invalidSummaryCount > 0 {
                    SlorunFeedback(
                        title: "Some runs unavailable",
                        message: "Some saved runs contain unreadable summary data and cannot be shown. Your stored data has not been deleted.",
                        kind: .warning
                    )
                }
            }
        }
    }
}

struct StoredRunDetailView: View {
    let id: UUID
    var done: (() -> Void)? = nil
    @Environment(RunStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigationRouter.self) private var router: AppNavigationRouter?
    @Environment(RunCheckpointStore.self) private var recovery: RunCheckpointStore?
    @State private var snapshot: RunSessionSnapshot?
    @State private var loadError: String?
    @State private var confirmsDelete = false
    @State private var deleteError: String?

    var body: some View {
        Group {
            if let snapshot {
                RunDetailView(snapshot: snapshot, done: done)
            } else if let loadError {
                ContentUnavailableView {
                    Label("Run unavailable", systemImage: "exclamationmark.circle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Retry", action: load).buttonStyle(SlorunSecondaryButtonStyle())
                }
            } else {
                SwiftUI.ProgressView("Loading run…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: id) { load() }
        .onChange(of: store.dataRevision) { load() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if snapshot != nil && store.history.count >= 2 {
                    NavigationLink {
                        RunComparisonView(initialComparisonID: id)
                    } label: {
                        Label("Compare", systemImage: "arrow.left.arrow.right")
                    }
                }
                if snapshot != nil && !store.health.exporting.contains(id) && !protected {
                    Button(role: .destructive) {
                        confirmsDelete = true
                    } label: {
                        Label("Delete Run", systemImage: "trash")
                    }
                }
            }
        }
        .alert("Delete this run?", isPresented: $confirmsDelete) {
            Button("Delete Run", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the saved run, splits, and GPS route from this iPhone. This cannot be undone. Any Apple Health copy remains in Apple Health.")
        }
        .alert("Could not delete run", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func load() {
        do { snapshot = try store.load(id); loadError = nil }
        catch { snapshot = nil; loadError = error.localizedDescription }
    }

    private var protected: Bool { router?.isSessionInFlight == true || recovery?.blocksNewRun == true }

    private func delete() {
        guard !protected, !store.health.exporting.contains(id) else {
            deleteError = String(localized: "Finish the current run or Apple Health export before deleting.")
            return
        }
        do {
            try store.delete(id)
            if let done { done() } else { dismiss() }
        } catch {
            deleteError = String(localized: "The run has not been deleted. Retry when local storage is available.")
        }
    }
}
