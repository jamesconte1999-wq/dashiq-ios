import Foundation

/// Follows a delivery from offer to payment using several independent signals.
///
/// iOS does not tell DashIQ which button was tapped in another app, so an acceptance is inferred. Strong agreement logs
/// it with an "automatic" note in the ledger. Anything weaker becomes one short question. Nothing uncertain is logged.
public struct Lifecycle: Codable, Equatable, Sendable {
    public enum Question: String, Codable, Sendable { case accepted, completed }
    public enum Action: Equatable, Sendable {
        case accept(UUID, String), decline(UUID, String), expire(UUID)
        case reached(Stage, String)
        case complete(Double?, String)
        case ask(Question)
    }

    /// An offer that left the screen and whose fate is not yet known.
    struct Pending: Codable, Equatable, Sendable {
        var offer: UUID
        var merchants: [String]
        var pickup: Point?
        var leftAt: Date
        var score = 0.0
        var why: [String] = []
        var startDistance: Double?
        var asked = false
    }
    struct Trip: Codable, Equatable, Sendable {
        var offer: UUID
        var pickup: Point?
        var dropoff: Point?
        var pay: Double
        var drops: Int
        var stage = Stage.toPickup
        var since: Date
        var dwell: Date?
        var doubtSince: Date?
        var completions = 0
        var asked = false
    }

    var pending: Pending?
    var trip: Trip?
    struct Repeat: Codable, Equatable, Sendable { var stage: Stage; var count: Int }
    var repeats: Repeat?
    public init() {}

    public var stage: Stage { trip?.stage ?? .waiting }
    public var pendingOffer: UUID? { pending?.offer }
    public var tripOffer: UUID? { trip?.offer }

    // MARK: Direct input always wins

    public mutating func began(_ offer: Offer, at now: Date) {
        pending = nil
        trip = Trip(offer: offer.id, pickup: offer.pickup, dropoff: offer.dropoff, pay: offer.offered, drops: offer.drops, since: now)
    }
    public mutating func move(to stage: Stage, at now: Date) { trip?.stage = stage; trip?.since = now; trip?.dwell = nil; trip?.asked = false }
    public mutating func extended(_ offer: Offer) { trip?.drops = offer.drops; trip?.pay = offer.offered; trip?.dropoff = nil; trip?.asked = false }
    public mutating func finished() { trip = nil; pending = nil }
    public mutating func dismissed() { pending = nil }

    // MARK: Evidence

    public mutating func offerLeft(_ offer: Offer, ending: OfferTracker.Ending, me: Point?, at now: Date) -> [Action] {
        guard trip == nil else { return [] }
        if ending == .expired { pending = nil; return [.expire(offer.id)] }
        pending = Pending(offer: offer.id, merchants: offer.merchants, pickup: offer.pickup, leftAt: now,
                          startDistance: me.flatMap { m in offer.pickup.map { m.km(to: $0) } })
        return []
    }

    /// A newer offer while the last one is unresolved usually means the last one was declined.
    public mutating func offerAppeared(at now: Date) -> [Action] {
        guard var p = pending else { return [] }
        p.score -= 1.5; p.why.append("another offer arrived")
        pending = p
        return resolve(now)
    }

