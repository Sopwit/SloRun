import Observation

@MainActor @Observable
final class RunSessionModel {
    enum State: Equatable {
        case preparing, countdown, active, paused, finishConfirmation, completed
    }
    enum CountdownStep: Int, CaseIterable {
        case three, two, one, go
        var display: String {
            switch self {
            case .three: "3"
            case .two: "2"
            case .one: "1"
            case .go: "GO"
            }
        }
    }

    private(set) var state: State
    private(set) var countdownStep: CountdownStep = .three
    let snapshot: RunSessionSnapshot

    init(state: State = .preparing, snapshot: RunSessionSnapshot = RunDemoData.sample) {
        self.state = state
        self.snapshot = snapshot
    }

    func start() {
        guard state == .preparing else { return }
        countdownStep = .three
        state = .countdown
    }
    func advanceCountdown() {
        guard state == .countdown else { return }
        if let next = CountdownStep(rawValue: countdownStep.rawValue + 1) {
            countdownStep = next
        } else {
            state = .active
        }
    }
    func cancelCountdown() {
        guard state == .countdown else { return }
        countdownStep = .three
        state = .preparing
    }
    func pause() {
        guard state == .active else { return }
        state = .paused
    }
    func resume() {
        guard state == .paused else { return }
        state = .active
    }
    func requestFinish() {
        guard state == .paused else { return }
        state = .finishConfirmation
    }
    func continueRun() {
        guard state == .finishConfirmation else { return }
        state = .paused
    }
    func finishDemo() {
        guard state == .finishConfirmation else { return }
        state = .completed
    }
    func reset() {
        guard state == .completed else { return }
        state = .preparing
        countdownStep = .three
    }
}
