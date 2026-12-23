import Foundation
import SwiftData

nonisolated enum TrainingDataDeletionScope: String, CaseIterable, Identifiable, Sendable {
    case trainingPlansOnly
    case customWorkoutsOnly
    case allTrainingData

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trainingPlansOnly:
            String(localized: "Delete All Training Plans")
        case .customWorkoutsOnly:
            String(localized: "Delete All Custom Workouts")
        case .allTrainingData:
            String(localized: "Delete Plans & Custom Workouts")
        }
    }
}

nonisolated enum LocalDataDeletionError: LocalizedError, Equatable, Sendable {
    case activeSessionInProgress
    case activeHealthExportInProgress
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .activeSessionInProgress:
            String(localized: "Finish your active run before deleting local data.")
        case .activeHealthExportInProgress:
            String(localized: "Wait for the ongoing Apple Health export to finish before deleting saved runs.")
        case .persistenceFailed:
            String(localized: "Data could not be deleted safely. Existing records remain intact.")
        }
    }
}

nonisolated struct ScopedDeletionOutcome: Equatable, Sendable {
    var deletedRunCount: Int = 0
    var deletedPlanCount: Int = 0
    var deletedCustomWorkoutCount: Int = 0
    var profileRemoved: Bool = false
    var preferencesReset: Bool = false
}

/// Coordinates clearly scoped, transactional local data deletion operations while keeping
/// analytics caches, recommendations, widgets, notification schedules, and navigation consistent (Task 19).
@MainActor
enum LocalDataDeletionService {

