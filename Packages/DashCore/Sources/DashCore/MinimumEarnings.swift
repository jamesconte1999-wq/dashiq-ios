import Foundation

/// Interim On-Demand Delivery Employee-like Worker Minimum Standards Order (Fair Work Commission).
///
/// It guarantees a floor for *engaged* time, from accepting to completing, averaged over an earnings period. It does not
/// pay for waiting, it excludes tips, and it is settled by the platform afterwards. DashIQ therefore shows it beside
/// earnings and never adds it to them.
/// Source checked 30 December 2026: fairwork.gov.au, "Rules in the on-demand delivery order".
public enum MinimumEarnings {
    public static let source = URL(string: "https://www.fairwork.gov.au/find-help-for/regulated-workers/minimum-standards-for-on-demand-delivery-workers/rules-in-the-on-demand-delivery-order")!
    static let rates: [(from: DateComponents, eBike: Double)] = [
        (DateComponents(year: 2026, month: 8, day: 17), 31.30),
        (DateComponents(year: 2027, month: 1, day: 1), 31.80),
    ]
    /// Rates are published to this date. Later years are held at the last known rate and flagged.
    static let knownUntil = DateComponents(year: 2028, month: 1, day: 1)

    public static func rate(on date: Date) -> Double? {
        rates.last { Demand.sydney.date(from: $0.from)! <= date }?.eBike
    }
    public static func isCurrent(_ date: Date) -> Bool { date < Demand.sydney.date(from: knownUntil)! }

    public struct Week: Equatable, Sendable {
        public var start: Date
        public var engagedHours: Double
        public var pay: Double
        public var floor: Double
        /// What the platform would owe if the period ended now. An estimate, not income.
        public var shortfall: Double { max(0, floor - pay) }
    }

    /// DoorDash settles Monday to Sunday. Uber's period can differ, up to the 21 days the order allows.
    public static func week(_ offers: [Offer], platform: Platform, containing date: Date) -> Week? {
        guard let period = Demand.sydney.dateInterval(of: .weekOfYear, for: date) else { return nil }
        let rows = offers.filter { $0.isDone && $0.platform == platform && period.contains($0.earnedAt) }
        guard !rows.isEmpty else { return nil }
        var spans: [(DateInterval, Double)] = []
        for o in rows {
            let end = o.earnedAt, start = min(end, o.milestones.accepted ?? end.addingTimeInterval(-o.engaged * 60))
            spans.append((DateInterval(start: min(start, end), end: end), rate(on: end) ?? 0))
        }
        // Overlapping stacked deliveries are one engagement.
        var hours = 0.0, floor = 0.0, edge = Date.distantPast
        for (span, rate) in spans.sorted(by: { $0.0.start < $1.0.start }) {
            let from = max(edge, span.start)
            if span.end > from { let h = span.end.timeIntervalSince(from) / 3600; hours += h; floor += h * rate; edge = span.end }
        }
        return Week(start: period.start, engagedHours: hours, pay: rows.reduce(0) { $0 + $1.pay - ($1.tip ?? 0) }, floor: floor)
    }
}
