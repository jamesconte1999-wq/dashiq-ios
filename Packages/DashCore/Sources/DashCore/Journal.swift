import Foundation

/// Everything DashIQ remembers. One file, written atomically, readable by future versions.
public struct Journal: Codable, Equatable, Sendable {
    public static let schema = 4
    public var schema = Journal.schema
    public var offers: [Offer] = []
    public var shifts: [Shift] = []
    public var waits: [Wait] = []
    public var sightings: [Sighting] = []
    public var spots: [Spot] = []
    public var places: [LearnedPlace] = []
    public var passes: [RidePass] = []
    public var expenses: [Expense] = []
    public var alerts: [DriverAlert] = []
    public init() {}

    enum CodingKeys: String, CodingKey { case schema, offers, shifts, waits, sightings, spots, places, passes, expenses, alerts }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A single damaged record must never cost the rest of the history.
        func list<T: Decodable>(_ key: CodingKeys) -> [T] {
            ((try? c.decodeIfPresent([Lenient<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
        }
        schema = Journal.schema
        offers = list(.offers); shifts = list(.shifts); waits = list(.waits); sightings = list(.sightings)
        spots = list(.spots); places = list(.places); passes = list(.passes); expenses = list(.expenses); alerts = list(.alerts)
    }

    public var shift: Shift? { shifts.last.flatMap { $0.end == nil ? $0 : nil } }
    public var active: Offer? { offers.last { $0.isActive } }
    public var completed: [Offer] { offers.filter(\.isDone) }

    public func fixedCosts(_ period: DateInterval) -> Double {
        passes.filter { period.start <= $0.start && $0.start < period.end }.reduce(0) { $0 + $1.price }
            + expenses.filter { period.start <= $0.date && $0.date < period.end }.reduce(0) { $0 + $1.amount }
    }
    public func online(_ period: DateInterval, now: Date) -> Double {
        shifts.reduce(0) { $0 + $1.seconds(in: period, now: now) }
    }
    public func idle(_ period: DateInterval) -> Double {
        waits.reduce(0) { total, w in
            guard w.end > w.start else { return total }
            return total + (DateInterval(start: w.start, end: w.end).intersection(with: period)?.duration ?? 0)
        }
    }

    /// Records a visit so the next offer from this merchant is routed from a known door.
    public mutating func learn(_ name: String, at p: Point) {
        guard !Names.key(name).isEmpty else { return }
        if let i = places.firstIndex(where: { Names.key($0.name) == Names.key(name) && $0.point.km(to: p) < 0.35 }) {
            let n = Double(min(places[i].visits, 9))
            places[i].point = Point(lat: (places[i].point.lat * n + p.lat) / (n + 1), lon: (places[i].point.lon * n + p.lon) / (n + 1))
            places[i].visits += 1
        } else { places.append(LearnedPlace(name: name, point: p)) }
    }
    public func learned(_ name: String, near: Point?) -> ResolvedPlace? {
        places.map { ($0, Names.similarity(name, $0.name)) }
            .filter { place, score in score >= 0.84 && (near.map { $0.km(to: place.point) < 9 } ?? true) }
            .max { a, b in
                let da = near.map { $0.km(to: a.0.point) } ?? 0, db = near.map { $0.km(to: b.0.point) } ?? 0
                return a.1 - da * 0.04 < b.1 - db * 0.04
            }
            .map { ResolvedPlace(name: $0.0.name, point: $0.0.point, source: .learned, score: $0.1) }
    }

    /// Ends a shift that was left running, at the last moment anything happened in it.
    public mutating func closeForgottenShift(_ now: Date, after hours: Double = 3) -> Bool {
        guard let i = shifts.indices.last, shifts[i].end == nil, active == nil else { return false }
        let start = shifts[i].start
        let last = ([start, shifts[i].pausedSince, waits.last?.end, alerts.last?.at] + offers.suffix(20).map { $0.finished ?? $0.date }).compactMap { $0 }.filter { $0 >= start && $0 <= now }.max() ?? start
        guard now.timeIntervalSince(last) > hours * 3600 else { return false }
        if let since = shifts[i].pausedSince { shifts[i].breaks.append(DateInterval(start: since, end: max(since, last))); shifts[i].pausedSince = nil }
        shifts[i].end = last
        return true
    }

    /// Folds an accepted add-on into the running trip, so one engagement stays one ledger entry.
    public mutating func extendTrip(with add: LiveOffer, at now: Date) -> Bool {
        guard let i = offers.lastIndex(where: { $0.isActive }) else { return false }
        offers[i].offered += add.pay; offers[i].pay += add.pay; offers[i].km += add.km
        offers[i].minutes += add.minutes ?? 0; offers[i].drops += max(1, add.drops)
        for m in add.merchants where !offers[i].merchants.contains(where: { Names.similarity($0, m) > 0.85 }) { offers[i].merchants.append(m); offers[i].pickups = (offers[i].pickups ?? 1) + 1 }
        offers[i].dropoff = nil; offers[i].dropArea = nil
        offers[i].log("Add-on of \(Format.money(add.pay)) included", at: now)
        return true
    }

    /// Drops detail that no model uses any more. Earnings are never removed.
    public mutating func tidy(_ now: Date) {
        let limit = now.addingTimeInterval(-200 * 86400)
        waits.removeAll { $0.end < limit || $0.end <= $0.start }
        sightings.removeAll { $0.time < limit }
        offers.removeAll { [.seen, .expired].contains($0.status) && $0.date < limit }
        if alerts.count > 80 { alerts.removeFirst(alerts.count - 80) }
    }
}

struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Import from 0.2 and 0.3

public enum Migration {
    struct OldPin: Decodable { var area: String; var location: Point; var merchant: String? }
    struct OldSpan: Decodable { var area: String; var start: Date; var end: Date }
    struct OldClock: Decodable { var spans: [OldSpan]?; var since: Date?; var area: String? }
    struct OldScan: Decodable { var source: String; var time: Date; var area: String; var platform: Platform }
    struct OldLedger: Decodable {
        var offers: [Lenient<Offer>]?
        var idle: OldClock?
        var mapPins: [Lenient<OldPin>]?
        var scans: [Lenient<OldScan>]?
        var start: Date?
        var sessions: [Lenient<Shift>]?
        var passes: [Lenient<RidePass>]?
        var expenses: [Lenient<Expense>]?
    }

    /// Reads the UserDefaults blobs `dashiq.v3` or `dashiq.snapshot`. The originals are left untouched.
    public static func journal(fromLegacy data: Data, now: Date = Date()) -> Journal? {
        guard let old = try? JSONDecoder().decode(OldLedger.self, from: data) else { return nil }
        var out = Journal()
        let pins = (old.mapPins ?? []).compactMap(\.value)
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func place(_ area: String) -> Point? {
            pins.first { $0.merchant == nil && key($0.area) == key(area) }?.location
                ?? Gazetteer.bundled.suburbs.first { key($0.name) == key(area) }?.point
        }
        out.offers = (old.offers ?? []).compactMap(\.value).map { offer in
            var o = offer
            o.origin = o.area.flatMap(place)
            o.dropoff = o.dropArea.flatMap(place)?.blurred
            return o
        }
        let logged = Set(out.offers.compactMap(\.source))
        out.sightings = (old.scans ?? []).compactMap(\.value).filter { !logged.contains($0.source) }
            .compactMap { s in place(s.area).map { Sighting(time: s.time, point: $0, platform: s.platform) } }
        out.waits = (old.idle?.spans ?? []).compactMap { s in place(s.area).map { Wait(point: $0, start: s.start, end: s.end) } }
        // IdleClock keeps the current wait in `since` until the next sync. Import that open span too.
        let lastMark = (out.offers.map(\.earnedAt) + out.waits.map(\.end) + [old.start, old.idle?.since].compactMap { $0 }).max()
        if let idle = old.idle, let since = idle.since, let area = idle.area, !area.isEmpty, let point = place(area) {
            let live = lastMark.map { now.timeIntervalSince($0) < 1800 } ?? false
            let end = live ? now : (lastMark ?? since)
            if end > since { out.waits.append(Wait(point: point, start: since, end: end)) }
        }
        out.shifts = (old.sessions ?? []).compactMap(\.value)
        // A shift left open by the old version is closed at its last recorded activity, not at today's date.
        if let start = old.start {
            let last = ([start] + out.offers.map(\.earnedAt) + out.waits.map(\.end) + [old.idle?.since].compactMap { $0 }).filter { $0 >= start }.max() ?? start
            out.shifts.append(Shift(start: start, end: now.timeIntervalSince(last) < 1800 ? nil : last))
        }
        out.spots = pins.filter { $0.merchant == nil }.map { Spot(name: $0.area, point: $0.location) }
        for p in pins { if let name = p.merchant { out.learn(name, at: p.location) } }
        out.passes = (old.passes ?? []).compactMap(\.value)
        out.expenses = (old.expenses ?? []).compactMap(\.value)
        return out
    }
}