    /// Deletes all locally saved runs (`StoredRun` + `StoredRunContent`), unlinks `runID` associations
    /// on scheduled training plan workouts in the same transaction, and preserves training plans, custom workouts,
    /// local profile, preferences, and any exported Apple Health workouts.
    static func deleteAllSavedRuns(
        store: RunStore,
        preferences: RunPreferences,
        analytics: AnalyticsCoordinator? = nil,
        widgetSync: WidgetSyncCoordinator? = nil,
        reminders: TrainingReminderCoordinator? = nil,
        navigationRouter: AppNavigationRouter? = nil
    ) async throws -> ScopedDeletionOutcome {
        guard navigationRouter?.isSessionInFlight != true else {
            throw LocalDataDeletionError.activeSessionInProgress
        }
        guard store.health.exporting.isEmpty else {
            throw LocalDataDeletionError.activeHealthExportInProgress
        }

        let context = store.context
        let removedCount: Int

        do {
            let allRuns = try context.fetch(FetchDescriptor<StoredRun>())
            removedCount = allRuns.count

            let linkedWorkouts = try context.fetch(
                FetchDescriptor<StoredWorkout>(predicate: #Predicate { $0.runID != nil })
            )
            for workout in linkedWorkouts {
                workout.runID = nil
            }
            for run in allRuns {
                context.delete(run)
            }
            try context.save()
        } catch {
            context.rollback()
            throw LocalDataDeletionError.persistenceFailed
        }

        await synchronizeAfterMutation(
            store: store,
            preferences: preferences,
            analytics: analytics,
            widgetSync: widgetSync,
            reminders: reminders,
            navigationRouter: navigationRouter
        )
        return ScopedDeletionOutcome(deletedRunCount: removedCount)
    }

    /// Deletes selected training data (plans, custom structured workouts, or both) while preserving
    /// completed run history (including immutable structured workout execution results recorded on past runs)
    /// and canceling all pending notifications associated with removed training schedules.
    static func deleteTrainingData(
        scope: TrainingDataDeletionScope,
        store: RunStore,
        preferences: RunPreferences,
        analytics: AnalyticsCoordinator? = nil,
        widgetSync: WidgetSyncCoordinator? = nil,
        reminders: TrainingReminderCoordinator? = nil,
        navigationRouter: AppNavigationRouter? = nil
    ) async throws -> ScopedDeletionOutcome {
        guard navigationRouter?.isSessionInFlight != true else {
            throw LocalDataDeletionError.activeSessionInProgress
        }

        let context = store.context
        var removedPlans = 0
        var removedCustomWorkouts = 0
        var deletedScheduledWorkoutIDs = Set<UUID>()
        var deletedNotificationIdentifiers: [String] = []

        do {
            if scope == .trainingPlansOnly || scope == .allTrainingData {
                let plans = try context.fetch(FetchDescriptor<StoredPlan>())
                let scheduled = try context.fetch(FetchDescriptor<StoredWorkout>())
                removedPlans = plans.count
                for item in scheduled {
                    deletedScheduledWorkoutIDs.insert(item.id)
                    deletedNotificationIdentifiers.append(
                        ScheduledTrainingReminder.makeIdentifier(planID: item.planID, workoutID: item.id)
                    )
                    context.delete(item)
                }
                for plan in plans {
                    context.delete(plan)
                }
            }

            if scope == .customWorkoutsOnly || scope == .allTrainingData {
                let customWorkouts = try context.fetch(FetchDescriptor<StoredStructuredWorkout>())
                removedCustomWorkouts = customWorkouts.count
                if scope == .customWorkoutsOnly {
                    let linkedScheduled = try context.fetch(
                        FetchDescriptor<StoredWorkout>(predicate: #Predicate { $0.structuredWorkoutID != nil })
                    )
                    let deletedCustomIDs = Set(customWorkouts.map(\.id))
                    for item in linkedScheduled {
                        if let swID = item.structuredWorkoutID, deletedCustomIDs.contains(swID) {
                            item.structuredWorkoutID = nil
                        }
                    }
                }
                for custom in customWorkouts {
                    context.delete(custom)
                }
            }

            try context.save()
        } catch {
            context.rollback()
            throw LocalDataDeletionError.persistenceFailed
        }

        if !deletedScheduledWorkoutIDs.isEmpty {
            var updatedPlatform = preferences.platform
            updatedPlatform.mutedWorkoutReminderIDs.subtract(deletedScheduledWorkoutIDs)
            preferences.platform = updatedPlatform
        }

        await synchronizeAfterMutation(
            store: store,
            preferences: preferences,
            analytics: analytics,
            widgetSync: widgetSync,
            reminders: reminders,
            navigationRouter: navigationRouter,
            deletedReminderIDs: deletedNotificationIdentifiers
        )

        return ScopedDeletionOutcome(
            deletedPlanCount: removedPlans,
            deletedCustomWorkoutCount: removedCustomWorkouts
        )
    }

    /// Removes the local profile (`displayName` and `photoJPEG`) from private app storage without touching runs or settings.
    static func removeLocalProfile(
        profileStore: LocalProfileStore,
        navigationRouter: AppNavigationRouter? = nil
    ) throws -> ScopedDeletionOutcome {
        guard navigationRouter?.isSessionInFlight != true else {
            throw LocalDataDeletionError.activeSessionInProgress
        }
        do {
            try profileStore.deleteProfile()
            return ScopedDeletionOutcome(profileRemoved: true)
        } catch {
            throw LocalDataDeletionError.persistenceFailed
        }
    }

    /// Resets display, assistant, personal target, and platform integration preferences to defaults
    /// without deleting saved runs, training plans, custom workouts, or local profile.
    static func resetPreferences(
        preferences: RunPreferences,
        store: RunStore,
        assistant: RunAssistantCoordinator? = nil,
        weather: RunWeather? = nil,
        dismissals: RecommendationDismissalStore? = nil,
        widgetSync: WidgetSyncCoordinator? = nil,
        reminders: TrainingReminderCoordinator? = nil,
        navigationRouter: AppNavigationRouter? = nil
    ) async throws -> ScopedDeletionOutcome {
        guard navigationRouter?.isSessionInFlight != true else {
            throw LocalDataDeletionError.activeSessionInProgress
        }

        preferences.resetToDefaults(preservingOnboarding: true)
        store.health.autoExportEnabled = false
        assistant?.cancelForDisabledVoice()
        weather?.clear()
        dismissals?.reset()
        widgetSync?.sync(store: store, preferences: preferences, forceReload: true)
        await reminders?.reconcileNow(preferences: preferences.platform, store: store)

        return ScopedDeletionOutcome(preferencesReset: true)
    }

    // MARK: - Post-Mutation Synchronization

    private static func synchronizeAfterMutation(
        store: RunStore,
        preferences: RunPreferences,
        analytics: AnalyticsCoordinator?,
        widgetSync: WidgetSyncCoordinator?,
        reminders: TrainingReminderCoordinator?,
        navigationRouter: AppNavigationRouter?,
        deletedReminderIDs: [String] = []
    ) async {
        store.refreshAfterExternalMutation()
        let validIDs = Set(store.history.compactMap { !$0.snapshot.isSample ? $0.id : nil })
        analytics?.pruneInvalidatedCaches(revision: store.dataRevision, validRunIDs: validIDs)
        widgetSync?.sync(store: store, preferences: preferences, forceReload: true)
        await reminders?.removeDeletedWorkoutReminders(deletedReminderIDs)
        await reminders?.reconcileNow(preferences: preferences.platform, store: store)
        LocalBackupService.sanitizeNavigationDestinationIfNeeded(router: navigationRouter, store: store)
    }
}
