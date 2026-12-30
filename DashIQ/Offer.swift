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
    var uncertain: Bool
    static func parse(_ raw: String) -> Self {
        let text = raw.replacingOccurrences(of: ",", with: ".")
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
        let stacks = values(#"\b([1-9])\s*(?:orders?|deliveries|drop[ -]?offs?)\b"#)
        let range = text.range(of: #"\d\s*[-–—]\s*\d+\s*(?:min|km)|\d\s*h(?:r|our)?\b|\$\s*\d+\.\d\s+\d"#, options: [.regularExpression,.caseInsensitive]) != nil
        let pay = unique(amounts), km = unique(distances)
        let ambiguous = range || pay == nil || km == nil || Set(durations).count > 1 || Set(stacks).count > 1
        return Self(pay: pay, km: km, minutes: range ? nil : unique(durations),
                    count: unique(stacks).map { Int($0) }, uncertain: ambiguous)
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
