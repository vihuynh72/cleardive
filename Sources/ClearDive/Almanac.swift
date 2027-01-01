import DiveCore
import Foundation

/// The weather, and what money is worth in another currency, each from one public source that needs no key. A search on the web
/// takes seven seconds for that, and finds the climate instead of the forecast.
struct Almanac: Sendable {
    /// Tests bring their own.
    var load: @Sendable (URL) async throws -> Data = { try await quick.data(from: $0).0 }
    var locale = Locale.current

    private static let quick = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 4
        return URLSession(configuration: settings)
    }()

    /// Answers "weather Portland, Maine" and "rate 100 EUR USD". The source learns the place or the currencies, and nothing else.
    func answer(_ question: String) async throws -> String {
        let words = question.split(separator: " ", maxSplits: 1).map(String.init)
        do {
            return try await words[0] == "rate" ? rate(words.last!) : weather(in: words.last!)
        } catch let error where !(error is DriverError) {
            throw DriverError.failed("The source for that does not answer. Use find instead.")
        }
    }

    private func read<T: Decodable>(_ type: T.Type, _ address: String, _ query: KeyValuePairs<String, String> = [:]) async throws -> T {
        try await JSONDecoder().decode(type, from: load(URL(string: address)!.appending(queryItems: query.map { URLQueryItem(name: $0, value: $1) })))
    }

    // MARK: - Money

    // Named as the sources name them.
    private struct Rates: Decodable { let rates: [String: Double], time_last_update_unix: Double }

    private func rate(_ said: String) async throws -> String {
        let words = said.uppercased().replacing(",", with: "").split(separator: " "), codes = words.filter { $0.count == 3 && $0.allSatisfy(\.isLetter) }.map(String.init)
        guard codes.count == 2 else { throw DriverError.failed("It takes an amount and the codes of two currencies, such as rate 100 EUR USD.") }
        let amount = words.lazy.compactMap { Double($0) }.first ?? 1, known = try await read(Rates.self, "https://open.er-api.com/v6/latest/\(codes[0])")
        guard let one = known.rates[codes[1]] else { throw DriverError.failed("There is no rate for \(codes[1]).") }
        func money(_ value: Double) -> String { value.formatted(value >= 1 ? .number.precision(.fractionLength(0...2)).locale(locale) : .number.precision(.significantDigits(1...4)).locale(locale)) }
        let day = Date(timeIntervalSince1970: known.time_last_update_unix).formatted(.dateTime.month().day().locale(locale))
        return "\(money(amount)) \(codes[0]) is \(money(amount * one)) \(codes[1]), at the middle rate of \(day): 1 \(codes[0]) is \(money(one)) \(codes[1])"
    }

    // MARK: - Weather

    private struct Places: Decodable {
        struct Place: Decodable { let name: String, latitude: Double, longitude: Double, admin1: String?, country: String? }
        let results: [Place]?
    }

    private struct Forecast: Decodable {
        struct Now: Decodable { let time: String, temperature_2m: Double, apparent_temperature: Double, weather_code: Int, wind_speed_10m: Double }
        struct Hours: Decodable { let time: [String], temperature_2m: [Double?], precipitation_probability: [Double?], weather_code: [Int?] }
        struct Days: Decodable {
            let time: [String], weather_code: [Int?], temperature_2m_max: [Double?], temperature_2m_min: [Double?], precipitation_probability_max: [Double?], precipitation_sum: [Double?]
            let sunrise: [String], sunset: [String]
        }
        let current: Now, hourly: Hours, daily: Days
    }

    private func weather(in place: String) async throws -> String {
        let name = String(place.replacing(#/(?i)^(?:in|for|at) /#, with: "").prefix(80))
        guard let place = try await read(Places.self, "https://geocoding-api.open-meteo.com/v1/search", ["name": name, "count": "1", "language": "en"]).results?.first else {
            throw DriverError.failed("There is no place called \(name) on the map.")
        }
        let isWarmInF = UnitTemperature(forLocale: locale) == .fahrenheit, isMetric = locale.measurementSystem == .metric, unit = isWarmInF ? "°F" : "°C"
        let forecast = try await read(Forecast.self, "https://api.open-meteo.com/v1/forecast", [
            "latitude": "\(place.latitude)", "longitude": "\(place.longitude)", "timezone": "auto", "forecast_days": "7",
            "temperature_unit": isWarmInF ? "fahrenheit" : "celsius", "wind_speed_unit": isMetric ? "kmh" : "mph", "precipitation_unit": isMetric ? "mm" : "inch",
            "current": "temperature_2m,apparent_temperature,weather_code,wind_speed_10m", "hourly": "temperature_2m,precipitation_probability,weather_code",
            "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset",
        ])
        let (now, hours, days) = (forecast.current, forecast.hourly, forecast.daily), clock = Date.FormatStyle.dateTime.hour().minute()
        func round(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))" } ?? "?" }
        // Every third hour until tomorrow night says enough about an evening or a morning.
        let next = hours.time.indices.filter { hours.time[$0] > now.time }.prefix(36).enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
        return ([
            "Weather in \([place.name, place.admin1, place.country].compactMap(\.self).joined(separator: ", ")), from open-meteo.com",
            "Now, \(time(now.time, clock)) there: \(round(now.temperature_2m)) \(unit), feels like \(round(now.apparent_temperature)), \(Self.sky(now.weather_code)), wind \(round(now.wind_speed_10m)) \(isMetric ? "km/h" : "mph")",
        ] + next.map { i in
            "\(time(hours.time[i], .dateTime.weekday().hour())): \(round(hours.temperature_2m[i])) \(unit), \(Self.sky(hours.weather_code[i])), rain or snow \(round(hours.precipitation_probability[i])) %"
        } + days.time.indices.map { i in
            "\(time(days.time[i], .dateTime.weekday(.wide).month().day())), the whole day: \(round(days.temperature_2m_min[i])) to \(round(days.temperature_2m_max[i])) \(unit), \(Self.sky(days.weather_code[i])), "
                + "rain or snow \(round(days.precipitation_probability_max[i])) %, \(days.precipitation_sum[i] ?? 0) \(isMetric ? "mm" : "in"), sun \(time(days.sunrise[i], clock)) to \(time(days.sunset[i], clock))"
        }).joined(separator: "\n")
    }

    /// The times of a place are its own, so they are read and written without any zone.
    private func time(_ text: String, _ style: Date.FormatStyle) -> String {
        var style = style.locale(locale)
        style.timeZone = .gmt
        return (try? Date(text.count > 10 ? "\(text):00Z" : "\(text)T00:00:00Z", strategy: .iso8601).formatted(style)) ?? text
    }

    /// The codes are those of the World Meteorological Organization.
    private static func sky(_ code: Int?) -> String {
        switch code ?? -1 {
        case 0: "clear"
        case 1: "mostly clear"
        case 2: "partly cloudy"
        case 3: "overcast"
        case 45, 48: "fog"
        case 51...57: "drizzle"
        case 61...67: "rain"
        case 71...77: "snow"
        case 80...82: "showers"
        case 85, 86: "snow showers"
        case 95...99: "thunderstorm"
        default: "unknown sky"
        }
    }
}
