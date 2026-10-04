import Testing
@testable import Slorun

@MainActor
struct RunSessionModelTests {
    @Test func completeFlowAndReset() {
        let model = RunSessionModel()
        #expect(model.state == .preparing)
        model.start()
        #expect(model.state == .countdown)
        #expect(model.countdownStep == .three)
        for step in [RunSessionModel.CountdownStep.two, .one, .go] {
            model.advanceCountdown()
            #expect(model.countdownStep == step)
            #expect(model.state == .countdown)
        }
        model.advanceCountdown()
        #expect(model.state == .active)
        model.pause()
        #expect(model.state == .paused)
        model.resume()
        #expect(model.state == .active)
        model.pause()
        model.requestFinish()
        #expect(model.state == .finishConfirmation)
        model.continueRun()
        #expect(model.state == .paused)
        model.requestFinish()
        model.finishDemo()
        #expect(model.state == .completed)
        model.reset()
        #expect(model.state == .preparing)
        model.start()
        #expect(model.countdownStep == .three)
    }

    @Test func cancelledCountdownCannotStartSession() {
        let model = RunSessionModel()
        model.start()
        model.advanceCountdown()
        model.cancelCountdown()
        #expect(model.state == .preparing)
        model.advanceCountdown()
        #expect(model.state == .preparing)
        model.start()
        #expect(model.countdownStep == .three)
    }

    @Test func invalidActionsDoNotSkipStates() {
        let model = RunSessionModel()
        model.pause(); model.resume(); model.requestFinish(); model.finishDemo()
        #expect(model.state == .preparing)
        model.start()
        model.finishDemo(); model.reset(); model.pause()
        #expect(model.state == .countdown)
        for _ in 0..<4 { model.advanceCountdown() }
        model.finishDemo(); model.reset(); model.cancelCountdown()
        #expect(model.state == .active)
    }

    @Test func sampleMetricsAgreeWithSplits() {
        let sample = RunDemoData.sample
        #expect(sample.splits.reduce(0) { $0 + $1.durationSeconds } == sample.elapsedSeconds)
        #expect(abs(sample.splits.reduce(0) { $0 + $1.distanceKilometers } - sample.distanceKilometers) < 0.0001)
        #expect(sample.averagePace == "5:25")
        #expect(sample.elapsedTime == "18:31")
        #expect(RunSessionSnapshot.clock(3601) == "1:00:01")
    }
}
