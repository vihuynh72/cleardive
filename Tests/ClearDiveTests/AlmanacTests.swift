import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

@Suite struct AlmanacTests {
    private final class Asked: Sendable { let urls = Mutex<[URL]>([]) }
    private let asked = Asked()

    /// As the sources answer, with two days and seven hours of weather.
    private func almanac(_ region: String = "en_US") -> Almanac {
        Almanac(load: { [asked] url in
            asked.urls.withLock { $0.append(url) }
            let answer = switch url.host()! {
            case "open.er-api.com": #"{"result":"success","time_last_update_unix":1798718400,"base_code":"EUR","rates":{"EUR":1,"USD":1.060329,"VND":27519.183635,"BTC":0.0000093721}}"#
            case "geocoding-api.open-meteo.com" where url.query()!.contains("Atlantis"): #"{"generationtime_ms":0.4}"#
            case "geocoding-api.open-meteo.com": #"{"results":[{"id":4975802,"name":"Portland","latitude":43.65737,"longitude":-70.2589,"admin1":"Maine","country":"United States","population":66881}]}"#
            default: """
                {"timezone":"America/New_York","current":{"time":"2026-12-31T16:45","interval":900,"temperature_2m":32.4,"apparent_temperature":23.9,"weather_code":3,"wind_speed_10m":7.8},
                "hourly":{"time":["2026-12-31T16:00","2026-12-31T17:00","2026-12-31T18:00","2026-12-31T19:00","2026-12-31T20:00","2026-12-31T21:00","2027-01-01T00:00"],
                "temperature_2m":[32.4,31.6,31,30,29.5,29,null],"precipitation_probability":[5,3,3,4,40,45,null],"weather_code":[3,3,3,3,71,71,null]},
                "daily":{"time":["2026-12-31","2027-01-01"],"weather_code":[71,0],"temperature_2m_max":[34.4,38.3],"temperature_2m_min":[26.6,28.1],"precipitation_probability_max":[45,2],
                "precipitation_sum":[0.12,0],"sunrise":["2026-12-31T07:13","2027-01-01T07:13"],"sunset":["2026-12-31T16:13","2027-01-01T16:14"]}}
                """
            }
            return Data(answer.utf8)
        }, locale: Locale(identifier: region))
    }

    @Test func knowsTheWeather() async throws {
        let lines = try await almanac().answer("weather Portland, Maine").replacing("\u{202F}", with: " ").components(separatedBy: "\n")
        #expect(lines == ["Weather in Portland, Maine, United States, from open-meteo.com", "Now, 4:45 PM there: 32 °F, feels like 24, overcast, wind 8 mph",
                          "Thu 5 PM: 32 °F, overcast, rain or snow 3 %", "Thu 8 PM: 30 °F, snow, rain or snow 40 %",
                          "Thursday, Dec 31, the whole day: 27 to 34 °F, snow, rain or snow 45 %, 0.12 in, sun 7:13 AM to 4:13 PM",
                          "Friday, Jan 1, the whole day: 28 to 38 °F, clear, rain or snow 2 %, 0.0 in, sun 7:13 AM to 4:14 PM"])
        let urls = asked.urls.withLock { $0 }.map { $0.absoluteString.removingPercentEncoding! }
        #expect(urls.count == 2 && urls[0].contains("name=Portland, Maine") && urls[1].contains("latitude=43.65737&longitude=-70.2589") && urls[1].contains("temperature_unit=fahrenheit"))
        // Everybody gets the degrees that they are used to.
        #expect(try await almanac("de_DE").answer("weather in Portland").contains("32 °C"))
        #expect(asked.urls.withLock { $0.last!.query()! }.contains("temperature_unit=celsius&wind_speed_unit=kmh"))
        await #expect(throws: DriverError.failed("There is no place called Atlantis on the map.")) { _ = try await almanac().answer("weather Atlantis") }
    }

    @Test(arguments: [("rate 100 EUR USD", "100 EUR is 106.03 USD, at the middle rate of Dec 31: 1 EUR is 1.06 USD"), ("rate 1,000 eur to vnd", "1,000 EUR is 27,519,183.64 VND, at the middle rate of Dec 31: 1 EUR is 27,519.18 VND"),
                      ("rate EUR BTC", "1 EUR is 0.000009372 BTC, at the middle rate of Dec 31: 1 EUR is 0.000009372 BTC")])
    func knowsWhatMoneyIsWorth(question: String, answer: String) async throws { #expect(try await almanac().answer(question) == answer) }

    @Test func saysWhatIsMissing() async {
        await #expect(throws: DriverError.failed("There is no rate for ABC.")) { _ = try await almanac().answer("rate 5 EUR ABC") }
        await #expect(throws: DriverError.failed("It takes an amount and the codes of two currencies, such as rate 100 EUR USD.")) { _ = try await almanac().answer("rate a lot of money") }
        let nobody = Almanac(load: { _ in throw URLError(.timedOut) })
        await #expect(throws: DriverError.failed("The source for that does not answer. Use find instead.")) { _ = try await nobody.answer("weather Portland") }
    }
}
