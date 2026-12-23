import Foundation
import Observation
import SwiftUI
@preconcurrency import UserNotifications

/// Queued navigation action produced by an App Intent or local notification tap across cold or warm launch.
nonisolated enum PendingNavigationAction: Equatable, Sendable {
    case route(SlorunRoute)
    case viewLatestSavedActivity
}

/// MainActor-isolated queue bridging cold-start and warm-start App Intents / notification taps into `AppRootView`.
@MainActor @Observable
final class PendingNavigationQueue {
    static let shared = PendingNavigationQueue()

    private(set) var queue: [PendingNavigationAction] = []
    private(set) var revision: UInt64 = 0

    func enqueue(_ action: PendingNavigationAction) {
        queue.append(action)
        revision &+= 1
    }

    func enqueue(_ route: SlorunRoute) {
        enqueue(.route(route))
    }

    func drainAll() -> [PendingNavigationAction] {
        guard !queue.isEmpty else { return [] }
        let items = queue
        queue.removeAll()
        return items
    }
}

/// Handles local notification banner display and safe tap routing without ever mutating training or run records.
final class TrainingNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = TrainingNotificationDelegate()

    func register() {
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let rawURL = response.notification.request.content.userInfo["deepLink"] as? String,
              let url = URL(string: rawURL),
              case .success(let route) = SlorunDeepLinkParser.parse(url) else {
            return
        }
        await MainActor.run {
            PendingNavigationQueue.shared.enqueue(route)
        }
    }
}

/// Validated detail sheet destination opened via deep links, widgets, notifications, or App Intents.
nonisolated enum AppNavigationDestination: Identifiable, Equatable, Hashable, Sendable {
    case recordedRun(UUID)
    case trainingPlan(UUID)
    case scheduledWorkout(planID: UUID, workoutID: UUID)
    case structuredWorkout(UUID)
    case interruptedRunRecovery

    var id: String {
        switch self {
        case .recordedRun(let id): "run-\(id.uuidString)"
        case .trainingPlan(let id): "plan-\(id.uuidString)"
        case .scheduledWorkout(let pID, let wID): "scheduled-\(pID.uuidString)-\(wID.uuidString)"
        case .structuredWorkout(let id): "workout-\(id.uuidString)"
        case .interruptedRunRecovery: "interrupted-recovery"
        }
    }
}

nonisolated enum AppNavigationOutcome: Equatable, Sendable {
    case navigated(tab: AppTab, destination: AppNavigationDestination?, notice: String?)
    case blockedDuringActiveRun(notice: String)
    case rejected(SlorunDeepLinkError)
}

/// Centralized typed navigation router enforcing input validation, deleted-record safety,
/// and active-session recording protection across deep links, widgets, Live Activities, and App Intents.
@MainActor @Observable
final class AppNavigationRouter {
    private(set) var activeSessionID: UUID?
    private(set) var isSessionInFlight: Bool = false
    var presentedDestination: AppNavigationDestination?
    var statusNotice: String?

    func updateActiveSession(sessionID: UUID?, inFlight: Bool) {
        activeSessionID = inFlight ? sessionID : nil
        isSessionInFlight = inFlight
        if inFlight {
            // Never layer external detail sheets over an in-flight recording session.
            presentedDestination = nil
        }
    }

    func dismissNotice() {
        statusNotice = nil
    }

    @discardableResult
    func handle(
        url: URL,
        store: RunStore,
        recovery: RunCheckpointStore,
        trainingIntent: TrainingRunIntent,
        selection: inout AppTab,
        now: Date = .now
    ) -> AppNavigationOutcome {
        switch SlorunDeepLinkParser.parse(url) {
        case .success(let route):
            return handle(
                route: route,
                store: store,
                recovery: recovery,
                trainingIntent: trainingIntent,
                selection: &selection,
                now: now
            )
        case .failure(let error):
            return .rejected(error)
        }
    }

    @discardableResult
    func handle(
        action: PendingNavigationAction,
        store: RunStore,
        recovery: RunCheckpointStore,
        trainingIntent: TrainingRunIntent,
        selection: inout AppTab,
        now: Date = .now
    ) -> AppNavigationOutcome {
        switch action {
        case .route(let route):
            return handle(
                route: route,
                store: store,
                recovery: recovery,
                trainingIntent: trainingIntent,
                selection: &selection,
                now: now
            )
        case .viewLatestSavedActivity:
            return handleViewLatestActivity(
                store: store,
                selection: &selection
            )
        }
    }

