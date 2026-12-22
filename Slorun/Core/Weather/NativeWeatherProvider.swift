import CoreLocation
import UIKit
import WeatherKit

@MainActor
struct NativeWeatherProvider: RunWeatherProvider {
    static func configured(bundle: Bundle = .main) -> NativeWeatherProvider? {
        guard bundle.object(forInfoDictionaryKey: "SlorunWeatherKitEnabled") as? Bool == true else { return nil }
        return NativeWeatherProvider()
    }

    func weather(for region: WeatherRegion, at now: Date) async throws -> RunWeatherReport {
        let service = WeatherService.shared
        let location = CLLocation(latitude: region.latitude, longitude: region.longitude)
        do {
            let hourStart = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 3600) * 3600)
            let nearTerm = WeatherQuery<Forecast<HourWeather>>.hourly(startDate: hourStart, endDate: hourStart.addingTimeInterval(7200))
            let (current, hourly) = try await service.weather(for: location, including: .current, nearTerm)
            try Task.checkCancellation()
            let hour = hourly.first { (0..<3600).contains(now.timeIntervalSince($0.date)) }
            let precipitation = hour.flatMap { HourlyPrecipitation(probability: $0.precipitationChance, forecastTime: $0.date) }

            let forecastExpiry = precipitation.map {
                min(hourly.metadata.expirationDate, $0.forecastTime.addingTimeInterval(3600))
            }
            let expiresAt = min(current.metadata.expirationDate, forecastExpiry ?? current.metadata.expirationDate)

            let attribution = try await service.attribution
            async let markOnLight = downloadMark(attribution.combinedMarkDarkURL)
            async let markOnDark = downloadMark(attribution.combinedMarkLightURL)
            let marks = try await (markOnLight, markOnDark)
            try Task.checkCancellation()

            return RunWeatherReport(conditions: WeatherConditions(
                temperatureCelsius: current.temperature.converted(to: .celsius).value,
                apparentCelsius: current.apparentTemperature.converted(to: .celsius).value,
                condition: current.condition.description,
                windMetersPerSecond: current.wind.speed.converted(to: .metersPerSecond).value,
                windDirection: current.wind.compassDirection.accessibilityDescription,
                humidity: current.humidity, uvIndex: current.uvIndex.value, observationTime: current.date,
                precipitation: precipitation),
                expiresAt: expiresAt,
                provenance: .appleWeather,
                attribution: .init(legalURL: attribution.legalPageURL, markOnLight: marks.0, markOnDark: marks.1))
        } catch WeatherError.permissionDenied {
            throw RunWeatherFailure.unauthorized
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw RunWeatherFailure.offline
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }

    private func downloadMark(_ url: URL) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              data.count <= 256_000, UIImage(data: data) != nil else { throw RunWeatherFailure.unavailable }
        return data
    }
}
