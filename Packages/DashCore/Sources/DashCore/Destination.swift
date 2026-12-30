import Foundation

/// Where an offer probably ends, as weighted candidate points instead of one falsely precise pin.
public struct DropBelief: Equatable, Sendable {
    public enum Method: String, Codable, Sendable {
        case pins = "Map pins", suburb = "Suburb shown", ring = "Trip distance", unknown = "Unknown"
    }
    public struct Sample: Equatable, Sendable { public var point: Point; public var weight: Double }
    public var samples: [Sample]
    public var method: Method
    /// Typical error in metres.
    public var radius: Double

    public init(samples: [Sample], method: Method, radius: Double) {
        let total = samples.reduce(0) { $0 + $1.weight }
        self.samples = total > 0 ? samples.map { Sample(point: $0.point, weight: $0.weight / total) } : []
        self.method = method; self.radius = radius
    }
    public static let unknown = DropBelief(samples: [], method: .unknown, radius: .infinity)

    public var centre: Point? {
        guard !samples.isEmpty else { return nil }
        return Point(lat: samples.reduce(0) { $0 + $1.point.lat * $1.weight }, lon: samples.reduce(0) { $0 + $1.point.lon * $1.weight })
    }
    public var isPrecise: Bool { method != .unknown && radius <= 900 }

    public func expectation(_ f: (Point) -> Double) -> Double? {
        samples.isEmpty ? nil : samples.reduce(0) { $0 + f($1.point) * $1.weight }
    }
    /// 10th, 50th and 90th percentile of any quantity measured at the destination.
    public func spread(_ f: (Point) -> Double) -> (low: Double, mid: Double, high: Double)? {
        guard !samples.isEmpty else { return nil }
        let ranked = samples.map { (f($0.point), $0.weight) }.sorted { $0.0 < $1.0 }
        func at(_ q: Double) -> Double {
            var sum = 0.0
            for (v, w) in ranked { sum += w; if sum >= q { return v } }
            return ranked.last!.0
        }
        return (at(0.1), at(0.5), at(0.9))
    }

    static func around(_ p: Point, radius: Double, method: Method) -> DropBelief {
        var s = [Sample(point: p, weight: 2)]
        for i in 0..<8 {
            let a = Double(i) * .pi / 4
            s.append(Sample(point: p.moved(east: cos(a) * radius, north: sin(a) * radius), weight: 0.5))
        }
        return DropBelief(samples: s, method: method, radius: radius)
    }
}

/// Converts pixel positions on the driver app's map into real positions.
///
/// The map is north-up with one unknown scale and offset. Two things DashIQ already knows, the rider's position and
/// the restaurant's address, fix both. The remaining pins are then customers. Suburb labels act as weak extra anchors.
public struct MapSolver: Sendable {
    public struct Anchor: Sendable { public var u, v: Double; public var point: Point; public var sigma: Double }
    public struct Fit: Sendable { var scale, east0, north0: Double; var reference: Point; var error: Double
        func point(_ u: Double, _ v: Double) -> Point { reference.moved(east: east0 + scale * u, north: north0 - scale * v) }
    }
    public struct Solution: Sendable { public var drops: [Point]; public var radius: Double; public var quality: Double }

    /// Weighted least squares for metres-per-width and the two offsets.
    public static func fit(_ anchors: [Anchor]) -> Fit? {
        guard anchors.count >= 2, let ref = anchors.first?.point else { return nil }
        var sw = 0.0, su = 0.0, sv = 0.0, se = 0.0, sn = 0.0
        let rows = anchors.map { a -> (Double, Double, Double, Double, Double) in
            let o = ref.offset(to: a.point), w = 1 / (a.sigma * a.sigma)
            sw += w; su += w * a.u; sv += w * a.v; se += w * o.east; sn += w * o.north
            return (w, a.u, a.v, o.east, o.north)
        }
        let mu = su / sw, mv = sv / sw, me = se / sw, mn = sn / sw
        var top = 0.0, bottom = 0.0
        for (w, u, v, e, n) in rows {
            top += w * ((u - mu) * (e - me) - (v - mv) * (n - mn))
            bottom += w * ((u - mu) * (u - mu) + (v - mv) * (v - mv))
        }
        guard bottom > 0, top > 0 else { return nil }
        let s = top / bottom
        guard (400...45_000).contains(s) else { return nil }
        var chi = 0.0
        for (w, u, v, e, n) in rows {
            let de = e - (me + s * (u - mu)), dn = n - (mn - s * (v - mv))
            chi += w * (de * de + dn * dn)
        }
        return Fit(scale: s, east0: me - s * mu, north0: mn + s * mv, reference: ref, error: sqrt(chi / Double(max(1, anchors.count * 2 - 3))))
    }

