import Foundation
import Testing
@testable import DashCore

/// Original 0.3 weather mandate, checked with synthetic coordinates and mocked payloads only.
@Suite struct WeatherMandateTests {
    let now = at("2026-12-30 18:30")
    /// Invented fix, not a saved home pin.
    let precise = Point(lat: -33.81234, lon: 151.17891)
    let other = Point(lat: -33.86880, lon: 151.20930)

    func openMeteoJSON(time: Date = Date(timeIntervalSince1970: 0), temperature: Double = 24.6, wind: Double = 18.4,
                       precipitation: Double? = 0, units: String? = nil) -> Data {
        let t = (time == Date(timeIntervalSince1970: 0) ? now : time).timeIntervalSince1970
        let rain = precipitation.map { "\"precipitation\":\($0)," } ?? ""
        let unitBlock = units.map { ",\"current_units\":\($0)" } ?? ""
        return Data("""
        {"current":{"time":\(t),"temperature_2m":\(temperature),"relative_humidity_2m":71,"apparent_temperature":26.1,\(rain)"weather_code":2,"wind_speed_10m":\(wind),"wind_gusts_10m":28.0,"wind_direction_10m":140,"is_day":1},
         "hourly":{"time":[\(t)],"temperature_2m":[\(temperature)],"precipitation_probability":[10],"precipitation":[0],"wind_speed_10m":[\(wind)],"wind_gusts_10m":[28],"uv_index":[4]},
         "daily":{"sunset":[\(t + 3600)]}\(unitBlock)}
        """.utf8)
    }

    func metJSON(time: String, temperature: Double? = 23.1, wind: Double? = 5, rain: Double? = 0.7) -> Data {
        let temp = temperature.map { "\"air_temperature\":\($0)," } ?? ""
        let breeze = wind.map { "\"wind_speed\":\($0)," } ?? ""
        let wet = rain.map { ",\"next_1_hours\":{\"details\":{\"precipitation_amount\":\($0)}}" } ?? ""
        return Data("""
        {"properties":{"timeseries":[{"time":"\(time)","data":{"instant":{"details":{\(temp)\(breeze)"relative_humidity":60}}\(wet)}}]}}
        """.utf8)
    }

    @Test func requestsUseRoundedSyntheticCoordinatesOnly() {
        let open = SkyDecoder.openMeteoURL(precise).absoluteString
        let met = SkyDecoder.metURL(precise).absoluteString
        #expect(precise.coarse == Point(lat: -33.81, lon: 151.18))
        #expect(open.contains("latitude=-33.81") && open.contains("longitude=151.18"))
        #expect(met.contains("lat=-33.81") && met.contains("lon=151.18"))
        #expect(!open.contains("81234") && !open.contains("17891"))
        #expect(!met.contains("81234") && !met.contains("17891"))
        #expect(!open.contains("apikey") && !met.contains("apikey"))
        #expect(open.contains("https://api.open-meteo.com/") && met.contains("https://api.met.no/"))
        let decimals = { (url: String) in
            url.split { !$0.isNumber && $0 != "." && $0 != "-" }.compactMap { token -> Int? in
                guard token.contains("."), let frac = token.split(separator: ".").last else { return nil }
                return frac.count
            }.max() ?? 0
        }
        #expect(decimals(open) <= 2 && decimals(met) <= 2)
    }

    @Test func requestsPinAustralianUnits() {
        let url = SkyDecoder.openMeteoURL(precise).absoluteString
        #expect(url.contains("temperature_unit=celsius"))
        #expect(url.contains("wind_speed_unit=kmh"))
        #expect(url.contains("precipitation_unit=mm"))
        #expect(url.contains("timezone=Australia"))
    }

