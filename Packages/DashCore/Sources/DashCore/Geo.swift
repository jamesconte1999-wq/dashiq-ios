import Foundation

public struct Point: Codable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }

    public static let chatswood = Point(lat: -33.7969, lon: 151.1832)

    public func km(to other: Point) -> Double {
        let rad = Double.pi / 180
        let a = pow(sin((other.lat - lat) * rad / 2), 2)
            + cos(lat * rad) * cos(other.lat * rad) * pow(sin((other.lon - lon) * rad / 2), 2)
        return 12742 * asin(sqrt(min(1, max(0, a))))
    }

    /// Local east/north offset in metres. Accurate to well under 1% across the service area.
    public func offset(to other: Point) -> (east: Double, north: Double) {
        let k = cos((lat + other.lat) / 2 * .pi / 180)
        return ((other.lon - lon) * 111_320 * k, (other.lat - lat) * 111_132)
    }
    public func moved(east: Double, north: Double) -> Point {
        let next = lat + north / 111_132
        return Point(lat: next, lon: lon + east / (111_320 * cos((lat + next) / 2 * .pi / 180)))
    }
    /// Bearing in degrees clockwise from north.
    public func bearing(to other: Point) -> Double {
        let d = offset(to: other)
        let angle = atan2(d.east, d.north) * 180 / .pi
        return angle < 0 ? angle + 360 : angle
    }

    /// Weather requests only ever see this rounded position (about 1 km).
    public var coarse: Point { Point(lat: (lat * 100).rounded() / 100, lon: (lon * 100).rounded() / 100) }
    /// Anything about a customer is stored at this resolution (about 250 m), never as an address.
    public var blurred: Point { Point(lat: (lat * 400).rounded() / 400, lon: (lon * 400).rounded() / 400) }

    public static func compassName(_ bearing: Double) -> String {
        ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Int((bearing + 22.5) / 45) % 8]
    }
}

/// A square of roughly 450 m used to learn demand without storing exact positions.
public struct Cell: Codable, Hashable, Sendable {
    public var row: Int
    public var column: Int
    static let latStep = 0.004, lonStep = 0.0048
    public init(_ p: Point) {
        row = Int((p.lat / Self.latStep).rounded(.down))
        column = Int((p.lon / Self.lonStep).rounded(.down))
    }
    public var centre: Point {
        Point(lat: (Double(row) + 0.5) * Self.latStep, lon: (Double(column) + 0.5) * Self.lonStep)
    }
    public var corners: [Point] {
        let a = Double(row) * Self.latStep, b = Double(column) * Self.lonStep
        return [Point(lat: a, lon: b), Point(lat: a + Self.latStep, lon: b),
                Point(lat: a + Self.latStep, lon: b + Self.lonStep), Point(lat: a, lon: b + Self.lonStep)]
    }
}

/// How a leg was measured. Shown to the rider so an estimate is never mistaken for a route.
public enum LegSource: String, Codable, Sendable { case routed, estimated }

public struct Leg: Codable, Equatable, Sendable {
    /// Real distance on the ground.
    public var metres: Double
    /// Distance on flat ground that would take the same time on a share e-bike.
    public var effort: Double
    public var climb: Double
    public var source: LegSource
    public init(metres: Double, effort: Double, climb: Double, source: LegSource) {
        self.metres = metres; self.effort = effort; self.climb = climb; self.source = source
    }
    public static let zero = Leg(metres: 0, effort: 0, climb: 0, source: .routed)
    public var km: Double { metres / 1000 }
    public func minutes(speed: Double) -> Double { effort / 1000 * 60 / max(4, speed) }
    public static func + (a: Leg, b: Leg) -> Leg {
        Leg(metres: a.metres + b.metres, effort: a.effort + b.effort, climb: a.climb + b.climb,
            source: a.source == .routed && b.source == .routed ? .routed : .estimated)
    }
    /// Used outside the bundled map. 1.35 is the median street-to-crow ratio of the bundled graph.
    public static func direct(_ a: Point, _ b: Point) -> Leg {
        let m = a.km(to: b) * 1350
        return Leg(metres: m, effort: m * 1.12, climb: m * 0.018, source: .estimated)
    }
}

