import Foundation

/// The full path from a recognised offer to a recommendation. Pure, so tests can run exactly what the phone runs.
public struct Analyst: Sendable {
    public var router: Router
    public var gazetteer: Gazetteer
    public init(router: Router = Router(), gazetteer: Gazetteer = .bundled) { self.router = router; self.gazetteer = gazetteer }

    public struct Picture: Equatable, Sendable {
        public var pickups: [ResolvedPlace]
        public var belief: DropBelief
        public var assessment: Assessment
    }

    /// Places confirmed by visiting beat the bundled map. Names that match nothing are left out, not guessed.
    public func pickups(for offer: LiveOffer, journal: Journal, near me: Point?, extra: [ResolvedPlace] = []) -> [ResolvedPlace] {
        offer.merchants.compactMap { name in
            journal.learned(name, near: me)
                ?? gazetteer.merchant(name, near: me, address: offer.addresses[name])
                ?? extra.first { Names.similarity($0.name, name) > 0.7 }
        }
    }

    public func picture(_ offer: LiveOffer, journal: Journal, marks: MapMarks? = nil, aspect: Double = 2.17, labels: [TextBox] = [],
                        extra: [ResolvedPlace] = [], context: DecisionContext) -> Picture {
        let found = pickups(for: offer, journal: journal, near: context.me, extra: extra)
        // Destination maths needs every pickup. With one missing, the leftover distance would be wrong.
        let complete = !found.isEmpty && found.count >= offer.pickupCount
        let belief = DestinationModel.belief(offer: offer, marks: marks, aspect: aspect, me: context.me, pickups: complete ? found.map(\.point) : [],
                                             labels: labels, router: router, gazetteer: gazetteer)
        return Picture(pickups: found, belief: belief, assessment: Decision.assess(offer, pickups: found, belief: belief, context: context))
    }

    /// Creates the ledger record for a recognised offer.
    public func record(_ offer: LiveOffer, picture: Picture, me: Point?, preferences: Preferences) -> Offer {
        var o = Offer(offered: offer.pay, km: offer.km, minutes: offer.minutes ?? picture.assessment.minutes.mid)
        o.id = offer.id
        o.date = offer.firstSeen
        o.minutesAdvertised = offer.minutes != nil
        o.platform = offer.platform; o.merchants = offer.merchants
        o.orders = offer.orders; o.pickups = offer.pickups; o.drops = offer.drops; o.dropsConfirmed = offer.dropsCertain
        o.items = offer.items; o.units = offer.units; o.shopping = offer.shopping; o.redCard = offer.redCard
        o.cost = offer.km * preferences.costPerKM
        o.vehicle = "E-bike"
        o.origin = me.map { Cell($0).centre }
        o.pickup = picture.pickups.first?.point
        o.dropoff = picture.belief.isPrecise ? picture.belief.centre?.blurred : nil
        o.area = me.flatMap { gazetteer.suburb(at: $0)?.name }
        o.dropArea = o.dropoff.flatMap { gazetteer.suburb(at: $0)?.name }
        o.log("Offer read from the screen", at: offer.firstSeen, automatic: true)
        return o
    }
}

// MARK: - Reporting

public struct Summary: Equatable, Sendable {
    public var gross = 0.0, variable = 0.0, fixed = 0.0
    public var online = 0.0, idle = 0.0, engaged = 0.0
    public var trips = 0, drops = 0, km = 0.0
    public var seen = 0, accepted = 0
    public var net: Double { gross - variable - fixed }
    /// Net pay for every hour online. The number that decides whether a shift was worth it.
    public var perHour: Double? { online >= 900 ? net * 3600 / online : nil }
    public var perTripHour: Double? { engaged > 5 ? (gross - variable) * 60 / engaged : nil }
    public var idleShare: Double? { online >= 900 ? min(1, idle / online) : nil }
    public var acceptance: Double? { seen >= 5 ? Double(accepted) / Double(seen) : nil }

