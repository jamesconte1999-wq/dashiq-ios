import Foundation

/// The best current understanding of one offer, merged over every frame it appeared in.
public struct LiveOffer: Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var platform = Platform.unknown
    public var pay = 0.0
    public var km = 0.0
    public var minutes: Double?
    public var stops: Int?
    public var orders: Int?
    public var pickups: Int?
    public var drops = 1
    /// True when the drop count was printed or follows from stops minus pickups.
    public var dropsCertain = false
    public var merchants: [String] = []
    public var addresses: [String: String] = [:]
    public var items: Int?
    public var units: Int?
    public var shopping = false
    public var redCard = false
    public var addOn = false
    public var dropSuburb: Place?
    public var firstSeen = Date()
    public var lastSeen = Date()
    public var expires: Date?
    public var frames = 0
    public var confidence = 0.0
    public init() {}

    public var pickupCount: Int { max(pickups ?? 0, merchants.count, 1) }
    /// What a person should double-check before relying on this reading.
    public var doubts: [String] {
        var out: [String] = []
        if platform == .unknown { out.append("which app") }
        if merchants.isEmpty { out.append("restaurant") }
        if !dropsCertain { out.append("number of drops") }
        if addOn { out.append("combined trip total") }
        return out
    }
}

/// Weighted votes for one field.
struct Tally<T: Hashable & Sendable>: Equatable, Sendable {
    private(set) var votes: [T: Double] = [:]
    mutating func add(_ value: T, _ weight: Double) { votes[value, default: 0] += weight }
    var best: (value: T, weight: Double, share: Double)? {
        guard let top = votes.max(by: { $0.value < $1.value }) else { return nil }
        return (top.key, top.value, top.value / votes.values.reduce(0, +))
    }
}

public struct StopCounts: Equatable, Sendable {
    public var pickups: Int, drops: Int, certain: Bool
    /// "4 stops" is not four deliveries. Total stops are pickups plus drop-offs.
    public static func resolve(stops: Int?, orders: Int?, pickups: Int?, drops: Int?, merchants: Int, shopping: Bool, pins: Int? = nil) -> StopCounts {
        let known = pickups ?? (merchants > 0 ? merchants : nil)
        if let stops {
            if let drops, let known, drops + known == stops { return .init(pickups: known, drops: drops, certain: true) }
            if let known, known < stops {
                let left = stops - known
                // Drops can never exceed orders. When they appear to, a second pickup was missed.
                if let orders, left > orders, stops - orders >= 1 { return .init(pickups: stops - orders, drops: orders, certain: true) }
                let sure = pickups != nil || stops == 2 || shopping || orders.map { left <= $0 } ?? (merchants > 1)
                return .init(pickups: known, drops: left, certain: sure)
            }
            if let drops, drops < stops { return .init(pickups: stops - drops, drops: drops, certain: true) }
            if let orders, orders < stops { return .init(pickups: stops - orders, drops: orders, certain: true) }
            return .init(pickups: max(1, stops / 2), drops: max(1, stops - max(1, stops / 2)), certain: stops == 2)
        }
        if let drops { return .init(pickups: known ?? 1, drops: drops, certain: true) }
        if let orders { return .init(pickups: known ?? 1, drops: orders, certain: orders == 1) }
        if let pins, let known, pins > known { return .init(pickups: known, drops: pins - known, certain: false) }
        return .init(pickups: known ?? 1, drops: max(1, merchants), certain: false)
    }
}

/// Merges frames into offers.
///
/// Payout and distance must be agreed before anything is announced, but one very clear frame is enough and a wobble
/// in a restaurant name never resets the count. A static screenshot therefore works as well as a live card.
public struct OfferTracker: Sendable {
    public enum Ending: String, Sendable { case expired, left }
    public enum Event: Equatable, Sendable {
        case confirmed(LiveOffer)
        case refined(LiveOffer)
        case ended(LiveOffer, Ending)
    }

    struct Track: Sendable {
        var live = LiveOffer()
        var pay = Tally<Double>(), km = Tally<Double>(), minutes = Tally<Double>(), platform = Tally<Platform>()
        var stops = Tally<Int>(), orders = Tally<Int>(), pickups = Tally<Int>(), drops = Tally<Int>()
        var names: [(name: String, address: String?, weight: Double)] = []
        var announced = false
        var misses = 0

