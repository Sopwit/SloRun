import SafariServices
import SwiftUI

struct RunWeatherCard: View {
    enum Surface {
        case home(openRun: () -> Void)
        case preparation(region: WeatherRegion?)
    }

    @Environment(RunWeather.self) private var weather: RunWeather?
    @Environment(RunPreferences.self) private var preferences
    @Environment(\.distanceFormat) private var format
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var request: Request?
    @State private var showsDetails = false
    let surface: Surface
    let authorized: Bool

    private struct Request: Equatable {
        let id = UUID()
        let region: WeatherRegion
    }

    private var region: WeatherRegion? {
        if case .preparation(let region) = surface { return region }
        return nil
    }

    var body: some View {
        if preferences.showWeather, let weather {
            TimelineView(.explicit(weather.displayUpdates(since: .now))) { _ in
                let now = Date.now
                let reading = visibleReading(weather, at: now)
                SlorunCard {
                    if let reading {
                        Button { showsDetails = true } label: {
                            VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                                Label(heading(reading.report.conditions), systemImage: "cloud.sun")
                                    .font(.headline)
                                Text(sourceStatus(reading.freshness)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityHint("Opens weather details")
                        attribution(reading.report.attribution)
                    } else {
                        Text("Weather").font(.headline).accessibilityAddTraits(.isHeader)
                    }
                    status(weather, hasReading: reading != nil, at: now)
                    if authorized, weather.isConfigured {
                        if let region {
                            Button(reading == nil ? "Check Weather" : "Refresh Weather") {
                                request = Request(region: region)
                            }
                            .buttonStyle(.bordered)
                            .disabled(weather.availability == .loading || !weather.canRefresh(for: region, at: now))
                        } else if case .home(let openRun) = surface, reading == nil {
                            Button("Open Run to Check Weather", action: openRun).buttonStyle(.bordered)
                        }
                    }
                }
                .sheet(isPresented: $showsDetails) { details(weather) }
            }
            .task(id: request) {
                guard scenePhase == .active, authorized, let request else { return }
                await weather.refresh(for: request.region)
            }
            .onChange(of: authorized) { _, allowed in if !allowed { request = nil } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { request = nil } }
            .onDisappear { request = nil }
        }
    }

    private func visibleReading(_ weather: RunWeather, at date: Date) -> RunWeather.Reading? {
        guard authorized else { return nil }
        if case .preparation(nil) = surface { return nil }
        return weather.reading(for: region, at: date)
    }

    @ViewBuilder
    private func status(_ weather: RunWeather, hasReading: Bool, at date: Date) -> some View {
        if !weather.isConfigured {
            Text("Weather is unavailable on this build.").foregroundStyle(.secondary)
        } else if !authorized {
            Text("Location access is required for nearby weather.").foregroundStyle(.secondary)
        } else if case .preparation(nil) = surface {
            Text("Check GPS to get nearby weather.").foregroundStyle(.secondary)
        } else {
            switch weather.availability {
            case .loading:
                SwiftUI.ProgressView("Loading weather")
            case .offline:
                Text("Offline · weather could not refresh.").foregroundStyle(.secondary)
            case .unauthorized:
                Text("Apple Weather access was denied.").foregroundStyle(.secondary)
            case .unavailable:
                Text("Weather is currently unavailable.").foregroundStyle(.secondary)
            case .error:
                Text("Weather couldn’t load.").foregroundStyle(.secondary)
            case .awaitingLocation, .ready:
                if !hasReading, region != nil {
                    Text("Weather uses an approximate location from your GPS check.").foregroundStyle(.secondary)
                }
            }
            if let region, let retryAt = weather.retryAt(for: region, at: date) {
                Text("Refresh available at \(retryAt, format: .dateTime.hour().minute().second()).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func heading(_ conditions: WeatherConditions) -> String {
        let parts = [conditions.condition, conditions.temperatureCelsius.map(temperature)].compactMap { $0 }
        return parts.isEmpty ? String(localized: "Weather details") : parts.joined(separator: " · ")
    }

    private func sourceStatus(_ freshness: RunWeather.Freshness) -> String {
        switch freshness {
        case .fresh: String(localized: "Current conditions")
        case .cached:
            switch surface {
            case .home: String(localized: "Cached · last checked area")
            case .preparation: String(localized: "Cached conditions")
            }
        case .stale:
            switch surface {
            case .home: String(localized: "Stale · last checked area")
            case .preparation: String(localized: "Stale conditions")
            }
        }
    }

    private func temperature(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .wide, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale))
    }

    private func windSpeed(_ metersPerSecond: Double) -> String {
        Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond)
            .converted(to: format.unit == .miles ? .milesPerHour : .kilometersPerHour)
            .formatted(.measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale))
    }

    @ViewBuilder
    private func details(_ weather: RunWeather) -> some View {
        WeatherSheet {
            TimelineView(.explicit(weather.displayUpdates(since: .now))) { _ in
                if let reading = visibleReading(weather, at: .now) {
                    let conditions = reading.report.conditions
                    ScrollView {
                        VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                            Text(heading(conditions)).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            Text(sourceStatus(reading.freshness)).foregroundStyle(.secondary)
                            if let date = conditions.observationTime {
                                LabeledContent("Conditions timestamp", value: date.formatted(date: .abbreviated, time: .shortened))
                            }
                            let unavailable = String(localized: "Unavailable")
                            LabeledContent("Feels like", value: conditions.apparentCelsius.map(temperature) ?? unavailable)
                            LabeledContent("Precipitation chance", value: conditions.precipitation?.probability.formatted(.percent) ?? unavailable)
                            if let precipitation = conditions.precipitation {
                                LabeledContent("Forecast hour", value: precipitation.forecastTime.formatted(date: .abbreviated, time: .shortened))
                            }
                            LabeledContent("Wind speed", value: conditions.windMetersPerSecond.map(windSpeed) ?? unavailable)
                            if let direction = conditions.windDirection { LabeledContent("Wind from", value: direction) }
                            LabeledContent("Humidity", value: conditions.humidity?.formatted(.percent) ?? unavailable)
                            LabeledContent("UV index", value: conditions.uvIndex?.formatted() ?? unavailable)
                            attribution(reading.report.attribution)
                        }
                        .slorunReadingColumn()
                    }
                } else {
                    ContentUnavailableView("Weather unavailable", systemImage: "cloud.slash",
                                           description: Text("Return to Run preparation to check weather."))
                }
            }
        }
    }

    private func attribution(_ attribution: RunWeatherReport.Attribution) -> some View {
        WeatherAttributionLink(attribution: attribution, colorScheme: colorScheme)
    }
}

private struct WeatherAttributionLink: View {
    let attribution: RunWeatherReport.Attribution
    let colorScheme: ColorScheme
    @State private var presentsLegal = false

    var body: some View {
        Button { presentsLegal = true } label: {
            let data = colorScheme == .dark ? attribution.markOnDark : attribution.markOnLight
            if let mark = UIImage(data: data) {
                Image(uiImage: mark)
                    .resizable().scaledToFit().frame(maxWidth: 126, maxHeight: 22)
                    .frame(minHeight: SlorunLayout.minimumTarget)
            }
        }
        .accessibilityLabel("Apple Weather attribution and data sources")
        .sheet(isPresented: $presentsLegal) { WeatherLegalPage(url: attribution.legalURL).ignoresSafeArea() }
    }
}

private struct WeatherLegalPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct WeatherSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Weather")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
