import Foundation

/// A rectangle in screen fractions, origin top left.
public struct Box: Codable, Equatable, Sendable {
    public var x, y, w, h: Double
    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px <= maxX && py >= y && py <= maxY }
}

public struct TextBox: Equatable, Sendable {
    public var text: String
    public var confidence: Double
    public var box: Box
    public init(_ text: String, _ confidence: Double = 1, box: Box) { self.text = text; self.confidence = confidence; self.box = box }
}

/// Text on one visual row, joined left to right. "2 stops", "4.2 km" and "18 min" often arrive as separate boxes.
struct Line {
    var text: String
    var confidence: Double
    var box: Box
    static func rows(_ boxes: [TextBox]) -> [Line] {
        var groups: [[TextBox]] = []
        for b in boxes.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let i = groups.lastIndex(where: { g in
                let last = g[g.count - 1].box
                return abs(last.midY - b.box.midY) < 0.5 * min(last.h, b.box.h) && max(last.h, b.box.h) < 1.9 * min(last.h, b.box.h)
            }) { groups[i].append(b) } else { groups.append([b]) }
        }
        return groups.map { group in
            let g = group.sorted { $0.box.x < $1.box.x }
            let x = g.map(\.box.x).min()!, y = g.map(\.box.y).min()!
            return Line(text: g.map(\.text).joined(separator: "  "), confidence: g.map(\.confidence).min()!,
                        box: Box(x, y, g.map(\.box.maxX).max()! - x, g.map(\.box.maxY).max()! - y))
        }
    }
}

public enum Stage: String, Codable, Sendable, CaseIterable {
    case waiting, toPickup, atPickup, toDropoff, atDropoff, completed
}

/// What the driver app is showing when it is not an offer.
public struct StageReading: Equatable, Sendable {
    public var stage: Stage
    public var confidence: Double
    public var amount: Double?
    public init(stage: Stage, confidence: Double, amount: Double? = nil) { self.stage = stage; self.confidence = confidence; self.amount = amount }

    /// Phrases come from DoorDash and Uber driver help pages and guides. They have not all been confirmed on an
    /// Australian device, so a stage only moves a delivery when other evidence agrees. See Lifecycle.swift.
    static let phrases: [(Stage, Double, String)] = [
        (.completed, 0.95, #"delivery complete[d!]?\b|deliveries complete|trip complete|nice (?:work|job)|you(?:'|’)?ve earned|offer complete"#),
        (.atDropoff, 0.85, #"complete delivery|take (?:a )?photo|leave (?:it )?at (?:the )?door|hand (?:it )?to (?:the )?customer|enter pin"#),
        (.toDropoff, 0.8, #"heading to customer|deliver to\b|drop.?off by|start drop.?off|arrived at (?:customer|drop)|driving to drop"#),
        (.atPickup, 0.85, #"confirm pick.?up|start pick.?up|verify (?:items|order)|order(?:s)? (?:is|are) (?:almost )?ready|waiting for (?:the )?order|what(?:'|’)?s taking so long|start shopping|receipt photo"#),
        (.toPickup, 0.85, #"arrived at (?:store|restaurant|pick)|heading to (?:store|restaurant|pick)|pick.?up by|driving to pick|start delivery|head to (?:the )?(?:store|restaurant)"#),
        (.waiting, 0.9, #"looking for (?:offers|orders|trips)|finding (?:offers|orders|trips)|you(?:'|’)?re online|stay (?:here|put)|waiting for (?:offers|orders)|zone is (?:very )?(?:busy|quiet)"#),
    ]

    public static func read(_ boxes: [TextBox]) -> StageReading? {
        let text = boxes.filter { $0.confidence > 0.4 }.map(\.text).joined(separator: "\n").lowercased()
        guard let hit = phrases.first(where: { text.range(of: $0.2, options: .regularExpression) != nil }) else { return nil }
        var amount: Double?
        if hit.0 == .completed {
            let money = boxes.compactMap { b in OfferReader.money(b.text).map { ($0.value, b.box.h) } }
            amount = money.max { $0.1 < $1.1 }?.0
        }
        return StageReading(stage: hit.0, confidence: hit.1, amount: amount)
    }
}

/// Demand wording the platform itself displayed. Kept separate from anything DashIQ predicts.
public struct PlatformSignal: Codable, Equatable, Sendable {
    public enum Level: String, Codable, Sendable { case quiet = "Quiet", busy = "Busy", veryBusy = "Very busy" }
    public var place: Place
    public var level: Level
    public var extra: Double?
    public var at: Date
    public init(place: Place, level: Level, extra: Double?, at: Date) { self.place = place; self.level = level; self.extra = extra; self.at = at }

    public static func read(_ boxes: [TextBox], at now: Date, gazetteer: Gazetteer = .bundled) -> [PlatformSignal] {
        let labels = boxes.compactMap { b in gazetteer.suburb(in: b.text).map { ($0, b.box) } }
        guard !labels.isEmpty else { return [] }
        return boxes.compactMap { b in
            let t = b.text.lowercased().trimmingCharacters(in: .whitespaces)
            let level: Level
            if t.range(of: #"^very busy\b"#, options: .regularExpression) != nil { level = .veryBusy }
            else if t.range(of: #"^busy\b"#, options: .regularExpression) != nil { level = .busy }
            else if t.range(of: #"^(?:not busy|quiet)\b"#, options: .regularExpression) != nil { level = .quiet }
            else { return nil }
            func gap(_ box: Box) -> Double { hypot(box.midX - b.box.midX, (box.midY - b.box.midY) * 2) }
            guard let near = labels.min(by: { gap($0.1) < gap($1.1) }), gap(near.1) < 0.22 else { return nil }
            let extra = boxes.first { gap($0.box) < 0.2 && $0.text.contains("+") }.flatMap { OfferReader.money($0.text)?.value }
            return PlatformSignal(place: near.0, level: level, extra: extra, at: now)
        }
    }
}
