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
    /// Final pay for this delivery, only when a completion or earnings screen printed one amount clearly.
    public var amount: Double?
    /// Merchant names read off a pickup screen. Empty when none were reliable.
    public var merchants: [String]
    /// Pickup street or suburb when the same screen printed one.
    public var place: String?
    /// Clock (and date, if printed) from a completion or earnings screen. Nil when the screen showed no time.
    public var completedAt: DateComponents?
    public init(stage: Stage, confidence: Double, amount: Double? = nil, merchants: [String] = [], place: String? = nil, completedAt: DateComponents? = nil) {
        self.stage = stage; self.confidence = confidence; self.amount = amount
        self.merchants = merchants; self.place = place; self.completedAt = completedAt
    }

    /// Phrases come from DoorDash and Uber driver help pages and guides. They have not all been confirmed on an
    /// Australian device, so a stage only moves a delivery when other evidence agrees. See Lifecycle.swift.
    static let phrases: [(Stage, Double, String)] = [
        (.completed, 0.95, #"delivery complete[d!]?\b|deliveries complete|trip complete|nice (?:work|job)|you(?:'|’)?ve earned|you earned a total|offer complete|for completing this delivery"#),
        (.atDropoff, 0.85, #"complete delivery|take (?:a )?photo|leave (?:it )?at (?:the )?door|hand (?:it |order )?to (?:the )?(?:customer|recipient)|enter pin|confirm delivery was completed"#),
        (.toDropoff, 0.8, #"heading to customer|deliver to\b|drop.?off by|start drop.?off|arrived at (?:customer|drop)|driving to drop"#),
        (.atPickup, 0.85, #"confirm pick.?up|start pick.?up|verify (?:items|order)|order(?:s)? (?:is|are) (?:almost )?ready|waiting for (?:the )?order|what(?:'|’)?s taking so long|start shopping|receipt photo|scan qr code|manually enter (?:the )?order number|slide after pick.?up|slide upon arrival|confirm you have (?:the )?order"#),
        (.toPickup, 0.85, #"arrived at (?:store|restaurant|pick)|heading to (?:store|restaurant|pick)|pick.?up by|driving to pick|start delivery|head to (?:the )?(?:store|restaurant)"#),
        (.waiting, 0.9, #"looking for (?:offers|orders|trips)|finding (?:offers|orders|trips)|you(?:'|’)?re online|stay (?:here|put)|waiting for (?:offers|orders)|zone is (?:very )?(?:busy|quiet)"#),
    ]

    /// Account, history and promo screens that print money or "complete" without finishing this trip.
    static let lookalike = #"earnings history|weekly summary|this week|earnings goal|weekly earnings|acceptance rate|\bchallenges?\b|complete \d+ deliver|dasher rewards|earnings statements|dash history|lifetime deliveries|today(?:'|’)?s earnings|set a weekly"#
    static let dashTotal = #"\bthis dash\b"#
    /// A finished delivery, as opposed to a dash or week total.
    static let thisDelivery = #"delivery complete[d!]?\b|this delivery|completing this delivery|you earned a total"#

    public static func read(_ boxes: [TextBox], gazetteer: Gazetteer = .bundled) -> StageReading? {
        let clean = boxes.filter { $0.confidence > 0.4 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        // A readable offer card is never a pickup, completion or earnings screen, even if a later phrase matches.
        if OfferReader.read(clean)?.usable == true { return nil }
        if looksLikeOffer(clean) { return nil }
        let text = clean.map(\.text).joined(separator: "\n").lowercased()
        let deliveryPay = text.range(of: thisDelivery, options: .regularExpression) != nil
        if text.range(of: lookalike, options: .regularExpression) != nil && !deliveryPay { return nil }
        // A dash total can say "You've earned" without finishing the delivery in front of the rider.
        if text.range(of: dashTotal, options: .regularExpression) != nil && !deliveryPay
            && text.range(of: #"you(?:'|’)?ve earned|you earned a total"#, options: .regularExpression) != nil { return nil }
        guard let hit = phrases.first(where: { text.range(of: $0.2, options: .regularExpression) != nil }) else { return nil }
        var amount: Double?
        var completedAt: DateComponents?
        var merchants: [String] = []
        var place: String?
        if hit.0 == .completed {
            amount = tripAmount(clean)
            completedAt = completionTime(clean)
        }
        if hit.0 == .toPickup || hit.0 == .atPickup {
            let found = pickupPlace(clean, gazetteer: gazetteer)
            merchants = found.merchants
            place = found.place
        }
        return StageReading(stage: hit.0, confidence: hit.1, amount: amount, merchants: merchants, place: place, completedAt: completedAt)
    }

    /// Accept, a payout and trip figures together are an offer card, even when OfferReader could not finish the read.
    static func looksLikeOffer(_ boxes: [TextBox]) -> Bool {
        let texts = boxes.map(\.text)
        let action = texts.contains { OfferReader.has(OfferReader.action, $0) }
        let pay = texts.contains { OfferReader.money($0) != nil }
        let trip = texts.contains { OfferReader.has(#"\d\s*(?:stops?|km|min)\b"#, $0) }
        return action && pay && trip
    }

    /// One clearly printed trip total. Several disagreeing amounts, a repaired decimal, or a week/day total stay empty.
    static func tripAmount(_ boxes: [TextBox]) -> Double? {
        let lines = Line.rows(boxes)
        var preferred: [(Double, Double)] = [], tallest: [(Double, Double)] = []
        for line in lines {
            guard let money = OfferReader.money(line.text), !money.repaired else { continue }
            if OfferReader.has(#"this week|today|goal|per hour|/\s?h|this dash|weekly|acceptance"#, line.text) { continue }
            tallest.append((money.value, line.box.h))
            if OfferReader.has(#"you(?:'|’)?ve earned|you earned|this delivery|total|doordash pay|delivery complete"#, line.text) {
                preferred.append((money.value, line.confidence))
            }
        }
        let pool = preferred.isEmpty ? tallest : preferred
        guard !pool.isEmpty else { return nil }
        if preferred.isEmpty {
            let maxH = pool.map(\.1).max()!
            let leaders = pool.filter { $0.1 >= maxH * 0.82 }
            guard Set(leaders.map(\.0)).count == 1 else { return nil }
            return leaders[0].0
        }
        guard Set(pool.map(\.0)).count == 1 else { return nil }
        return pool[0].0
    }

    /// Only a labelled completion time, or a date printed with a clock. A status-bar time is ignored.
    static func completionTime(_ boxes: [TextBox]) -> DateComponents? {
        let text = boxes.map(\.text).joined(separator: "\n")
        let labelled = OfferReader.match(#"(?:completed|delivered|finished)(?:\s+at)?\s+(\d{1,2})[:.](\d{2})\s*([ap])\.?m\.?"#, text).first
            ?? OfferReader.match(#"(?:completed|delivered|finished)(?:\s+at)?\s+(\d{1,2})[:.](\d{2})\b(?!\s*[ap]\.?m)"#, text).first
        guard let hit = labelled, let hour = hit[1].flatMap(Int.init), let minute = hit[2].flatMap(Int.init), minute < 60 else { return nil }
        var parts = DateComponents()
        if let meridiem = hit[3]?.lowercased() {
            guard (1...12).contains(hour) else { return nil }
            parts.hour = hour % 12 + (meridiem == "p" ? 12 : 0)
        } else {
            guard (0...23).contains(hour) else { return nil }
            parts.hour = hour
        }
        parts.minute = minute
        if let date = dateParts(text) { parts.day = date.day; parts.month = date.month; parts.year = date.year }
        return parts
    }

    static func dateParts(_ text: String) -> DateComponents? {
        let months = ["january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4,
                      "may": 5, "june": 6, "jun": 6, "july": 7, "jul": 7, "august": 8, "aug": 8,
                      "september": 9, "sep": 9, "sept": 9, "october": 10, "oct": 10, "november": 11, "nov": 11, "december": 12, "dec": 12]
        if let hit = OfferReader.match(#"\b(\d{1,2})\s+(january|jan|february|feb|march|mar|april|apr|may|june|jun|july|jul|august|aug|september|sept|sep|october|oct|november|nov|december|dec)\.?,?\s+(\d{4})\b"#, text).first,
           let day = hit[1].flatMap(Int.init), let month = hit[2].flatMap({ months[$0.lowercased()] }), let year = hit[3].flatMap(Int.init),
           (1...31).contains(day) {
            return DateComponents(year: year, month: month, day: day)
        }
        if let hit = OfferReader.match(#"\b(january|jan|february|feb|march|mar|april|apr|may|june|jun|july|jul|august|aug|september|sept|sep|october|oct|november|nov|december|dec)\.?\s+(\d{1,2}),?\s+(\d{4})\b"#, text).first,
           let month = hit[1].flatMap({ months[$0.lowercased()] }), let day = hit[2].flatMap(Int.init), let year = hit[3].flatMap(Int.init),
           (1...31).contains(day) {
            return DateComponents(year: year, month: month, day: day)
        }
        return nil
    }

    /// Names and a street from a pickup screen. Customer lines and chrome stay out.
    static func pickupPlace(_ boxes: [TextBox], gazetteer: Gazetteer) -> (merchants: [String], place: String?) {
        let lines = Line.rows(boxes)
        var found: [String] = [], place: String?
        let skip = #"confirm pick.?up|start pick.?up|pick.?up by|scan qr|order number|verify |waiting for|looking for|directions|navigate|slide |arrived at|heading to|start shopping|receipt photo|complete delivery|delivery complete|nice work|help\b|call\b|text\b"#
        for (i, line) in lines.enumerated() {
            var text = line.text.trimmingCharacters(in: CharacterSet(charactersIn: " •·-–—|>›:,"))
            if OfferReader.has(skip, text) { continue }
            if OfferReader.has(#"^(?:order|delivery) for\b"#, text) { continue }
            // A long name wraps: "Seven Spices Modern Indian" / "Restaurant".
            if let last = found.last, text.split(separator: " ").count <= 2,
               OfferReader.has(#"^(?:restaurant|cafe|café|kitchen|bar|grill|eatery|bistro|express|house|takeaway|bakery)$"#, text) {
                found[found.count - 1] = last + " " + text
                continue
            }
            var labelled = false
            if let label = text.range(of: #"(?i)^(?:pick.?up(?:\s*\d+)?(?:\s+(?:at|from))?|restaurant|merchant|store)\s*(?:\d+\s*)?(?::|·|•|-|–|$|\s{1,2}(?=[A-Z]))\s*"#, options: .regularExpression) {
                labelled = true
                text = String(text[label.upperBound...]).trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
            }
            if OfferReader.isAddress(text) {
                if place == nil { place = text }
                continue
            }
            let next = i + 1 < lines.count ? lines[i + 1].text : nil
            let branch = text.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
            guard (3...60).contains(text.count), text.filter(\.isLetter).count >= 3, OfferReader.money(text) == nil,
                  !OfferReader.isSuburb(text, gazetteer), !OfferReader.has(OfferReader.chrome, text) || gazetteer.knows(text) else { continue }
            var score = 0.0
            if labelled { score += 2 }
            if let next, OfferReader.isAddress(next) || OfferReader.isSuburb(next, gazetteer) { score += 2 }
            if gazetteer.knows(branch) { score += 2 }
            if OfferReader.has(OfferReader.foodWords, text) { score += 1.5 }
            guard score >= 1.5 else { continue }
            if !found.contains(where: { Names.similarity($0, text) > 0.9 }) { found.append(text) }
            if place == nil, let next, OfferReader.isAddress(next) || OfferReader.isSuburb(next, gazetteer) { place = next }
            if found.count == 5 { break }
        }
        return (found, place)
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
