import Foundation

public struct Field<T: Hashable & Sendable>: Equatable, Sendable {
    public var value: T
    public var confidence: Double
    public init(_ value: T, _ confidence: Double) { self.value = value; self.confidence = confidence }
}

public struct ReadMerchant: Equatable, Sendable {
    public var name: String
    public var address: String?
    public var confidence: Double
}

/// One frame's understanding of an offer card. Fields stay empty rather than guessed.
public struct OfferReading: Equatable, Sendable {
    public var platform = Field(Platform.unknown, 0)
    public var pay: Field<Double>?
    public var km: Field<Double>?
    public var minutes: Field<Double>?
    public var countdown: Int?
    public var deliverBy: DateComponents?
    public var stops: Field<Int>?
    public var orders: Field<Int>?
    public var pickups: Field<Int>?
    public var drops: Field<Int>?
    public var merchants: [ReadMerchant] = []
    public var items: Int?
    public var units: Int?
    public var shopping = false
    public var redCard = false
    public var addOn = false
    public var dropSuburb: Place?
    /// Where the card starts. Text above this line belongs to the map.
    public var panelTop = 0.0
    public var labels: [TextBox] = []
    public var buttonSeen = false
    public init() {}
    public var usable: Bool { pay != nil && km != nil }
}

/// Turns recognised text plus its position into an offer.
///
/// The card is found first (action button at the bottom, payout as the largest amount above it) and only text
/// inside the card is interpreted. Street and suburb labels on the map can therefore no longer corrupt a reading.
public enum OfferReader {
    static func match(_ pattern: String, _ text: String) -> [[String?]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
    static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func double(_ s: String?) -> Double? { s.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } }

    // MARK: Fields

