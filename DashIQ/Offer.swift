import Foundation

struct Offer: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var pay: Double
    var km: Double
    var minutes: Double
    var accepted = false
    var completed = false

    var venue: String?
    var area: String?
    var vehicle: String?
    var cost: Double?
    var actual: Double?
    var wait: Double?
    var finished: Date?
    var count: Int?
    var source: String?
    var platform: Platform?
    var orderCount: Int?
    var pickupCount: Int?
    var offeredPay: Double?
    var timeEstimated: Bool?
    var seenAt:Date?
    var acceptedArea:String?
    var deliveredArea:String?
    var observed:Date { seenAt ?? date }
    var service: Platform { platform ?? .doorDash }
    var earned: Date { finished ?? date }
    var net: Double { pay - (cost ?? 0) }
    var drops: Int { count ?? 1 }
    var perKM: Double { km > 0 ? pay / km : 0 }
    var duration: Double { actual ?? minutes }
}

struct Pass: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var price: Double
    var allowance: Int
    var used: Int
    var hours: Int
    var end: Date { start.addingTimeInterval(Double(hours) * 3600) }
    func active(_ now: Date) -> Bool { start <= now && now < end }
    func rides(_ offers: [Offer]) -> [Offer] {
        offers.filter { $0.completed && $0.vehicle == "E-bike" && active($0.date) }
    }
}

struct Session: Codable {
    var start: Date
    var end: Date
    func seconds(in period: DateInterval) -> Double {
        max(0, min(period.end, end).timeIntervalSince(max(period.start, start)))
    }
}

struct Quote {
    let offer: Offer
    let target: Double
    let floorKM: Double
    var hourly: Double { offer.net * 60 / offer.minutes }
    var limit: Int { max(0, Int((offer.net * 60 / max(1, target)).rounded(.down))) }
    var margin: Int { limit - Int(ceil(offer.minutes)) }
    var grade: Int {
        if hourly >= target && offer.perKM >= floorKM { return 2 }
        return hourly >= target * 0.8 && offer.perKM >= floorKM * 0.8 ? 1 : 0
    }
    var verdict: String { ["Below target", "Borderline", "Strong offer"][grade] }
}

