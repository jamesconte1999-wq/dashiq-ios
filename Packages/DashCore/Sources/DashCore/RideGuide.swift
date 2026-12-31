import Foundation

/// Only graph edges are navigable. The two straight connectors in TravelField.path
/// represent GPS and destination offsets, not surveyed streets.
public struct RideGuide: Sendable {
    public let path: [Point]
    public let leg: Leg
    public let endGap: Double
    public init?(raw: [Point], leg: Leg) {
        guard leg.source == .routed, raw.count >= 4 else { return nil }
        let street = Array(raw.dropFirst().dropLast())
        guard let start = street.first, let end = street.last,
              start.km(to: raw[0]) <= 0.16, end.km(to: raw[raw.count-1]) <= 0.16,
              street.dropFirst().contains(where: { start.km(to: $0) > 0.001 }), leg.metres > 0 else { return nil }
        path = street
        self.leg = leg
        endGap = end.km(to: raw[raw.count-1]) * 1000
    }

    public struct Progress: Sendable {
        public var line: [Point]
        public var gap: Double
        public var remaining: Double
        public var bend: Point?
        public var direction: String?
        public var ahead: Double
    }

    public func progress(_ here: Point) -> Progress {
        var best = Double.infinity, next = 1, foot = path[0]
        for i in 1..<path.count {
            let a = path[i-1], d = a.offset(to: path[i]), u = a.offset(to: here)
            let squared = d.east*d.east + d.north*d.north
            guard squared > 0 else { continue }
            let t = min(1, max(0, (u.east*d.east + u.north*d.north) / squared))
            let gap = hypot(u.east-t*d.east, u.north-t*d.north)
            if gap < best {
                best = gap; next = i
                foot = a.moved(east: t*d.east, north: t*d.north)
            }
        }
        let line = [foot] + Array(path[next...])
        var result = Progress(line: line, gap: best, remaining: endGap + best, ahead: 0)
        var distance = 0.0
        for i in 1..<line.count {
            distance += line[i-1].km(to: line[i]) * 1000
            guard result.bend == nil, distance > 8, i+1 < line.count else { continue }
            var left = i-1, right = i+1
            while left > 0 && line[left].km(to: line[i]) < 0.018 { left -= 1 }
            while right+1 < line.count && line[right].km(to: line[i]) < 0.018 { right += 1 }
            guard line[i].km(to: line[right]) > 0.008 else { continue }
            let angle = line[i].bearing(to: line[right]) - line[left].bearing(to: line[i])
            let delta = (angle + 540).truncatingRemainder(dividingBy: 360) - 180
            if abs(delta) >= 45 && abs(delta) <= 145 {
                result.bend = line[i]; result.direction = delta > 0 ? "right" : "left"; result.ahead = distance
            }
        }
        result.remaining += distance
        return result
    }
}
