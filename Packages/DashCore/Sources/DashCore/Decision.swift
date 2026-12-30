import Foundation

public enum Mode: String, Codable, CaseIterable, Sendable, Identifiable {
    case maximise = "Maximise"
    case home = "Heading home"
    case local = "Stay local"
    case endurance = "Easy ride"
    case goal = "Daily goal"
    public var id: String { rawValue }
    public var summary: String {
        switch self {
        case .maximise: "Highest income across the whole shift, idle time included"
        case .home: "Good offers that also end closer to home"
        case .local: "Counts the ride back to your chosen area"
        case .endurance: "Penalises hills and distance to save your legs"
        case .goal: "Adjusts how picky to be as your target gets closer"
        }
    }
    public var symbol: String {
        switch self {
        case .maximise: "chart.line.uptrend.xyaxis"
        case .home: "house.fill"
        case .local: "mappin.and.ellipse"
        case .endurance: "leaf.fill"
        case .goal: "target"
        }
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    /// Hourly trip rate worth leaving a waiting spot for.
    public var target = 35.0
    public var minimumPerKM = 1.5
    public var dailyGoal = 200.0
    /// Average moving speed on the flat, stops included.
    public var speed = 18.0
    public var pickupWait = 5.0
    public var costPerKM = 0.0
    public var shiftFee = 0.0
    public var reservePercent = 0.0
    public var priorDrops = 0
    public var promoGoal = 0
    public var promoStart: Date?
    public var speak = true
    public var speakUpdates = true
    public var smartLocation = true
    public var weather = true
    public var searchPlaces = true
    public var liveActivity = true
    public var nudges = true
    /// Temporary field-test log of driver notifications. Off unless the rider turns it on in Setup.
    public var notificationDiagnostics = false
    public var mode = Mode.maximise
    public var finishBy: Date?
    public var base: Point?
    public var baseName: String?
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        func set<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<Preferences, T>) {
            if let v = (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil { self[keyPath: path] = v }
        }
        set(.target, \.target); set(.minimumPerKM, \.minimumPerKM); set(.dailyGoal, \.dailyGoal); set(.speed, \.speed)
        set(.pickupWait, \.pickupWait); set(.costPerKM, \.costPerKM); set(.shiftFee, \.shiftFee); set(.reservePercent, \.reservePercent)
        set(.priorDrops, \.priorDrops); set(.promoGoal, \.promoGoal); set(.speak, \.speak); set(.speakUpdates, \.speakUpdates)
        set(.smartLocation, \.smartLocation); set(.weather, \.weather); set(.searchPlaces, \.searchPlaces)
        set(.liveActivity, \.liveActivity); set(.nudges, \.nudges); set(.notificationDiagnostics, \.notificationDiagnostics); set(.mode, \.mode)
        promoStart = try? c.decodeIfPresent(Date.self, forKey: .promoStart)
        finishBy = try? c.decodeIfPresent(Date.self, forKey: .finishBy)
        base = try? c.decodeIfPresent(Point.self, forKey: .base)
        baseName = try? c.decodeIfPresent(String.self, forKey: .baseName)
    }
}

/// What past deliveries teach about time. Every figure is pulled towards a sensible default until enough trips exist.
public struct Lessons: Sendable {
    public var waits: [String: (minutes: Double, count: Int)] = [:]
    public var wait: Double
    /// Actual minutes divided by advertised minutes.
    public var pace: [Platform: (ratio: Double, count: Int)] = [:]
    public var payoffs: [Reservation.Payoff] = []
    /// Offers per watched waiting hour. Blind hours and cards seen on a trip are left out.
    public var arrival: Double
    public var offersSeen = 0

