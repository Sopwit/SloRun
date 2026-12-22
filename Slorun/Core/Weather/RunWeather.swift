import Foundation
import Observation

/// Rounded before any data crosses the provider boundary. One hundredth of a degree
/// is about 1.1 km of latitude. This key carries no route or location history.
nonisolated struct WeatherRegion: Equatable, Sendable {
    private let latitudeCell: Int
    private let longitudeCell: Int
    var latitude: Double { Double(latitudeCell) / 100 }
    var longitude: Double { Double(longitudeCell) / 100 }

    init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        latitudeCell = Int((latitude * 100).rounded())
        let cell = Int((longitude * 100).rounded())
        longitudeCell = cell == 18_000 ? -18_000 : cell
    }
}

nonisolated struct WeatherConditions: Equatable, Sendable {
    let temperatureCelsius: Double?
    let apparentCelsius: Double?
    let condition: String?
    let windMetersPerSecond: Double?
    let windDirection: String?
    let humidity: Double?
    let uvIndex: Int?
    let observationTime: Date?
    let precipitation: HourlyPrecipitation?

    init(temperatureCelsius: Double?, apparentCelsius: Double?, condition: String?,
         windMetersPerSecond: Double?, windDirection: String?, humidity: Double?, uvIndex: Int?,
         observationTime: Date?, precipitation: HourlyPrecipitation?) {
        self.temperatureCelsius = temperatureCelsius.flatMap { $0.isFinite && $0 >= -273.15 ? $0 : nil }
        self.apparentCelsius = apparentCelsius.flatMap { $0.isFinite && $0 >= -273.15 ? $0 : nil }
        self.condition = condition.flatMap { $0.isEmpty ? nil : $0 }
        self.windMetersPerSecond = windMetersPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.windDirection = self.windMetersPerSecond.flatMap { speed in
            speed > 0 ? windDirection.flatMap { $0.isEmpty ? nil : $0 } : nil
        }
        self.humidity = humidity.flatMap { (0...1).contains($0) ? $0 : nil }
        self.uvIndex = uvIndex.flatMap { $0 >= 0 ? $0 : nil }
        self.observationTime = observationTime.flatMap { $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil }
        self.precipitation = precipitation
    }
}

nonisolated struct HourlyPrecipitation: Equatable, Sendable {
    let probability: Double
    let forecastTime: Date

    init?(probability: Double, forecastTime: Date) {
        guard (0...1).contains(probability), forecastTime.timeIntervalSinceReferenceDate.isFinite else { return nil }
        self.probability = probability
        self.forecastTime = forecastTime
    }
}

nonisolated struct RunWeatherReport: Equatable, Sendable {
    enum Provenance: Sendable { case appleWeather }

    let conditions: WeatherConditions
    let expiresAt: Date
    let provenance: Provenance
    let attribution: Attribution

    struct Attribution: Equatable, Sendable {
        let legalURL: URL
        let markOnLight: Data
        let markOnDark: Data
    }
}

enum WeatherAvailability: Equatable {
    case unavailable, awaitingLocation, unauthorized, loading, ready, offline, error
}

enum RunWeatherFailure: Error, Equatable {
    case offline, unauthorized, unavailable
}

/// The UI owns request lifetime. The provider accepts an already rounded region only.
@MainActor protocol RunWeatherProvider {
    func weather(for region: WeatherRegion, at now: Date) async throws -> RunWeatherReport
}

@MainActor @Observable
final class RunWeather {
    enum Freshness: Equatable { case fresh, cached, stale }

    struct Reading {
        let report: RunWeatherReport
        let freshness: Freshness
    }

    private struct Cache {
        let region: WeatherRegion
        let report: RunWeatherReport
        let receivedAt: Date
        var reused = false

        var discardAt: Date { receivedAt.addingTimeInterval(20 * 60) }