    public mutating func screen(_ reading: StageReading, text: [String], at now: Date) -> [Action] {
        repeats = repeats?.stage == reading.stage ? Repeat(stage: reading.stage, count: repeats!.count + 1) : Repeat(stage: reading.stage, count: 1)
        let steady = repeats!.count >= 2
        if var p = pending {
            let named = p.merchants.contains { m in
                reading.merchants.contains { Names.similarity($0, m) > 0.8 } || text.contains { Names.similarity($0, m) > 0.8 }
            }
            let otherPlace = !reading.merchants.isEmpty && !named
            switch reading.stage {
            case .toPickup, .atPickup:
                if otherPlace {
                    p.score = min(p.score, 1.4)
                    p.why.append("pickup screen shows a different restaurant")
                } else {
                    p.score = max(p.score, named ? 3.2 : steady ? 2.6 : 1.4)
                    p.why.append(named ? "pickup screen shows \(p.merchants.first ?? "the restaurant")" : "pickup screen appeared")
                }
            case .waiting where steady: p.score = min(p.score, -2.5); p.why.append("still looking for offers")
            default: break
            }
            pending = p
            return resolve(now)
        }
        guard var t = trip else { return [] }
        var out: [Action] = []
        switch reading.stage {
        case .completed:
            // With several drops the same screen appears after each one.
            if repeats!.count == 1 { t.completions += 1 }
            trip = t
            if t.completions >= t.drops, steady || reading.amount != nil {
                let plausible = reading.amount.flatMap { $0 >= t.pay * 0.7 && $0 <= t.pay * 4 ? $0 : nil }
                out.append(.complete(plausible, plausible == nil ? "completion screen shown" : "completion screen shows \(Format.money(plausible!))"))
            }
        case .waiting where steady && (t.stage == .toDropoff || t.stage == .atDropoff):
            if !t.asked { t.asked = true; trip = t; out.append(.ask(.completed)) }
        case .atPickup, .toDropoff, .atDropoff:
            let order: [Stage] = [.toPickup, .atPickup, .toDropoff, .atDropoff]
            guard steady, let a = order.firstIndex(of: t.stage), let b = order.firstIndex(of: reading.stage), b > a || (t.drops > 1 && b != a) else { break }
            move(to: reading.stage, at: now)
            out.append(.reached(reading.stage, "driver app screen"))
        default: break
        }
        return out
    }

    public mutating func location(_ me: Point, speed: Double?, at now: Date) -> [Action] {
        if var p = pending, let pickup = p.pickup {
            let left = me.km(to: pickup)
            if let start = p.startDistance, start - left > max(0.18, start * 0.25), now.timeIntervalSince(p.leftAt) > 40, !p.why.contains("riding towards the restaurant") {
                p.score += 1.2; p.why.append("riding towards the restaurant")
            }
            pending = p
            return resolve(now)
        }
        guard var t = trip else { return resolve(now) }
        let still = (speed ?? 0) < 1.4
        var out: [Action] = []
        func near(_ p: Point?, _ metres: Double) -> Bool { p.map { me.km(to: $0) * 1000 < metres } ?? false }
        switch t.stage {
        case .toPickup:
            if near(t.pickup, 75), still {
                t.dwell = t.dwell ?? now
                if now.timeIntervalSince(t.dwell!) >= 25 {
                    let arrived = t.dwell!
                    trip = t; move(to: .atPickup, at: arrived)
                    return [.reached(.atPickup, "stopped at the restaurant")]
                }
            } else { t.dwell = nil }
        case .atPickup:
            if let p = t.pickup, me.km(to: p) > 0.16, !still {
                t.dwell = t.dwell ?? now
                if now.timeIntervalSince(t.dwell!) >= 20 {
                    trip = t; move(to: .toDropoff, at: now)
                    return [.reached(.toDropoff, "left the restaurant")]
                }
            } else { t.dwell = nil }
        case .toDropoff where t.drops == 1:
            if near(t.dropoff, 110), still {
                t.dwell = t.dwell ?? now
                if now.timeIntervalSince(t.dwell!) >= 90, !t.asked { t.asked = true; out.append(.ask(.completed)) }
            } else { t.dwell = nil }
        default: break
        }
        trip = t
        return out
    }

    public mutating func tick(_ now: Date) -> [Action] { resolve(now) }

    private mutating func resolve(_ now: Date) -> [Action] {
        guard var p = pending else { return [] }
        if p.score >= 2.5 { pending = nil; return [.accept(p.offer, p.why.joined(separator: ", "))] }
        if p.score <= -2 { pending = nil; return [.decline(p.offer, p.why.joined(separator: ", "))] }
        let age = now.timeIntervalSince(p.leftAt)
        if age > 600 { pending = nil; return [] }
        if age > (p.score > 0 ? 12 : 30), !p.asked { p.asked = true; pending = p; return [.ask(.accepted)] }
        return []
    }
}
