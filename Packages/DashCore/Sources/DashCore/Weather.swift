import Foundation

public struct Sky: Codable, Equatable, Sendable {
    public struct Hour: Codable, Equatable, Sendable, Identifiable {
        public var time: Date
        public var temperature: Double
        public var rain: Double
        public var rainChance: Int?
        public var wind: Double
        public var gust: Double?
        public var id: Date { time }
        public init(time: Date, temperature: Double, rain: Double, rainChance: Int?, wind: Double, gust: Double?) {
            self.time = time; self.temperature = temperature; self.rain = rain; self.rainChance = rainChance; self.wind = wind; self.gust = gust
        }
    }
    public enum Source: String, Codable, Sendable { case openMeteo = "Open-Meteo", metNorway = "MET Norway" }

    public var point: Point
    public var fetched: Date
    public var temperature: Double
    public var feelsLike: Double?
    public var humidity: Double?
    public var wind: Double
    public var gust: Double?
    /// Direction the wind comes from, degrees.
    public var windFrom: Double?
    /// Current-hour precipitation in millimetres. Nil when the source omitted it.
    public var rain: Double?
    public var code: Int?
    public var isDay: Bool
    public var hours: [Hour]
    public var sunset: Date?
    public var uv: Double?
    public var source: Source

    public init(point: Point, fetched: Date, temperature: Double, feelsLike: Double?, humidity: Double?, wind: Double, gust: Double?, windFrom: Double?, rain: Double?, code: Int?, isDay: Bool,
                hours: [Hour], sunset: Date?, uv: Double?, source: Source) {
        self.point = point; self.fetched = fetched; self.temperature = temperature; self.feelsLike = feelsLike; self.humidity = humidity; self.wind = wind; self.gust = gust
        self.windFrom = windFrom; self.rain = rain; self.code = code; self.isDay = isDay; self.hours = hours; self.sunset = sunset; self.uv = uv; self.source = source
    }

    public var symbol: String {
        if let code {
            switch code {
            case 95...: return "cloud.bolt.rain.fill"
            case 80...82, 61...67: return "cloud.rain.fill"
            case 51...57: return "cloud.drizzle.fill"
            case 45, 48: return "cloud.fog.fill"
            case 3: return "cloud.fill"
            case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
            default: return isDay ? "sun.max.fill" : "moon.stars.fill"
            }
        }
        return (rain ?? 0) > 0.2 ? "cloud.rain.fill" : isDay ? "sun.max.fill" : "moon.stars.fill"
    }

    /// How much slower riding is likely to be. Small on purpose: these are cautious adjustments, not measurements.
    public var slowdown: Double {
        var f = 1.0
        if let rain, rain >= 0.2 { f += 0.06 }
        if let rain, rain >= 2 { f += 0.06 }
        if wind >= 25 { f += 0.05 }
        if wind >= 38 { f += 0.07 }
        return f
    }

    public struct Notice: Equatable, Sendable, Identifiable { public var symbol: String, text: String, serious: Bool; public var id: String { text } }
    public func notices(_ now: Date, until end: Date? = nil) -> [Notice] {
        var out: [Notice] = []
        let ahead = hours.filter { $0.time > now.addingTimeInterval(-1800) && $0.time < (end ?? now.addingTimeInterval(4 * 3600)) }
        if (code ?? 0) >= 95 { out.append(Notice(symbol: "cloud.bolt.fill", text: "Thunderstorm. Take shelter and stop riding.", serious: true)) }
        func wet(_ h: Hour) -> Bool { h.rain >= 0.3 && (h.rainChance ?? 60) >= 40 }
        if let rain, rain >= 0.2 { out.append(Notice(symbol: "cloud.rain.fill", text: "Raining now. Wet roads, longer stopping distance.", serious: rain >= 2)) }
        else if let first = ahead.first(where: wet) {
            let wait = first.time.timeIntervalSince(now) / 60
            out.append(Notice(symbol: "umbrella.fill", text: wait <= 20 ? "Rain likely within the hour" : "Rain likely from \(Self.clock(first.time))", serious: false))
        }
        let blow = max(gust ?? 0, ahead.compactMap(\.gust).max() ?? 0)
        if blow >= 50 { out.append(Notice(symbol: "wind", text: "Gusts to \(Int(blow)) km/h. Take care on bridges and ridges.", serious: true)) }
        if let hot = feelsLike, hot >= 34 { out.append(Notice(symbol: "thermometer.sun.fill", text: "Feels like \(Int(hot))°. Drink water and rest in shade.", serious: hot >= 38)) }
        if let uv, uv >= 8, isDay { out.append(Notice(symbol: "sun.max.trianglebadge.exclamationmark.fill", text: "UV index \(Int(uv)). Cover up and use sunscreen.", serious: false)) }
        if let sunset, sunset > now, sunset.timeIntervalSince(now) < 2700 { out.append(Notice(symbol: "sunset.fill", text: "Sunset at \(Self.clock(sunset)). Lights on.", serious: false)) }
        return out
    }
    static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.timeZone = Demand.sydney.timeZone; f.locale = Locale(identifier: "en_AU"); f.dateFormat = "h:mm a"
        return f.string(from: d).lowercased()
    }
}