/// Offline cycling graph for Sydney's lower north shore. See tools/build_geodata.py.
/// Immutable after loading, so it can be shared freely between threads.
public final class CycleGraph: Sendable {
    struct Edge: Sendable {
        var from: Int32, to: Int32
        var metres: Float, ahead: Float, behind: Float
        var up: Float, down: Float, stress: Float
        var flags: UInt8
        var shapeStart: Int32, shapeCount: Int32
    }
    let points: [Point]
    let elevation: [Float]
    let edges: [Edge]
    let shape: [Int16]
    /// Outgoing links per junction, compressed. A negative link means the edge is ridden backwards.
    let start: [Int32]
    let links: [Int32]
    let reverseStart: [Int32]
    let reverseLinks: [Int32]
    let buckets: [Int: [Int32]]

    public var count: Int { points.count }
    public let bounds: (south: Double, west: Double, north: Double, east: Double)

    public static let bundled: CycleGraph? = {
        guard let url = Bundle.module.url(forResource: "graph", withExtension: "bin"),
              let data = try? Data(contentsOf: url) else { return nil }
        return CycleGraph(data: data)
    }()

    public init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count > 20, bytes[0...3].elementsEqual(Array("DIQ1".utf8)) else { return nil }
        func u32(_ i: Int) -> UInt32 {
            UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
        }
        func u16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        let nodeCount = Int(u32(8)), edgeCount = Int(u32(12)), shapeCount = Int(u32(16))
        guard u32(4) == 1, bytes.count == 20 + nodeCount * 10 + edgeCount * 24 + shapeCount * 4 else { return nil }
        var at = 20
        var places: [Point] = [], heights: [Float] = []
        places.reserveCapacity(nodeCount); heights.reserveCapacity(nodeCount)
        for _ in 0..<nodeCount {
            places.append(Point(lat: Double(Int32(bitPattern: u32(at))) / 1e6, lon: Double(Int32(bitPattern: u32(at + 4))) / 1e6))
            heights.append(Float(Int16(bitPattern: u16(at + 8))) / 10)
            at += 10
        }
        var list: [Edge] = []
        list.reserveCapacity(edgeCount)
        for _ in 0..<edgeCount {
            list.append(Edge(from: Int32(u32(at)), to: Int32(u32(at + 4)), metres: Float(u16(at + 8)),
                             ahead: Float(u16(at + 10)), behind: Float(u16(at + 12)), up: Float(bytes[at + 14]),
                             down: Float(bytes[at + 15]), stress: Float(bytes[at + 16]) / 100, flags: bytes[at + 17],
                             shapeStart: Int32(u32(at + 18)), shapeCount: Int32(u16(at + 22))))
            at += 24
        }
        var bends: [Int16] = []
        bends.reserveCapacity(shapeCount * 2)
        for _ in 0..<shapeCount * 2 { bends.append(Int16(bitPattern: u16(at))); at += 2 }

