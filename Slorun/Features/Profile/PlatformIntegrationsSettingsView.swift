import SwiftUI
import UIKit

struct PlatformIntegrationsSettingsView: View {
    @Environment(RunStore.self) private var store
    @Environment(RunPreferences.self) private var preferences
    @Environment(RunLiveActivityController.self) private var liveActivities: RunLiveActivityController?
    @Environment(WidgetSyncCoordinator.self) private var widgetSync: WidgetSyncCoordinator?
    @Environment(TrainingReminderCoordinator.self) private var reminders: TrainingReminderCoordinator?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var isRequestingNotifications = false

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                var components = DateComponents()
                components.hour = preferences.platform.clampedHour
                components.minute = preferences.platform.clampedMinute
                return Calendar.current.date(from: components) ?? .now
            },
            set: { newDate in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                var updated = preferences.platform
                updated.reminderHour = components.hour ?? 8
                updated.reminderMinute = components.minute ?? 0
                preferences.platform = updated
                reminders?.scheduleReconcile(preferences: preferences.platform, store: store)
            }
        )
    }

    private var reminderToggleBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.platform.trainingRemindersEnabled
                    && (reminders?.authorization.canSchedule ?? true)
            },
            set: { wantsEnabled in
                if wantsEnabled {
                    guard let reminders else {
                        preferences.platform.trainingRemindersEnabled = true
                        return
                    }
                    isRequestingNotifications = true
                    Task {
                        _ = await reminders.enableRemindersFromUserAction(
                            preferences: preferences,
                            store: store
                        )
                        isRequestingNotifications = false
                    }
                } else {
                    preferences.platform.trainingRemindersEnabled = false
                    reminders?.scheduleReconcile(preferences: preferences.platform, store: store)
                }
            }
        )
    }

    var body: some View {
        @Bindable var preferences = preferences

        Form {
            liveActivitiesSection(preferences: $preferences)
            widgetsSection(preferences: $preferences)
            remindersSection
            shortcutsSection
        }
        .navigationTitle("iOS Integrations")
        .task {
            await reminders?.refreshAuthorizationStatus()
            if preferences.platform.trainingRemindersEnabled {
                await reminders?.reconcileNow(preferences: preferences.platform, store: store)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await reminders?.refreshAuthorizationStatus()
                    if preferences.platform.trainingRemindersEnabled {
                        await reminders?.reconcileNow(preferences: preferences.platform, store: store)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func liveActivitiesSection(preferences: Bindable<RunPreferences>) -> some View {
        let systemAllowed = liveActivities?.isSystemAuthorized ?? true

        Section {
            Toggle("Live Activity during runs", isOn: preferences.platform.liveActivitiesEnabled)
            Toggle("Hide workout details on Lock Screen", isOn: preferences.platform.redactLiveActivityOnLockScreen)
                .disabled(!preferences.wrappedValue.platform.liveActivitiesEnabled)

            LabeledContent(
                "System availability",
                value: systemAllowed ? String(localized: "Allowed") : String(localized: "Turned off in iOS Settings")
            )

            if !systemAllowed {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }

            if let issue = liveActivities?.lastDiagnosticMessage {
                Text(issue)
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Live Activities & Dynamic Island")
        } footer: {
            Text("Displays active duration, distance, and valid pace on the Lock Screen and Dynamic Island (on supported iPhone models) while a run is recording. GPS routes and coordinates are never shown.")
        }
    }

    @ViewBuilder
    private func widgetsSection(preferences: Bindable<RunPreferences>) -> some View {
        let sharedAvailable = widgetSync?.isSharedContainerAvailable ?? false

        Section {
            Picker("Widget privacy", selection: preferences.platform.widgetPrivacyMode) {
                ForEach(WidgetPrivacyMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            LabeledContent(
                "Shared widget container",
                value: sharedAvailable
                    ? String(localized: "Active")
                    : String(localized: "Not provisioned")
            )

            Button("Refresh Widgets") {
                widgetSync?.sync(store: store, preferences: preferences.wrappedValue, forceReload: true)
            }

            if !sharedAvailable {
                Text("Shared App Group storage (\(SlorunAppGroup.identifier)) is not active on this build. Quick Run widgets remain available, while Weekly Progress, Next Workout, and Latest Activity widgets require App Group provisioning.")
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Home & Lock Screen Widgets")
        } footer: {
            Text("Widgets read a minimal local summary snapshot without opening your full run database or GPS routes. Widget updates are scheduled by iOS and are not real-time.")
        }
    }

    private var remindersSection: some View {
        let auth = reminders?.authorization ?? .notDetermined

        return Section {
            Toggle("Scheduled workout reminders", isOn: reminderToggleBinding)
                .disabled(isRequestingNotifications)

            LabeledContent("Notification permission", value: auth.statusTitle)

            if preferences.platform.trainingRemindersEnabled && auth.canSchedule {
                DatePicker(
                    "Reminder time",
                    selection: reminderTimeBinding,
                    displayedComponents: .hourAndMinute
                )

                if let count = reminders?.scheduledCount {
                    if store.training.active == nil {
                        Text("No active training plan. Activate a plan to schedule upcoming workout reminders.")
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                    } else if count == 0 {
                        Text("No upcoming uncompleted workouts remain in your active plan.")
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                    } else if let nextDate = reminders?.nextReminderDate {
                        Text("\(count) upcoming \(count == 1 ? "reminder" : "reminders") scheduled · Next: \(nextDate.formatted(date: .abbreviated, time: .shortened))")
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if auth == .denied {
                Button("Open Notification Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }

            if let issue = reminders?.lastIssue {
                Text(issue)
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Training Reminders")
        } footer: {
            Text("Reminders are scheduled locally on this iPhone for upcoming workouts in your active plan. Completed, skipped, and rest days are never notified, and notifications never modify your training records.")
        }
    }

    private var shortcutsSection: some View {
        Section {
            Text("SloRun provides native actions in the Apple Shortcuts app to open Run Preparation, prepare a Free Run, prepare a distance or duration goal, prepare your next scheduled workout, open Progress, or view your latest saved run.")
                .font(SlorunTypography.supporting)
                .foregroundStyle(.secondary)
            Text("Shortcuts always open Run Preparation so location permission, GPS accuracy, and interrupted-run checks remain under your control.")
                .font(SlorunTypography.supporting)
                .foregroundStyle(.secondary)
        } header: {
            Text("Shortcuts & App Intents")
        }
    }
}