/// Cache, expiry and display rules from the original weather mandate.
public enum SkyUse {
    public static let refreshAfter: TimeInterval = 900
    public static let staleAfter: TimeInterval = 3600
    public static let moveRefreshKm = 3.0

    public static func usable(_ sky: Sky?, enabled: Bool, now: Date) -> Sky? {
        guard enabled, let sky, now.timeIntervalSince(sky.fetched) < staleAfter else { return nil }
        return sky
    }

    /// Repeat a request only after the cached forecast expires, unless the rider has moved about 3 km.
    public static func shouldFetch(cached: Sky?, at p: Point, now: Date, force: Bool, reuseUntil: Date?) -> Bool {
        guard let cached else { return true }
        if cached.point.km(to: p.coarse) >= moveRefreshKm { return true }
        let until = reuseUntil ?? cached.fetched.addingTimeInterval(refreshAfter)
        if now < until { return false }
        if !force, now.timeIntervalSince(cached.fetched) < refreshAfter { return false }
        return true
    }

    /// MET Norway: never repeat before `Expires`. Always keep a forecast for at least 15 minutes.
    public static func reuseUntil(fetched: Date, expiresHeader: String?) -> Date {
        let floor = fetched.addingTimeInterval(refreshAfter)
        guard let expiresHeader, let expires = rfc1123(expiresHeader) else { return floor }
        return max(expires, floor)
    }

    static func rfc1123(_ text: String) -> Date? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss zzz"
        return parser.date(from: text)
    }
}