        func compress(reversed: Bool) -> ([Int32], [Int32]) {
            var counts = [Int32](repeating: 0, count: nodeCount + 1)
            func each(_ body: (Int, Int32) -> Void) {
                for (i, e) in list.enumerated() {
                    let id = Int32(i + 1)
                    if e.flags & 1 != 0 { body(Int(reversed ? e.to : e.from), id) }
                    if e.flags & 2 != 0 { body(Int(reversed ? e.from : e.to), -id) }
                }
            }
            each { node, _ in counts[node + 1] += 1 }
            for i in 0..<nodeCount { counts[i + 1] += counts[i] }
            var cursor = counts, out = [Int32](repeating: 0, count: Int(counts[nodeCount]))
            each { node, link in out[Int(cursor[node])] = link; cursor[node] += 1 }
            return (counts, out)
        }
        points = places; elevation = heights; edges = list; shape = bends
        (start, links) = compress(reversed: false)
        (reverseStart, reverseLinks) = compress(reversed: true)
        var grid: [Int: [Int32]] = [:]
        for (i, p) in places.enumerated() { grid[Self.bucket(p), default: []].append(Int32(i)) }
        buckets = grid
        bounds = (places.map(\.lat).min() ?? 0, places.map(\.lon).min() ?? 0, places.map(\.lat).max() ?? 0, places.map(\.lon).max() ?? 0)
    }

    private static func bucket(_ p: Point, _ dy: Int = 0, _ dx: Int = 0) -> Int {
        (Int((p.lat * 400).rounded(.down)) + dy) * 1_000_000 + Int((p.lon * 400).rounded(.down)) + dx
    }

    /// Nearest junction, or nil when the point is off the bundled map or in the harbour.
    public func nearest(_ p: Point, within limit: Double = 0.45) -> Int? {
        var best: (Int, Double)?
        let row = Int((p.lat * 400).rounded(.down))
        let column = Int((p.lon * 400).rounded(.down))
        for ring in 0...2 {
            for dy in -ring...ring {
                for dx in -ring...ring where max(abs(dy), abs(dx)) == ring {
                    for i in buckets[Self.bucket(p, dy, dx)] ?? [] {
                        let d = p.km(to: points[Int(i)])
                        if d < best?.1 ?? limit { best = (Int(i), d) }
                    }
                }
            }
            // Stop only when every unsearched bucket is farther than the best hit.
            // A 0.2 km cutoff used to miss a closer junction just across a bucket edge.
            if let best {
                let south = p.km(to: Point(lat: Double(row - ring) / 400, lon: p.lon))
                let north = p.km(to: Point(lat: Double(row + ring + 1) / 400, lon: p.lon))
                let west = p.km(to: Point(lat: p.lat, lon: Double(column - ring) / 400))
                let east = p.km(to: Point(lat: p.lat, lon: Double(column + ring + 1) / 400))
                if best.1 < min(south, north, west, east) { break }
            }
        }
        return best?.0
    }

    /// Ride costs from (or, when `inbound`, to) one place to every junction. About 10 ms on an A16.
    public func field(_ origin: Point, inbound: Bool = false) -> TravelField? {
        guard let source = nearest(origin) else { return nil }
        let n = points.count
        var cost = [Float](repeating: .infinity, count: n)
        var metres = [Float](repeating: 0, count: n), effort = metres, climb = metres
        var parent = [Int32](repeating: 0, count: n)
        var heap = MinHeap(capacity: n / 4)
        let offsets = inbound ? reverseStart : start, list = inbound ? reverseLinks : links
        cost[source] = 0
        heap.push(0, Int32(source))
        while let (priority, node) = heap.pop() {
            let u = Int(node)
            if priority > cost[u] { continue }
            for k in Int(offsets[u])..<Int(offsets[u + 1]) {
                let link = list[k], e = edges[Int(abs(link)) - 1]
                let along = link > 0
                let v = Int(inbound ? (along ? e.from : e.to) : (along ? e.to : e.from))
                let length = along ? e.ahead : e.behind
                let next = priority + length * e.stress
                if next < cost[v] {
                    cost[v] = next
                    metres[v] = metres[u] + e.metres
                    effort[v] = effort[u] + length
                    climb[v] = climb[u] + (along ? e.up : e.down)
                    parent[v] = link
                    heap.push(next, Int32(v))
                }
            }
        }
        return TravelField(graph: self, origin: origin, source: source, inbound: inbound, cost: cost,
                           metres: metres, effort: effort, climb: climb, parent: parent)
    }
}

public struct TravelField: Sendable {
    let graph: CycleGraph
    public let origin: Point
    let source: Int
    let inbound: Bool
    let cost, metres, effort, climb: [Float]
    let parent: [Int32]

