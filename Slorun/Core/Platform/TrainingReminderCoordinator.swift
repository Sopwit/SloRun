import Foundation
import Observation
@preconcurrency import UserNotifications

nonisolated enum NotificationAuthorizationState: String, Codable, Equatable, Sendable {
    case notDetermined
    case authorized
    case provisional
    case ephemeral
    case denied

    var canSchedule: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined, .denied:
            return false
        }
    }

    var statusTitle: String {
        switch self {
        case .notDetermined: String(localized: "Not requested")
        case .authorized: String(localized: "Allowed")
        case .provisional: String(localized: "Deliver Quietly")
        case .ephemeral: String(localized: "Allowed")
        case .denied: String(localized: "Turned off in iOS Settings")
        }
    }
}

nonisolated struct ScheduledTrainingReminder: Identifiable, Equatable, Hashable, Sendable {
    static let identifierPrefix = "slorun.training.reminder."

    let id: String
    let planID: UUID
    let workoutID: UUID
    let title: String
    let body: String
    let deepLinkURLString: String
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let timeZoneIdentifier: String
    let fireDate: Date

    static func makeIdentifier(planID: UUID, workoutID: UUID) -> String {
        "\(identifierPrefix)\(planID.uuidString).\(workoutID.uuidString)"
    }

    var triggerDateComponents: DateComponents {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: timeZoneIdentifier)
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return components
    }
}

/// Abstract UserNotifications service boundary for deterministic testing without system prompts or daemons.
@MainActor
protocol LocalNotificationManaging: AnyObject {
    func authorizationState() async -> NotificationAuthorizationState
    func requestAuthorization() async throws -> Bool
    /// Returns pending SloRun training reminder requests mapped by identifier.
    func pendingReminders() async -> [String: ScheduledTrainingReminder]
    /// Returns raw pending notification identifiers matching `slorun.training.reminder.*` (including legacy/unparsed ones).
    func pendingReminderIdentifiers() async -> Set<String>
    func schedule(_ reminder: ScheduledTrainingReminder) async throws
    func removePending(identifiers: [String]) async
    func removeDelivered(identifiers: [String]) async
}

/// Production adapter wrapping `UNUserNotificationCenter.current()`.
@MainActor
final class SystemLocalNotificationCenter: LocalNotificationManaging {
    private static let metadataKeyPlanID = "planID"
    private static let metadataKeyWorkoutID = "workoutID"
    private static let metadataKeyDeepLink = "deepLink"
    private static let metadataKeyFireTimestamp = "fireTimestamp"
    private static let metadataKeyTimeZone = "timeZoneID"

    func authorizationState() async -> NotificationAuthorizationState {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .denied
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func pendingReminderIdentifiers() async -> Set<String> {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return Set(
            requests
                .map(\.identifier)
                .filter { $0.hasPrefix(ScheduledTrainingReminder.identifierPrefix) }
        )
    }

    func pendingReminders() async -> [String: ScheduledTrainingReminder] {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        var mapped: [String: ScheduledTrainingReminder] = [:]

        for request in requests where request.identifier.hasPrefix(ScheduledTrainingReminder.identifierPrefix) {
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger,
                  let rawPlan = request.content.userInfo[Self.metadataKeyPlanID] as? String,
                  let planID = UUID(uuidString: rawPlan),
                  let rawWorkout = request.content.userInfo[Self.metadataKeyWorkoutID] as? String,
                  let workoutID = UUID(uuidString: rawWorkout),
                  let deepLink = request.content.userInfo[Self.metadataKeyDeepLink] as? String,
                  let fireEpoch = request.content.userInfo[Self.metadataKeyFireTimestamp] as? TimeInterval,
                  let tzID = request.content.userInfo[Self.metadataKeyTimeZone] as? String,
                  let year = trigger.dateComponents.year,
                  let month = trigger.dateComponents.month,
                  let day = trigger.dateComponents.day,
                  let hour = trigger.dateComponents.hour,
                  let minute = trigger.dateComponents.minute else {
                continue
            }

            mapped[request.identifier] = ScheduledTrainingReminder(
                id: request.identifier,
                planID: planID,
                workoutID: workoutID,
                title: request.content.title,
                body: request.content.body,
                deepLinkURLString: deepLink,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                timeZoneIdentifier: tzID,
                fireDate: Date(timeIntervalSince1970: fireEpoch)
            )
        }
        return mapped
    }

    func schedule(_ reminder: ScheduledTrainingReminder) async throws {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.userInfo = [
            Self.metadataKeyPlanID: reminder.planID.uuidString,
            Self.metadataKeyWorkoutID: reminder.workoutID.uuidString,
            Self.metadataKeyDeepLink: reminder.deepLinkURLString,
            Self.metadataKeyFireTimestamp: reminder.fireDate.timeIntervalSince1970,
            Self.metadataKeyTimeZone: reminder.timeZoneIdentifier
        ]

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: reminder.triggerDateComponents,
            repeats: false
        )
        let request = UNNotificationRequest(
            identifier: reminder.id,
            content: content,
            trigger: trigger
        )
        try await UNUserNotificationCenter.current().add(request)
    }