    public init(_ journal: Journal, preferences: Preferences, now: Date) {
        let done = journal.offers.filter { $0.isDone && now.timeIntervalSince($0.date) < 180 * 86400 }
        let timed = done.compactMap { o in o.waitMinutes.map { (o, min($0, 60)) } }
        wait = (timed.reduce(0) { $0 + $1.1 / Double(max(1, $1.0.pickups ?? 1)) } + preferences.pickupWait * 5) / Double(timed.count + 5)
        for (key, rows) in Dictionary(grouping: timed.flatMap { o, w in o.merchants.map { (Names.key($0), w / Double(max(1, o.merchants.count))) } }, by: { $0.0 }) {
            waits[key] = ((rows.reduce(0) { $0 + $1.1 } + wait * 2) / Double(rows.count + 2), rows.count)
        }
        for p in Platform.allCases {
            let rows = done.filter { $0.platform == p && $0.minutesAdvertised && $0.minutes > 0 && ($0.actualMinutes ?? 0) > 1 }
                .map { log(min(3, max(0.33, $0.actualMinutes! / $0.minutes))) }
            if !rows.isEmpty { pace[p] = (exp(rows.reduce(0, +) / Double(rows.count + 5)), rows.count) }
        }
        let candidates = journal.offers.filter { now.timeIntervalSince($0.date) < 56 * 86400 && $0.minutes > 1 && $0.offered > 0 }
        let waitsInWindow = journal.waits.filter { now.timeIntervalSince($0.end) < 56 * 86400 && $0.end > $0.start }
        // Same rule as Demand: only watched waiting is evidence. Imported waits have no flag and still count.
        let watchedWaits = waitsInWindow.filter { $0.watched != false }
        func waiting(_ date: Date) -> Bool {
            watchedWaits.contains { $0.start.addingTimeInterval(-5) <= date && date <= $0.end.addingTimeInterval(5) }
        }
        // A ledger with no waits at all still teaches offer quality. Once waits exist, in-trip and blind-hour cards do not.
        let recent = waitsInWindow.isEmpty ? candidates : candidates.filter { waiting($0.date) }
        offersSeen = recent.count
        payoffs = recent.suffix(250).map { Reservation.Payoff(net: $0.offered - $0.cost, minutes: $0.engaged) }
        let hours = watchedWaits.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 3600
        arrival = (Double(recent.count) + 4.5) / (hours + 1.5)
    }

    /// Expected wait and how many past pickups it rests on.
    public func wait(at merchant: String) -> (minutes: Double, count: Int) { waits[Names.key(merchant)] ?? (wait, 0) }

    /// The hourly income that waiting for the next offer is expected to earn.
    public func worth(target: Double) -> Double {
        let starter = Reservation.solve(offersPerHour: 3, payoffs: Reservation.starter(target: target))
        let own = Reservation.solve(offersPerHour: arrival, payoffs: payoffs)
        let trust = Double(offersSeen) / Double(offersSeen + 15)
        return min(target * 1.1, max(target * 0.35, own * trust + starter * (1 - trust)))
    }
    public var blended: (Double) -> [Reservation.Payoff] {
        { target in payoffs.count >= 12 ? payoffs : payoffs + Reservation.starter(target: target) }
    }
}

public struct Range3: Equatable, Sendable {
    public var low, mid, high: Double
    public init(_ low: Double, _ mid: Double, _ high: Double) { self.low = low; self.mid = mid; self.high = high }
}

public enum Verdict: Int, Codable, Comparable, Sendable {
    case skip, close, good, take
    public static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }
    public var title: String { ["Skip", "Borderline", "Good offer", "Take it"][rawValue] }
}

public struct Reason: Equatable, Sendable, Identifiable {
    public enum Tone: Sendable { case good, bad, neutral }
    public var symbol: String, text: String, tone: Tone
    public var id: String { text }
    public init(_ symbol: String, _ text: String, _ tone: Tone) { self.symbol = symbol; self.text = text; self.tone = tone }
}

public struct Assessment: Equatable, Sendable {
    public var verdict: Verdict
    /// Net pay per hour once unpaid riding is included. The headline figure.
    public var hourly: Range3
    public var tripHourly: Double
    public var net: Double
    public var minutes: Range3
    /// Unpaid minutes after the last drop: back to a useful area, or home when heading home.
    public var unpaid: Double
    /// Dollars above or below what the same time is expected to earn by waiting.
    public var surplus: Double
    public var bar: Double
    public var climb: Double
    public var homeAfter: Range3?
    /// Positive means the offer ends closer to home, in riding minutes.
    public var homeGain: Double?
    public var reasons: [Reason]
    public var doubts: [String]
    public var method: DropBelief.Method
    public var approach: Leg?
    public var spokenNote: String?
}

public struct DecisionContext: Sendable {
    public var now: Date
    public var me: Point?
    public var home: Point?
    public var preferences: Preferences
    public var lessons: Lessons
    public var demand: Demand?
    public var spots: [Place]
    public var router: Router
    public var earnedToday = 0.0
    /// 1 in dry conditions, more when rain or wind slows riding.
    public var slowdown = 1.0
    public var passMinutes: Int?
    public init(now: Date, me: Point?, home: Point?, preferences: Preferences, lessons: Lessons, demand: Demand?, spots: [Place], router: Router) {
        self.now = now; self.me = me; self.home = home; self.preferences = preferences; self.lessons = lessons
        self.demand = demand; self.spots = spots; self.router = router
    }
}

public enum Decision {
    static let dropMinutes = 2.5

