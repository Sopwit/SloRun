import Foundation
import Observation

@MainActor @Observable final class TrainingRunIntent {
    var workoutID: UUID?
    var title: String?
    var goal: RunGoal?
    var structuredWorkout: StructuredWorkout?
    var requestID: UUID?
    var plannedWorkout: PlannedRunContext? {
        guard let workoutID, let title else { return nil }
        return PlannedRunContext(workoutID: workoutID, title: title)
    }

    func prepare(_ workout: TrainingWorkout, structuredWorkout: StructuredWorkout? = nil) {
        workoutID = workout.id
        title = structuredWorkout?.name ?? workout.kind.title
        self.structuredWorkout = structuredWorkout
        goal = .duration(seconds: Double(workout.targetMinutes * 60))
        requestID = UUID()
    }
    func prepareStructuredWorkout(_ workout: StructuredWorkout) {
        guard workout.isValid else { return }
        workoutID = nil
        title = nil
        structuredWorkout = workout
        goal = .open
        requestID = UUID()
    }
    func prepareGoal(_ suggestedGoal: RunGoal) {
        guard suggestedGoal.isValid else { return }
        workoutID = nil; title = nil; structuredWorkout = nil
        goal = suggestedGoal; requestID = UUID()
    }
    func clear() { workoutID = nil; title = nil; goal = nil; structuredWorkout = nil }
}

// Presentation uses the plan's zone too; a midnight Date formatted in the device zone
// could otherwise display the preceding day after travel.
extension TrainingConfiguration {
    var scheduleDateFormat: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        style.calendar = calendar; style.timeZone = calendar.timeZone
        return style
    }
}
