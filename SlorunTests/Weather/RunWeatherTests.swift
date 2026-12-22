import Foundation
import Testing
@testable import Slorun

@MainActor
private final class WeatherStub: RunWeatherProvider {
    private var started: CheckedContinuation<Void, Never>?
    private var result: CheckedContinuation<RunWeatherReport, any Error>?
    private(set) var requests: [WeatherRegion] = []
    var immediateError: (any Error)?

    func weather(for region: WeatherRegion, at now: Date) async throws -> RunWeatherReport {
        requests.append(region)
        if let immediateError { throw immediateError }
        return try await withCheckedThrowingContinuation { continuation in
            result = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilPending() async {
        guard result == nil else { return }
        await withCheckedContinuation { started = $0 }
    }

    func finish(_ response: Result<RunWeatherReport, any Error>) {
        let pending = result
        result = nil
        pending?.resume(with: response)
    }
}

@MainActor
struct RunWeatherTests {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(at date: Date, expiresAfter: TimeInterval = 600) -> RunWeatherReport {
        RunWeatherReport(conditions: WeatherConditions(
            temperatureCelsius: 14, apparentCelsius: 12, condition: "Cloudy",
            windMetersPerSecond: 4, windDirection: "North", humidity: 0.6, uvIndex: 1,
            observationTime: date, precipitation: HourlyPrecipitation(probability: 0.2, forecastTime: date)),
            expiresAt: date.addingTimeInterval(expiresAfter), provenance: .appleWeather,
            attribution: .init(legalURL: URL(filePath: "/test-weather-attribution"), markOnLight: Data(), markOnDark: Data()))
    }

    @Test func providerCoordinatesAreCoarseAndValidated() throws {
        let region = try #require(WeatherRegion(latitude: 41.012311, longitude: 28.976812))
        #expect(region.latitude == 41.01)
        #expect(region.longitude == 28.98)
        #expect(region == WeatherRegion(latitude: 41.0102, longitude: 28.98))
        #expect(WeatherRegion(latitude: 0, longitude: 180) == WeatherRegion(latitude: 0, longitude: -180))
        #expect(WeatherRegion(latitude: .nan, longitude: 0) == nil)
        #expect(WeatherRegion(latitude: 91, longitude: 0) == nil)
        #expect(WeatherRegion(latitude: 1, longitude: 181) == nil)
    }

    @Test func unavailableFieldsRemainAbsentWithoutLosingValidValues() {
        let conditions = WeatherConditions(temperatureCelsius: .nan, apparentCelsius: -4, condition: "",
                                           windMetersPerSecond: 0, windDirection: "North", humidity: 1.01, uvIndex: -1,
                                           observationTime: nil, precipitation: nil)
        #expect(conditions.temperatureCelsius == nil)
        #expect(conditions.apparentCelsius == -4)
        #expect(conditions.condition == nil)
        #expect(conditions.windMetersPerSecond == 0)
        #expect(conditions.windDirection == nil)
        #expect(conditions.humidity == nil)
        #expect(conditions.uvIndex == nil)
        #expect(conditions.observationTime == nil)
        #expect(conditions.precipitation == nil)
        #expect(HourlyPrecipitation(probability: 0, forecastTime: epoch)?.probability == 0)
        #expect(HourlyPrecipitation(probability: .nan, forecastTime: epoch) == nil)
    }

    @Test func unconfiguredWeatherIsUnavailableWithoutRequestingLocation() async throws {
        let region = try #require(WeatherRegion(latitude: 0, longitude: 0))
        let weather = RunWeather(provider: nil)
        await weather.refresh(for: region)
        #expect(!weather.isConfigured)
        #expect(weather.availability == .unavailable)
        #expect(weather.reading(at: epoch) == nil)
    }

    @Test func simultaneousRequestsDeduplicateAndFreshDataIsReused() async throws {
        let region = try #require(WeatherRegion(latitude: 0, longitude: 0))
        let provider = WeatherStub()
        let weather = RunWeather(provider: provider, now: { epoch })
        let first = Task { await weather.refresh(for: region) }
        await provider.waitUntilPending()
        #expect(weather.availability == .loading)
        await weather.refresh(for: region)
        #expect(provider.requests == [region])
        let response = report(at: epoch)
        provider.finish(.success(response))
        await first.value
        #expect(weather.reading(for: region, at: epoch)?.freshness == .fresh)
        #expect(weather.reading(at: epoch)?.freshness == .cached)
        await weather.refresh(for: region)
        #expect(provider.requests == [region])
        #expect(weather.reading(for: region, at: epoch)?.freshness == .cached)
        #expect(weather.reading(for: region, at: epoch)?.report == response)
    }

    @Test func expiredDataIsStaleDuringOfflineFailureThenDiscarded() async throws {
        let region = try #require(WeatherRegion(latitude: 0, longitude: 0))
        let other = try #require(WeatherRegion(latitude: 1, longitude: 0))
        let provider = WeatherStub()
        let clock = ExperienceClock()
        let weather = RunWeather(provider: provider, now: { clock.instant.date })
        let first = Task { await weather.refresh(for: region) }
        await provider.waitUntilPending()
        provider.finish(.success(report(at: clock.epoch, expiresAfter: 300)))
        await first.value
        #expect(weather.reading(for: other, at: epoch) == nil)
        clock.seconds = 299
        #expect(weather.reading(for: region, at: clock.instant.date)?.freshness == .fresh)
        clock.seconds = 300
        #expect(weather.reading(for: region, at: clock.instant.date)?.freshness == .stale)
        provider.immediateError = RunWeatherFailure.offline
        await weather.refresh(for: region)
        #expect(weather.availability == .offline)
        #expect(weather.reading(for: region, at: clock.instant.date)?.freshness == .stale)
        await weather.refresh(for: region)
        #expect(provider.requests.count == 2)
        #expect(weather.retryAt(for: region, at: clock.instant.date) == clock.epoch.addingTimeInterval(360))
        clock.seconds = 1200
        weather.expire(at: clock.instant.date)
        #expect(weather.reading(at: clock.instant.date) == nil)
        #expect(weather.discardAt == nil)
    }

    @Test func canceledResponseNeverPublishesWeather() async throws {
        let region = try #require(WeatherRegion(latitude: 0, longitude: 0))
        let provider = WeatherStub()
        let weather = RunWeather(provider: provider, now: { epoch })
        let request = Task { await weather.refresh(for: region) }
        await provider.waitUntilPending()
        request.cancel()
        provider.finish(.success(report(at: epoch)))
        await request.value
        #expect(weather.reading(at: epoch) == nil)
        #expect(weather.availability == .awaitingLocation)
    }

    @Test func revokingConsentRejectsInFlightResponseAndBlocksDuplicateWork() async throws {
        let region = try #require(WeatherRegion(latitude: 0, longitude: 0))
        let provider = WeatherStub()
        let weather = RunWeather(provider: provider, now: { epoch })
        let request = Task { await weather.refresh(for: region) }
        await provider.waitUntilPending()
        weather.clear()
        await weather.refresh(for: region)
        #expect(provider.requests.count == 1)
        provider.finish(.success(report(at: epoch)))
        await request.value
        #expect(weather.reading(at: epoch) == nil)
        #expect(weather.availability == .awaitingLocation)
    }

    @Test func authorizationAndUnexpectedFailuresHaveDistinctStates() async throws {
        let region = try #require(WeatherRegion(latitude: 0, longitude: 0))
        let provider = WeatherStub()
        let clock = ExperienceClock()
        let weather = RunWeather(provider: provider, now: { clock.instant.date })
        provider.immediateError = RunWeatherFailure.unauthorized
        await weather.refresh(for: region)
        #expect(weather.availability == .unauthorized)
        clock.seconds = 60
        provider.immediateError = URLError(.timedOut)
        await weather.refresh(for: region)
        #expect(weather.availability == .error)
        clock.seconds = 120
        provider.immediateError = RunWeatherFailure.unavailable
        await weather.refresh(for: region)
        #expect(weather.availability == .unavailable)
        #expect(weather.reading(at: epoch) == nil)
    }
}