    /// Dijkstra depends only on the snapped junction. The query point still owns the snap gap.
    func starting(at origin: Point) -> TravelField {
        TravelField(graph: graph, origin: origin, source: source, inbound: inbound, cost: cost,
                    metres: metres, effort: effort, climb: climb, parent: parent)
    }
    func leg(node: Int, gap: Double) -> Leg? {
        guard cost[node].isFinite else { return nil }
        return Leg(metres: Double(metres[node]) + gap, effort: Double(effort[node]) + gap, climb: Double(climb[node]), source: .routed)
    }
    public func leg(_ p: Point) -> Leg {
        guard let node = graph.nearest(p) else { return .direct(inbound ? p : origin, inbound ? origin : p) }
        let gap = (p.km(to: graph.points[node]) + origin.km(to: graph.points[source])) * 1200
        return leg(node: node, gap: gap) ?? .direct(origin, p)
    }
    /// Street geometry for drawing. Empty when the place is off the bundled map.
    public func path(_ p: Point) -> [Point] {
        guard var node = graph.nearest(p), cost[node].isFinite else { return [] }
        var line = [p, graph.points[node]]
        var guardrail = 0
        while node != source, guardrail < graph.count {
            guardrail += 1
            let link = parent[node], e = graph.edges[Int(abs(link)) - 1], along = link > 0
            let base = graph.points[Int(e.from)]
            var bends = (0..<Int(e.shapeCount)).map { k -> Point in
                let i = (Int(e.shapeStart) + k) * 2
                return Point(lat: base.lat + Double(graph.shape[i]) / 1e5, lon: base.lon + Double(graph.shape[i + 1]) / 1e5)
            }
            // Bends are stored from `from` to `to`; we are walking from this node back to the source.
            let towardsFrom = inbound ? !along : along
            if towardsFrom { bends.reverse() }
            line += bends
            node = Int(towardsFrom ? e.from : e.to)
            line.append(graph.points[node])
        }
        line.append(origin)
        return inbound ? line : line.reversed()
    }
}

struct MinHeap {
    private var keys: [Float] = []
    private var items: [Int32] = []
    init(capacity: Int) { keys.reserveCapacity(capacity); items.reserveCapacity(capacity) }
    mutating func push(_ key: Float, _ item: Int32) {
        keys.append(key); items.append(item)
        var i = keys.count - 1
        while i > 0 {
            let up = (i - 1) / 2
            if keys[up] <= keys[i] { break }
            keys.swapAt(up, i); items.swapAt(up, i)
            i = up
        }
    }
    mutating func pop() -> (Float, Int32)? {
        guard let first = keys.first else { return nil }
        let item = items[0], last = keys.count - 1
        keys.swapAt(0, last); items.swapAt(0, last)
        keys.removeLast(); items.removeLast()
        var i = 0
        while true {
            let l = i * 2 + 1, r = l + 1
            var s = i
            if l < last, keys[l] < keys[s] { s = l }
            if r < last, keys[r] < keys[s] { s = r }
            if s == i { break }
            keys.swapAt(s, i); items.swapAt(s, i)
            i = s
        }
        return (first, item)
    }
}

/// Answers "how long from A to B by e-bike" and caches recent searches.
public final class Router: @unchecked Sendable {
    private let graph: CycleGraph?
    private let lock = NSLock()
    private var cache: [(key: String, field: TravelField)] = []
    public init(graph: CycleGraph? = .bundled) { self.graph = graph }

    public var isReady: Bool { graph != nil }

    public func field(_ p: Point, inbound: Bool = false) -> TravelField? {
        guard let graph, let source = graph.nearest(p) else { return nil }
        // Cache by snapped junction, not a 40 m cell: nearby points can snap to different one-way nodes.
        let key = "\(source),\(inbound)"
        lock.lock()
        if let i = cache.firstIndex(where: { $0.key == key }) {
            let hit = cache.remove(at: i)
            cache.append(hit)
            lock.unlock()
            return hit.field.starting(at: p)
        }
        lock.unlock()
        guard let made = graph.field(p, inbound: inbound) else { return nil }
        lock.lock(); defer { lock.unlock() }
        cache.append((key, made))
        if cache.count > 12 { cache.removeFirst() }
        return made
    }
    public func leg(_ a: Point, _ b: Point) -> Leg { field(a)?.leg(b) ?? .direct(a, b) }
    public func legHome(_ a: Point, home: Point) -> Leg { field(home, inbound: true)?.leg(a) ?? .direct(a, home) }
    public func path(_ a: Point, _ b: Point) -> [Point] {
        let line = field(a)?.path(b) ?? []
        return line.isEmpty ? [a, b] : line
    }
    var nodes: [Point] { graph?.points ?? [] }
}
