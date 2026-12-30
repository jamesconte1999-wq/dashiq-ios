import Foundation

public enum Evidence: String, Codable, Sendable {
    /// No personal data here yet: meal-time pattern and restaurant density only.
    case pattern = "Typical pattern"
    case early = "Early data"
    case solid = "Your history"
}

public struct OfferRate: Equatable, Sendable {
    /// Expected offers per waiting hour with a rough 80% range.
    public var mean: Double, low: Double, high: Double
    /// Weighted waiting hours behind the estimate.
    public var hours: Double
    public var evidence: Evidence
    public var signal: PlatformSignal?
    public func chance(within minutes: Double) -> Double { 1 - exp(-mean * minutes / 60) }
    public var minutesToNext: Double { 60 / max(0.2, mean) }
}

/// Bayesian offer-arrival model.
///
/// Offers arrive at a rate per waiting hour that varies by place and time. Every past wait is evidence, weighted by how
/// close it was in space, time of day, weekday and recency. Where there is little evidence the estimate falls back to a
/// labelled pattern instead of pretending to know.
public struct Demand: Sendable {
    struct Slice: Sendable { var point: Point; var hour: Double; var weekday: Int; var age: Double; var hours: Double }
    struct Event: Sendable { var point: Point; var hour: Double; var weekday: Int; var age: Double }
    let slices: [Slice]
    let events: [Event]
    let base: Double
    let density: [Cell: Double]
    let typicalDensity: Double
    let typicalMeal: Double
    let signals: [PlatformSignal]
    let now: Date
    let gazetteer: Gazetteer
    static let priorHours = 0.9
    public static var sydney: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Sydney")!
        c.firstWeekday = 2
        return c
    }

    static func hour(_ d: Date) -> Double {
        let c = sydney.dateComponents([.hour, .minute], from: d)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }
    /// Relative activity through a day of meals. A general pattern, not platform data.
    static func meal(_ h: Double) -> Double {
        func bump(_ mid: Double, _ width: Double) -> Double { exp(-pow(h - mid, 2) / (2 * width * width)) }
        return 0.35 + 0.6 * bump(12.6, 1.1) + 0.95 * bump(18.9, 1.4) + 0.12 * bump(9, 1.5) - (h < 6 ? 0.2 : 0)
    }
    static func dayMatch(_ a: Int, _ b: Int) -> Double {
        if a == b { return 1 }
        func weekend(_ d: Int) -> Bool { d == 1 || d == 6 || d == 7 }
        return weekend(a) == weekend(b) ? 0.6 : 0.25
    }

    public init(_ journal: Journal, now: Date, signals: [PlatformSignal] = [], gazetteer: Gazetteer = .bundled) {
        self.now = now; self.gazetteer = gazetteer
        self.signals = signals.filter { now.timeIntervalSince($0.at) < 5400 }
        let from = now.addingTimeInterval(-84 * 86400), cal = Self.sydney
        var pieces: [Slice] = []
        for w in journal.waits where w.watched != false && w.end > from && w.start < now {
            var t = max(w.start, from)
            let end = min(w.end, now)
            while t < end {
                let stop = min(end, t.addingTimeInterval(1200)), mid = t.addingTimeInterval(stop.timeIntervalSince(t) / 2)
                pieces.append(Slice(point: w.point, hour: Self.hour(mid), weekday: cal.component(.weekday, from: mid),
                                    age: now.timeIntervalSince(mid) / 86400, hours: stop.timeIntervalSince(t) / 3600))
                t = stop
            }
        }
        func waiting(_ d: Date) -> Bool { journal.waits.contains { $0.watched != false && $0.start.addingTimeInterval(-5) <= d && d <= $0.end.addingTimeInterval(5) } }
        func event(_ p: Point, _ d: Date) -> Event { Event(point: p, hour: Self.hour(d), weekday: cal.component(.weekday, from: d), age: now.timeIntervalSince(d) / 86400) }
        // Only offers that arrived while waiting count. Add-ons during a trip say nothing about waiting.
        let marks = journal.offers.compactMap { o in o.origin.flatMap { p in o.date > from && o.date <= now && waiting(o.date) ? event(p, o.date) : nil } }
            // A notification and the card it announced are one offer.
            + journal.sightings.filter { s in
                s.time > from && s.time <= now && waiting(s.time) && !journal.offers.contains { $0.platform == s.platform && abs($0.date.timeIntervalSince(s.time)) < 120 }
            }.map { event($0.point, $0.time) }
        slices = pieces; events = marks
        let total = pieces.reduce(0) { $0 + $1.hours }
        base = (Double(marks.count) + 3 * 1.5) / (total + 1.5)
        var seen: [Cell: Double] = [:]
        for s in pieces where seen[Cell(s.point)] == nil { seen[Cell(s.point)] = Double(gazetteer.density(at: s.point)) }
        density = seen
        let weighted = pieces.reduce(0.0) { $0 + (seen[Cell($1.point)] ?? 0) * $1.hours }
        typicalDensity = total > 0.5 ? max(6, weighted / total) : 30
        typicalMeal = total > 0.5 ? max(0.3, pieces.reduce(0) { $0 + Self.meal($1.hour) * $1.hours } / total) : 0.75
    }

    public func rate(at p: Point, on date: Date) -> OfferRate {
        let hour = Self.hour(date), day = Self.sydney.component(.weekday, from: date)
        func weight(_ q: Point, _ h: Double, _ d: Int, _ age: Double) -> Double {
            let km = p.km(to: q)
            guard km < 1.8 else { return 0 }
            let dh = min(abs(h - hour), 24 - abs(h - hour))
            return exp(-km * km / 0.5) * exp(-dh * dh / 3.4) * Self.dayMatch(d, day) * pow(0.5, age / 35)
        }
        let hours = slices.reduce(0) { $0 + weight($1.point, $1.hour, $1.weekday, $1.age) * $1.hours }
        let hits = events.reduce(0) { $0 + weight($1.point, $1.hour, $1.weekday, $1.age) }
        let food = Double(gazetteer.density(at: p))
        let crowd = min(1.35, max(0.35, sqrt((food + 2) / (typicalDensity + 2))))
        let prior = min(7, max(0.2, base * Self.meal(hour) / typicalMeal * crowd))
        let alpha = prior * Self.priorHours + hits, beta = Self.priorHours + hours
        var mean = alpha / beta, sd = sqrt(alpha) / beta
        let signal = signals.filter { $0.place.point.km(to: p) < 1.3 }.max { $0.at < $1.at }
        if let signal, abs(date.timeIntervalSince(now)) < 3600 {
            let fresh = pow(0.5, now.timeIntervalSince(signal.at) / 1500)
            let lift = signal.level == .quiet ? 0.7 : signal.level == .busy ? 1.2 : 1.4
            mean *= 1 + (lift - 1) * fresh; sd *= 1.05
        }
        return OfferRate(mean: mean, low: max(0.05, mean - 1.28 * sd), high: mean + 1.28 * sd, hours: hours,
                         evidence: hours < 0.75 ? .pattern : hours < 3 ? .early : .solid, signal: signal)
    }

    /// Cells with personal history, for the heat map.
    public func cells(on date: Date) -> [(cell: Cell, rate: OfferRate)] {
        Set(slices.map { Cell($0.point) }).map { ($0, rate(at: $0.centre, on: date)) }.filter { $0.1.hours > 0.05 }
    }
}

