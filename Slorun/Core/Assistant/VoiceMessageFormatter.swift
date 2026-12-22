import Foundation

/// Generates concise, natural, locale-aware spoken messages from actual run data.
/// Never announces invalid, stale, or unavailable metrics, and never makes medical or fitness claims.
nonisolated enum VoiceMessageFormatter {
    static func message(
        for event: RunFeedbackEvent,
        preferences: AssistantPreferences,
        format: DistanceFormat
    ) -> String? {
        switch event.kind {
        case .countdownCompleted:
            return nil // Spoken start is handled by sessionStarted to avoid double speech.

        case .sessionStarted:
            return String(localized: "Run started.")

        case .distanceMilestone(_, let milestoneMeters):
            guard milestoneMeters.isFinite, milestoneMeters > 0 else { return nil }
            var parts: [String] = [spokenDistance(meters: milestoneMeters, format: format)]
            appendConfiguredMetrics(
                to: &parts,
                metrics: event.metrics,
                included: preferences.includedMetrics.subtracting([.distance]),
                format: format
            )
            return parts.joined(separator: ". ") + "."

        case .timeMilestone(_, let milestoneSeconds):
            guard milestoneSeconds.isFinite, milestoneSeconds > 0 else { return nil }
            var parts: [String] = [spokenDuration(seconds: milestoneSeconds, locale: format.locale)]
            appendConfiguredMetrics(
                to: &parts,
                metrics: event.metrics,
                included: preferences.includedMetrics.subtracting([.activeDuration]),
                format: format
            )
            return parts.joined(separator: ". ") + "."

        case .goalProgressMilestone(let percent):
            guard (1..<100).contains(percent) else { return nil }
            var parts = [String(localized: "Goal \(percent) percent complete")]
            if let progress = event.metrics.goalProgress, !progress.reached {
                if let remaining = spokenRemaining(progress: progress, format: format) {
                    parts.append(remaining)
                }
            }
            return parts.joined(separator: ". ") + "."

        case .goalAchieved:
            var parts = [String(localized: "Goal reached")]
            if event.metrics.distanceMeters.isFinite, event.metrics.distanceMeters > 0 {
                parts.append(spokenDistance(meters: event.metrics.distanceMeters, format: format))
            }
            if event.metrics.activeSeconds.isFinite, event.metrics.activeSeconds > 0 {
                parts.append(spokenDuration(seconds: event.metrics.activeSeconds, locale: format.locale))
            }
            return parts.joined(separator: ". ") + "."

        case .pausedManually:
            guard preferences.pauseResumeAnnouncements else { return nil }
            return String(localized: "Run paused.")

        case .pausedAutomatically:
            guard preferences.pauseResumeAnnouncements else { return nil }
            return String(localized: "Run automatically paused.")

        case .resumedManually:
            guard preferences.pauseResumeAnnouncements else { return nil }
            return String(localized: "Run resumed.")

        case .resumedAutomatically:
            guard preferences.pauseResumeAnnouncements else { return nil }
            return String(localized: "Run automatically resumed.")

        case .gpsDegraded:
            guard preferences.gpsStatusAnnouncements else { return nil }
            return String(localized: "GPS signal weakened. Active time continues.")

        case .gpsRestored:
            guard preferences.gpsStatusAnnouncements else { return nil }
            return String(localized: "GPS signal restored.")

        case .sessionCompleted:
            var parts = [String(localized: "Run completed")]
            if event.metrics.distanceMeters.isFinite, event.metrics.distanceMeters > 0 {
                parts.append(spokenDistance(meters: event.metrics.distanceMeters, format: format))
            }
            if event.metrics.activeSeconds.isFinite, event.metrics.activeSeconds > 0 {
                parts.append(spokenDuration(seconds: event.metrics.activeSeconds, locale: format.locale))
            }
            if let pace = spokenPace(
                label: String(localized: "Average pace"),
                secondsPerKilometer: event.metrics.averagePaceSecondsPerKilometer,
                format: format
            ) {
                parts.append(pace)
            }
            return parts.joined(separator: ". ") + "."

        case .structuredWorkoutStarted(let workoutName, let firstStep):
            var parts = [String(localized: "Starting \(workoutName)")]
            parts.append(spokenStepInstruction(firstStep, format: format))
            return parts.joined(separator: ". ") + "."

        case .workoutSegmentStarted(let step):
            return spokenStepInstruction(step, format: format) + "."

        case .workoutSegmentApproaching(let step, let remainingSeconds, let remainingMeters):
            if let remainingSeconds, remainingSeconds.isFinite, remainingSeconds > 0 {
                return String(localized: "\(spokenDuration(seconds: remainingSeconds, locale: format.locale)) remaining in \(step.displayTitle).")
            }
            if let remainingMeters, remainingMeters.isFinite, remainingMeters > 0 {
                return String(localized: "\(spokenDistance(meters: remainingMeters, format: format)) remaining in \(step.displayTitle).")
            }
            return nil

        case .workoutSegmentCompleted(let role, let nextStep):
            if let nextStep {
                return String(localized: "\(role.title) complete. Next: \(spokenStepInstruction(nextStep, format: format)).")
            }
            return String(localized: "\(role.title) complete.")

        case .workoutRepetitionChanged(let step):
            guard let repIndex = step.repetitionIndex, let repCount = step.repetitionCount else { return nil }
            return String(localized: "Repetition \(repIndex) of \(repCount).")

        case .workoutPaceStatus(let status, _):
            switch status {
            case .inRange:
                return String(localized: "Within target pace range.")
            case .fasterThanTarget:
                return String(localized: "Faster than target pace range.")
            case .slowerThanTarget:
                return String(localized: "Slower than target pace range.")
            case .insufficientData:
                return nil
            }

        case .structuredWorkoutCompleted(let workoutName, let completedSegments, _):
            return String(localized: "\(workoutName) complete. \(completedSegments) segments completed. Recording continues until you finish.")
        }
    }

    private static func spokenStepInstruction(_ step: ExpandedWorkoutStep, format: DistanceFormat) -> String {
        var description = step.displayTitle
        if let repIndex = step.repetitionIndex, let repCount = step.repetitionCount, repCount > 1 {
            description += ", " + String(localized: "repetition \(repIndex) of \(repCount)")
        }
        switch step.target {
        case .duration(let seconds):
            description += ", " + spokenDuration(seconds: seconds, locale: format.locale)
        case .distance(let meters):
            description += ", " + spokenDistance(meters: meters, format: format)
        case .manual:
            description += ", " + String(localized: "manual step")
        }
        return description
    }

    static func previewMessage(preferences: AssistantPreferences, format: DistanceFormat) -> String {
        let sampleDistance: Double = format.unit == .miles ? 1_609.344 : 1_000
        let sampleDuration: TimeInterval = 330
        let sampleMetrics = RunFeedbackMetricsSnapshot(
            distanceMeters: sampleDistance,
            activeSeconds: sampleDuration,
            averagePaceSecondsPerKilometer: 330,
            currentPaceSecondsPerKilometer: 325,
            goal: .distance(meters: sampleDistance * 5),
            goalProgress: RunGoal.distance(meters: sampleDistance * 5).progress(distanceMeters: sampleDistance, activeSeconds: sampleDuration)
        )
        let event = RunFeedbackEvent(
            sessionID: UUID(),
            occurredAt: sampleDuration,
            kind: .distanceMilestone(index: 1, distanceMeters: sampleDistance),
            metrics: sampleMetrics
        )
        return message(for: event, preferences: preferences, format: format)
            ?? String(localized: "SloRun voice feedback preview.")
    }

    private static func appendConfiguredMetrics(
        to parts: inout [String],
        metrics: RunFeedbackMetricsSnapshot,
        included: Set<VoiceFeedbackMetric>,
        format: DistanceFormat
    ) {
        if included.contains(.distance), metrics.distanceMeters.isFinite, metrics.distanceMeters > 0 {
            parts.append(spokenDistance(meters: metrics.distanceMeters, format: format))
        }
        if included.contains(.activeDuration), metrics.activeSeconds.isFinite, metrics.activeSeconds > 0 {
            parts.append(spokenDuration(seconds: metrics.activeSeconds, locale: format.locale))
        }
        if included.contains(.averagePace),
           let average = spokenPace(
                label: String(localized: "Average pace"),
                secondsPerKilometer: metrics.averagePaceSecondsPerKilometer,
                format: format
           ) {
            parts.append(average)
        }
        if included.contains(.currentPace),
           let current = spokenPace(
                label: String(localized: "Current pace"),
                secondsPerKilometer: metrics.currentPaceSecondsPerKilometer,
                format: format
           ) {
            parts.append(current)
        }
        if included.contains(.goalProgress),
           let progress = metrics.goalProgress,
           !progress.reached,
           let remaining = spokenRemaining(progress: progress, format: format) {
            parts.append(remaining)
        }
    }

    static func spokenDistance(meters: Double, format: DistanceFormat) -> String {
        let converted = format.value(meters: meters)
        let isWhole = abs(converted - converted.rounded()) < 0.05
        let unit: UnitLength = format.unit == .miles ? .miles : .kilometers
        let style = Measurement<UnitLength>.FormatStyle(
            width: .wide,
            locale: format.locale,
            usage: .asProvided,
            numberFormatStyle: .number.locale(format.locale).precision(.fractionLength(isWhole ? 0 : 1))
        )
        return Measurement(value: converted, unit: unit).formatted(style)
    }

    static func spokenDuration(seconds: TimeInterval, locale: Locale) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60

        var components = DateComponents()
        if hours > 0 { components.hour = hours }
        if minutes > 0 || (hours == 0 && remainder == 0) { components.minute = minutes }
        if remainder > 0, hours == 0 { components.second = remainder }

        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = hours > 0 ? [.hour, .minute] : [.minute, .second]
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: components) ?? DistanceFormat.clock(seconds)
    }

    static func spokenPace(label: String, secondsPerKilometer: Double?, format: DistanceFormat) -> String? {
        guard let secondsPerKilometer,
              secondsPerKilometer.isFinite,
              secondsPerKilometer > 0,
              secondsPerKilometer < Double(Int.max / 2) else { return nil }
        let converted = secondsPerKilometer * format.unit.meters / 1000
        guard converted.isFinite, converted > 0, converted < Double(Int.max / 2) else { return nil }
        let rounded = Int(converted.rounded())
        let duration = spokenDuration(seconds: TimeInterval(rounded), locale: format.locale)
        let unitLabel = format.unit == .miles ? String(localized: "per mile") : String(localized: "per kilometer")
        return "\(label) \(duration) \(unitLabel)"
    }

    private static func spokenRemaining(progress: RunGoalProgress, format: DistanceFormat) -> String? {
        guard progress.remaining.isFinite, progress.remaining > 0 else { return nil }
        switch progress.goal {
        case .distance:
            return String(localized: "\(spokenDistance(meters: progress.remaining, format: format)) remaining")
        case .duration:
            return String(localized: "\(spokenDuration(seconds: progress.remaining, locale: format.locale)) remaining")
        case .open:
            return nil
        }
    }
}
