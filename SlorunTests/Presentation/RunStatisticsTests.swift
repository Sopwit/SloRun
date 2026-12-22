import Foundation
import Testing
@testable import Slorun

@MainActor
struct RunStatisticsTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }
    func date(_ month: Int, _ day: Int, hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    func entry(_ date: Date, kilometers: Double, sample: Bool = false) -> RunHistoryEntry {
        let id = UUID()
        let run = RecordedRun(startedAt: date, endedAt: date.addingTimeInterval(600),
                              metrics: RunMetrics(distanceMeters: kilometers * 1000, activeSeconds: 600,
                                                  currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false),
                              route: [], splits: [])
        var snapshot = RunSessionSnapshot(recorded: run)
        snapshot.isSample = sample; snapshot.storedID = id
        return RunHistoryEntry(id: id, snapshot: snapshot, fastestKilometerSeconds: nil)
    }

    @Test func weeklyMonthlyCountsDailyBucketsAndSampleExclusion() {
        let now = date(10, 7, hour: 15)
        let entries = [entry(date(10, 5), kilometers: 3), entry(date(10, 7), kilometers: 2),
                       entry(date(10, 1), kilometers: 4), entry(date(9, 30), kilometers: 8),
                       entry(date(10, 6), kilometers: 100, sample: true), entry(date(10, 8), kilometers: 20)]
        let week = RunStatistics.period(.week, history: entries, now: now, calendar: calendar)
        let month = RunStatistics.period(.month, history: entries, now: now, calendar: calendar)
        #expect(week.start == date(10, 5, hour: 0))
        #expect(week.totalDistance == 5)
        #expect(week.runs.count == 2)
        #expect(week.distances.map(\.kilometers) == [3, 0, 2])
        #expect(month.totalDistance == 9)
        #expect(month.runs.count == 3)
        #expect(month.distances.reduce(0) { $0 + $1.kilometers } == 9)
        #expect(month.distances.count == 7)
        #expect(week.comparisonDistance == nil)
        #expect(RunStatistics.longestRun(entries) == 20)
    }

    @Test func emptyHistoryHasNoFabricatedRecordsOrComparisons() {
        for period in ProgressPeriod.allCases {
            let summary = RunStatistics.period(period, history: [], now: date(10, 7), calendar: calendar)
            #expect(summary.runs.isEmpty)
            #expect(summary.totalDistance == 0)
            #expect(summary.distances.allSatisfy { $0.kilometers == 0 })
            #expect(summary.comparisonDistance == nil)
        }
        #expect(RunStatistics.longestRun([]) == nil)
        #expect(RunStatistics.fastestKilometer([]) == nil)
        #expect(RunStatistics.longestRun([entry(date(10, 7), kilometers: 100, sample: true)]) == nil)
    }

    @Test func comparisonRequiresHistoryReachingThePreviousPeriodAndActualRuns() {
        let now = date(10, 7, hour: 15)
        let history = [entry(date(9, 20), kilometers: 10), entry(date(9, 28), kilometers: 2),
                       entry(date(9, 30), kilometers: 3), entry(date(10, 2), kilometers: 50),
                       entry(date(10, 5), kilometers: 4)]
        let summary = RunStatistics.period(.week, history: history, now: now, calendar: calendar)
        #expect(summary.totalDistance == 4)
        #expect(summary.comparisonDistance == 5)
        #expect(RunStatistics.period(.month, history: history, now: now, calendar: calendar).comparisonDistance == nil)
    }

    @Test func calendarBoundariesHandleLocalMidnightAndDST() {
        var local = calendar
        local.timeZone = TimeZone(identifier: "America/New_York")!
        let now = local.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12))!
        let monday = local.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0))!
        let entries = [entry(monday.addingTimeInterval(-1), kilometers: 3), entry(monday, kilometers: 2)]
        let week = RunStatistics.period(.week, history: entries, now: now, calendar: local)
        let month = RunStatistics.period(.month, history: entries, now: now, calendar: local)
        #expect(week.totalDistance == 2)
        #expect(week.runs.count == 1)
        #expect(month.totalDistance == 5)
        #expect(month.distances.count == 9)
    }

    @Test func productionProgressTypesRemainIndependentOfDemoFixtures() {
        let sampleDate = date(10, 7, hour: 0)
        let sample = DistanceSample(date: sampleDate, kilometers: 4.2)
        #expect(sample.id == sampleDate)
        #expect(sample == DistanceSample(date: sampleDate, kilometers: 4.2))
        #expect(ProgressPeriod.allCases == [.week, .month])
        #expect(!ProgressPeriod.week.title.isEmpty)
        #expect(!ProgressPeriod.month.title.isEmpty)
    }
}