struct OfferFields {
    var pay: Double?
    var km: Double?
    var minutes: Double?
    var count: Int?
    var route: RouteDetails
    var uncertain: Bool
    static func parse(_ raw: String) -> Self {
        let text = raw.replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: #"\$\s*\n\s*(?=\d)"#,with:"\\$",options:.regularExpression)
        func values(_ pattern: String) -> [Double] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
            return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
                guard let r = Range(m.range(at: 1), in: text) else { return nil }
                return Double(text[r])
            }
        }
        func unique(_ nums: [Double]) -> Double? { Set(nums).count == 1 ? nums.first : nil }
        let amounts = values(#"\$[ \t]*(\d{1,4}(?:\.\d{1,2})?)(?![\d.])"#)
        let distances = values(#"(?<![\d.])(\d+(?:\.\d+)?)\s*km\b"#)
            + values(#"(?<![\d.])(\d{2,4})\s*(?:m|metres|meters)\b"#).map { $0 / 1000 }
        let durations = values(#"(?<![\d.])(\d{1,3})\s*(?:min(?:ute)?s?)\b"#)
        let route = RouteDetails(raw)
        let range = text.range(of: #"\d\s*[-–—]\s*\d+\s*(?:min|km)|\d\s*h(?:r|our)?\b|\$\s*\d+\.\d\s+\d"#, options: [.regularExpression,.caseInsensitive]) != nil
        let pay = unique(amounts), km = unique(distances)
        let ambiguous = range || pay == nil || km == nil || Set(durations).count > 1 || route.conflict || route.addOn
        return Self(pay: pay, km: km, minutes: range ? nil : unique(durations),
                    count: route.stops ?? route.orders, route: route, uncertain: ambiguous)
    }
}

// Local URL handoff from the user's explicit screenshot shortcut.
enum ShortcutOffer {
    static func text(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "dashiq", url.host?.lowercased() == "offer",
              let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              let items = parts.queryItems, items.count == 1, items[0].name == "text",
              let text = items[0].value, text.utf8.count <= 16000 else { return nil }
        return text
    }
}

enum Platform: String, Codable, CaseIterable {
    case doorDash = "DoorDash"
    case uber = "Uber Eats"
    case unknown = "Other"

    static func detect(_ text: String) -> Self {
        let lower = text.lowercased()
        let door = ["doordash", "door dash", "dasher", "guaranteed (incl"].contains { lower.contains($0) }
        let uber = ["uber eats", "ubereats", "uber driver", "trip radar", "incl. expected tip"].contains { lower.contains($0) }
        if door == uber { return .unknown }
        return door ? .doorDash : .uber
    }
}

struct RouteDetails: Equatable {
    var orders: Int?
    var stops: Int?
    var pickups: Int?
    var names: [String] = []
    var conflict = false
    var addOn = false
    var visibleDropLabels = 0
    var suggestedDrops: Int { stops ?? orders ?? max(1, min(9,visibleDropLabels)) }
    var dropLabel: String {
        if conflict { return "Check counts" }
        if let stops { return stops == 1 ? "1 drop" : "\(stops) drops" }
        if let orders { return orders == 1 ? "1 order · check drops" : "\(orders) orders · check drops" }
        return "Check drops"
    }

    init(_ raw: String) {
        let lines = raw.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
        func captures(_ pattern: String) -> [Int] {
            guard let re = try? NSRegularExpression(pattern:pattern,options:.caseInsensitive) else { return [] }
            return re.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)).compactMap { match in
                guard let r = Range(match.range(at:1),in:raw) else { return nil }
                return Int(raw[r])
            }
        }
        func resolve(_ list:[Int]) -> Int? {
            guard Set(list).count == 1, let n = list.first, (1...9).contains(n) else { return nil }
            return n
        }
        let os = captures(#"(?<![$.\d:])(\b\d+)[ \t]*orders?\b"#) + captures(#"\b(?:orders?|delivery)\s*\((\d+)\)"#)
        let ds = captures(#"(?<![$.\d:])(\b\d+)[ \t]*(?:deliveries|delivery(?!\s*\()|drop[ -]?offs?|drops?)\b"#)
        let ps = captures(#"(?<![$.\d:])(\b\d+)[ \t]*pick[ -]?ups?\b"#)
        orders = resolve(os); stops = resolve(ds); pickups = resolve(ps)
        conflict = (!os.isEmpty && orders == nil) || (!ds.isEmpty && stops == nil) || (!ps.isEmpty && pickups == nil)
        visibleDropLabels = lines.filter {
            $0.range(of:#"(?i)^(?:customer\s+)?drop[ -]?off(?:\s*#?\d+)?$"#,options:.regularExpression) != nil
        }.count
        if let stops, visibleDropLabels > stops { conflict = true }
        addOn = raw.range(of:#"(?i)\b(?:add to route|add[ -]?on|additional order|extra order|additional km)\b|\+\s*\$"#,options:.regularExpression) != nil
        let label = #"(?i)^(?:pick[ -]?up(?:\s+(?:at|from))?|restaurant|merchant|store)(?:\s*#?\d+)?\s*(?:[:·–—-]\s*|\s+|$)"#
        let exclude = #"(?i)(?:\$|@|\d{3,}|^\d+\s|\b(?:unit|apt|street|st|road|rd|lane|ave|avenue|drive|hwy|postcode|phone|customer|drop|deliver|delivery|orders?|instructions|accept|match|decline|pick[ -]?up|km|mins?|minutes?|time|address|guaranteed|location)\b|\d:\d)"#
        var inDropOff = false
        var next = false
        for line in lines {
            let prefix = line.range(of:label,options:.regularExpression)
            if line.range(of:#"(?i)^(?:customer\b|drop[ -]?off\b|deliver to\b)"#,options:.regularExpression) != nil {
                next = false; inDropOff = true; continue
            }
            if prefix != nil { inDropOff = false }
            if inDropOff { continue }
            let labelled = prefix != nil || next
            next = false
            var name = prefix.map { String(line[$0.upperBound...]) } ?? line
            if name.isEmpty { next = true; continue }
            if !labelled && name.range(of:#"(?i)\b(?:pizza|burger[s]?|sushi|thai|café|cafe|bakery|grill|chicken|noodles|ramen|kfc|mcdonald['’]?s|subway|hungry jack['’]?s|guzman y gomez|oporto|domino['’]?s|red rooster|chatime|boost juice|woolworths|coles)\b"#,options:.regularExpression) == nil { continue }
            name = name.replacingOccurrences(of:#"(?i)\s*\(?\d+ orders?\)?$"#,with:"",options:.regularExpression)
            name = name.trimmingCharacters(in:.whitespaces)
            guard (2...58).contains(name.count), name.contains(where:{ $0.isLetter }),
                  name.range(of:exclude,options:.regularExpression) == nil,
                  !names.contains(where:{ $0.lowercased() == name.lowercased() }) else { continue }
            names.append(name)
            if names.count == 5 { break }
        }
    }
}

struct LiveOffer: Equatable {
    let platform: Platform
    let pay: Double
    let km: Double
    let minutes: Double?
    let route: RouteDetails
    let destination:String?
    var drops: Int { route.suggestedDrops }
    var needsCheck: Bool { route.conflict || route.addOn || (route.stops == nil && minutes == nil) }

    static func looksLikeCard(_ raw: String) -> Bool {
        guard raw.contains("$"), raw.utf8.count < 16000 else { return false }
        let text = raw.lowercased()
        let actions = text.components(separatedBy:.newlines).filter {
            $0.range(of:#"^\s*(?:accept|match)(?:\s+(?:offer|order|request|delivery))?(?:\s*\(?\d{1,3}s?\)?)?\s*$"#,options:.regularExpression) != nil
        }
        return actions.count == 1 && ["delivery","deliver by","deliveries","pickup","pick up","guaranteed","incl. expected tip","total trip","door dash","doordash","uber eats","orders"].contains { text.contains($0) }
    }

    init?(_ raw: String, areas:[String] = []) {
        guard Self.looksLikeCard(raw) else { return nil }
        let text = raw.lowercased()
        let fields = OfferFields.parse(raw)
        guard let p = fields.pay, let k = fields.km,
              p > 0, p <= 1000, k > 0, k <= 200,
              (1...600).contains(fields.minutes ?? 1) else { return nil }
        guard !fields.uncertain || fields.route.conflict || fields.route.addOn else { return nil }
        platform = Platform.detect(text)
        pay = p
        km = k
        minutes = fields.minutes
        route = fields.route
        destination = DropArea.match(raw,names:areas,route:fields.route)
    }
}

struct LiveGate {
    private var candidate: LiveOffer?
    private var previous = Date.distantPast
    private var recent: [(LiveOffer, Date)] = []

    mutating func read(_ offer: LiveOffer?, at now: Date) -> LiveOffer? {
        defer { candidate = offer; previous = now }
        recent.removeAll { now.timeIntervalSince($0.1) > 45 }
        guard let offer, candidate == offer, now.timeIntervalSince(previous) <= 5 else { return nil }
        if let index = recent.firstIndex(where: { $0.0 == offer }) {
            recent[index].1 = now
            return nil
        }
        recent.append((offer, now))
        return offer
    }
}

// Scan age is not a platform expiry time. Only compare known, unlogged platforms.
struct LiveReading: Identifiable {
    let id = UUID()
    let offer: LiveOffer
    let time: Date
    init(offer: LiveOffer, time: Date = Date()) {
        self.offer = offer
        self.time = time
    }

    static func visible(_ readings:[Self], now:Date, logged:Set<String>) -> [Self] {
        let available = readings.filter { item in
            let age = now.timeIntervalSince(item.time)
            return age >= -1 && age < 60 && !logged.contains(item.id.uuidString)
        }
        return Array(available.sorted { $0.time > $1.time }.prefix(4))
    }

    static func focus(_ recent:[Self], now:Date, occupied:Bool) -> [Self] {
        guard let latest = recent.first else { return [] }
        guard !occupied, latest.offer.platform != .unknown, !latest.offer.route.addOn,
              let other = recent.dropFirst().first(where:{ item in
                  item.offer.platform != .unknown && item.offer.platform != latest.offer.platform &&
                  !item.offer.route.addOn && now.timeIntervalSince(item.time) <= 30
              }) else { return [latest] }
        return [latest,other]
    }
}
