import Foundation
import SwiftData
import Testing
@testable import Slorun

@MainActor struct TrainingPlanTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func configuration() -> TrainingConfiguration {
        var config = TrainingConfiguration(); config.startDate = now; config.timeZoneID = "Europe/Istanbul"; return config
    }
    func setup() throws -> (RunStore, TrainingStore) {
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true))
        return (store, store.training)
    }
    @Test(arguments: TrainingExperience.allCases) func deterministicGenerationByExperience(_ experience: TrainingExperience) throws {
        var config = configuration(); config.experience = experience
        let first = try TrainingGenerator.generate(config)
        #expect(first == (try TrainingGenerator.generate(config)))
        #expect(first.count == 28)
        #expect(first.filter { $0.kind != .rest }.count == 12)
        #expect(first.filter { $0.kind != .rest }.allSatisfy { (10...50).contains($0.targetMinutes) })
    }
    @Test(arguments: TrainingGoal.allCases) func supportedGoalsHaveExplicitDurationTargets(_ goal: TrainingGoal) throws {
        var config = configuration(); config.goal = goal; config.experience = .intermediate; config.weeks = 8
        let items = try TrainingGenerator.generate(config)
        #expect(items.filter { $0.kind != .rest }.count == 24)
        #expect(items.filter { $0.kind == .rest }.allSatisfy { $0.targetMinutes == 0 })
        #expect(items.contains { $0.kind == .long } == (goal != .consistency))
    }
    @Test(arguments: [2,3,4,5]) func frequencyAndRecovery(_ frequency: Int) throws {
        var config = configuration(); config.daysPerWeek = frequency
        config.preferredDays = switch frequency { case 2: [2,5]; case 3: [2,4,7]; case 4: [2,3,5,6]; default: [1,2,4,5,6] }
        let items = try TrainingGenerator.generate(config)
        #expect(items.filter { $0.kind != .rest }.count == frequency * config.weeks)
        #expect(items.contains { $0.kind == .recovery } == (frequency >= 4))
    }
    @Test func invalidCombinationsAndCorruptDatesAreRejected() {
        var c = configuration(); c.goal = .tenK
        #expect(c.validationIssue != nil)
        c.goal = .fiveK; #expect(c.validationIssue != nil)
        c.weeks = 8; #expect(c.validationIssue == nil)
        c.daysPerWeek = 2; c.preferredDays = [2,5]; #expect(c.validationIssue != nil)
        c.goal = .endurance; #expect(c.validationIssue != nil)
        c.goal = .consistency; c.preferredDays = [2,2]; #expect(c.validationIssue != nil)
        c.preferredDays = [0,8]; #expect(c.validationIssue != nil)
        c.preferredDays = [2,5]; c.timeZoneID = "Invalid/Zone"; #expect(c.validationIssue != nil)
        c.timeZoneID = "UTC"; c.startDate = Date(timeIntervalSinceReferenceDate: .nan); #expect(c.validationIssue != nil)
        #expect(throws: TrainingGenerator.Invalid.self) { try TrainingGenerator.generate(c) }
    }
    @Test func consecutiveDaysCheckedAcrossWeekBoundary() {
        var c = configuration(); c.preferredDays = [7,1,2]; #expect(c.validationIssue != nil)
        c.daysPerWeek = 5; c.preferredDays = [1,2,3,4,6]; #expect(c.validationIssue != nil)
    }
    @Test func allSupportedDurationsHaveBoundedWorkload() throws {
        for weeks in [4,6,8,12] {
            var c = configuration(); c.weeks = weeks
            let schedule = try TrainingGenerator.generate(c)
            for week in 0..<weeks {
                let targets = schedule.filter { $0.dayOffset / 7 == week && $0.kind != .rest }
                #expect(targets.allSatisfy { $0.targetMinutes <= 23 })
            }
            #expect(schedule.suffix(7).filter { $0.kind != .rest }.map(\.targetMinutes).max()! <= 18)
        }
    }
    @Test(arguments: ["2026-03-07T12:00:00Z", "2026-10-31T12:00:00Z"]) func dstUsesCalendarDays(_ text: String) throws {
        var c = configuration(); c.timeZoneID = "America/New_York"; c.startDate = ISO8601DateFormatter().date(from: text)!
        let schedule = try TrainingGenerator.generate(c)
        for offset in 0..<schedule.count {
            let date = c.date(dayOffset: offset)
            #expect(c.calendar.component(.hour, from: date) == 0)
            #expect(c.calendar.dateComponents([.day], from: c.date(dayOffset: 0), to: date).day == offset)
            #expect((schedule[offset].kind != .rest) == c.preferredDays.contains(c.calendar.component(.weekday, from: date)))
        }
        let intervals = (1..<7).map { c.date(dayOffset: $0).timeIntervalSince(c.date(dayOffset: $0 - 1)) }
        #expect(intervals.contains { $0 != 86400 })
    }
    @Test func statusDayBoundariesAndTimeZoneArePinned() throws {
        let c = configuration()
        let w = TrainingWorkout(id: UUID(), planID: UUID(), dayOffset: 0, kind: .easy, targetMinutes: 15, runID: nil, skipped: false)
        #expect(w.status(configuration: c, validRunIDs: [], now: c.date(dayOffset: 0).addingTimeInterval(-1)) == .upcoming)
        #expect(w.status(configuration: c, validRunIDs: [], now: c.date(dayOffset: 1).addingTimeInterval(-1)) == .today)
        #expect(w.status(configuration: c, validRunIDs: [], now: c.date(dayOffset: 1)) == .missed)
    }
    @Test func activationPauseResumeArchiveAndConflict() throws {
        let (_, training) = try setup()
        let first = try training.create(configuration(), activate: true)
        let second = try training.create(configuration())
        #expect(training.active?.id == first)
        #expect(throws: TrainingStore.Failure.self) { try training.transition(second, to: .active) }
        #expect(throws: TrainingStore.Failure.self) { try training.create(configuration(), activate: true) }
        #expect(training.plans.count == 2)
        try training.transition(first, to: .paused)
        try training.transition(second, to: .active)
        try training.transition(second, to: .archived)
        try training.transition(first, to: .active)
        #expect(training.active?.id == first)
        #expect(throws: TrainingStore.Failure.self) { try training.transition(second, to: .active) }
        #expect(training.plans.count == 2)
    }
    @Test func startedWorkoutIsNotCompleted() throws {
        let (_, training) = try setup(); let id = try training.create(configuration())
        let plan = try #require(training.plans.first { $0.id == id })
        let workout = try #require(plan.workouts.first { $0.kind != .rest })
        let intent = TrainingRunIntent(); intent.prepare(workout)
        #expect(intent.workoutID == workout.id)
        #expect(intent.goal == .duration(seconds: Double(workout.targetMinutes * 60)))
        #expect(plan.completed(validRunIDs: training.validRunIDs, now: now) == 0)
        intent.clear(); #expect(intent.workoutID == nil)
    }
    @Test func associationIsExplicitOneToOneAndReversible() throws {
        let (store, training) = try setup(); _ = try training.create(configuration())
        let workouts = try #require(training.plans.first).workouts.filter { $0.kind != .rest }
        let runID = UUID(); _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
        #expect(training.plans[0].completed(validRunIDs: training.validRunIDs, now: now) == 0)
        try training.associate(workoutID: workouts[0].id, runID: runID)
        try training.associate(workoutID: workouts[0].id, runID: runID)
        #expect(training.plans[0].completed(validRunIDs: training.validRunIDs, now: now) == 1)
        #expect(throws: TrainingStore.Failure.self) { try training.associate(workoutID: workouts[1].id, runID: runID) }
        try training.removeAssociation(workouts[0].id)
        try training.associate(workoutID: workouts[1].id, runID: runID)
        #expect(store.history.count == 1)
        #expect(try store.healthRecord(runID).0 == .notConfigured)
    }
    @Test func restAndMissingRunsCannotBeAssociated() throws {
        let (_, training) = try setup(); _ = try training.create(configuration())
        let plan = try #require(training.plans.first)
        let rest = try #require(plan.workouts.first { $0.kind == .rest })
        #expect(throws: TrainingStore.Failure.self) { try training.associate(workoutID: rest.id, runID: UUID()) }
        #expect(throws: TrainingStore.Failure.self) { try training.setSkipped(rest.id, true) }
        #expect(rest.status(configuration: plan.configuration, validRunIDs: [], now: now) == .rest)
    }
    @Test func deletionAtomicallyRemovesCompletionWithoutHealthChanges() throws {
        let (store, training) = try setup(); _ = try training.create(configuration())
        let w = try #require(training.plans.first?.workouts.first { $0.kind != .rest })
        let runID = UUID(); _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
        try training.associate(workoutID: w.id, runID: runID)
        try store.delete(runID)
        #expect(training.plans[0].completed(validRunIDs: training.validRunIDs, now: now) == 0)
        #expect(training.plans[0].workouts.first { $0.id == w.id }?.runID == nil)
    }
    @Test func skipUndoAndUnrelatedRunDoNotCompleteMissedWorkout() throws {
        let (store, training) = try setup(); _ = try training.create(configuration())
        let w = try #require(training.plans.first?.workouts.first { $0.kind != .rest })
        _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: UUID())
        try training.setSkipped(w.id, true)
        var plan = training.plans[0]
        #expect(plan.workouts.first { $0.id == w.id }?.status(configuration: plan.configuration, validRunIDs: training.validRunIDs, now: now.addingTimeInterval(30*86400)) == .skipped)
        try training.setSkipped(w.id, false); plan = training.plans[0]
        #expect(plan.workouts.first { $0.id == w.id }?.status(configuration: plan.configuration, validRunIDs: training.validRunIDs, now: now.addingTimeInterval(30*86400)) == .missed)
        #expect(plan.completed(validRunIDs: training.validRunIDs, now: now) == 0)
    }
    @Test func diskRestartPreservesPlanConfigurationScheduleLifecycleAndLinks() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("training-\(UUID()).store")
        defer { removeStore(url) }
        let config = configuration(); var planID: UUID!, workoutID: UUID!, runID: UUID!
        do {
            let store = RunStore(container: try RunStore.makeContainer(url: url))
            planID = try store.training.create(config, activate: true)
            workoutID = store.training.plans[0].workouts.first { $0.kind != .rest }!.id
            runID = UUID(); _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
            try store.training.associate(workoutID: workoutID, runID: runID)
            try store.training.transition(planID, to: .paused)
        }
        let reopened = RunStore(container: try RunStore.makeContainer(url: url))
        let plan = try #require(reopened.training.plans.first)
        #expect(plan.id == planID && plan.configuration == config && plan.lifecycle == .paused)
        #expect(plan.workouts.first { $0.id == workoutID }?.runID == runID)
        #expect(plan.completed(validRunIDs: reopened.training.validRunIDs, now: now) == 1)
    }
    @Test func v3DiskMigrationPreservesGoalHealthAndPayload() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v3-training-\(UUID()).store")
        defer { removeStore(url) }
        let run = RunStoreTests().run(), id = UUID(), healthID = UUID()
        do {
            let schema = Schema(versionedSchema: RunSchemaV3.self)
            let c = try ModelContainer(for: schema, configurations: [ModelConfiguration("SlorunRuns", schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(c)
            let content = RunSchemaV3.StoredRunContent(routeData: try RunPayloadCodec.encodeRoute(run.route), splitData: try RunPayloadCodec.encodeSplits(run.splits))
            let row = RunSchemaV3.StoredRun(id: id, run: run, content: content)
            row.goalKindRaw = "duration"; row.goalTarget = 600; row.healthStateRaw = "exported"; row.healthWorkoutID = healthID
            context.insert(row); try context.save()
        }
        let store = RunStore(container: try RunStore.makeContainer(url: url))
        #expect(try store.load(id).recordedRun?.route == run.route)
        #expect(try store.load(id).recordedRun?.splits == run.splits)
        #expect(try store.load(id).recordedRun?.metrics.activeSeconds == run.metrics.activeSeconds)
        #expect(try store.load(id).goal == .duration(seconds: 600))
        #expect(try store.healthRecord(id).1 == healthID)
        #expect(store.training.plans.isEmpty)
        _ = try store.training.create(configuration())
        #expect(store.history.count == 1)
    }
    @Test func corruptMetadataRemainsStoredAndCannotBecomeActive() throws {
        let c = try RunStore.makeContainer(inMemory: true), context = ModelContext(c)
        let id = UUID(), row = StoredPlan(id: id, configuration: Data([0]), createdAt: now)
        row.lifecycleRaw = "active"; context.insert(row); try context.save()
        let store = RunStore(container: c)
        #expect(store.training.invalidPlanCount == 1 && store.training.plans.isEmpty)
        #expect(throws: TrainingStore.Failure.self) { try store.training.create(configuration(), activate: true) }
        #expect(try context.fetchCount(FetchDescriptor<StoredPlan>()) == 1)
    }
    @Test func persistenceFailureRollsBackWholePlanAndCanRetry() throws {
        enum Failure: Error { case disk }
        let c = try RunStore.makeContainer(inMemory: true), context = ModelContext(c)
        context.autosaveEnabled = false
        var fail = true
        let training = TrainingStore(context: context, now: { now }, beforeSave: { if fail { throw Failure.disk } })
        #expect(throws: Failure.self) { try training.create(configuration(), activate: true) }
        #expect(try context.fetchCount(FetchDescriptor<StoredPlan>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<StoredWorkout>()) == 0)
        fail = false; _ = try training.create(configuration(), activate: true)
        #expect(training.plans.count == 1)
    }
    @Test func expiredPlanCannotReactivateAndHasBoundedWeek() throws {
        let c = try RunStore.makeContainer(inMemory: true)
        let training = TrainingStore(context: ModelContext(c), now: { now.addingTimeInterval(40*86400) })
        let id = try training.create(configuration())
        #expect(throws: TrainingStore.Failure.self) { try training.transition(id, to: .active) }
        #expect(training.plans[0].isEnded(now: now.addingTimeInterval(40*86400)))
        #expect(training.plans[0].week(now: now.addingTimeInterval(40*86400)) == 4)
    }
    @Test func homeAndProgressUseSameActualAssociationSummary() throws {
        let (store, training) = try setup(); _ = try training.create(configuration(), activate: true)
        let plan = try #require(training.active)
        let next = try #require(plan.next(validRunIDs: training.validRunIDs, now: now))
        let id = UUID(); _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run(at: now)), id: id)
        try training.associate(workoutID: next.id, runID: id)
        let updated = try #require(training.active)
        #expect(updated.completed(validRunIDs: training.validRunIDs, now: now) == 1)
        #expect(updated.next(validRunIDs: training.validRunIDs, now: now)?.id != next.id)
        #expect(RunStatistics.period(.week, history: store.history, now: now).totalDistance == 2.15)
    }
    @Test func draftRevisionRegeneratesDatesBeforeActivationOnly() throws {
        let (_, training) = try setup()
        let id = try training.create(configuration())
        var edited = configuration(); edited.preferredDays = [3,5,7]
        try training.reviseDraft(id, configuration: edited)
        #expect(training.plans[0].configuration == edited)
        #expect(training.plans[0].workouts.count == 28)
        try training.transition(id, to: .active)
        #expect(throws: TrainingStore.Failure.self) { try training.reviseDraft(id, configuration: configuration()) }
    }
    @Test func archivePreservesLinksAndHealthExportCheckpoint() throws {
        let (store, training) = try setup(); let id = try training.create(configuration(), activate: true)
        let workout = try #require(training.active?.workouts.first { $0.kind != .rest })
        let runID = UUID(), healthID = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
        try store.setHealth(runID, state: .exported, workoutID: healthID)
        try training.associate(workoutID: workout.id, runID: runID)
        try training.transition(id, to: .archived)
        #expect(training.plans[0].completed(validRunIDs: training.validRunIDs, now: now) == 1)
        #expect(try store.healthRecord(runID).0 == .exported)
        #expect(try store.healthRecord(runID).1 == healthID)
        #expect(store.history.count == 1)
    }
    @Test func missingRunReferenceCannotFabricateCompletionAfterRefresh() throws {
        let (store, training) = try setup(); _ = try training.create(configuration())
        let workout = try #require(training.plans.first?.workouts.first { $0.kind != .rest })
        let runID = UUID(); _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
        try training.associate(workoutID: workout.id, runID: runID)
        training.refresh(validRunIDs: [])
        #expect(training.plans[0].completed(validRunIDs: training.validRunIDs, now: now) == 0)
    }
    @Test func failedAssociationSaveRollsBackAndDoesNotCompleteWorkout() throws {
        enum Failure: Error { case disk }
        let c = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: c), runID = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
        let context = ModelContext(c); context.autosaveEnabled = false
        var fail = false
        let training = TrainingStore(context: context, now: { now }, beforeSave: { if fail { throw Failure.disk } })
        training.refresh(validRunIDs: [runID])
        _ = try training.create(configuration())
        let workout = try #require(training.plans.first?.workouts.first { $0.kind != .rest })
        fail = true
        #expect(throws: Failure.self) { try training.associate(workoutID: workout.id, runID: runID) }
        #expect(training.plans[0].completed(validRunIDs: training.validRunIDs, now: now) == 0)
    }
    @Test func corruptedDuplicateAssociationsAreReportedRatherThanDoubleCounted() throws {
        let c = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: c), runID = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: runID)
        _ = try store.training.create(configuration())
        let edit = ModelContext(c)
        let items = try edit.fetch(FetchDescriptor<StoredWorkout>()).filter { $0.kindRaw != "rest" }
        items[0].runID = runID; items[1].runID = runID; try edit.save()
        let fresh = RunStore(container: c)
        #expect(fresh.training.plans.isEmpty)
        #expect(fresh.training.invalidPlanCount == 1)
        #expect(fresh.history.count == 1)
    }
    @Test func schedulePresentationRetainsOriginalTimeZone() {
        var c = configuration(); c.timeZoneID = "Pacific/Auckland"
        #expect(c.scheduleDateFormat.timeZone.identifier == "Pacific/Auckland")
        #expect(c.scheduleDateFormat.calendar.timeZone.identifier == "Pacific/Auckland")
        var style = c.scheduleDateFormat; style.locale = Locale(identifier: "en_US_POSIX")
        #expect(c.date(dayOffset: 0).formatted(style).contains("Jan"))
    }
    private func removeStore(_ url: URL) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }
}
