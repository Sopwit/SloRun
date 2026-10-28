import Foundation
import SwiftData
import Testing
import UIKit
import ImageIO
@testable import Slorun

@MainActor struct ProfileAndFormatTests {
    func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID()).json") }
    func image(size: CGFloat = 100) -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
    }
    @Test func optionalProfileFieldsPersistWithoutFictionalDefaults() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let store = LocalProfileStore(url: url)
        #expect(store.profile == nil && store.issue == nil)
        try store.save(name: "   ", photo: nil)
        let reopened = LocalProfileStore(url: url)
        #expect(reopened.profile?.displayName == nil)
        #expect(reopened.profile?.photoJPEG == nil)
        try reopened.save(name: "  Emir  ", photo: nil)
        #expect(LocalProfileStore(url: url).profile?.displayName == "Emir")
    }
    @Test func invalidNameAndPhotoDoNotOverwriteValidProfile() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let store = LocalProfileStore(url: url); try store.save(name: "Runner", photo: nil)
        #expect(throws: LocalProfileStore.Failure.self) { try store.save(name: String(repeating: "x", count: 61), photo: nil) }
        #expect(throws: LocalProfileStore.Failure.self) { try store.save(name: "A\nB", photo: nil) }
        #expect(throws: LocalProfileStore.Failure.self) { try store.save(name: "Valid", photo: Data([0])) }
        #expect(LocalProfileStore(url: url).profile?.displayName == "Runner")
    }
    @Test func photoDownsamplingReplacementAndRemovalHaveNoOrphanFiles() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let photo = try LocalProfileStore.preparePhoto(image(size: 1200))
        #expect(photo.count <= LocalProfileStore.maximumPhotoBytes)
        let source = try #require(CGImageSourceCreateWithData(photo as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyPixelWidth] as? Int) == 512)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        let store = LocalProfileStore(url: url); try store.save(name: "", photo: photo)
        #expect(LocalProfileStore(url: url).profile?.photoJPEG == photo)
        try store.save(name: "", photo: try LocalProfileStore.preparePhoto(image(size: 200)))
        #expect(store.profile?.photoJPEG != photo)
        try store.save(name: "", photo: nil)
        #expect(LocalProfileStore(url: url).profile?.photoJPEG == nil)
        #expect((try Data(contentsOf: url)).count < 100)
    }
    @Test func oversizedUnsupportedAndCorruptPhotosAreRejected() {
        #expect(throws: LocalProfileStore.Failure.self) { try LocalProfileStore.preparePhoto(Data(repeating: 0, count: LocalProfileStore.maximumPhotoInput + 1)) }
        #expect(throws: LocalProfileStore.Failure.self) { try LocalProfileStore.preparePhoto(Data("not an image".utf8)) }
    }
    @Test func malformedAndFutureProfileRemainOnDiskWithoutReplacement() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        for data in [Data([0]), try JSONEncoder().encode(LocalProfile(version: 9, displayName: nil, photoJPEG: nil))] {
            try data.write(to: url)
            let store = LocalProfileStore(url: url)
            #expect(store.issue != nil && store.profile == nil)
            #expect(throws: LocalProfileStore.Failure.self) { try store.save(name: "New", photo: nil) }
            #expect(try Data(contentsOf: url) == data)
        }
    }
    @Test func profileWriteFailureDoesNotAcknowledgeSavedState() throws {
        let url = file().appendingPathComponent("missing-parent/profile.json")
        let store = LocalProfileStore(url: url)
        #expect(throws: (any Error).self) { try store.save(name: "Runner", photo: nil) }
        #expect(store.profile == nil)
    }
    @Test func kilometersAndMilesUseExactPresentationConversion() {
        let km = DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US_POSIX"))
        let mi = DistanceFormat(unit: .miles, locale: Locale(identifier: "en_US_POSIX"))
        #expect(km.distance(meters: 1609.344) == "1.61 km")
        #expect(mi.distance(meters: 1609.344) == "1.00 mi")
        #expect(mi.distance(meters: 0) == "0.00 mi")
        #expect(km.number(meters: -1000, signed: true) == "-1.00")
        #expect(km.number(meters: .nan) == "—")
    }
    @Test func paceConversionAndMinuteRoundingAreConsistent() {
        let km = DistanceFormat(unit: .kilometers), mi = DistanceFormat(unit: .miles)
        #expect(km.pace(secondsPerKilometer: 300) == "5:00")
        #expect(mi.pace(secondsPerKilometer: 300) == "8:03")
        #expect(km.pace(secondsPerKilometer: 359.8) == "6:00")
        for invalid in [Double.nan, .infinity, 0, -1] { #expect(mi.pace(secondsPerKilometer: invalid) == "—") }
        #expect(mi.pace(secondsPerKilometer: nil) == "—")
    }
    @Test func unitPreferencePersistsAndCorruptionFallsBackWithoutChangingGoals() {
        let suite = "units.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = RunPreferences(defaults: defaults)
        #expect(preferences.distanceUnit == .kilometers)
        preferences.defaultGoal = .distance(meters: 5000)
        preferences.distanceUnit = .miles
        let reopened = RunPreferences(defaults: defaults)
        #expect(reopened.distanceUnit == .miles && reopened.defaultGoal == .distance(meters: 5000))
        defaults.set("unknown", forKey: "run.distanceUnit.v1")
        #expect(RunPreferences(defaults: defaults).distanceUnit == .kilometers)
    }
    @Test func goalProgressAndStoredMetricsRemainMetersWhenDisplayedAsMiles() throws {
        let goal = RunGoal.distance(meters: 5000), progress = try #require(goal.progress(distanceMeters: 6000, activeSeconds: 300))
        let format = DistanceFormat(unit: .miles, locale: Locale(identifier: "en_US_POSIX"))
        #expect(format.goalTitle(goal).contains("3.11 mi"))
        #expect(format.goalDetail(progress).contains("3.73"))
        #expect(progress.reached && progress.actual == 6000 && goal.target == 5000)
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true)), id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: id)
        _ = format.distance(meters: store.history[0].snapshot.distanceKilometers * 1000)
        #expect(try store.load(id).recordedRun?.metrics.distanceMeters == 2150)
    }
    @Test func accessibilityPresentationDistinguishesLinksAndInterruptedStates() {
        #expect(TrainingWorkoutStatus.completed.presentationTitle.contains("saved run linked"))
        #expect(RunCheckpoint.Phase.active.reviewTitle == "Was recording")
        #expect(RunCheckpoint.Phase.pausedManual.reviewTitle == "Was manually paused")
        #expect(DistanceUnit.miles.paceDescription == "minutes per mile")
    }
}
