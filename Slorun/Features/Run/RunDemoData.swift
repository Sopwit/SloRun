import Foundation

enum RunDemoData {
    // Fixed fixture: splits total 3.42 km and 18:31; average pace rounds to 5:25/km.
    static let sample = RunSessionSnapshot(
        date: PlanDemoData.today,
        distanceKilometers: 3.42,
        currentPaceSecondsPerKilometer: 324,
        elapsedSeconds: 1111,
        heartRate: 148,
        splits: [
            .init(id: 1, distanceKilometers: 1, durationSeconds: 331),
            .init(id: 2, distanceKilometers: 1, durationSeconds: 322),
            .init(id: 3, distanceKilometers: 1, durationSeconds: 318),
            .init(id: 4, distanceKilometers: 0.42, durationSeconds: 140)
        ]
    )

    // A single history shared by Home and Progress; all rows reuse RunSessionSnapshot.
    static let recent: [RunSessionSnapshot] = [
        sample,
        .init(date: PlanDemoData.date(5), distanceKilometers: 5,
              currentPaceSecondsPerKilometer: 360, elapsedSeconds: 1800, heartRate: nil,
              splits: (1...5).map { .init(id: $0, distanceKilometers: 1, durationSeconds: 360) }),
        .init(date: PlanDemoData.date(3), distanceKilometers: 7,
              currentPaceSecondsPerKilometer: 360, elapsedSeconds: 2520, heartRate: 142,
              splits: (1...7).map { .init(id: $0, distanceKilometers: 1, durationSeconds: 360) })
    ]

}