    public init(_ journal: Journal, period: DateInterval, now: Date) {
        let offers = journal.offers.uniquedByID()
        let done = offers.filter { $0.isDone && period.start <= $0.earnedAt && $0.earnedAt < period.end }
        gross = done.reduce(0) { $0 + $1.pay }
        variable = done.reduce(0) { $0 + $1.cost }
        fixed = journal.fixedCosts(period)
        online = journal.online(period, now: now)
        idle = journal.idle(period)
        engaged = done.reduce(0) { $0 + $1.engaged }
        trips = done.count; drops = done.reduce(0) { $0 + $1.drops }; km = done.reduce(0) { $0 + $1.km }
        let all = offers.filter { period.start <= $0.date && $0.date < period.end }
        seen = all.count
        accepted = all.filter { [.accepted, .completed, .cancelled].contains($0.status) }.count
    }
}

public struct Finding: Identifiable, Equatable, Sendable {
    public var symbol: String, title: String, detail: String
    public var id: String { title }
}

public enum Insights {
    public struct Group: Identifiable, Equatable, Sendable {
        public var name: String, trips: Int, hourly: Double, gross: Double, wait: Double?
        public var id: String { name }
    }
    public static func groups(_ offers: [Offer], by key: (Offer) -> [String]) -> [Group] {
        var rows: [String: [Offer]] = [:]
        for o in offers where o.isDone { for k in Set(key(o)) where !k.isEmpty { rows[k, default: []].append(o) } }
        return rows.map { name, list in
            let minutes = list.reduce(0) { $0 + $1.engaged }, waits = list.compactMap(\.waitMinutes)
            return Group(name: name, trips: list.count, hourly: minutes > 0 ? list.reduce(0) { $0 + $1.net } * 60 / minutes : 0,
                         gross: list.reduce(0) { $0 + $1.pay }, wait: waits.isEmpty ? nil : waits.reduce(0, +) / Double(waits.count))
        }.sorted { $0.hourly != $1.hourly ? $0.hourly > $1.hourly : $0.name < $1.name }
    }

    /// Only statements the data supports. Every one names its sample size.
    public static func findings(_ journal: Journal, now: Date) -> [Finding] {
        let period = DateInterval(start: now.addingTimeInterval(-28 * 86400), end: now)
        let recent = journal.offers.filter { period.contains($0.date) }, done = recent.filter(\.isDone)
        var out: [Finding] = []
        let s = Summary(journal, period: period, now: now)
        if let share = s.idleShare, s.online > 4 * 3600 {
            out.append(Finding(symbol: "hourglass", title: "\(Int(share * 100))% of your time is waiting",
                               detail: "\(Format.clock(s.idle)) of \(Format.clock(s.online)) online in four weeks. Cutting ten minutes an hour matters more than a slightly better offer."))
        }
        let places = groups(done) { $0.merchants }.filter { $0.trips >= 3 && $0.wait != nil }
        if let slow = places.max(by: { $0.wait! < $1.wait! }), slow.wait! >= 8 {
            out.append(Finding(symbol: "tortoise.fill", title: "\(slow.name) keeps you waiting", detail: "\(Int(slow.wait!)) min on average over \(slow.trips) pickups. DashIQ now counts that against its offers."))
        }
        if let quick = places.min(by: { $0.wait! < $1.wait! }), quick.wait! <= 4 {
            out.append(Finding(symbol: "hare.fill", title: "\(quick.name) is quick", detail: "\(Int(quick.wait!.rounded())) min on average over \(quick.trips) pickups."))
        }
        let slots = groups(done) { o in
            let h = Demand.sydney.component(.hour, from: o.date)
            return [h < 11 ? "mornings" : h < 15 ? "lunch" : h < 17 ? "afternoons" : h < 21 ? "dinner" : "late evenings"]
        }.filter { $0.trips >= 4 }
        if slots.count >= 2, let best = slots.first, let worst = slots.last, best.hourly > worst.hourly * 1.15 {
            out.append(Finding(symbol: "clock.fill", title: "Your best trips are at \(best.name)", detail: "\(Format.dollars(best.hourly)) a trip hour from \(best.trips) trips, against \(Format.dollars(worst.hourly)) for \(worst.name)."))
        }
        let ratio = done.filter { $0.minutesAdvertised && $0.actualMinutes != nil }
        if ratio.count >= 5 {
            let r = ratio.reduce(0) { $0 + $1.actualMinutes! } / max(1, ratio.reduce(0) { $0 + $1.minutes })
            if abs(r - 1) > 0.08 {
                out.append(Finding(symbol: "timer", title: r > 1 ? "Trips run \(Int((r - 1) * 100))% over the estimate" : "You beat the estimate by \(Int((1 - r) * 100))%",
                                   detail: "Based on \(ratio.count) timed trips. New offers are adjusted for this."))
            }
        }
        let passed = recent.filter { $0.status == .declined || $0.status == .expired }
        if passed.count >= 8 {
            let mean = passed.reduce(0) { $0 + $1.offered * 60 / max(1, $1.minutes) } / Double(passed.count)
            out.append(Finding(symbol: "xmark.circle", title: "You passed on \(passed.count) offers", detail: "They averaged \(Format.dollars(mean)) a trip hour before waiting and return rides."))
        }
        return out
    }
}

