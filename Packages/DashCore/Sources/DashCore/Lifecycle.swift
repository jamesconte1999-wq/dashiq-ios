import Foundation

/// Follows a delivery from offer to payment using several independent signals.
///
/// iOS does not tell DashIQ which button was tapped in another app, so an acceptance is inferred. Strong agreement logs
/// it with an "automatic" note in the ledger. Anything weaker becomes one short question. Nothing uncertain is logged.
public struct Lifecycle: Equatable, Sendable {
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
        var appeared: [UUID] = []

        enum CodingKeys: String, CodingKey { case offer, merchants, pickup, leftAt, score, why, startDistance, asked, appeared }
        init(offer: UUID, merchants: [String], pickup: Point?, leftAt: Date, startDistance: Double?) {
            self.offer = offer; self.merchants = merchants; self.pickup = pickup; self.leftAt = leftAt; self.startDistance = startDistance
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            offer = try c.decode(UUID.self, forKey: .offer)
            merchants = try c.decodeIfPresent([String].self, forKey: .merchants) ?? []
            pickup = try c.decodeIfPresent(Point.self, forKey: .pickup)
            leftAt = try c.decode(Date.self, forKey: .leftAt)
            score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
            why = try c.decodeIfPresent([String].self, forKey: .why) ?? []
            startDistance = try c.decodeIfPresent(Double.self, forKey: .startDistance)
            asked = try c.decodeIfPresent(Bool.self, forKey: .asked) ?? false
            appeared = try c.decodeIfPresent([UUID].self, forKey: .appeared) ?? []
        }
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
        var completionEmitted = false

        enum CodingKeys: String, CodingKey { case offer, pickup, dropoff, pay, drops, stage, since, dwell, doubtSince, completions, asked, completionEmitted }
        init(offer: UUID, pickup: Point?, dropoff: Point?, pay: Double, drops: Int, since: Date) {
            self.offer = offer; self.pickup = pickup; self.dropoff = dropoff; self.pay = pay; self.drops = drops; self.since = since
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            offer = try c.decode(UUID.self, forKey: .offer)
            pickup = try c.decodeIfPresent(Point.self, forKey: .pickup)
            dropoff = try c.decodeIfPresent(Point.self, forKey: .dropoff)
            pay = try c.decode(Double.self, forKey: .pay)
            drops = try c.decodeIfPresent(Int.self, forKey: .drops) ?? 1
            stage = try c.decodeIfPresent(Stage.self, forKey: .stage) ?? .toPickup
            since = try c.decode(Date.self, forKey: .since)
            dwell = try c.decodeIfPresent(Date.self, forKey: .dwell)
            doubtSince = try c.decodeIfPresent(Date.self, forKey: .doubtSince)
            completions = try c.decodeIfPresent(Int.self, forKey: .completions) ?? 0
            asked = try c.decodeIfPresent(Bool.self, forKey: .asked) ?? false
            completionEmitted = try c.decodeIfPresent(Bool.self, forKey: .completionEmitted) ?? false
        }
    }

    var pending: Pending?
    var trip: Trip?
    struct Repeat: Codable, Equatable, Sendable { var stage: Stage; var count: Int }
    var repeats: Repeat?
    var expired: [UUID] = []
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
        guard trip == nil, offer.status == .seen else { return [] }
        if ending == .expired {
            if expired.contains(offer.id) { return [] }
            expired.append(offer.id)
            if pending?.offer == offer.id { pending = nil }
            return [.expire(offer.id)]
        }
        // A duplicate leave keeps the evidence already gathered. A later offer must not steal this ID.
        if pending != nil { return [] }
        repeats = nil
        pending = Pending(offer: offer.id, merchants: offer.merchants, pickup: offer.pickup, leftAt: now,
                          startDistance: me.flatMap { m in offer.pickup.map { m.km(to: $0) } })
        return []
    }

    /// A newer offer while the last one is unresolved usually means the last one was declined.
    public mutating func offerAppeared(at now: Date) -> [Action] {
        appeared(nil, at: now)
    }
    public mutating func offerAppeared(_ id: UUID, at now: Date) -> [Action] {
        appeared(id, at: now)
    }
    private mutating func appeared(_ id: UUID?, at now: Date) -> [Action] {
        guard var p = pending else { return [] }
        if let id {
            guard id != p.offer, !p.appeared.contains(id) else { return [] }
            p.appeared.append(id)
        }
        p.score -= 1.5; p.why.append("another offer arrived")
        pending = p
        return resolve(now)
    }

    public mutating func screen(_ reading: StageReading, text: [String], at now: Date) -> [Action] {
        repeats = repeats?.stage == reading.stage ? Repeat(stage: reading.stage, count: repeats!.count + 1) : Repeat(stage: reading.stage, count: 1)
        let steady = repeats!.count >= 2
        if var p = pending {
            let named = p.merchants.contains { m in text.contains { Names.similarity($0, m) > 0.8 } }
            switch reading.stage {
            case .toPickup, .atPickup:
                p.score = max(p.score, named ? 3.2 : steady ? 2.6 : 1.4)
                p.why.append(named ? "pickup screen shows \(p.merchants.first ?? "the restaurant")" : "pickup screen appeared")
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
            if !t.completionEmitted, t.completions >= t.drops, steady || reading.amount != nil {
                let plausible = reading.amount.flatMap { $0 >= t.pay * 0.7 && $0 <= t.pay * 4 ? $0 : nil }
                t.completionEmitted = true
                out.append(.complete(plausible, plausible == nil ? "completion screen shown" : "completion screen shows \(Format.money(plausible!))"))
            }
            trip = t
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

extension Lifecycle: Codable {
    enum CodingKeys: String, CodingKey { case pending, trip, repeats, expired }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pending = try c.decodeIfPresent(Pending.self, forKey: .pending)
        trip = try c.decodeIfPresent(Trip.self, forKey: .trip)
        repeats = try c.decodeIfPresent(Repeat.self, forKey: .repeats)
        expired = try c.decodeIfPresent([UUID].self, forKey: .expired) ?? []
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(pending, forKey: .pending)
        try c.encodeIfPresent(trip, forKey: .trip)
        try c.encodeIfPresent(repeats, forKey: .repeats)
        try c.encode(expired, forKey: .expired)
    }
}
