import SwiftUI
import WidgetKit

@main
struct SlorunWidgetBundle: WidgetBundle {
    var body: some Widget {
        RunLiveActivityWidget()
        WeeklyProgressWidget()
        NextWorkoutWidget()
        LatestActivityWidget()
        QuickRunWidget()
    }
}