public struct PassOutlook: Equatable, Sendable {
    public var minutesLeft: Int, timeLeft: Double
    public var earned: Double, toBreakEven: Double
    public var costPerDrop: Double?
    /// Ride minutes used per hour online, from the pass itself.
    public var burn: Double?
    /// When the minutes run out at the current pace, if that is before the pass expires.
    public var runsOut: Date?

    public init(_ pass: RidePass, journal: Journal, now: Date) {
        let done = journal.offers.filter { $0.isDone && $0.date >= pass.start && $0.date < pass.end }
        minutesLeft = pass.remaining; timeLeft = max(0, pass.end.timeIntervalSince(now))
        earned = done.reduce(0) { $0 + $1.net }
        toBreakEven = max(0, pass.price - earned)
        let drops = done.reduce(0) { $0 + $1.drops }
        costPerDrop = drops > 0 ? pass.price / Double(drops) : nil
        let hours = journal.online(DateInterval(start: pass.start, end: max(pass.start, min(now, pass.end))), now: now) / 3600
        if hours > 0.5, pass.used > 5 {
            let rate = Double(pass.used) / hours
            burn = rate
            let end = now.addingTimeInterval(Double(pass.remaining) / rate * 3600)
            if end < pass.end { runsOut = end }
        }
    }
}

public enum Export {
    public static func csv(_ journal: Journal) -> String {
        let iso = ISO8601DateFormatter()
        iso.timeZone = Demand.sydney.timeZone
        func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        func n(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "" }
        let head = "date,status,platform,merchants,offered,paid,tip,cost,km,advertised_min,actual_min,wait_min,orders,pickups,drops,items,area,drop_area,finished"
        let rows = journal.offers.sorted { $0.date < $1.date }.map { o in
            [iso.string(from: o.date), o.status.rawValue, quote(o.platform.rawValue), quote(o.merchants.joined(separator: " + ")), n(o.offered),
             o.isDone ? n(o.pay) : "", n(o.tip), n(o.cost), n(o.km), n(o.minutes), n(o.actualMinutes), n(o.waitMinutes), o.orders.map(String.init) ?? "",
             o.pickups.map(String.init) ?? "", "\(o.drops)", o.items.map(String.init) ?? "", quote(o.area ?? ""), quote(o.dropArea ?? ""),
             o.finished.map(iso.string) ?? ""].joined(separator: ",")
        }
        return ([head] + rows).joined(separator: "\n") + "\n"
    }
}

extension Array where Element == Offer {
    /// Later records win when the same offer ID was stored twice.
    func uniquedByID() -> [Offer] {
        var last: [UUID: Int] = [:]
        for (i, offer) in enumerated() { last[offer.id] = i }
        return enumerated().compactMap { last[$0.element.id] == $0.offset ? $0.element : nil }
    }
}