// MARK: - What a minute is worth

/// Optimal acceptance from the offers actually received.
///
/// With offers arriving at some rate while waiting, the best policy accepts any offer whose net pay exceeds
/// `rate x time used`, where `rate` is the long-run hourly income that this very policy earns. Solving for that fixed
/// point replaces an arbitrary dollars-per-hour cut-off.
public enum Reservation {
    public struct Payoff: Equatable, Sendable {
        public var net: Double, minutes: Double
        public init(net: Double, minutes: Double) { self.net = net; self.minutes = minutes }
    }
    public static func solve(offersPerHour: Double, payoffs: [Payoff]) -> Double {
        guard !payoffs.isEmpty, offersPerHour > 0 else { return 0 }
        var low = 0.0, high = 250.0
        for _ in 0..<40 {
            let r = (low + high) / 2
            let gain = payoffs.reduce(0) { $0 + max(0, $1.net - r * $1.minutes / 60) } / Double(payoffs.count)
            if offersPerHour * gain > r { low = r } else { high = r }
        }
        return (low + high) / 2
    }
    /// Typical lower north shore offers, used only until enough personal offers exist.
    public static func starter(target: Double) -> [Payoff] {
        [(0.55, 22.0), (0.7, 18), (0.85, 24), (1.0, 20), (1.15, 26), (1.4, 21)].map { Payoff(net: target * $0.0 * $0.1 / 60, minutes: $0.1) }
    }
}

