import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home, plan, run, progress, profile

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .plan: "Plan"
        case .run: "Run"
        case .progress: "Progress"
        case .profile: "Profile"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .plan: "calendar"
        case .run: "figure.run"
        case .progress: "chart.line.uptrend.xyaxis"
        case .profile: "person.crop.circle"
        }
    }
}