        mutating func add(_ r: OfferReading, at now: Date) {
            let corroboration = r.buttonSeen ? 0.25 : 0
            if let p = r.pay { pay.add(p.value, p.confidence + corroboration) }
            if let k = r.km { km.add(k.value, k.confidence + corroboration) }
            if let m = r.minutes { minutes.add(m.value, m.confidence) }
            if r.platform.value != .unknown { platform.add(r.platform.value, r.platform.confidence) }
            if let v = r.stops { stops.add(v.value, v.confidence) }
            if let v = r.orders { orders.add(v.value, v.confidence) }
            if let v = r.pickups { pickups.add(v.value, v.confidence) }
            if let v = r.drops { drops.add(v.value, v.confidence) }
            for m in r.merchants {
                if let i = names.firstIndex(where: { Names.similarity($0.name, m.name) > 0.72 }) {
                    if m.confidence > 0.9, m.name.count > names[i].name.count { names[i].name = m.name }
                    names[i].address = names[i].address ?? m.address
                    names[i].weight += m.confidence
                } else { names.append((m.name, m.address, m.confidence)) }
            }
            live.frames += 1
            live.lastSeen = now
            if live.frames == 1 { live.firstSeen = now }
            live.items = r.items ?? live.items
            live.units = r.units ?? live.units
            live.shopping = live.shopping || r.shopping
            live.redCard = live.redCard || r.redCard
            live.addOn = live.addOn || r.addOn
            live.dropSuburb = r.dropSuburb ?? live.dropSuburb
            if let c = r.countdown, (1...90).contains(c) { live.expires = now.addingTimeInterval(Double(c)) }
            settle()
        }

        private mutating func settle() {
            live.pay = pay.best?.value ?? 0
            live.km = km.best?.value ?? 0
            live.minutes = minutes.best?.value
            live.platform = platform.best?.value ?? .unknown
            live.stops = stops.best?.value
            live.orders = orders.best?.value
            // One stray frame cannot add a restaurant once several frames agree on the others.
            let strongest = names.map(\.weight).max() ?? 0
            let kept = names.filter { $0.weight >= strongest * 0.4 }
            live.merchants = kept.map(\.name)
            live.addresses = Dictionary(kept.compactMap { n in n.address.map { (n.name, $0) } }, uniquingKeysWith: { a, _ in a })
            let counts = StopCounts.resolve(stops: live.stops, orders: live.orders, pickups: pickups.best?.value, drops: drops.best?.value,
                                            merchants: kept.count, shopping: live.shopping)
            live.pickups = counts.pickups; live.drops = counts.drops; live.dropsCertain = counts.certain
            live.confidence = min(1, min(pay.best.map { $0.share * min(1, $0.weight / 1.2) } ?? 0, km.best.map { $0.share * min(1, $0.weight / 1.2) } ?? 0))
        }

        /// 1.2 is one crisp frame with its button, or two ordinary ones.
        var settled: Bool {
            guard let p = pay.best, let k = km.best else { return false }
            return p.weight >= 1.2 && k.weight >= 1.2 && p.share >= 0.6 && k.share >= 0.6
        }
        func matches(_ r: OfferReading) -> Bool {
            let samePay = r.pay.map { abs($0.value - live.pay) < 0.005 } ?? false
            let sameKM = r.km.map { abs($0.value - live.km) < 0.05 } ?? false
            if samePay && (sameKM || r.km == nil || live.km == 0) { return true }
            if sameKM && (r.pay == nil || live.pay == 0) { return true }
            let sameName = r.merchants.contains { m in names.contains { Names.similarity($0.name, m.name) > 0.8 } }
            return sameName && (samePay || sameKM)
        }
    }

    private var current: Track?
    private var recent: [Track] = []
    public init() {}

    public var live: LiveOffer? { current.flatMap { $0.announced ? $0.live : nil } }
    public var isUndecided: Bool { current.map { !$0.announced } ?? false }
    public var isTracking: Bool { current != nil }