public struct Advice: Equatable, Sendable {
    public enum Kind: String, Sendable { case stay, move }
    public var kind: Kind
    public var place: Place?
    public var headline: String
    public var detail: String
    public var minutes: Double
    /// Extra dollars expected over the planning window.
    public var gain: Double
    public var certainty: Double
    public var evidence: Evidence
}

public enum Positioning {
    public static func advise(here: Point, name: String, candidates: [Place], demand: Demand, router: Router, payoffs: [Reservation.Payoff],
                              speed: Double, costPerKM: Double, minutesLeft: Double?, idle: Double, home: Point? = nil, now: Date) -> Advice {
        let window = min(60, max(10, minutesLeft ?? 60))
        let field = router.field(here)
        let homeward = home.flatMap { router.field($0, inbound: true) }
        func worth(_ rate: OfferRate, _ minutes: Double) -> (Double, Double) {
            let mid = Reservation.solve(offersPerHour: rate.mean, payoffs: payoffs)
            let up = Reservation.solve(offersPerHour: rate.high, payoffs: payoffs)
            return (mid * minutes / 60, (up - mid) / 1.28 * minutes / 60)
        }
        let local = demand.rate(at: here, on: now)
        let (stay, stayError) = worth(local, window)
        var best: Advice?
        for c in candidates {
            let away = here.km(to: c.point)
            guard away > 0.35, away < 4.5 else { continue }
            let leg = field?.leg(c.point) ?? .direct(here, c.point)
            let ride = leg.minutes(speed: speed)
            guard ride < window * 0.45, ride <= 18 else { continue }
            let rate = demand.rate(at: c.point, on: now.addingTimeInterval(ride * 60))
            let (value, error) = worth(rate, window - ride)
            var gain = value - leg.km * costPerKM - stay
            // Near the end of a shift, ending up further from home is a real cost.
            if let homeward { gain -= max(0, homeward.leg(c.point).minutes(speed: speed) - homeward.leg(here).minutes(speed: speed)) * 0.25 }
            let z = gain / max(0.5, sqrt(error * error + stayError * stayError))
            let sure = 0.5 * (1 + erf(z / 2.0.squareRoot()))
            // Both sides guesswork: only worth suggesting after a long quiet spell.
            if rate.evidence == .pattern && (local.evidence == .pattern || local.hours < 0.4) && idle < 12 { continue }
            guard gain > max(1.5, stay * 0.1), sure > 0.62, gain > best?.gain ?? 0 else { continue }
            let hill = leg.climb >= 25 ? ", \(Int(leg.climb)) m climb" : ""
            best = Advice(kind: .move, place: c, headline: "Head to \(c.name)",
                          detail: "\(Int(ride.rounded(.up))) min ride\(hill). About \(Format.dollars(gain)) more over the next \(Int(window)) min.",
                          minutes: ride, gain: gain, certainty: sure, evidence: rate.evidence)
        }
        if let best { return best }
        let chance = Int((local.chance(within: 10) * 100).rounded())
        let why = local.evidence == .pattern ? "Learning this spot. \(chance)% chance of an offer in 10 min on a typical day." : "\(chance)% chance of an offer in the next 10 min. Nowhere nearby is clearly better."
        return Advice(kind: .stay, place: nil, headline: "Stay near \(name)", detail: why, minutes: 0, gain: 0, certainty: 0.5, evidence: local.evidence)
    }
}
