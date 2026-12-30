import Foundation

public enum Format {
    public static func money(_ n: Double) -> String { (n < 0 ? "-" : "") + String(format: "$%.2f", abs(n)) }
    public static func dollars(_ n: Double) -> String { (n < 0 ? "-" : "") + "$\(Int(abs(n).rounded()))" }
    public static func km(_ n: Double) -> String { n < 10 ? String(format: "%.1f km", n) : "\(Int(n.rounded())) km" }
    public static func minutes(_ n: Double) -> String {
        let m = max(0, Int(n.rounded()))
        return m < 60 ? "\(m) min" : (m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min")
    }
    public static func clock(_ seconds: Double) -> String {
        let m = max(0, Int(seconds / 60))
        return m < 60 ? "\(m)m" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }
    public static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}