public enum SkyDecoder {
    public static func openMeteoURL(_ p: Point) -> URL {
        let c = p.coarse
        return URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(c.lat)&longitude=\(c.lon)"
            + "&current=temperature_2m,relative_humidity_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m,wind_gusts_10m,wind_direction_10m,is_day"
            + "&hourly=temperature_2m,precipitation_probability,precipitation,wind_speed_10m,wind_gusts_10m,uv_index&forecast_hours=12"
            + "&daily=sunset&forecast_days=2&timezone=Australia%2FSydney&timeformat=unixtime"
            + "&temperature_unit=celsius&wind_speed_unit=kmh&precipitation_unit=mm")!
    }
    public static func metURL(_ p: Point) -> URL {
        let c = p.coarse
        return URL(string: "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=\(c.lat)&lon=\(c.lon)")!
    }

    struct OpenMeteo: Decodable {
        struct Current: Decodable {
            var time: Double, temperature_2m: Double, relative_humidity_2m: Double?, apparent_temperature: Double?, precipitation: Double?
            var weather_code: Int?, wind_speed_10m: Double, wind_gusts_10m: Double?, wind_direction_10m: Double?, is_day: Int?
        }
        struct Units: Decodable {
            var temperature_2m: String?, wind_speed_10m: String?, precipitation: String?
        }
        struct Hourly: Decodable {
            var time: [Double], temperature_2m: [Double?], precipitation_probability: [Int?]?, precipitation: [Double?]
            var wind_speed_10m: [Double?], wind_gusts_10m: [Double?]?, uv_index: [Double?]?
        }
        struct Daily: Decodable { var sunset: [Double]? }
        var current: Current, current_units: Units?, hourly: Hourly, daily: Daily?
    }
    public static func openMeteo(_ data: Data, at p: Point, now: Date) throws -> Sky {
        let r = try JSONDecoder().decode(OpenMeteo.self, from: data), h = r.hourly
        try requireMetric(r.current_units)
        let observed = Date(timeIntervalSince1970: r.current.time)
        guard abs(now.timeIntervalSince(observed)) < SkyUse.staleAfter else { throw URLError(.cannotParseResponse) }
        func value<T>(_ list: [T?]?, _ i: Int) -> T? { list.flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        let hours = h.time.indices.compactMap { i -> Sky.Hour? in
            guard let t = value(h.temperature_2m, i) else { return nil }
            return Sky.Hour(time: Date(timeIntervalSince1970: h.time[i]), temperature: t, rain: value(h.precipitation, i) ?? 0,
                            rainChance: value(h.precipitation_probability, i), wind: value(h.wind_speed_10m, i) ?? 0, gust: value(h.wind_gusts_10m, i))
        }
        return Sky(point: p.coarse, fetched: now, temperature: r.current.temperature_2m, feelsLike: r.current.apparent_temperature, humidity: r.current.relative_humidity_2m,
                   wind: r.current.wind_speed_10m, gust: r.current.wind_gusts_10m, windFrom: r.current.wind_direction_10m, rain: r.current.precipitation,
                   code: r.current.weather_code, isDay: r.current.is_day != 0, hours: hours,
                   sunset: r.daily?.sunset?.map { Date(timeIntervalSince1970: $0) }.first { $0 > now }, uv: value(h.uv_index, 0), source: .openMeteo)
    }

    struct Met: Decodable {
        struct Details: Decodable {
            var air_temperature: Double?, relative_humidity: Double?, wind_speed: Double?, wind_speed_of_gust: Double?, wind_from_direction: Double?
            var ultraviolet_index_clear_sky: Double?, precipitation_amount: Double?, probability_of_precipitation: Double?
        }
        struct Block: Decodable { var details: Details?; var summary: Summary? }
        struct Summary: Decodable { var symbol_code: String? }
        struct Payload: Decodable { var instant: Block; var next_1_hours: Block? }
        struct Sample: Decodable { var time: Date; var data: Payload }
        struct Properties: Decodable { var timeseries: [Sample] }
        var properties: Properties
    }
    public static func metNorway(_ data: Data, at p: Point, now: Date) throws -> Sky {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let series = try decoder.decode(Met.self, from: data).properties.timeseries
        guard let current = series.last(where: { $0.time <= now && now.timeIntervalSince($0.time) < SkyUse.staleAfter }),
              let d = current.data.instant.details, let t = d.air_temperature, let wind = d.wind_speed
        else { throw URLError(.cannotParseResponse) }
        let hours = series.filter { $0.time >= current.time }.prefix(12).compactMap { r -> Sky.Hour? in
            guard let x = r.data.instant.details, let t = x.air_temperature else { return nil }
            let next = r.data.next_1_hours?.details
            return Sky.Hour(time: r.time, temperature: t, rain: next?.precipitation_amount ?? 0, rainChance: next?.probability_of_precipitation.map { Int($0) },
                            wind: (x.wind_speed ?? 0) * 3.6, gust: x.wind_speed_of_gust.map { $0 * 3.6 })
        }
        let symbol = current.data.next_1_hours?.summary?.symbol_code ?? ""
        let hour = Demand.hour(now)
        return Sky(point: p.coarse, fetched: now, temperature: t, feelsLike: nil, humidity: d.relative_humidity, wind: wind * 3.6,
                   gust: d.wind_speed_of_gust.map { $0 * 3.6 }, windFrom: d.wind_from_direction, rain: current.data.next_1_hours?.details?.precipitation_amount,
                   code: symbol.contains("thunder") ? 95 : nil, isDay: symbol.contains("_day") || (!symbol.contains("_night") && (6..<19).contains(hour)),
                   hours: hours, sunset: nil, uv: d.ultraviolet_index_clear_sky, source: .metNorway)
    }

    static func requireMetric(_ units: OpenMeteo.Units?) throws {
        guard let units else { return }
        func matches(_ value: String?, _ allowed: [String]) -> Bool {
            guard let value else { return true }
            return allowed.contains { value.compare($0, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        }
        guard matches(units.temperature_2m, ["°C", "C", "celsius"]),
              matches(units.wind_speed_10m, ["km/h", "kmh"]),
              matches(units.precipitation, ["mm"])
        else { throw URLError(.cannotParseResponse) }
    }
}
