import Foundation

/// A driver-app notification handed over by the user's own Shortcuts automation.
public struct DriverAlert: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case offer, delivery, promotion, status, other }
    public var id = UUID()
    public var at: Date
    public var platform: Platform
    public var title: String
    public var body: String
    public var kind: Kind

    public init(at: Date, platform: Platform, title: String, body: String) {
        self.at = at; self.platform = platform
        self.title = Self.scrub(title); self.body = Self.scrub(body)
        kind = Self.classify(self.title + "\n" + self.body, platform: platform)
    }

    /// Phone numbers and street addresses are removed before anything is stored.
    static func scrub(_ s: String) -> String {
        String(s.prefix(160))
            .replacingOccurrences(of: #"\+?\d[\d \-]{7,}\d"#, with: "[number]", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:unit|apt|level)?\s*\d+[a-z]?(?:/\d+)?\s+[a-z' ]{3,24}\s(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|parade|pde|place|pl|crescent|cres|highway|hwy|close|cl)\b"#,
                                  with: "[address]", options: .regularExpression)
    }

    /// Conservative: anything unfamiliar stays `.other`, and callers treat `.other` as worth opening.
    /// DoorDash uses `DoorDashAlertFilter`. Uber keeps this shared classifier.
    public static func classify(_ text: String) -> Kind { classify(text, platform: .unknown) }

    public static func classify(_ text: String, platform: Platform) -> Kind {
        platform == .doorDash ? DoorDashAlertFilter.classify(text) : classifyShared(text)
    }

    /// Shared offer / promotion / delivery patterns already used by DashIQ.
    static func classifyShared(_ text: String) -> Kind {
        let t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(offerPattern) { return .offer }
        if has(promotionPattern) { return .promotion }
        if has(deliveryPattern) { return .delivery }
        return .other
    }

    static let offerPattern = #"new (?:order|offer|delivery|trip|request)|order (?:available|offer)|(?:delivery|trip) request|offer (?:available|waiting)|you have an? (?:order|offer)"#
    static let promotionPattern = #"peak pay|bonus|promo|boost|quest|surge|refer|challenge|earn (?:more|extra)|busy (?:near|in|area)"#
    static let deliveryPattern = #"customer|deliver(?:y|ed)?|drop.?off|pick.?up|order is ready|message|cancel|running late"#
}

/// In-app DoorDash offer-alert filter used by capture and app switching.
///
/// Confirmed:
/// - DoorDash's Australian and US Dasher help pages name incoming opportunities as "New Order" push notifications.
/// - The four owner tests in this repo are offer-card readings, not push title/body.
///
/// Unconfirmed:
/// - The exact Dasher iOS notification title and message fields on this phone.
/// - Whether "Tap to view" / "Tap to view the details" is real Dasher wording. Those strings are synthetic sample/test text.
/// - Peak pay, customer-message and dash-status strings below are product or screen phrases, not collected pushes.
public enum DoorDashAlertFilter {
    /// Waiting-screen phrases already used by `StageReading`. Unconfirmed as push-notification wording.
    static let statusPattern = #"looking for (?:offers|orders|trips)|finding (?:offers|orders|trips)|you(?:'|’)?re online|stay (?:here|put)|waiting for (?:offers|orders)|zone is (?:very )?(?:busy|quiet)"#

    public static func classify(_ text: String) -> DriverAlert.Kind {
        let t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(DriverAlert.offerPattern) { return .offer }
        if has(DriverAlert.promotionPattern) { return .promotion }
        if has(DriverAlert.deliveryPattern) { return .delivery }
        if has(statusPattern) { return .status }
        return .other
    }

    /// True only when title or body contains recognised offer-alert wording.
    /// Payout, distance and merchant names from an offer card are not enough.
    public static func isOfferAlert(title: String, body: String) -> Bool {
        classify(title + "\n" + body) == .offer
    }
}

public enum AlertAdvice {
    /// Whether the automation should bring the driver app forward.
    /// Unknown wording still opens the driver app, so an unrecognised order is not lost.
    public static func shouldOpenDriver(_ alert: DriverAlert, onShift: Bool, busy: Bool) -> Bool {
        guard onShift else { return false }
        switch alert.kind {
        case .offer, .other: return true
        case .delivery: return busy
        case .promotion, .status: return false
        }
    }
    /// Whether capture should watch for an offer card after this alert.
    /// Recognised promotions, customer messages, delivery updates and dash-status noise do not start offer capture.
    /// Unknown wording still starts capture, matching the safety rule that an order must not be lost.
    public static func shouldExpectOffer(_ alert: DriverAlert) -> Bool {
        switch alert.kind {
        case .offer, .other: return true
        case .delivery, .promotion, .status: return false
        }
    }
    /// The exact words to paste into the Shortcuts filter, once enough real offers have been seen.
    /// A suggestion is collected wording, not a confirmed DoorDash title or message field.
    public static func filterSuggestion(_ alerts: [DriverAlert], platform: Platform) -> (field: String, text: String, count: Int)? {
        let offers = alerts.filter { $0.platform == platform && $0.kind == .offer }
        for (field, path) in [("Title", \DriverAlert.title), ("Message", \DriverAlert.body)] {
            let groups = Dictionary(grouping: offers.map { $0[keyPath: path].trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }) { $0 }
            if let top = groups.max(by: { $0.value.count < $1.value.count }), top.value.count >= 2, top.key.count <= 40 { return (field, top.key, top.value.count) }
        }
        return nil
    }
}
