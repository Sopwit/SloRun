import Foundation

struct ProfilePresentation {
    let name: String
    let weeklyGoalKilometers: Double
    let trainingGoal: String
    let units: String
    let shoes: String
}

enum ProfileDemoData {
    static let runner = ProfilePresentation(
        name: String(localized: "Sample Runner"),
        weeklyGoalKilometers: ProgressDemoData.weeklyGoalKilometers,
        trainingGoal: PlanDemoData.week.goal,
        units: String(localized: "Kilometers · min/km"),
        shoes: String(localized: "Everyday trainers")
    )
}