    public mutating func ingest(_ reading: OfferReading?, at now: Date) -> [Event] {
        recent.removeAll { now.timeIntervalSince($0.live.lastSeen) > 120 }
        var events: [Event] = []
        guard let reading, reading.pay != nil || reading.km != nil else {
            guard var track = current else { return [] }
            track.misses += 1
            current = track
            if track.misses >= 2 || now.timeIntervalSince(track.live.lastSeen) > 4 { events += close(at: now) }
            return events
        }
        if var track = current, track.matches(reading) {
            let before = track.live
            track.misses = 0
            track.add(reading, at: now)
            if !track.announced, track.settled {
                track.announced = true
                events.append(.confirmed(track.live))
            } else if track.announced, Self.meaningful(before, track.live) { events.append(.refined(track.live)) }
            current = track
            return events
        }
        if let track = current {
            // A conflicting frame is usually a misread. Two in a row mean a new offer.
            if track.announced, track.misses == 0 { current?.misses = 1; return [] }
            events += close(at: now)
        }
        if let i = recent.lastIndex(where: { $0.matches(reading) }) {
            // The same card seen again after a quick look elsewhere. Resume it silently.
            var track = recent.remove(at: i)
            track.misses = 0
            track.add(reading, at: now)
            current = track
            return [.refined(track.live)]
        }
        var track = Track()
        track.add(reading, at: now)
        if track.settled { track.announced = true; events.append(.confirmed(track.live)) }
        current = track
        return events
    }

    /// Call when capture stops or DashIQ comes to the front, because the card can no longer be observed.
    public mutating func close(at now: Date) -> [Event] {
        guard let track = current else { return [] }
        current = nil
        guard track.announced else { return [] }
        recent.append(track)
        let expired = track.live.expires.map { now >= $0.addingTimeInterval(-1.5) } ?? false
        return [.ended(track.live, expired ? .expired : .left)]
    }

    static func meaningful(_ a: LiveOffer, _ b: LiveOffer) -> Bool {
        a.pay != b.pay || a.km != b.km || a.minutes != b.minutes || a.platform != b.platform || a.drops != b.drops
            || a.dropsCertain != b.dropsCertain || a.merchants != b.merchants || a.shopping != b.shopping || a.items != b.items
            || (a.expires == nil) != (b.expires == nil) || abs((a.expires ?? .distantPast).timeIntervalSince(b.expires ?? .distantPast)) > 2
    }
}

/// Decides how often to run text recognition. Reading text is the expensive step; looking for a button is nearly free.
public struct SamplingPolicy: Sendable {
    public enum Heat: Int, Sendable {
        case normal, warm, hot, critical
        /// Maps `ProcessInfo.ThermalState.rawValue`: nominal 0, fair 1, serious 2, critical 3.
        public init(thermalRawValue: Int) {
            switch thermalRawValue {
            case 1: self = .warm
            case 2: self = .hot
            case 3: self = .critical
            default: self = .normal
            }
        }
    }
    public var heat = Heat.normal
    public var lowPower = false
    public init() {}

    /// Fingerprint change at or above this means the screen moved.
    public static let movement = 6.0
    /// Still-screen observation. Vision is not run on every delivered frame.
    public static let idleGap = 1.0

    private var lastRead = -100.0
    private var lastPrint: [UInt8] = []
    public private(set) var reads = 0
    public private(set) var skipped = 0

    /// Stretches every OCR gap as the phone heats or Low Power Mode is on. Critical heat stops OCR.
    public var pace: Double {
        if heat == .critical { return .infinity }
        if heat == .hot { return 2.5 }
        if heat == .warm || lowPower { return 1.5 }
        return 1.0
    }

    /// Seconds to wait before the next OCR pass.
    public func gap(moved: Bool, button: Bool, undecided: Bool, tracking: Bool, expecting: Bool) -> Double {
        var gap = Self.idleGap
        if moved { gap = 0.45 }
        if expecting { gap = min(gap, 0.4) }
        if tracking { gap = min(gap, 0.7) }
        if button { gap = min(gap, tracking ? 0.45 : 0.3) }
        if undecided { gap = min(gap, 0.3) }
        return gap * pace
    }

    public func moved(from fingerprint: [UInt8]) -> Bool {
        lastPrint.isEmpty || PixelGrid.difference(fingerprint, lastPrint) >= Self.movement
    }

    public mutating func shouldRead(at time: Double, fingerprint: [UInt8], button: Bool, undecided: Bool, tracking: Bool, expecting: Bool) -> Bool {
        guard heat != .critical else { skipped += 1; return false }
        let wait = gap(moved: moved(from: fingerprint), button: button, undecided: undecided, tracking: tracking, expecting: expecting)
        guard time - lastRead >= wait else { skipped += 1; return false }
        lastRead = time
        lastPrint = fingerprint
        reads += 1
        return true
    }

    /// A frame arrived while the previous one was still being read. Drop it rather than queue uncompressed pixels.
    public mutating func noteDropped() { skipped += 1 }
}