    func removePending(identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

/// Pure, deterministic planner for local scheduled training workout reminders.
///
/// Rules:
/// - Bounded to `maxPendingReminders` (`24`), safely below iOS's 64-notification per-app ceiling.
/// - Only schedules for an `.active`, non-ended `TrainingPlan`.
/// - Never schedules reminders for `.rest` days, `.completed` (linked) workouts, `.skipped` workouts,
///   per-workout muted workouts, or past timestamps (`fireDate <= now`).
/// - Evaluates the workout's scheduled calendar date `(year, month, day)` at the user's selected `(hour, minute)`
///   in `activeTimeZone` so travel and DST changes reschedule deterministically.
enum TrainingReminderPlanner {
    static let maxPendingReminders = 24

    struct PlanOutcome: Equatable, Sendable {
        let desiredReminders: [ScheduledTrainingReminder]
        /// Identifiers of completed, skipped, or deactivated workouts whose delivered banners should be cleaned up.
        let deliveredCleanupIdentifiers: Set<String>
    }

    static func evaluate(
        preferences: PlatformIntegrationPreferences,
        authorization: NotificationAuthorizationState,
        plans: [TrainingPlan],
        validRunIDs: Set<UUID>,
        structuredWorkouts: [StructuredWorkout],
        now: Date,
        activeTimeZone: TimeZone = .current
    ) -> PlanOutcome {
        var cleanupIDs = Set<String>()
        for plan in plans {
            for workout in plan.workouts where workout.kind != .rest {
                let id = ScheduledTrainingReminder.makeIdentifier(planID: plan.id, workoutID: workout.id)
                let isCompleted = workout.runID.map { validRunIDs.contains($0) } ?? false
                if plan.lifecycle != .active
                    || plan.isEnded(now: now)
                    || isCompleted
                    || workout.skipped
                    || preferences.isWorkoutReminderMuted(workout.id) {
                    cleanupIDs.insert(id)
                }
            }
        }

        guard preferences.trainingRemindersEnabled,
              authorization.canSchedule,
              let activePlan = plans.first(where: { $0.lifecycle == .active }),
              !activePlan.isEnded(now: now) else {
            return PlanOutcome(desiredReminders: [], deliveredCleanupIdentifiers: cleanupIDs)
        }

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = activeTimeZone
        let planCalendar = activePlan.configuration.calendar

        let hour = preferences.clampedHour
        let minute = preferences.clampedMinute

        var desired: [ScheduledTrainingReminder] = []
        let orderedWorkouts = activePlan.workouts.sorted { $0.dayOffset < $1.dayOffset }

        for workout in orderedWorkouts {
            guard workout.kind != .rest else { continue }
            let isCompleted = workout.runID.map { validRunIDs.contains($0) } ?? false
            guard !isCompleted, !workout.skipped, !preferences.isWorkoutReminderMuted(workout.id) else {
                continue
            }

            let scheduledDay = activePlan.configuration.date(dayOffset: workout.dayOffset)
            let ymd = planCalendar.dateComponents([.year, .month, .day], from: scheduledDay)
            guard let year = ymd.year, let month = ymd.month, let day = ymd.day else {
                continue
            }

            var triggerComponents = DateComponents()
            triggerComponents.year = year
            triggerComponents.month = month
            triggerComponents.day = day
            triggerComponents.hour = hour
            triggerComponents.minute = minute
            triggerComponents.second = 0

            guard let fireDate = localCalendar.date(from: triggerComponents),
                  fireDate > now else {
                continue
            }

            let linkedStructured = workout.structuredWorkoutID.flatMap { id in
                structuredWorkouts.first(where: { $0.id == id })
                    ?? StructuredWorkoutTemplates.all.first(where: { $0.id == id })
            }

            let workoutTitle = linkedStructured?.name ?? workout.kind.title
            let title = String(localized: "Scheduled Run · \(workoutTitle)")
            let body: String
            if let linked = linkedStructured {
                body = String(localized: "\(activePlan.title): \(linked.name) (\(linked.summary.stepCount) segments). Tap to review or prepare.")
            } else {
                body = String(localized: "\(activePlan.title): \(workout.kind.title) (\(workout.targetMinutes) min suggested). Tap to review or prepare.")
            }

            let route = SlorunRoute.scheduledWorkout(planID: activePlan.id, workoutID: workout.id)
            desired.append(ScheduledTrainingReminder(
                id: ScheduledTrainingReminder.makeIdentifier(planID: activePlan.id, workoutID: workout.id),
                planID: activePlan.id,
                workoutID: workout.id,
                title: title,
                body: body,
                deepLinkURLString: route.url.absoluteString,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                timeZoneIdentifier: activeTimeZone.identifier,
                fireDate: fireDate
            ))

            if desired.count >= maxPendingReminders {
                break
            }
        }

        return PlanOutcome(desiredReminders: desired, deliveredCleanupIdentifiers: cleanupIDs)
    }
}

/// Coordinates user authorization, deterministic reminder reconciliation, and delivered notification cleanup.
/// Never requests notification authorization unless explicitly invoked by a user action.
@MainActor @Observable
final class TrainingReminderCoordinator {
    @ObservationIgnored private let center: any LocalNotificationManaging
    private(set) var authorization: NotificationAuthorizationState = .notDetermined
    private(set) var scheduledCount: Int = 0
    private(set) var nextReminderDate: Date?
    private(set) var lastIssue: String?
    @ObservationIgnored private var activeReconcileTask: Task<Void, Never>?

    init(center: (any LocalNotificationManaging)? = nil) {
        let isTestOrPreview = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        self.center = center ?? (isTestOrPreview ? InertLocalNotificationCenter() : SystemLocalNotificationCenter())
    }

    func refreshAuthorizationStatus() async {
        authorization = await center.authorizationState()
    }

    /// Explicitly invoked ONLY from a direct user action (e.g., enabling Training Reminders in Settings).
    func enableRemindersFromUserAction(
        preferences: RunPreferences,
        store: RunStore,
        now: Date = .now,
        timeZone: TimeZone = .current
    ) async -> Bool {
        let currentStatus = await center.authorizationState()
        authorization = currentStatus

        switch currentStatus {
        case .authorized, .provisional, .ephemeral:
            preferences.platform.trainingRemindersEnabled = true
            lastIssue = nil
            await reconcileNow(preferences: preferences.platform, store: store, now: now, timeZone: timeZone)
            return true

        case .notDetermined:
            do {
                let granted = try await center.requestAuthorization()
                authorization = await center.authorizationState()
                if granted && authorization.canSchedule {
                    preferences.platform.trainingRemindersEnabled = true
                    lastIssue = nil
                    await reconcileNow(preferences: preferences.platform, store: store, now: now, timeZone: timeZone)
                    return true
                } else {
                    preferences.platform.trainingRemindersEnabled = false
                    lastIssue = String(localized: "Notifications are turned off. Enable Notifications for SloRun in iOS Settings to receive workout reminders.")
                    await reconcileNow(preferences: preferences.platform, store: store, now: now, timeZone: timeZone)
                    return false
                }
            } catch {
                preferences.platform.trainingRemindersEnabled = false
                lastIssue = String(localized: "Notification permission could not be completed.")
                return false
            }

        case .denied:
            preferences.platform.trainingRemindersEnabled = false
            lastIssue = String(localized: "Notifications are disabled for SloRun in iOS Settings.")
            await reconcileNow(preferences: preferences.platform, store: store, now: now, timeZone: timeZone)
            return false
        }
    }

    /// Schedules asynchronous reconciliation, cancelling any superseded in-flight reconciliation task.
    func scheduleReconcile(
        preferences: PlatformIntegrationPreferences,
        store: RunStore,
        now: Date = .now,
        timeZone: TimeZone = .current
    ) {
        activeReconcileTask?.cancel()
        activeReconcileTask = Task { [weak self] in
            guard let self else { return }
            await self.reconcileNow(
                preferences: preferences,
                store: store,
                now: now,
                timeZone: timeZone
            )
        }
    }

    func removeDeletedWorkoutReminders(_ identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        await center.removePending(identifiers: identifiers)
        await center.removeDelivered(identifiers: identifiers)
    }

    /// Deterministically reconciles pending notifications with the current training plan and user preferences.
    func reconcileNow(
        preferences: PlatformIntegrationPreferences,
        store: RunStore,
        now: Date = .now,
        timeZone: TimeZone = .current
    ) async {
        let auth = await center.authorizationState()
        guard !Task.isCancelled else { return }
        authorization = auth

        let outcome = TrainingReminderPlanner.evaluate(
            preferences: preferences,
            authorization: auth,
            plans: store.training.plans,
            validRunIDs: store.training.validRunIDs,
            structuredWorkouts: store.workoutLibrary.workouts,
            now: now,
            activeTimeZone: timeZone
        )

        let existingIDs = await center.pendingReminderIdentifiers()
        let existingParsed = await center.pendingReminders()
        guard !Task.isCancelled else { return }

        let desiredByID = Dictionary(uniqueKeysWithValues: outcome.desiredReminders.map { ($0.id, $0) })
        let desiredIDSet = Set(desiredByID.keys)

        // 1. Remove any pending SloRun reminders that are no longer desired OR whose trigger/content changed.
        var pendingToRemove: [String] = []
        for id in existingIDs {
            guard let desired = desiredByID[id], let current = existingParsed[id] else {
                pendingToRemove.append(id)
                continue
            }
            if current != desired {
                pendingToRemove.append(id)
            }
        }
        if !pendingToRemove.isEmpty {
            await center.removePending(identifiers: pendingToRemove)
        }

        // 2. Clean up delivered banners for completed, skipped, muted, or inactive workouts.
        if !outcome.deliveredCleanupIdentifiers.isEmpty {
            await center.removeDelivered(identifiers: Array(outcome.deliveredCleanupIdentifiers))
        }

        // 3. Schedule new or updated reminders without duplicating unchanged pending notifications.
        let removedSet = Set(pendingToRemove)
        var scheduleErrorOccurred = false
        for reminder in outcome.desiredReminders {
            if Task.isCancelled { return }
            let alreadyUpToDate = existingParsed[reminder.id] == reminder && !removedSet.contains(reminder.id)
            if alreadyUpToDate { continue }
            do {
                try await center.schedule(reminder)
            } catch {
                scheduleErrorOccurred = true
            }
        }

        // If reminders are disabled, also ensure no stale pending IDs remain.
        if desiredIDSet.isEmpty && !existingIDs.isEmpty {
            await center.removePending(identifiers: Array(existingIDs))
        }

        scheduledCount = outcome.desiredReminders.count
        nextReminderDate = outcome.desiredReminders.first?.fireDate
        if scheduleErrorOccurred {
            lastIssue = String(localized: "Some workout reminders could not be scheduled.")
        } else if auth != .denied {
            lastIssue = nil
        }
    }
}

@MainActor
private final class InertLocalNotificationCenter: LocalNotificationManaging {
    func authorizationState() async -> NotificationAuthorizationState { .notDetermined }
    func requestAuthorization() async throws -> Bool { false }
    func pendingReminders() async -> [String: ScheduledTrainingReminder] { [:] }
    func pendingReminderIdentifiers() async -> Set<String> { [] }
    func schedule(_ reminder: ScheduledTrainingReminder) async throws {}
    func removePending(identifiers: [String]) async {}
    func removeDelivered(identifiers: [String]) async {}
}
