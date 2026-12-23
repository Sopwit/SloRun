import SwiftUI

/// Native calendar grid showing recorded running days, multi-run indicators, daily distances,
/// and direct drill-down into saved activities (Task 9).
///
/// Accessibility & Honesty Rules:
/// - Respects `Calendar.current` locale and `firstWeekday`.
/// - Never relies on color alone: active days display numeric distance + bold typography + multi-run count badge (`2×`).
/// - Optional cell shading represents recorded distance relative to the month's longest day and never implies physiological load.
/// - Adapts cleanly to Accessibility Dynamic Type sizes with a non-clipped list layout.
struct ActivityCalendarSection: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.calendar) private var environmentCalendar

    let summaries: [AnalyticsRunSummary]
    var now: Date = .now

    @State private var displayedMonthAnchor: Date = .now
    @State private var selectedDayDate: Date? = nil
    @State private var didInitializeMonth = false

    private var monthData: AnalyticsCalendarMonth {
        RunStatistics.calendarMonth(
            containing: displayedMonthAnchor,
            summaries: summaries,
            now: now,
            calendar: environmentCalendar
        )
    }

    private var isViewingCurrentMonth: Bool {
        environmentCalendar.isDate(displayedMonthAnchor, equalTo: now, toGranularity: .month)
    }

    private var selectedDay: AnalyticsCalendarDay? {
        guard let selectedDayDate else { return nil }
        let normalized = environmentCalendar.startOfDay(for: selectedDayDate)
        return monthData.cells.first { $0.date == normalized }
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        SlorunSection("Activity Calendar") {
            VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                monthNavigationHeader

                monthSummaryLine

                if dynamicTypeSize.isAccessibilitySize {
                    accessibilityMonthList
                } else {
                    calendarGrid
                    Text("Cell shading and labels reflect actual recorded distance and run count, not physiological training load.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let day = selectedDay {
                    selectedDayCard(day)
                }
            }
        }
        .onAppear {
            if !didInitializeMonth {
                displayedMonthAnchor = now
                let todayStart = environmentCalendar.startOfDay(for: now)
                if summaries.contains(where: { environmentCalendar.startOfDay(for: $0.startedAt) == todayStart }) {
                    selectedDayDate = todayStart
                }
                didInitializeMonth = true
            }
        }
    }

    private var monthNavigationHeader: some View {
        HStack {
            Button {
                shiftMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(minWidth: SlorunLayout.minimumTarget, minHeight: SlorunLayout.minimumTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous month")

            Spacer()

            VStack(spacing: 2) {
                Text(monthData.monthStart, format: .dateTime.month(.wide).year())
                    .font(.headline)
                if !isViewingCurrentMonth {
                    Button("Jump to Current Month") {
                        displayedMonthAnchor = now
                        selectedDayDate = environmentCalendar.startOfDay(for: now)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                }
            }

            Spacer()

            Button {
                shiftMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(minWidth: SlorunLayout.minimumTarget, minHeight: SlorunLayout.minimumTarget)
            }
            .buttonStyle(.plain)
            .disabled(isViewingCurrentMonth)
            .opacity(isViewingCurrentMonth ? 0.35 : 1)
            .accessibilityLabel("Next month")
        }
    }

    private var monthSummaryLine: some View {
        HStack {
            if monthData.totalRunsCount == 0 {
                Text("No saved runs in \(monthData.monthStart.formatted(.dateTime.month(.wide))).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(format.distance(meters: monthData.totalDistanceMeters)) · \(monthData.totalRunsCount) \(monthData.totalRunsCount == 1 ? "run" : "runs") across \(monthData.activeDaysCount) \(monthData.activeDaysCount == 1 ? "day" : "days")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var calendarGrid: some View {
        SlorunCard {
            LazyVGrid(columns: gridColumns, spacing: 6) {
                ForEach(Array(monthData.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }

                ForEach(monthData.cells) { cell in
                    calendarCellButton(cell)
                }
            }
        }
    }

    private func calendarCellButton(_ cell: AnalyticsCalendarDay) -> some View {
        let isSelected = selectedDay?.date == cell.date
        let intensity = cellIntensity(for: cell)

        return Button {
            selectedDayDate = cell.date
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    Text("\(cell.dayNumber)")
                        .font(cell.hasActivity ? .subheadline.weight(.bold) : .subheadline)
                        .foregroundStyle(dayTextColor(cell: cell, isSelected: isSelected))
                    if cell.runCount > 1 {
                        Text("\(cell.runCount)×")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(isSelected ? Color.white : SlorunTheme.accent)
                    }
                }

                if cell.hasActivity && cell.isCurrentMonth {
                    Text(compactDistanceText(meters: cell.totalDistanceMeters))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.95) : .primary)
                } else {
                    Text(cell.isToday ? "•" : " ")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSelected ? Color.white : SlorunTheme.accent)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: SlorunRadius.compact)
                    .fill(cellBackground(cell: cell, isSelected: isSelected, intensity: intensity))
            )
            .overlay {
                if cell.isToday {
                    RoundedRectangle(cornerRadius: SlorunRadius.compact)
                        .strokeBorder(isSelected ? Color.white : SlorunTheme.accent, lineWidth: 1.75)
                } else if cell.hasActivity && cell.isCurrentMonth {
                    RoundedRectangle(cornerRadius: SlorunRadius.compact)
                        .strokeBorder(SlorunTheme.accent.opacity(0.45), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(cell.isCurrentMonth ? 1.0 : 0.35)
        .accessibilityLabel(accessibilityLabel(for: cell))
        .accessibilityHint("Shows activities recorded on this date.")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var accessibilityMonthList: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            let activeOrToday = monthData.cells.filter { $0.isCurrentMonth && ($0.hasActivity || $0.isToday) }
            if activeOrToday.isEmpty {
                Text("No active running days recorded in this month.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(activeOrToday) { cell in
                    Button {
                        selectedDayDate = cell.date
                    } label: {
                        SlorunCard {
                            HStack {
                                Text(cell.date, format: .dateTime.month(.abbreviated).day().weekday(.abbreviated))
                                    .font(.headline)
                                if cell.isToday {
                                    Text("Today")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(SlorunTheme.accent)
                                }
                                Spacer()
                                if cell.hasActivity {
                                    Text("\(format.distance(meters: cell.totalDistanceMeters)) · \(cell.runCount) \(cell.runCount == 1 ? "run" : "runs")")
                                        .monospacedDigit()
                                } else {
                                    Text("No runs")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func selectedDayCard(_ day: AnalyticsCalendarDay) -> some View {
        SlorunCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.date, format: .dateTime.weekday(.wide).month(.abbreviated).day().year())
                        .font(.headline)
                    if day.isToday {
                        Text("Today")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SlorunTheme.accent)
                    }
                }
                Spacer()
                if day.hasActivity {
                    Text(format.distance(meters: day.totalDistanceMeters))
                        .font(.headline)
                        .monospacedDigit()
                }
            }

            if day.runs.isEmpty {
                Text(day.isFuture ? "Future date." : "No saved runs on this day.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(day.runCount) saved \(day.runCount == 1 ? "run" : "runs") · Active time \(DistanceFormat.clock(day.totalActiveSeconds))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                ForEach(day.runs) { run in
                    NavigationLink {
                        StoredRunDetailView(id: run.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(run.primaryDisplayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(run.startedAt.formatted(date: .omitted, time: .shortened)) · \(format.distance(meters: run.distanceMeters)) · \(DistanceFormat.clock(run.activeSeconds))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, SlorunSpacing.extraSmall)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func shiftMonth(by offset: Int) {
        if let shifted = environmentCalendar.date(byAdding: .month, value: offset, to: monthData.monthStart) {
            displayedMonthAnchor = shifted
            selectedDayDate = nil
        }
    }

    private func cellIntensity(for cell: AnalyticsCalendarDay) -> Double {
        guard cell.hasActivity, cell.isCurrentMonth, monthData.maxDailyDistanceMeters > 0 else { return 0 }
        let ratio = min(1.0, max(0.0, cell.totalDistanceMeters / monthData.maxDailyDistanceMeters))
        return 0.10 + ratio * 0.22
    }

    private func cellBackground(cell: AnalyticsCalendarDay, isSelected: Bool, intensity: Double) -> Color {
        if isSelected {
            return SlorunTheme.accent
        }
        if cell.hasActivity && cell.isCurrentMonth {
            return SlorunTheme.accent.opacity(intensity)
        }
        return Color.clear
    }

    private func dayTextColor(cell: AnalyticsCalendarDay, isSelected: Bool) -> Color {
        if isSelected { return .white }
        if !cell.isCurrentMonth { return .secondary }
        if cell.isFuture { return .secondary }
        return .primary
    }

    private func compactDistanceText(meters: Double) -> String {
        let val = format.value(meters: meters)
        let decimals = val >= 10 ? 1 : 1
        return val.formatted(.number.locale(format.locale).precision(.fractionLength(decimals)))
    }

    private func accessibilityLabel(for cell: AnalyticsCalendarDay) -> String {
        let dateStr = cell.date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        let todayPrefix = cell.isToday ? String(localized: "Today, ") : ""
        if cell.runs.isEmpty {
            return "\(todayPrefix)\(dateStr), " + String(localized: "no saved runs")
        }
        let runWord = cell.runCount == 1 ? String(localized: "run") : String(localized: "runs")
        return "\(todayPrefix)\(dateStr), \(cell.runCount) \(runWord), \(format.distance(meters: cell.totalDistanceMeters))"
    }
}