    @discardableResult
    func handle(
        route: SlorunRoute,
        store: RunStore,
        recovery: RunCheckpointStore,
        trainingIntent: TrainingRunIntent,
        selection: inout AppTab,
        now: Date = .now
    ) -> AppNavigationOutcome {
        // 1. Active-session navigation guard: never interrupt or mutate an in-flight run.
        if isSessionInFlight {
            if case .activeRun(let requestedSessionID) = route {
                if requestedSessionID == nil || requestedSessionID == activeSessionID {
                    selection = .run
                    return .navigated(tab: .run, destination: nil, notice: nil)
                }
                let notice = String(localized: "A run is already in progress.")
                statusNotice = notice
                return .blockedDuringActiveRun(notice: notice)
            }
            let notice = String(localized: "Finish your active run before opening another destination.")
            statusNotice = notice
            return .blockedDuringActiveRun(notice: notice)
        }

        // 2. Safe routing when no recording is in flight:
        switch route {
        case .home:
            presentedDestination = nil
            statusNotice = nil
            selection = .home
            return .navigated(tab: .home, destination: nil, notice: nil)

        case .progress:
            presentedDestination = nil
            statusNotice = nil
            selection = .progress
            return .navigated(tab: .progress, destination: nil, notice: nil)

        case .activeRun(let sessionID):
            if let sessionID, store.history.contains(where: { $0.id == sessionID && !$0.snapshot.isSample }) {
                let dest = AppNavigationDestination.recordedRun(sessionID)
                selection = .progress
                presentedDestination = dest
                statusNotice = nil
                return .navigated(tab: .progress, destination: dest, notice: nil)
            }
            if recovery.blocksNewRun {
                let dest = AppNavigationDestination.interruptedRunRecovery
                let notice = String(localized: "That run was interrupted. Review or discard the checkpoint before starting a new run.")
                selection = .run
                presentedDestination = dest
                statusNotice = notice
                return .navigated(tab: .run, destination: dest, notice: notice)
            }
            selection = .run
            presentedDestination = nil
            let notice = sessionID != nil ? String(localized: "No active run is currently recording.") : nil
            statusNotice = notice
            return .navigated(tab: .run, destination: nil, notice: notice)

        case .runPreparation(let preset):
            return handleRunPreparation(
                preset: preset,
                store: store,
                recovery: recovery,
                trainingIntent: trainingIntent,
                selection: &selection,
                now: now
            )

        case .trainingPlan(let planID):
            selection = .plan
            guard let planID else {
                presentedDestination = nil
                statusNotice = nil
                return .navigated(tab: .plan, destination: nil, notice: nil)
            }
            if store.training.plans.contains(where: { $0.id == planID }) {
                let dest = AppNavigationDestination.trainingPlan(planID)
                presentedDestination = dest
                statusNotice = nil
                return .navigated(tab: .plan, destination: dest, notice: nil)
            } else {
                presentedDestination = nil
                let notice = String(localized: "That training plan is no longer available.")
                statusNotice = notice
                return .navigated(tab: .plan, destination: nil, notice: notice)
            }

        case .recordedRun(let runID):
            selection = .progress
            if store.history.contains(where: { $0.id == runID && !$0.snapshot.isSample }) {
                let dest = AppNavigationDestination.recordedRun(runID)
                presentedDestination = dest
                statusNotice = nil
                return .navigated(tab: .progress, destination: dest, notice: nil)
            } else {
                presentedDestination = nil
                let notice = String(localized: "That saved run is no longer available.")
                statusNotice = notice
                return .navigated(tab: .progress, destination: nil, notice: notice)
            }

        case .scheduledWorkout(let planID, let workoutID):
            selection = .plan
            if let plan = store.training.plans.first(where: { $0.id == planID }),
               plan.workouts.contains(where: { $0.id == workoutID }) {
                let dest = AppNavigationDestination.scheduledWorkout(planID: planID, workoutID: workoutID)
                presentedDestination = dest
                statusNotice = nil
                return .navigated(tab: .plan, destination: dest, notice: nil)
            } else {
                presentedDestination = nil
                let notice = String(localized: "That scheduled workout is no longer available.")
                statusNotice = notice
                return .navigated(tab: .plan, destination: nil, notice: notice)
            }

        case .structuredWorkout(let workoutID):
            selection = .plan
            if store.workoutLibrary.workout(id: workoutID) != nil {
                let dest = AppNavigationDestination.structuredWorkout(workoutID)
                presentedDestination = dest
                statusNotice = nil
                return .navigated(tab: .plan, destination: dest, notice: nil)
            } else {
                presentedDestination = nil
                let notice = String(localized: "That structured workout is no longer available.")
                statusNotice = notice
                return .navigated(tab: .plan, destination: nil, notice: notice)
            }
        }
    }

