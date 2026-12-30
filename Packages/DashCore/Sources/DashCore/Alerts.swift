import Foundation

/// A driver-app notification handed over by the user's own Shortcuts automation.
public struct DriverAlert: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case offer, delivery, promotion, other }
    public var id = UUID()
    public var at: Date
    public var platform: Platform
    public var title: String
    public var body: String
    public var kind: Kind

    public init(at: Date, platform: Platform, title: String, body: String) {
        self.at = at; self.platform = platform
        self.title = Self.scrub(title); self.body = Self.scrub(body)
        kind = Self.classify(title + "\n" + body)
    }

    enum CodingKeys: String, CodingKey { case id, at, platform, title, body, kind }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        at = try c.decode(Date.self, forKey: .at)
        platform = try c.decode(Platform.self, forKey: .platform)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decode(String.self, forKey: .body)
        kind = try c.decode(Kind.self, forKey: .kind)
    }

    /// Phone numbers and street addresses are removed before anything is stored.
    static func scrub(_ s: String) -> String {
        String(s.prefix(160))
            .replacingOccurrences(of: #"\+?\d[\d \-]{7,}\d"#, with: "[number]", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:unit|apt|level)?\s*\d+[a-z]?(?:/\d+)?\s+[a-z' ]{3,24}\s(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|parade|pde|place|pl|crescent|cres|highway|hwy|close|cl)\b"#,
                                  with: "[address]", options: .regularExpression)
    }

    /// Conservative: anything unfamiliar stays `.other`, and callers treat `.other` as worth opening.
    public static func classify(_ text: String) -> Kind {
        let t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(#"new (?:order|offer|delivery|trip|request)|order (?:available|offer)|(?:delivery|trip) request|offer (?:available|waiting)|you have an? (?:order|offer)"#) { return .offer }
        if has(#"peak pay|bonus|promo|boost|quest|surge|refer|challenge|earn (?:more|extra)|busy (?:near|in|area)"#) { return .promotion }
        if has(#"customer|deliver(?:y|ed)?|drop.?off|pick.?up|order is ready|message|cancel|running late"#) { return .delivery }
        return .other
    }
}

public enum AlertAdvice {
    /// Whether the automation should bring the driver app forward.
    public static func shouldOpenDriver(_ alert: DriverAlert, onShift: Bool, busy: Bool) -> Bool {
        guard onShift else { return false }
        switch alert.kind {
        case .offer, .other: return true
        case .delivery: return busy
        case .promotion: return false
        }
    }
    /// The exact words to paste into the Shortcuts filter, once enough real offers have been seen.
    public static func filterSuggestion(_ alerts: [DriverAlert], platform: Platform) -> (field: String, text: String, count: Int)? {
        let offers = alerts.filter { $0.platform == platform && $0.kind == .offer }
        for (field, path) in [("Title", \DriverAlert.title), ("Message", \DriverAlert.body)] {
            let groups = Dictionary(grouping: offers.map { $0[keyPath: path].trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }) { $0 }
            if let top = groups.max(by: { $0.value.count < $1.value.count }), top.value.count >= 2, top.key.count <= 40 { return (field, top.key, top.value.count) }
        }
        return nil
    }
}