        func freshness(at now: Date) -> Freshness {
            guard let observedAt = report.conditions.observationTime,
                  (-120..<900).contains(now.timeIntervalSince(observedAt)),
                  now < report.expiresAt, now.timeIntervalSince(receivedAt) < 10 * 60 else { return .stale }
            return reused ? .cached : .fresh
        }
    }

    @ObservationIgnored private let provider: (any RunWeatherProvider)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var isRequestInFlight = false
    @ObservationIgnored private var discardRequest = false
    private var lastAttempt: Date?
    private var cache: Cache?
    private(set) var availability: WeatherAvailability = .awaitingLocation
    var isConfigured: Bool { provider != nil }
    var discardAt: Date? { cache?.discardAt }

    init(provider: (any RunWeatherProvider)?, now: @escaping () -> Date = { .now }) {
        self.provider = provider
        self.now = now
        if provider == nil { availability = .unavailable }
    }

    func reading(for region: WeatherRegion? = nil, at date: Date) -> Reading? {
        guard let cache, date < cache.discardAt, date >= cache.receivedAt,
              region == nil || region == cache.region else { return nil }
        // Home surfaces a previously requested location, and always labels reuse explicitly.
        let freshness = cache.freshness(at: date)
        return Reading(report: cache.report, freshness: region == nil && freshness == .fresh ? .cached : freshness)
    }

    /// Presentation wake-ups only. No network work is scheduled at these times.
    func displayUpdates(since date: Date) -> [Date] {
        var updates = [date]
        if let lastAttempt { updates.append(lastAttempt.addingTimeInterval(60)) }
        if let cache {
            updates += [cache.report.expiresAt, cache.receivedAt.addingTimeInterval(10 * 60), cache.discardAt]
            if let observedAt = cache.report.conditions.observationTime {
                updates += [observedAt.addingTimeInterval(-120), observedAt.addingTimeInterval(900)]
            }
        }
        return Array(Set(updates.filter { $0 >= date })).sorted()
    }

    func expire(at date: Date) {
        if let cache, date >= cache.discardAt || date < cache.receivedAt { self.cache = nil }
    }

    func clear() {
        discardRequest = true
        lastAttempt = nil
        cache = nil
        availability = isConfigured ? .awaitingLocation : .unavailable
    }

    func retryAt(for region: WeatherRegion, at date: Date) -> Date? {
        if let reading = reading(for: region, at: date), reading.freshness != .stale { return nil }
        guard let lastAttempt, (0..<60).contains(date.timeIntervalSince(lastAttempt)) else { return nil }
        return lastAttempt.addingTimeInterval(60)
    }

    func canRefresh(for region: WeatherRegion, at date: Date) -> Bool {
        retryAt(for: region, at: date) == nil
    }

    func refresh(for region: WeatherRegion) async {
        guard let provider, !isRequestInFlight, !Task.isCancelled else { return }
        let startedAt = now()
        expire(at: startedAt)
        if let cache, cache.region == region, cache.freshness(at: startedAt) != .stale {
            self.cache?.reused = true
            availability = .ready
            return
        }
        if let lastAttempt, (0..<60).contains(startedAt.timeIntervalSince(lastAttempt)) { return }

        isRequestInFlight = true
        discardRequest = false
        lastAttempt = startedAt
        let previous = availability == .ready ? WeatherAvailability.awaitingLocation : availability
        availability = .loading
        defer {
            isRequestInFlight = false
            if !discardRequest, availability == .loading { availability = previous }
        }
        do {
            let report = try await provider.weather(for: region, at: startedAt)
            try Task.checkCancellation()
            guard !discardRequest else { return }
            cache = Cache(region: region, report: report, receivedAt: now())
            availability = .ready
        } catch {
            guard !discardRequest, !Task.isCancelled, !(error is CancellationError) else { return }
            switch error as? RunWeatherFailure {
            case .offline: availability = .offline
            case .unauthorized: availability = .unauthorized
            case .unavailable: availability = .unavailable
            case nil: availability = .error
            }
        }
    }
}
