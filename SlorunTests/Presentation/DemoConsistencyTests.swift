import Foundation
import Testing
@testable import Slorun

@MainActor
struct DemoConsistencyTests {
    @Test func periodsAgreeWithHistoryAndDailyValues() {
        let week = ProgressDemoData.period(.week)
        let month = ProgressDemoData.period(.month)
        #expect(week.runs.count == 2)
        #expect(month.runs.count == 3)
        #expect(abs(week.totalDistance - 8.42) < 0.001)
        #expect(abs(month.totalDistance - 15.42) < 0.001)
        for period in [week, month] {
            #expect(abs(period.distances.reduce(0) { $0 + $1.kilometers } - period.totalDistance) < 0.001)
            #expect(period.distances.allSatisfy { $0.date >= period.start && $0.date <= period.end })
        }
    }
    @Test func agendaIsOrderedAndTodayIsUnique() {
        #expect(RunDemoData.sample.date == PlanDemoData.today)
        let workouts = PlanDemoData.week.workouts
        #expect(workouts.map(\.date) == workouts.map(\.date).sorted())
        #expect(workouts.filter { $0.status == .today }.count == 1)
        #expect(PlanDemoData.week.today?.date == PlanDemoData.today)
        #expect(PlanDemoData.week.plannedMinutes == 148)
        #expect(ProfileDemoData.runner.weeklyGoalKilometers == ProgressDemoData.weeklyGoalKilometers)
    }
    @Test func recentRunTotalsAgreeWithSplits() {
        for run in RunDemoData.recent {
            #expect(run.splits.reduce(0) { $0 + $1.durationSeconds } == run.elapsedSeconds)
            #expect(abs(run.splits.reduce(0) { $0 + $1.distanceKilometers } - run.distanceKilometers) < 0.001)
        }
    }
}
