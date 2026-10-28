import SwiftUI

private struct DistanceFormatKey: EnvironmentKey {
    static let defaultValue = DistanceFormat()
}
extension EnvironmentValues {
    var distanceFormat: DistanceFormat {
        get { self[DistanceFormatKey.self] }
        set { self[DistanceFormatKey.self] = newValue }
    }
}
extension RunSessionSnapshot {
    var actualAveragePace: Double? {
        recordedRun?.metrics.averagePaceSecondsPerKilometer
            ?? (distanceKilometers > 0 && elapsedSeconds > 0 ? Double(elapsedSeconds) / distanceKilometers : nil)
    }
}