    private func handleViewLatestActivity(
        store: RunStore,
        selection: inout AppTab
    ) -> AppNavigationOutcome {
        if isSessionInFlight {
            let notice = String(localized: "Finish your active run before reviewing saved history.")
            statusNotice = notice
            return .blockedDuringActiveRun(notice: notice)
        }
        selection = .progress
        if let latest = store.history.first(where: { !$0.snapshot.isSample && $0.snapshot.storedID != nil }) {
            let dest = AppNavigationDestination.recordedRun(latest.id)
            presentedDestination = dest
            statusNotice = nil
            return .navigated(tab: .progress, destination: dest, notice: nil)
        } else {
            presentedDestination = nil
            let notice = String(localized: "No saved runs yet. Finish a run to view its details.")
            statusNotice = notice
            return .navigated(tab: .progress, destination: nil, notice: notice)
        }
    }

    private func handleRunPreparation(
        preset: SlorunPreparationPreset?,
        store: RunStore,
        recovery: RunCheckpointStore,
        trainingIntent: TrainingRunIntent,
        selection: inout AppTab,
        now: Date
    ) -> AppNavigationOutcome {
        guard let preset else {
            presentedDestination = nil
            statusNotice = nil
            selection = .run
            return .navigated(tab: .run, destination: nil, notice: nil)
        }

        guard preset.isValid else {
            return .rejected(.invalidParameter)
        }

        presentedDestination = nil
        selection = .run

        switch preset {
        case .freeRun:
            trainingIntent.prepareGoal(.open)
            statusNotice = nil
            return .navigated(tab: .run, destination: nil, notice: nil)

        case .distanceGoal(let meters):
            let goal = RunGoal.distance(meters: meters)
            guard goal.isValid else { return .rejected(.invalidParameter) }
            trainingIntent.prepareGoal(goal)
            statusNotice = nil
            return .navigated(tab: .run, destination: nil, notice: nil)

        case .durationGoal(let seconds):
            let goal = RunGoal.duration(seconds: seconds)
            guard goal.isValid else { return .rejected(.invalidParameter) }
            trainingIntent.prepareGoal(goal)
            statusNotice = nil
            return .navigated(tab: .run, destination: nil, notice: nil)

        case .nextScheduledWorkout:
            if let plan = store.training.active,
               !plan.isEnded(now: now),
               let next = plan.next(validRunIDs: store.training.validRunIDs, now: now) {
                let linked = next.structuredWorkoutID.flatMap { store.workoutLibrary.workout(id: $0) }
                trainingIntent.prepare(next, structuredWorkout: linked)
                statusNotice = nil
                return .navigated(tab: .run, destination: nil, notice: nil)
            } else {
                let notice = String(localized: "No upcoming scheduled workout in an active plan. Run Preparation is open.")
                statusNotice = notice
                return .navigated(tab: .run, destination: nil, notice: notice)
            }

        case .scheduledWorkout(let planID, let workoutID):
            if let plan = store.training.plans.first(where: { $0.id == planID }),
               plan.lifecycle == .active,
               !plan.isEnded(now: now),
               let workout = plan.workouts.first(where: {
                   $0.id == workoutID && $0.kind != .rest && !$0.skipped && $0.runID == nil
               }) {
                let linked = workout.structuredWorkoutID.flatMap { store.workoutLibrary.workout(id: $0) }
                trainingIntent.prepare(workout, structuredWorkout: linked)
                statusNotice = nil
                return .navigated(tab: .run, destination: nil, notice: nil)
            } else {
                let notice = String(localized: "That scheduled workout is not available to prepare.")
                statusNotice = notice
                return .navigated(tab: .run, destination: nil, notice: notice)
            }
        }
    }
}