    public static func shoppingMinutes(items: Int?, units: Int?) -> Double {
        let i = Double(items ?? 10), u = max(i, Double(units ?? items ?? 12))
        return 4 + i * 0.95 + (u - i) * 0.2 + 5   // find a basket, find items, extra units, checkout
    }

    /// Trip time from distance, hills, waiting and stops. Independent of the advertised figure.
    static func modelled(_ o: LiveOffer, pickups: [ResolvedPlace], belief: DropBelief, context c: DecisionContext) -> (minutes: Double, climb: Double, approach: Leg?, sigma: Double) {
        let speed = c.preferences.speed / max(1, c.slowdown)
        var ride = 0.0, climb = 0.0, covered = 0.0, at = c.me, approach: Leg?
        for p in pickups {
            if let a = at {
                let leg = c.router.leg(a, p.point)
                approach = approach ?? leg
                ride += leg.minutes(speed: speed); climb += leg.climb; covered += leg.km
            }
            at = p.point
        }
        let rest = max(0.2, o.km - covered)
        if belief.isPrecise, o.drops == 1, let a = at, let field = c.router.field(a) {
            ride += belief.expectation { field.leg($0).minutes(speed: speed) } ?? 0
            climb += belief.expectation { field.leg($0).climb } ?? 0
        } else {
            ride += rest * 1.12 * 60 / speed
            climb += rest * 16
        }
        let names = o.merchants.isEmpty ? [""] : o.merchants
        var wait = names.reduce(0) { $0 + c.lessons.wait(at: $1).minutes }
        if o.pickupCount > names.count { wait += Double(o.pickupCount - names.count) * c.lessons.wait }
        if o.shopping { wait = shoppingMinutes(items: o.items, units: o.units) }
        return (ride + wait + Double(o.drops) * dropMinutes, climb, approach, pickups.isEmpty ? 0.4 : belief.isPrecise ? 0.2 : 0.3)
    }

    /// Unpaid minutes to get back to somewhere offers arrive, and the wait expected from there.
    static func afterwards(_ p: Point, context c: DecisionContext, at date: Date) -> (ride: Double, gap: Double) {
        guard let demand = c.demand else { return (0, 0) }
        let speed = c.preferences.speed / max(1, c.slowdown)
        var best = (0.0, demand.rate(at: p, on: date).minutesToNext)
        for s in c.spots where p.km(to: s.point) < 5 {
            let ride = p.km(to: s.point) * 1.45 * 60 / speed
            let gap = ride + demand.rate(at: s.point, on: date).minutesToNext
            if gap < best.1 { best = (ride, gap) }
        }
        return best
    }

