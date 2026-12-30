import Foundation

public enum Platform: String, Codable, CaseIterable, Sendable {
    case doorDash = "DoorDash"
    case uber = "Uber Eats"
    case unknown = "Other"
    public var spoken: String { self == .unknown ? "Unknown app" : (self == .uber ? "Uber" : rawValue) }
}

/// One offer from first sighting to final pay. Every state change is kept in `trail`.
public struct Offer: Codable, Identifiable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case seen, declined, expired, accepted, completed, cancelled }
    public struct Entry: Codable, Equatable, Sendable {
        public var at: Date
        public var what: String
        public var automatic: Bool
        public init(at: Date, what: String, automatic: Bool) { self.at = at; self.what = what; self.automatic = automatic }
    }
    public struct Milestones: Codable, Equatable, Sendable {
        public var accepted: Date?, atPickup: Date?, collected: Date?, atDropoff: Date?
        public init() {}
    }

    public var id = UUID()
    /// When the offer was first seen, or logged if it was typed in.
    public var date = Date()
    public var status = Status.seen
    public var platform = Platform.unknown
    public var offered: Double
    public var pay: Double
    public var km: Double
    /// Trip minutes used for decisions: advertised when shown, otherwise modelled.
    public var minutes: Double
    public var minutesAdvertised = true
    public var merchants: [String] = []
    public var orders: Int?
    public var pickups: Int?
    public var drops = 1
    public var dropsConfirmed = true
    public var items: Int?
    public var units: Int?
    public var shopping = false
    public var redCard = false
    public var cost = 0.0
    public var tip: Double?
    public var actualMinutes: Double?
    public var waitMinutes: Double?
    public var finished: Date?
    public var origin: Point?
    public var pickup: Point?
    public var dropoff: Point?
    public var area: String?
    public var dropArea: String?
    public var milestones = Milestones()
    public var trail: [Entry] = []
    public var source: String?
    public var vehicle: String?

    public init(offered: Double, km: Double, minutes: Double) {
        self.offered = offered; pay = offered; self.km = km; self.minutes = minutes
    }

    public var isActive: Bool { status == .accepted }
    public var isDone: Bool { status == .completed }
    public var net: Double { pay - cost }
    public var engaged: Double { actualMinutes ?? minutes }
    public var perKM: Double { km > 0 ? pay / km : 0 }
    public var earnedAt: Date { finished ?? date }
    public var title: String { merchants.isEmpty ? "Pickup not read" : merchants.joined(separator: " + ") }

    public mutating func log(_ what: String, at: Date, automatic: Bool = false) {
        trail.append(Entry(at: at, what: what, automatic: automatic))
    }

    enum CodingKeys: String, CodingKey {
        case id, date, status, platform, offered, pay, km, minutes, minutesAdvertised, merchants, orders, pickups, drops
        case dropsConfirmed, items, units, shopping, redCard, cost, tip, actualMinutes, waitMinutes, finished, origin, pickup
        case dropoff, area, dropArea, milestones, trail, source, vehicle
        // Version 0.2 and 0.3 names.
        case accepted, completed, venue, count, orderCount, pickupCount, offeredPay, timeEstimated, actual, wait, seenAt, acceptedArea, deliveredArea
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ key: CodingKeys, _ type: T.Type = T.self) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        pay = try c.decode(Double.self, forKey: .pay)
        km = try c.decode(Double.self, forKey: .km)
        minutes = try c.decode(Double.self, forKey: .minutes)
        id = opt(.id) ?? UUID()
        offered = opt(.offered) ?? opt(.offeredPay) ?? pay
        let legacy = opt(.status, Status.self) == nil
        if legacy {
            let accepted = opt(.accepted, Bool.self) ?? false, completed = opt(.completed, Bool.self) ?? false
            status = completed ? .completed : accepted ? .accepted : .declined
            // Before 0.3 every log was a DoorDash log.
            platform = opt(.platform) ?? .doorDash
            merchants = (opt(.venue, String.self) ?? "").components(separatedBy: " · ").filter { !$0.isEmpty }
            let logged = opt(.date, Date.self) ?? Date()
            date = opt(.seenAt) ?? logged
            if accepted || completed { milestones.accepted = logged }
            trail = [Entry(at: logged, what: "Imported from DashIQ 0.3", automatic: true)]
        } else {
            status = opt(.status) ?? .seen
            platform = opt(.platform) ?? .unknown
            merchants = opt(.merchants) ?? []
            date = opt(.date) ?? Date()
            milestones = opt(.milestones) ?? Milestones()
            trail = opt(.trail) ?? []
        }
        minutesAdvertised = opt(.minutesAdvertised) ?? !(opt(.timeEstimated, Bool.self) ?? false)
        orders = opt(.orders) ?? opt(.orderCount)
        pickups = opt(.pickups) ?? opt(.pickupCount)
        drops = opt(.drops) ?? opt(.count) ?? 1
        dropsConfirmed = opt(.dropsConfirmed) ?? true
        items = opt(.items); units = opt(.units)
        shopping = opt(.shopping) ?? false; redCard = opt(.redCard) ?? false
        cost = opt(.cost) ?? 0
        tip = opt(.tip)
        actualMinutes = opt(.actualMinutes) ?? opt(.actual)
        waitMinutes = opt(.waitMinutes) ?? opt(.wait)
        finished = opt(.finished)
        origin = opt(.origin); pickup = opt(.pickup); dropoff = opt(.dropoff)
        area = opt(.area) ?? opt(.acceptedArea)
        dropArea = opt(.dropArea) ?? opt(.deliveredArea)
        source = opt(.source); vehicle = opt(.vehicle)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(date, forKey: .date); try c.encode(status, forKey: .status)
        try c.encode(platform, forKey: .platform); try c.encode(offered, forKey: .offered); try c.encode(pay, forKey: .pay)
        try c.encode(km, forKey: .km); try c.encode(minutes, forKey: .minutes); try c.encode(minutesAdvertised, forKey: .minutesAdvertised)
        try c.encode(merchants, forKey: .merchants); try c.encodeIfPresent(orders, forKey: .orders)
        try c.encodeIfPresent(pickups, forKey: .pickups); try c.encode(drops, forKey: .drops)
        try c.encode(dropsConfirmed, forKey: .dropsConfirmed); try c.encodeIfPresent(items, forKey: .items)
        try c.encodeIfPresent(units, forKey: .units); try c.encode(shopping, forKey: .shopping); try c.encode(redCard, forKey: .redCard)
        try c.encode(cost, forKey: .cost); try c.encodeIfPresent(tip, forKey: .tip)
        try c.encodeIfPresent(actualMinutes, forKey: .actualMinutes); try c.encodeIfPresent(waitMinutes, forKey: .waitMinutes)
        try c.encodeIfPresent(finished, forKey: .finished); try c.encodeIfPresent(origin, forKey: .origin)
        try c.encodeIfPresent(pickup, forKey: .pickup); try c.encodeIfPresent(dropoff, forKey: .dropoff)
        try c.encodeIfPresent(area, forKey: .area); try c.encodeIfPresent(dropArea, forKey: .dropArea)
        try c.encode(milestones, forKey: .milestones); try c.encode(trail, forKey: .trail)
        try c.encodeIfPresent(source, forKey: .source); try c.encodeIfPresent(vehicle, forKey: .vehicle)
    }
}

