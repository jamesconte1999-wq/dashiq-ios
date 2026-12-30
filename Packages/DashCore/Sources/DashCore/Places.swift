import Foundation

public struct Place: Codable, Hashable, Sendable {
    public var name: String
    public var point: Point
    public init(name: String, point: Point) { self.name = name; self.point = point }
}

/// How the location of a pickup was established, strongest first.
public enum PlaceSource: String, Codable, Sendable { case learned, map, search }

public struct ResolvedPlace: Codable, Equatable, Sendable {
    public var name: String
    public var point: Point
    public var source: PlaceSource
    public var score: Double
    public init(name: String, point: Point, source: PlaceSource, score: Double) { self.name = name; self.point = point; self.source = source; self.score = score }
}

public enum Names {
    static let filler: Set<String> = ["the", "and", "restaurant", "pty", "ltd", "co", "store", "shop", "australia", "sydney", "nsw"]
    public static func tokens(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_AU")).lowercased()
            .replacingOccurrences(of: "['’`]", with: "", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    public static func key(_ text: String) -> String {
        let words = tokens(text)
        let core = words.filter { !filler.contains($0) }
        return (core.isEmpty ? words : core).joined(separator: " ")
    }
    /// Shared bigrams plus shared words, so one misread letter does not lose a restaurant.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let x = key(a), y = key(b)
        if x.isEmpty || y.isEmpty { return 0 }
        if x == y { return 1 }
        func grams(_ s: String) -> [String: Int] {
            let c = Array(s)
            guard c.count > 1 else { return [s: 1] }
            return (0..<c.count - 1).reduce(into: [:]) { $0[String(c[$1...$1 + 1]), default: 0] += 1 }
        }
        let g = grams(x), h = grams(y)
        let shared = g.reduce(0) { $0 + min($1.value, h[$1.key] ?? 0) }
        let dice = 2 * Double(shared) / Double(g.values.reduce(0, +) + h.values.reduce(0, +))
        let p = Set(x.split(separator: " ")), q = Set(y.split(separator: " "))
        let small = min(p.count, q.count)
        let contained = small >= 2 && Double(p.intersection(q).count) / Double(small) == 1 ? 0.88 : 0
        return max(dice, contained)
    }
}

/// Offline list of merchants and suburbs from OpenStreetMap.
public final class Gazetteer: Sendable {
    public struct Merchant: Sendable { public var name: String; public var point: Point; public var kind: String }
    public let merchants: [Merchant]
    public let suburbs: [Place]
    private let index: [String: [Int]]
    private let grid: [Cell: [Int]]

    public static let bundled: Gazetteer = {
        func rows(_ name: String) -> [[String]] {
            guard let url = Bundle.module.url(forResource: name, withExtension: "tsv"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return text.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        }
        return Gazetteer(
            merchants: rows("merchants").compactMap { r in
                guard r.count == 4, let a = Double(r[1]), let o = Double(r[2]) else { return nil }
                return Merchant(name: r[0], point: Point(lat: a, lon: o), kind: r[3])
            },
            suburbs: rows("suburbs").compactMap { r in
                guard r.count == 3, let a = Double(r[1]), let o = Double(r[2]) else { return nil }
                return Place(name: r[0], point: Point(lat: a, lon: o))
            })
    }()

    public init(merchants: [Merchant], suburbs: [Place]) {
        self.merchants = merchants; self.suburbs = suburbs
        var words: [String: [Int]] = [:], cells: [Cell: [Int]] = [:]
        for (i, m) in merchants.enumerated() {
            for w in Set(Names.key(m.name).split(separator: " ").map(String.init)) { words[w, default: []].append(i) }
            cells[Cell(m.point), default: []].append(i)
        }
        index = words; grid = cells
    }

    /// Best branch for a name read off the screen. Nearby branches win ties because offers are local.
    public func merchant(_ name: String, near: Point?, address: String? = nil) -> ResolvedPlace? {
        let words = Names.key(name).split(separator: " ").map(String.init)
        var pool = Set<Int>()
        for w in words { pool.formUnion(index[w] ?? []) }
        if pool.isEmpty, name.count >= 5 { pool = Set(merchants.indices) }
        let addressed = address.flatMap { suburb(in: $0) }
        var best: (Int, Double, Double)?
        for i in pool {
            let m = merchants[i]
            let match = Names.similarity(name, m.name)
            guard match >= 0.74 else { continue }
            var rank = match
            if let near { rank -= min(0.3, near.km(to: m.point) * 0.04) }
            if let addressed { rank -= min(0.5, max(0, addressed.point.km(to: m.point) - 1) * 0.25) }
            if rank > best?.1 ?? -1 { best = (i, rank, match) }
        }
        guard let best else { return nil }
        let m = merchants[best.0]
        if let near, near.km(to: m.point) > 9 { return nil }
        return ResolvedPlace(name: m.name, point: m.point, source: .map, score: best.2)
    }

    /// Whether text looks like a known merchant. Used to tell restaurants from map labels and buttons.
    public func knows(_ name: String) -> Bool {
        let words = Names.key(name).split(separator: " ").map(String.init)
        return words.contains { w in (index[w] ?? []).contains { Names.similarity(name, merchants[$0].name) >= 0.82 } }
    }

    public func suburb(at p: Point) -> Place? {
        suburbs.min { $0.point.km(to: p) < $1.point.km(to: p) }.flatMap { $0.point.km(to: p) < 3 ? $0 : nil }
    }
    public func suburb(in text: String) -> Place? {
        let folded = " " + Names.tokens(text).joined(separator: " ") + " "
        return suburbs.filter { folded.contains(" " + $0.name.lowercased() + " ") }.max { $0.name.count < $1.name.count }
    }
    /// Food outlets within about 600 m. A weak prior for areas with no personal history yet.
    public func density(at p: Point, radius: Double = 0.6) -> Int {
        let c = Cell(p)
        var total = 0
        for r in -2...2 {
            for q in -2...2 {
                var key = c
                key.row += r; key.column += q
                for i in grid[key] ?? [] where merchants[i].kind == "food" && merchants[i].point.km(to: p) <= radius { total += 1 }
            }
        }
        return total
    }
    /// The densest food clusters, spaced apart, as places worth considering before any history exists.
    public func clusters(limit: Int = 14, minimum: Int = 12) -> [Place] {
        let ranked = grid.keys.map { key -> (Point, Int) in
            let near = (grid[key] ?? []).filter { merchants[$0].kind == "food" }.map { merchants[$0].point }
            guard !near.isEmpty else { return (key.centre, 0) }
            let mid = Point(lat: near.map(\.lat).reduce(0, +) / Double(near.count), lon: near.map(\.lon).reduce(0, +) / Double(near.count))
            return (mid, density(at: mid))
        }.filter { $0.1 >= minimum }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.lat < $1.0.lat }
        var chosen: [Place] = []
        for (p, _) in ranked where chosen.allSatisfy({ $0.point.km(to: p) > 0.9 }) {
            var name = suburb(at: p)?.name ?? "Area"
            let same = chosen.filter { $0.name.hasPrefix(name) }.count
            if same > 0, let home = suburb(at: p) { name += " " + Point.compassName(home.point.bearing(to: p)) }
            chosen.append(Place(name: name, point: p))
            if chosen.count == limit { break }
        }
        return chosen
    }
}