    public static func assess(_ o: LiveOffer, pickups: [ResolvedPlace] = [], belief: DropBelief = .unknown, context c: DecisionContext) -> Assessment {
        let prefs = c.preferences
        let speed = prefs.speed / max(1, c.slowdown)
        let model = modelled(o, pickups: pickups, belief: belief, context: c)

        // Advertised and modelled times are two opinions about the same trip. They are averaged, never added.
        let time: Range3
        if let shown = o.minutes {
            let adjusted = shown * (c.lessons.pace[o.platform]?.ratio ?? 1)
            let wa = 1 / (0.2 * 0.2), wm = 1 / (model.sigma * model.sigma)
            let mid = exp((log(adjusted) * wa + log(max(3, model.minutes)) * wm) / (wa + wm))
            let sd = sqrt(1 / (wa + wm)) + 0.05
            time = Range3(mid * exp(-1.28 * sd), mid, mid * exp(1.28 * sd))
        } else {
            let mid = max(4, model.minutes), sd = model.sigma + 0.05
            time = Range3(mid * exp(-1.28 * sd), mid, mid * exp(1.28 * sd))
        }

        let cost = o.km * prefs.costPerKM
        let net = o.pay - cost
        let worth = c.lessons.worth(target: prefs.target)
        var bar = worth, unpaid = 0.0, delay = 0.0, comfort = 0.0
        var reasons: [Reason] = [], cap = Verdict.take, note: String?
        var homeAfter: Range3?, homeGain: Double?
        let finish = c.now.addingTimeInterval(time.mid * 60)

        if let home = c.home, let toHome = c.router.field(home, inbound: true) {
            let nowHome = c.me.map { toHome.leg($0).minutes(speed: speed) }
            if let s = belief.spread({ toHome.leg($0).minutes(speed: speed) }) { homeAfter = Range3(s.low, s.mid, s.high) }
            if let nowHome, let after = homeAfter { homeGain = nowHome - after.mid }
        }

        if prefs.mode == .home, let after = homeAfter {
            // Time is measured until you are home, minus the ride you had to make anyway.
            let before = homeGain.map { $0 + after.mid } ?? after.mid
            unpaid = after.mid
            bar = prefs.target * 0.85
            delay = -before
            let shift = homeGain ?? 0
            if belief.method == .ring && after.high - before > 15 {
                cap = min(cap, .close)
                reasons.append(Reason("questionmark.circle", "Drop unclear: \(Int(after.low))-\(Int(after.high)) min from home", .neutral))
                note = "Drop area unclear, up to \(Int(after.high)) minutes from home."
            } else if shift >= 2 {
                reasons.append(Reason("house.fill", "Ends \(Int(shift.rounded())) min closer to home", .good))
                note = "\(Int(shift.rounded())) minutes closer to home."
            } else if shift <= -2 {
                reasons.append(Reason("house", "Ends \(Int((-shift).rounded())) min further from home", .bad))
                note = "\(Int((-shift).rounded())) minutes further from home."
                if shift < -15 { cap = .skip } else if shift < -8 { cap = min(cap, .close) }
            } else {
                reasons.append(Reason("house.fill", "About as close to home as now", .neutral))
                note = "About as close to home."
            }
            if let limit = prefs.finishBy, limit > c.now {
                let arrive = finish.addingTimeInterval(after.mid * 60), late = arrive.timeIntervalSince(limit) / 60
                if late > 5 { cap = .skip; reasons.insert(Reason("clock.badge.exclamationmark", "Home about \(Format.minutes(late)) after your finish time", .bad), at: 0); note = "Gets you home late." }
            }
        } else if prefs.mode == .home {
            cap = .close
            reasons.append(Reason("house", c.home == nil ? "Set a home pin to compare the ride back" : "Drop area unknown, so the ride home is too", .neutral))
            note = "Drop area unknown."
        } else if prefs.mode == .local, let base = prefs.base ?? c.me, let field = c.router.field(base, inbound: true),
                  let back = belief.expectation({ field.leg($0).minutes(speed: speed) }) {
            unpaid = back
            if back >= 9 { reasons.append(Reason("arrow.uturn.backward", "\(Int(back)) min ride back to \(prefs.baseName ?? "your area")", .bad)) }
        } else if let demand = c.demand {
            let here = c.me.map { afterwards($0, context: c, at: c.now) }
            if let after = belief.expectation({ afterwards($0, context: c, at: finish).gap }), let ride = belief.expectation({ afterwards($0, context: c, at: finish).ride }) {
                unpaid = ride
                if let here { delay = min(25, max(-12, after - here.gap)) - ride }
                if ride >= 6 { reasons.append(Reason("arrow.uturn.backward", "\(Int(ride.rounded())) min unpaid ride back to a busy area", .bad)) }
                else if belief.isPrecise, let end = belief.centre, demand.rate(at: end, on: finish).mean > worth / 8 {
                    let area = demand.gazetteer.suburb(at: end)?.name ?? "the drop"
                    reasons.append(Reason("mappin.and.ellipse", "Ends near \(area), good for the next offer", .good))
                }
            } else { unpaid = min(12, o.km * 0.35 * 60 / speed * 0.5) }
        }

        if prefs.mode == .goal {
            let gap = prefs.dailyGoal - c.earnedToday
            if gap > 0, net >= gap { reasons.insert(Reason("target", "Reaches your \(Format.dollars(prefs.dailyGoal)) goal", .good), at: 0) }
            if let end = prefs.finishBy, end > c.now, gap > 0 {
                let needed = gap / max(0.25, end.timeIntervalSince(c.now) / 3600)
                bar = min(max(bar, needed), bar * 1.3)
            }
        }
        if prefs.mode == .endurance { comfort = o.km * 0.25 + model.climb * 0.03 }

        let committed = max(3, time.mid + unpaid + delay)
        let surplus = net - comfort - bar * committed / 60
        func pace(_ minutes: Double, _ extra: Double) -> Double { net * 60 / max(3, minutes + extra) }
        let spreadHigh = prefs.mode == .home ? homeAfter?.high ?? unpaid : unpaid * 1.4, spreadLow = prefs.mode == .home ? homeAfter?.low ?? unpaid : unpaid * 0.6
        let hourly = Range3(pace(time.high, spreadHigh), pace(time.mid, unpaid), pace(time.low, spreadLow))
        let trip = pace(time.mid, 0)

        var verdict: Verdict
        if surplus >= max(2, bar * time.mid / 60 * 0.18), trip >= prefs.target * 0.9 { verdict = .take }
        else if surplus >= 0 { verdict = .good }
        else if surplus >= -max(1.2, net * 0.14) { verdict = .close }
        else { verdict = .skip }
        if o.km > 0, o.pay / o.km < prefs.minimumPerKM {
            cap = min(cap, .close)
            reasons.append(Reason("ruler", "\(Format.money(o.pay / o.km)) per km, under your \(Format.money(prefs.minimumPerKM)) floor", .bad))
        }
        verdict = min(verdict, cap)

        reasons.append(surplus >= 0
            ? Reason("plus.circle.fill", "\(Format.money(surplus)) better than waiting for the next one", .good)
            : Reason("minus.circle.fill", "\(Format.money(-surplus)) worse than waiting for the next one", .bad))
        if o.shopping {
            reasons.append(Reason("cart.fill", "Shopping: about \(Int(shoppingMinutes(items: o.items, units: o.units))) min for \(o.items.map { "\($0) items" } ?? "the list")", .neutral))
        } else if let slow = o.merchants.map({ ($0, c.lessons.wait(at: $0)) }).filter({ $0.1.count >= 2 }).max(by: { $0.1.minutes < $1.1.minutes }) {
            let slowTone: Reason.Tone = slow.1.minutes >= 9 ? .bad : slow.1.minutes <= 4 ? .good : .neutral
            reasons.append(Reason("fork.knife", "\(slow.0) usually takes \(Int(slow.1.minutes.rounded())) min", slowTone))
        }
        if let shown = o.minutes, time.mid > shown * 1.25 { reasons.append(Reason("clock", "Likely \(Int(time.mid)) min, not \(Int(shown))", .bad)) }
        if model.climb >= 60 { reasons.append(Reason("mountain.2.fill", "\(Int(model.climb)) m of climbing", prefs.mode == .endurance ? .bad : .neutral)) }
        if let left = c.passMinutes, Double(left) < time.mid + unpaid { reasons.append(Reason("bicycle", "Only \(left) pass minutes left", .bad)) }

        return Assessment(verdict: verdict, hourly: hourly, tripHourly: trip, net: net, minutes: time, unpaid: unpaid, surplus: surplus, bar: bar,
                          climb: model.climb, homeAfter: homeAfter, homeGain: homeGain, reasons: reasons, doubts: o.doubts, method: belief.method,
                          approach: model.approach, spokenNote: note)
    }