public struct Shift: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Date
    public var end: Date?
    public var breaks: [DateInterval] = []
    public var pausedSince: Date?
    public init(start: Date, end: Date? = nil) { self.start = start; self.end = end }

    enum CodingKeys: String, CodingKey { case id, start, end, breaks, pausedSince }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
        breaks = try c.decodeIfPresent([DateInterval].self, forKey: .breaks) ?? []
        pausedSince = try c.decodeIfPresent(Date.self, forKey: .pausedSince)
    }
    /// Time online, excluding breaks. Overlapping pauses are counted once.
    public func seconds(in period: DateInterval, now: Date) -> Double {
        let from = max(start, period.start), to = min(end ?? now, period.end)
        guard to > from else { return 0 }
        let window = DateInterval(start: from, end: to)
        var pauses = breaks
        if let pausedSince, now > pausedSince { pauses.append(DateInterval(start: pausedSince, end: now)) }
        return max(0, window.duration - unionDuration(pauses, in: window))
    }
}

/// Length of the union of `spans` inside `window`. Touching or overlapping spans count once.
func unionDuration(_ spans: [DateInterval], in window: DateInterval) -> Double {
    let clipped = spans.compactMap { span -> DateInterval? in
        guard span.end > span.start else { return nil }
        return span.intersection(with: window)
    }.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
    var total = 0.0
    var current: DateInterval?
    for span in clipped {
        if let held = current {
            if span.start <= held.end {
                current = DateInterval(start: held.start, end: max(held.end, span.end))
            } else {
                total += held.duration
                current = span
            }
        } else {
            current = span
        }
    }
    if let held = current { total += held.duration }
    return total
}

/// Waiting time at one place. The quiet minutes are as informative as the offers.
public struct Wait: Codable, Equatable, Sendable {
    public var point: Point
    public var start: Date
    public var end: Date
    /// False when nothing could have recorded an offer. That time is idle, but it says nothing about demand.
    public var watched: Bool?
    public init(point: Point, start: Date, end: Date, watched: Bool? = nil) { self.point = point; self.start = start; self.end = end; self.watched = watched }
}

public struct Sighting: Codable, Equatable, Sendable {
    public var time: Date
    public var point: Point
    public var platform: Platform
    public init(time: Date, point: Point, platform: Platform) { self.time = time; self.point = point; self.platform = platform }
}

public struct Spot: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var point: Point
    public init(name: String, point: Point) { self.name = name; self.point = point }

    enum CodingKeys: String, CodingKey { case id, name, point }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        point = try c.decode(Point.self, forKey: .point)
    }
}

/// A pickup location confirmed by being there. Beats any map database.
public struct LearnedPlace: Codable, Equatable, Sendable {
    public var name: String
    public var point: Point
    public var visits: Int
    public init(name: String, point: Point, visits: Int = 1) { self.name = name; self.point = point; self.visits = visits }
}

public struct Expense: Codable, Equatable, Sendable {
    public var date: Date
    public var amount: Double
    public init(date: Date, amount: Double) { self.date = date; self.amount = amount }
}

public struct RidePass: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var start: Date
    public var price: Double
    public var allowance: Int
    public var used: Int
    public var hours: Int
    public init(start: Date, price: Double, allowance: Int, used: Int, hours: Int) {
        self.start = start; self.price = price; self.allowance = allowance; self.used = used; self.hours = hours
    }

    enum CodingKeys: String, CodingKey { case id, start, price, allowance, used, hours }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Date.self, forKey: .start)
        price = try c.decode(Double.self, forKey: .price)
        allowance = try c.decode(Int.self, forKey: .allowance)
        used = try c.decode(Int.self, forKey: .used)
        hours = try c.decode(Int.self, forKey: .hours)
    }
    public var end: Date { start.addingTimeInterval(Double(hours) * 3600) }
    public func active(_ now: Date) -> Bool { start <= now && now < end }
    public var remaining: Int { max(0, allowance - used) }
}
