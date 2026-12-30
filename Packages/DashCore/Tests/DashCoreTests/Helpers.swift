import Foundation
@testable import DashCore

func at(_ text: String) -> Date {
    let f = DateFormatter()
    f.timeZone = Demand.sydney.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.date(from: text)!
}

/// Lays out a card the way the Australian driver apps do: map labels on top, then the panel, then the buttons.
struct Card {
    var map: [String] = ["Lane Cove", "Epping Rd", "Artarmon"]
    var payout = "A$10.25"
    var payoutConfidence = 1.0
    var body: [String]
    var button = "Accept"
    var countdown: String? = "35"
    var decline: String? = "Decline"

    var boxes: [TextBox] {
        var out = [TextBox("9:41", box: Box(0.12, 0.02, 0.08, 0.016))]
        for (i, m) in map.enumerated() { out.append(TextBox(m, 0.9, box: Box(0.1 + Double(i % 3) * 0.25, 0.12 + Double(i) * 0.06, 0.18, 0.012))) }
        out.append(TextBox(payout, payoutConfidence, box: Box(0.06, 0.52, 0.34, 0.036)))
        for (i, line) in body.enumerated() { out.append(TextBox(line, box: Box(0.06, 0.575 + Double(i) * 0.028, 0.6, 0.016))) }
        out.append(TextBox(button, box: Box(0.4, 0.875, 0.2, 0.02)))
        if let countdown { out.append(TextBox(countdown, box: Box(0.86, 0.877, 0.05, 0.016))) }
        if let decline { out.append(TextBox(decline, box: Box(0.41, 0.94, 0.18, 0.018))) }
        return out
    }
    static let orange = SceneCue(button: .init(box: Box(0.04, 0.855, 0.92, 0.055), tint: .orangeRed))
    static let green = SceneCue(button: .init(box: Box(0.04, 0.855, 0.92, 0.055), tint: .green))
}

enum Real {
    /// The four offers reported from the owner's phone, rebuilt from their description.
    static let chineseKitchen = Card(payout: "A$10.25", body: ["2 stops  •  4.2 km  •  18 min", "Lane Cove Chinese Kitchen", "105 Burns Bay Rd, Lane Cove", "Customer drop-off"])
    static let pizza = Card(payout: "A$11.00", body: ["2 stops  •  8.8 km  •  20 min", "I Love Pizza", "34 Willoughby Rd, Crows Nest", "Customer drop-off"])
    static let woolworths = Card(payout: "A$26.85", body: ["4 stops  •  7 km  •  1 hr 14 min", "Shop & Deliver", "Red Card required", "Woolworths", "150 Pacific Hwy, Lane Cove", "3 orders  •  15 items (21 units)"])
    static let stacked = Card(payout: "A$23.50", body: ["4 stops  •  7.6 km  •  33 min", "Seven Spices Modern Indian", "Restaurant", "12 Longueville Rd, Lane Cove", "I Love Pizza", "34 Willoughby Rd, Crows Nest"])
    /// Uber wording transcribed from Fair Work Commission exhibit AH-7 (MS2024/3, filed March 2026).
    static let uberBatch = Card(map: ["ROSEVILLE", "Chatswood", "NORTHBRIDGE"], payout: "$21.66", body: ["Est. earnings for completed trip", "35 min (7.4 km) total", "Rooster & Grill", "Ellalong Road & Lloyd Avenue,", "Cremorne"], countdown: nil, decline: nil)
    static let uberAddOn = Card(map: ["Ashfield", "Newtown"], payout: "+ $4", body: ["Est. earnings for completed trip", "+ 6 min. (+ 12.0 km) total", "Friendly Grocer (Hurlstone Park)", "Kingsgrove Road & Moorefields Road,", "Kingsgrove"], countdown: nil, decline: nil)
}

func live(_ card: Card, cue: SceneCue? = Card.orange, at now: Date = at("2026-12-30 18:30")) -> LiveOffer {
    var t = OfferTracker()
    var boxes = card.boxes
    if card.countdown == nil && card.decline == nil {
        boxes.append(TextBox("Delivery (3)", box: Box(0.06, 0.47, 0.2, 0.016)))
        boxes.append(TextBox("Exclusive", box: Box(0.3, 0.47, 0.15, 0.014)))
    }
    for i in 0..<2 { _ = t.ingest(OfferReader.read(boxes, cue: cue), at: now.addingTimeInterval(Double(i) * 0.4)) }
    return t.live!
}

func context(_ mode: Mode = .maximise, me: Point? = .chatswood, home: Point? = nil, journal: Journal = Journal(), now: Date = at("2026-12-30 18:30"),
             edit: (inout Preferences) -> Void = { _ in }) -> DecisionContext {
    var p = Preferences()
    p.mode = mode
    edit(&p)
    return DecisionContext(now: now, me: me, home: home, preferences: p, lessons: Lessons(journal, preferences: p, now: now),
                           demand: Demand(journal, now: now), spots: Gazetteer.bundled.clusters(), router: shared)
}
let shared = Router()