    /// - Parameter aspect: screen height divided by width.
    public static func solve(_ marks: MapMarks, aspect: Double, me: Point?, pickups: [Point], drops: Int, labels: [(Box, Point)] = []) -> Solution? {
        guard !pickups.isEmpty, !marks.pins.isEmpty else { return nil }
        let pins = marks.pins
        var fixed: [Anchor] = labels.map { Anchor(u: $0.0.midX, v: $0.0.midY * aspect, point: $0.1, sigma: 650) }
        if let me, let you = marks.you { fixed.append(Anchor(u: you.x, v: you.y * aspect, point: me, sigma: 40)) }

        struct Guess { var fit: Fit; var used: [Int] }
        var guesses: [Guess] = []
        func explore(_ chosen: [Int]) {
            if chosen.count == pickups.count {
                let anchors = fixed + zip(chosen, pickups).map { i, p in Anchor(u: pins[i].x, v: pins[i].y * aspect, point: p, sigma: 70) }
                if let f = fit(anchors) { guesses.append(Guess(fit: f, used: chosen)) }
                return
            }
            for i in pins.indices where pins[i].kind != .dropoff && (!chosen.contains(i) || pins[i].weight > 1.5) { explore(chosen + [i]) }
        }
        guard pickups.count <= 3, pins.count <= 8 else { return nil }
        explore([])
        guesses.sort { $0.fit.error < $1.fit.error }
        guard let best = guesses.first, best.fit.error < 3 else { return nil }

        func places(_ g: Guess) -> [Point] {
            let left = pins.indices.filter { pins[$0].kind == .dropoff || (!g.used.contains($0) && pins[$0].kind != .pickup) }
            let own = left.isEmpty ? g.used.filter { pins[$0].weight > 1.4 || pins.count == 1 } : left
            return own.map { g.fit.point(pins[$0].x, pins[$0].y * aspect) }
        }
        let found = places(best)
        guard !found.isEmpty, found.count <= max(drops, 1) + 1 else { return nil }
        var radius = sqrt(pow(best.fit.scale * 0.018, 2) + pow(60 * best.fit.error, 2) + 80 * 80)
        // A rival explanation that fits almost as well widens the answer rather than being ignored.
        if let rival = guesses.dropFirst().first(where: { $0.fit.error < best.fit.error + 0.8 && $0.used != best.used }), let a = found.last, let b = places(rival).last {
            radius = max(radius, a.km(to: b) * 700)
        }
        return Solution(drops: found, radius: radius, quality: 1 / (1 + best.fit.error))
    }
}

public enum DestinationModel {
    /// Combines every available clue, most specific first.
    public static func belief(offer: LiveOffer, marks: MapMarks?, aspect: Double, me: Point?, pickups: [Point], labels: [TextBox],
                              router: Router, gazetteer: Gazetteer = .bundled) -> DropBelief {
        if let marks, !pickups.isEmpty {
            let anchors = labels.compactMap { b in gazetteer.suburbs.first { $0.name.lowercased() == Names.tokens(b.text).joined(separator: " ") }.map { (b.box, $0.point) } }
            if let s = MapSolver.solve(marks, aspect: aspect, me: me, pickups: pickups, drops: offer.drops, labels: anchors), let last = lastStop(s.drops, from: pickups.last!) {
                // The solved pins must also agree with the advertised distance.
                let route = ([me].compactMap { $0 } + pickups + order(s.drops, from: pickups.last!)).reduce(into: (0.0, Point?.none)) { sum, p in
                    if let before = sum.1 { sum.0 += router.leg(before, p).km }
                    sum.1 = p
                }.0
                let ratio = route / max(0.2, offer.km)
                if (0.5...1.7).contains(ratio) || abs(route - offer.km) < 0.8 {
                    return .around(last, radius: s.radius * (abs(log(ratio)) > 0.3 ? 1.6 : 1), method: .pins)
                }
            }
        }
        if let suburb = offer.dropSuburb { return .around(suburb.point, radius: 700, method: .suburb) }
        guard offer.drops <= 2, let pickup = pickups.last else { return .unknown }
        return ring(pickup: pickup, km: offer.km, me: me, pickups: pickups, router: router)
    }

    /// Visits drops nearest first, which is how both platforms sequence short stacks.
    static func order(_ drops: [Point], from start: Point) -> [Point] {
        var left = drops, at = start, out: [Point] = []
        while let i = left.indices.min(by: { left[$0].km(to: at) < left[$1].km(to: at) }) { at = left.remove(at: i); out.append(at) }
        return out
    }
    static func lastStop(_ drops: [Point], from start: Point) -> Point? { order(drops, from: start).last }

    /// Every street the advertised distance could reach once the ride to the restaurant is taken out.
    static func ring(pickup: Point, km: Double, me: Point?, pickups: [Point], router: Router) -> DropBelief {
        guard let field = router.field(pickup) else { return .unknown }
        var approach = 0.0, at = me
        for p in pickups { if let a = at { approach += router.leg(a, p).km }; at = p }
        let left = max(0.25, km - approach), slack = max(0.3, km * 0.14)
        var hits: [Point] = []
        for (i, p) in router.nodes.enumerated() where field.cost[i].isFinite && abs(Double(field.metres[i]) / 1000 - left) <= slack { hits.append(p) }
        guard hits.count >= 6 else { return .unknown }
        let step = max(1, hits.count / 48)
        let chosen = stride(from: 0, to: hits.count, by: step).map { DropBelief.Sample(point: hits[$0], weight: 1) }
        return DropBelief(samples: chosen, method: .ring, radius: left * 1000)
    }
}