    public struct Comparison: Equatable, Sendable { public var winner: UUID?; public var text: String }
    /// Compares by dollars above waiting, not by hourly rate, so a tiny quick offer cannot beat a long good one unfairly.
    public static func compare(_ a: (LiveOffer, Assessment), _ b: (LiveOffer, Assessment)) -> Comparison {
        let gap = a.1.surplus - b.1.surplus
        let blur = max(1, 0.35 * (a.1.hourly.high - a.1.hourly.low) * a.1.minutes.mid / 60 / 2)
        let (top, name) = gap >= 0 ? (a, a.0.platform) : (b, b.0.platform)
        guard top.1.verdict >= .close else { return Comparison(winner: nil, text: "Neither beats waiting") }
        guard abs(gap) > blur else { return Comparison(winner: nil, text: "Too close to call") }
        return Comparison(winner: top.0.id, text: "\(name.spoken) is \(Format.money(abs(gap))) better")
    }
}

/// Spoken text. Verdict first, because the rest may be missed in traffic.
public enum Voice {
    public static func offer(_ o: LiveOffer, _ a: Assessment, mode: Mode) -> String {
        if o.addOn { return "\(o.platform.spoken) add-on. \(dollars(o.pay)) more. Check the combined trip." }
        var parts = ["\(a.verdict.title). \(Int(a.hourly.mid.rounded())) an hour" + (mode == .home && a.homeAfter != nil ? " including the ride home." : ".")]
        if let note = a.spokenNote { parts.append(note) }
        if o.shopping { parts.append("Shopping order.") }
        if o.drops > 1 { parts.append("\(o.drops) drops.") }
        if !o.dropsCertain && o.drops <= 1 { parts.append("Check the drops.") }
        if a.verdict == .close, a.spokenNote == nil, let why = a.reasons.first(where: { $0.tone == .bad && !$0.text.contains("worse than waiting") }) { parts.append(why.text + ".") }
        return (o.platform == .unknown ? "" : o.platform.spoken + ". ") + parts.joined(separator: " ")
    }
    static func dollars(_ n: Double) -> String {
        let cents = Int((n * 100).rounded())
        return cents % 100 == 0 ? "\(cents / 100) dollars" : "\(cents / 100) dollars \(cents % 100)"
    }
}