    @Test func openMeteoKeepsCelsiusAndKilometresPerHour() throws {
        let sky = try SkyDecoder.openMeteo(openMeteoJSON(units: #"{"temperature_2m":"°C","wind_speed_10m":"km/h","precipitation":"mm"}"#), at: precise, now: now)
        #expect(sky.temperature == 24.6 && sky.wind == 18.4 && sky.rain == 0)
        #expect(sky.point == precise.coarse)
        #expect(sky.source == .openMeteo)
    }

    @Test func metNorwayConvertsMetresPerSecondAndKeepsHourlyRain() throws {
        let sky = try SkyDecoder.metNorway(metJSON(time: "2026-12-30T07:00:00Z"), at: precise, now: now)
        #expect(sky.temperature == 23.1)
        #expect(sky.wind == 18)
        #expect(sky.rain == 0.7)
        #expect(sky.point == precise.coarse)
        #expect(sky.source == .metNorway)
    }

    @Test func metNorwayUsesTheCurrentHourAndDropsAStaleHour() throws {
        let current = try SkyDecoder.metNorway(metJSON(time: "2026-12-30T07:00:00Z", wind: 5, rain: 0.7), at: other, now: now)
        #expect(current.wind == 18 && current.rain == 0.7)
        #expect(throws: (any Error).self) {
            try SkyDecoder.metNorway(metJSON(time: "2026-12-30T06:00:00Z"), at: other, now: now)
        }
        #expect(throws: (any Error).self) {
            try SkyDecoder.metNorway(metJSON(time: "2026-12-30T08:00:00Z"), at: other, now: now)
        }
    }

    @Test func openMeteoRejectsAStaleCurrentObservation() {
        #expect(throws: (any Error).self) {
            try SkyDecoder.openMeteo(openMeteoJSON(time: now.addingTimeInterval(-3600)), at: precise, now: now)
        }
    }

    @Test func missingOrBrokenForecastsAreUnavailable() {
        #expect(throws: (any Error).self) { try SkyDecoder.openMeteo(Data("{".utf8), at: precise, now: now) }
        #expect(throws: (any Error).self) { try SkyDecoder.metNorway(Data(#"{"properties":{"timeseries":[]}}"#.utf8), at: precise, now: now) }
        #expect(throws: (any Error).self) { try SkyDecoder.metNorway(metJSON(time: "2026-12-30T07:00:00Z", wind: nil), at: precise, now: now) }
        #expect(throws: (any Error).self) { try SkyDecoder.metNorway(metJSON(time: "2026-12-30T07:00:00Z", temperature: nil), at: precise, now: now) }
        #expect(throws: (any Error).self) {
            try SkyDecoder.openMeteo(openMeteoJSON(units: #"{"temperature_2m":"°F","wind_speed_10m":"mph","precipitation":"inch"}"#), at: precise, now: now)
        }
    }

    @Test func missingRainIsNotTreatedAsAMeasuredZero() throws {
        let dryUnknown = try SkyDecoder.metNorway(metJSON(time: "2026-12-30T07:00:00Z", rain: nil), at: precise, now: now)
        #expect(dryUnknown.rain == nil)
        #expect(!dryUnknown.notices(now).contains { $0.text.hasPrefix("Raining now") })
        let openUnknown = try SkyDecoder.openMeteo(openMeteoJSON(precipitation: nil), at: precise, now: now)
        #expect(openUnknown.rain == nil)
    }

    @Test func cacheHonoursFifteenMinutesExpiresAndDistance() throws {
        let sky = try SkyDecoder.openMeteo(openMeteoJSON(), at: precise, now: now)
        #expect(!SkyUse.shouldFetch(cached: sky, at: precise, now: now.addingTimeInterval(60), force: false, reuseUntil: now.addingTimeInterval(900)))
        #expect(SkyUse.shouldFetch(cached: sky, at: precise, now: now.addingTimeInterval(901), force: false, reuseUntil: now.addingTimeInterval(900)))
        #expect(!SkyUse.shouldFetch(cached: sky, at: precise, now: now.addingTimeInterval(60), force: true, reuseUntil: now.addingTimeInterval(1800)))
        #expect(SkyUse.shouldFetch(cached: sky, at: other, now: now.addingTimeInterval(60), force: false, reuseUntil: now.addingTimeInterval(1800)))
        #expect(SkyUse.reuseUntil(fetched: now, expiresHeader: "Wed, 30 Dec 2026 08:00:00 GMT") == at("2026-12-30 19:00"))
        #expect(SkyUse.reuseUntil(fetched: now, expiresHeader: nil) == now.addingTimeInterval(900))
    }

    @Test func staleOrDisabledWeatherIsUnavailableForDecisions() throws {
        let sky = try SkyDecoder.openMeteo(openMeteoJSON(), at: precise, now: now)
        #expect(SkyUse.usable(sky, enabled: true, now: now.addingTimeInterval(600))?.slowdown == sky.slowdown)
        #expect(SkyUse.usable(sky, enabled: true, now: now.addingTimeInterval(3600)) == nil)
        #expect(SkyUse.usable(sky, enabled: false, now: now) == nil)
        #expect(SkyUse.usable(nil, enabled: true, now: now) == nil)
    }
}
