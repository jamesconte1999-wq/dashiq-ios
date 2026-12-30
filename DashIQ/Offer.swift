import Foundation

struct Offer: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var pay: Double
    var km: Double
    var minutes: Double
    var accepted = false
    var completed = false
    var hourly: Double { minutes > 0 ? pay * 60 / minutes : 0 }
    var perKM: Double { km > 0 ? pay / km : 0 }
}

struct OfferFields {
    var pay: Double?
    var km: Double?
    var minutes: Double?
    static func parse(_ raw: String) -> Self {
        let text = raw.replacingOccurrences(of: ",", with: ".")
        func values(_ pattern: String) -> [Double] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
            return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
                guard let r = Range(m.range(at: 1), in: text) else { return nil }
                return Double(text[r])
            }
        }
        func unique(_ nums: [Double]) -> Double? { let s = Set(nums); return s.count == 1 ? s.first : nil }
        return Self(pay: unique(values(#"\$\s*(\d{1,4}(?:\.\d{1,2})?)(?![\d.])"#)), km: unique(values(#"(\d+(?:\.\d+)?)\s*km\b"#)), minutes: unique(values(#"(\d+)\s*(?:min(?:ute)?s?)\b"#)))
    }
}