    /// Reads "A$10.25", "$7,50", "AS10.25" (misread dollar sign) and repairs a lost decimal point ("A$1025").
    public static func money(_ text: String) -> (value: Double, repaired: Bool)? {
        let hits = match(#"(?:(?:AU|A)?\s?\$|\bA[S§])\s?(\d{1,4})(?:\s?[.,]\s?(\d{2}|\d(?!\d)))?(?![\d.,]*\d)"#, text)
        guard let hit = hits.first, let whole = double(hit[1]) else { return nil }
        if let cents = hit[2] { return (whole + (Double(cents) ?? 0) / (cents.count == 2 ? 100 : 10), false) }
        return whole >= 300 ? (whole / 100, true) : (whole, false)
    }

    static func minutes(_ text: String) -> [Double] {
        var out: [Double] = [], rest = text
        for hit in match(#"(?<![\d.:])(\d{1,2})\s*h(?:ou)?rs?\.?\s*(?:and\s*)?(\d{1,2})\s*m(?:in(?:ute)?s?)?\b|(?<![\d.:])(\d{1,2})\s*h\s*(\d{1,2})\s*m(?:in)?s?\b"#, text) {
            if let h = double(hit[1] ?? hit[3]), let m = double(hit[2] ?? hit[4]), m < 60 { out.append(h * 60 + m) }
            if let whole = hit[0] { rest = rest.replacingOccurrences(of: whole, with: " ") }
        }
        for hit in match(#"(?<![\d.:])(\d{1,2})\s*(?:hours?|hrs?|h)\b"#, rest) {
            if let h = double(hit[1]) { out.append(h * 60) }
            if let whole = hit[0] { rest = rest.replacingOccurrences(of: whole, with: " ") }
        }
        // A range such as "10-20 min" is planned at its slower end.
        for hit in match(#"(?:(\d{1,3})\s*[-–—]\s*)?(?<![\d.:])(\d{1,3})\s*min(?:ute)?s?\b"#, rest) { if let m = double(hit[2]) { out.append(m) } }
        return out.filter { (1...300).contains($0) }
    }

    static func distances(_ text: String) -> [Double] {
        match(#"(?<![\d.])(\d{1,3}(?:\s?[.,]\s?\d{1,2})?)\s*km\b"#, text).compactMap { double($0[1]?.replacingOccurrences(of: " ", with: "")) }
            + match(#"(?<![\d.,])(\d{2,3})\s*(?:m|metres|meters)\b(?!\s*in)"#, text).compactMap { double($0[1]).map { $0 / 1000 } }
    }
    static func count(_ noun: String, _ text: String) -> [Int] {
        match(#"(?<![\d.$:])(\d{1,3})\s*(?:"# + noun + #")\b"#, text).compactMap { $0[1].flatMap(Int.init) }
    }

    // MARK: Vocabulary

    static let action = #"^\W*(?:(?:slide|tap|swipe) to )?(accept|match)(?:\s+(?:offer|order|request|delivery|trip))?\W*(?:\(?\s*(?:0?0:)?(\d{1,2})\s*(?:s|sec)?\s*\)?)?\W*$"#
    static let street = #"\b(?:street|st|road|rd|avenue|ave|av|lane|drive|dr|parade|pde|place|pl|crescent|cres|highway|hwy|close|cl|way|boulevard|blvd|circuit|cct|arcade|mall|plaza|square|sq)\b\.?"#
    static let chrome = #"\b(?:accept|decline|match|exclusive|trip radar|guaranteed|incl|tips?|est\.?|earnings|total|deliver(?:y|ies)? by|deliver by|orders?|stops?|items?|units?|red card|shop (?:&|and|for)|pick.?ups?|drop.?offs?|customers?|completed trip|add a delivery|add to route|min|mins|km|hr|dash|pause|offer|new|navigate|exit|peak pay|includes|estimated|requires?|pay with|alcohol|large order|catering|bag|id check|heavy|cash|on delivery)\b"#
    static let foodWords = #"\b(?:pizza|burgers?|sushi|thai|cafe|café|bakery|grill|chicken|noodles?|ramen|kitchen|kebabs?|chinese|indian|korean|vietnamese|japanese|mexican|spices?|tandoori|dumplings?|bbq|charcoal|pho|poke|gelato|bistro|diner|eatery|restaurant|woolworths|coles|aldi|kfc|mcdonald'?s|subway|hungry jack'?s|guzman|oporto|domino'?s|nando'?s|boost|chatime|gong cha|liquorland|dan murphy'?s|bws)\b"#

    static func isAddress(_ s: String) -> Bool {
        has(#"^(?:shop|unit|level|lvl|suite|g|t)?\s*[\dg]+[a-z]?(?:\s*[/\-–&,]\s*\d+[a-z]?)*,?\s+[a-z].*"# + street, s)
            || has(street + #"\s*(?:&|and|,)"#, s) || has(#"\b(?:nsw|australia)\b|,\s*\d{4}$|\b2\d{3}$"#, s)
    }
    static func isSuburb(_ s: String, _ gazetteer: Gazetteer) -> Bool {
        let t = Names.tokens(s).joined(separator: " ")
        return gazetteer.suburbs.contains { $0.name.lowercased() == t }
    }

    /// Duplicate OCR of one control stays one button. Two distinct Accept/Match controls are a list.
    static func sameAction(_ a: TextBox, _ b: TextBox) -> Bool {
        abs(a.box.midY - b.box.midY) <= 0.03 && abs(a.box.midX - b.box.midX) <= 0.18
    }
    static func actionClusters(_ buttons: [TextBox]) -> Int {
        var groups: [[TextBox]] = []
        for button in buttons {
            if let i = groups.firstIndex(where: { group in group.contains { sameAction($0, button) } }) {
                groups[i].append(button)
            } else {
                groups.append([button])
            }
        }
        return groups.count
    }

    /// Screens that can show pay, distance and even an Accept control without being an offer.
    static func nonOfferScreen(_ text: String) -> Bool {
        if has(#"acceptance rate|this dash|this week|daily goal|\btoday\b|looking for offers|dash now|confirm pick.?up|arrived at (?:store|restaurant)|rate (?:this|the)|terms and conditions|delivery complete|trip complete|nice work|you(?:'|’)ve earned|\bchallenge\b|scan to ride"#, text) {
            return true
        }
        return has(#"\bearnings\b"#, text) && !has(#"est\.?\s*earnings"#, text)
    }

    /// Pay and distance alone also appear on earnings and promo screens. A real card has more than that.
    static func corroborated(_ reading: OfferReading, text: String, decline: Bool, matched: Bool) -> Bool {
        reading.minutes != nil || reading.stops != nil || !reading.merchants.isEmpty || decline
            || reading.shopping || reading.redCard
            || reading.orders != nil || reading.pickups != nil || reading.drops != nil
            || reading.items != nil || reading.units != nil || matched
            || has(#"exclusive|trip radar|est\.?\s*earnings|guaranteed|deliver by|shop\s*(?:&|and)|delivery\s*\(\d\)"#, text)
    }

    // MARK: Reading

    public static func read(_ boxes: [TextBox], cue: SceneCue? = nil, expecting: Platform? = nil, gazetteer: Gazetteer = .bundled) -> OfferReading? {
        let clean = boxes.filter { $0.confidence >= 0.25 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let buttons = clean.filter { has(action, $0.text) }.sorted { $0.box.midY > $1.box.midY }
        let decline = clean.contains { has(#"^\W*(?:decline|no thanks)\W*$"#, $0.text) }
        let button = buttons.first?.box ?? cue?.button?.box
        // Accept wording, or a coloured action button with a Decline option. Nothing else is an offer.
        guard let button, !buttons.isEmpty || (cue?.button != nil && decline) else { return nil }
        // List views show several offers. Mixing their numbers would be worse than reading none.
        guard buttons.isEmpty || actionClusters(buttons) == 1 else { return nil }
        let screen = clean.map(\.text).joined(separator: "\n")
        guard !nonOfferScreen(screen) else { return nil }

        let above = clean.filter { $0.box.midY < button.midY - 0.005 }
        let amounts = above.compactMap { b -> (TextBox, Double, Bool)? in
            guard let m = money(b.text), !has(#"peak|bonus|today|this dash|so far|goal|per hour|/\s?h"#, b.text) else { return nil }
            return (b, m.value, m.repaired)
        }
        // A guaranteed figure can sit above the trip pay. Use it only when it is the only amount.
        let tripAmounts = amounts.filter { !has(#"guaranteed"#, $0.0.text) }
        let priced = tripAmounts.isEmpty ? amounts : tripAmounts
        guard let tallest = priced.map(\.0.box.h).max() else { return nil }
        let leaders = priced.filter { $0.0.box.h >= tallest * 0.82 }
        guard Set(leaders.map(\.1)).count == 1, let payout = leaders.max(by: { $0.0.confidence < $1.0.confidence }) else { return nil }

        var out = OfferReading()
        out.buttonSeen = true
        out.addOn = has(#"^\s*\+"#, payout.0.text) || above.contains { has(#"add a delivery|add to route|added to your|additional (?:order|delivery)|add.?on"#, $0.text) }
        if (2...250).contains(payout.1) { out.pay = Field(payout.1, payout.0.confidence * (payout.2 ? 0.55 : 1)) }

        out.panelTop = max(0, payout.0.box.y - 0.075)
        // On some layouts the summary row sits above the payout.
        let summary = above.filter { has(#"\d\s*(?:stops?|km)\b"#, $0.text) && $0.box.y < payout.0.box.y && $0.box.y > payout.0.box.y - 0.16 }
        if let first = summary.map(\.box.y).min() { out.panelTop = max(0, min(out.panelTop, first - 0.03)) }
        out.labels = clean.filter { $0.box.midY < out.panelTop }

        let lines = Line.rows(clean.filter { $0.box.midY >= out.panelTop && $0.box.midY < button.midY - 0.005 })
        let text = lines.map(\.text).joined(separator: "\n")

        func agreed(_ find: (String) -> [Double], _ ok: (Double) -> Bool) -> Field<Double>? {
            let hits = lines.flatMap { l in find(l.text).filter(ok).map { ($0, l.confidence) } }
            guard Set(hits.map(\.0)).count == 1, let best = hits.max(by: { $0.1 < $1.1 }) else { return nil }
            return Field(best.0, best.1)
        }
        func agreedCount(_ noun: String, _ range: ClosedRange<Int>) -> Field<Int>? {
            let hits = lines.flatMap { l in count(noun, l.text).filter(range.contains).map { ($0, l.confidence) } }
            guard Set(hits.map(\.0)).count == 1, let best = hits.max(by: { $0.1 < $1.1 }) else { return nil }
            return Field(best.0, best.1)
        }
        out.km = agreed(distances) { $0 >= 0.1 && $0 <= 60 }
        out.minutes = agreed(minutes) { $0 >= 2 }
        out.stops = agreedCount("stops?", 2...12)
        out.orders = agreedCount("orders?", 1...9)
        if out.orders == nil, let n = match(#"\bdeliver(?:y|ies)\s*\((\d)\)"#, text).first?[1].flatMap(Int.init) { out.orders = Field(n, 0.9) }
        out.drops = agreedCount(#"(?:customers?\s*)?drop.?offs?|deliveries|customers|drops?"#, 1...9)
        out.pickups = agreedCount(#"pick.?ups?|restaurants?|stores?"#, 1...6)
        out.items = agreedCount("items?", 1...400)?.value
        out.units = agreedCount("units?", 1...600)?.value
        out.shopping = has(#"shop\s*(?:&|and|\+|for)\s*(?:deliver|items|pay)|shopping (?:order|offer)|\bshop\b.{0,14}\bdeliver"#, text)
        out.redCard = has(#"\bred ?card\b"#, text)
        if let hit = match(#"(?:deliver|drop.?off|complete)\s*by\s*(\d{1,2})[:.](\d{2})\s*([ap])\.?m"#, text).first,
           let h = hit[1].flatMap(Int.init), let m = hit[2].flatMap(Int.init), h <= 12, m < 60 {
            out.deliverBy = DateComponents(hour: h % 12 + (hit[3]?.lowercased() == "p" ? 12 : 0), minute: m)
        }

        // A misread decimal point ("42 km" in 18 min) is caught by the speed it implies.
        if !out.addOn, let k = out.km, let m = out.minutes, k.value / (m.value / 60) > 50 {
            out.km = k.value >= 10 && k.value / 10 / (m.value / 60) < 50 ? Field(k.value / 10, k.confidence * 0.5) : nil
        }

        out.countdown = buttons.first.flatMap { match(action, $0.text).first?[2].flatMap(Int.init) }
            ?? clean.first { b in
                abs(b.box.midY - button.midY) < max(0.035, button.h) && has(#"^\W*(?:0?0:)?\d{1,2}\s*s?\W*$"#, b.text)
            }.flatMap { match(#"(\d{1,2})\s*s?\W*$"#, $0.text).first?[1].flatMap(Int.init) }

        let named = merchants(lines, after: payout.0.box, gazetteer: gazetteer)
        out.merchants = named.found
        if out.drops == nil, named.customers > 0 { out.drops = Field(named.customers, 0.55) }
        out.dropSuburb = named.drop.flatMap { gazetteer.suburb(in: $0) }
        out.platform = platform(clean, card: text, cue: cue, reading: out, decline: decline, expecting: expecting)
        let matched = buttons.contains { has(#"^\W*match\b"#, $0.text) }
        if out.usable, !corroborated(out, text: text, decline: decline, matched: matched) { return nil }
        return out
    }

    /// Restaurants usually appear as a name above an address with no "Pickup" label.
    static func merchants(_ lines: [Line], after payout: Box, gazetteer: Gazetteer) -> (found: [ReadMerchant], customers: Int, drop: String?) {
        var found: [ReadMerchant] = [], customers = 0, drop: String?
        var inDrop = false, labelled = false
        let body = lines.filter { $0.box.midY > payout.y - 0.1 }
        for (i, line) in body.enumerated() {
            var text = line.text.trimmingCharacters(in: CharacterSet(charactersIn: " •·-–—|>›:,"))
            if has(#"^(?:customers?\b|(?:customer )?drop.?offs?\b|deliver to\b|destination\b)"#, text) {
                if count(#"(?:customers?\s*)?drop.?offs?|customers"#, text).isEmpty { customers += 1 }
                inDrop = true; labelled = false
                let tail = text.replacingOccurrences(of: #"(?i)^(?:customers?|drop.?offs?|deliver to|destination|\W)+"#, with: "", options: .regularExpression)
                if tail.count > 2 { drop = tail }
                continue
            }
            // A long name wraps: "Seven Spices Modern Indian" / "Restaurant".
            if let last = found.last, last.address == nil, i > 0, body[i - 1].text.contains(last.name), money(text) == nil, !isAddress(text),
               !isSuburb(text, gazetteer), abs(body[i - 1].box.h - line.box.h) < 0.35 * line.box.h, line.box.y - body[i - 1].box.maxY < line.box.h,
               text.split(separator: " ").count <= 2, has(#"^(?:restaurant|cafe|café|kitchen|bar|grill|eatery|bistro|express|house|takeaway|bakery|(?:&|and) .+)$"#, text) {
                found[found.count - 1].name += " " + text
                continue
            }
            if let label = text.range(of: #"(?i)^(?:pick.?up(?:\s*\d+)?(?:\s+(?:at|from))?|restaurant|merchant|store)\s*(?:\d+\s*)?(?::|·|•|-|–|$|\s{1,2}(?=[A-Z]))\s*"#, options: .regularExpression) {
                inDrop = false; labelled = true
                text = String(text[label.upperBound...]).trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
            }
            if inDrop { if drop == nil || !isAddress(drop!) { drop = [drop, text].compactMap { $0 }.joined(separator: " ") }; continue }
            let wasLabelled = labelled
            labelled = false
            text = text.replacingOccurrences(of: #"\s*\(\s*\d+\s*(?:orders?|items?)?\s*\)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            let next = i + 1 < body.count ? body[i + 1].text : nil
            let branch = text.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
            guard (3...60).contains(text.count), text.filter(\.isLetter).count >= 3, money(text) == nil,
                  !isAddress(text) || gazetteer.knows(branch), !isSuburb(text, gazetteer), !has(chrome, text) || gazetteer.knows(text) else { continue }
            var score = 0.0
            if wasLabelled { score += 2 }
            if let next, isAddress(next) || isSuburb(next, gazetteer) { score += 2 }
            if gazetteer.knows(branch) { score += 2 }
            if has(foodWords, text) { score += 1.5 }
            guard score >= 1.5 else { continue }
            let address = next.flatMap { isAddress($0) || isSuburb($0, gazetteer) ? $0 : nil }
            if !found.contains(where: { Names.similarity($0.name, text) > 0.9 }) {
                found.append(ReadMerchant(name: text, address: address, confidence: min(1, line.confidence * (0.6 + score * 0.12))))
            }
            if found.count == 5 { break }
        }
        for i in found.indices where found[i].address == nil {
            guard let tail = found[i].name.split(separator: " ").last, let row = body.lastIndex(where: { $0.text.hasSuffix(tail) && found[i].name.contains($0.text) }),
                  row + 1 < body.count, isAddress(body[row + 1].text) else { continue }
            found[i].address = body[row + 1].text
        }
        return (found, customers, drop)
    }

    /// Weighs every clue. The DoorDash card often never says DoorDash.
    static func platform(_ boxes: [TextBox], card: String, cue: SceneCue?, reading r: OfferReading, decline: Bool, expecting: Platform?) -> Field<Platform> {
        let all = boxes.map(\.text).joined(separator: "\n")
        var door = 0.0, uber = 0.0
        if has(#"door ?dash|\bdasher\b"#, all) { door += 3 }
        if has(#"\buber\b|ubereats|trip radar"#, all) { uber += 3 }
        if has(#"completed trip|\bexclusive\b|add a delivery"#, card) { uber += 2.5 }
        if has(#"\d\s*min\.?\s*\(\+?\s*[\d.,]+\s*km\)"#, card) { uber += 2 }
        if boxes.contains(where: { has(#"^\W*match\b"#, $0.text) }) { uber += 2 }
        if r.stops != nil { door += 1.5 }
        if r.redCard { door += 2 }
        if r.shopping { door += 0.7 }
        if has(#"guaranteed"#, card) { door += 1.5 }
        if has(#"deliver by"#, card) { door += 0.7 }
        if decline { door += 1 }
        if has(#"\bA\$|\bAS\d"#, card) { door += 0.4 }
        switch cue?.button?.tint {
        case .orangeRed: door += 2
        case .green: uber += 2
        default: break
        }
        // The app whose notification just arrived is probably the one on screen.
        if expecting == .doorDash { door += 1 } else if expecting == .uber { uber += 1 }
        let gap = abs(door - uber), top = max(door, uber)
        guard top >= 1.5, gap >= 1 else { return Field(.unknown, 0.3) }
        return Field(door > uber ? .doorDash : .uber, min(0.99, 1 / (1 + exp(-gap))))
    }
}
