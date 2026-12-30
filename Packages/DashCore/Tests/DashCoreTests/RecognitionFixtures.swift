import Foundation
@testable import DashCore

/// Synthetic text-box screens for offer recognition.
///
/// Every case is labelled `SYNTHETIC`. These are reconstructions of wording and layout, not screenshots,
/// and they contain no customer names, home pins, or other personal data.
enum RecognitionFixture {
    enum Kind: String {
        case offer, incomplete, noisy, multiple, ambiguous, nonOffer
    }

    struct Expect {
        /// When false, the tracker must not announce an offer.
        var announce: Bool
        var pay: Double? = nil
        var km: Double? = nil
        var minutes: Double? = nil
        var platform: Platform? = nil
        var merchants: [String]? = nil
        /// Ambiguous fields must stay empty rather than guessed.
        var kmUnknown = false
        var payUnknown = false
        var minutesUnknown = false
    }

    struct Case {
        var id: String
        var label: String
        var kind: Kind
        var boxes: [TextBox]
        var cue: SceneCue?
        var expect: Expect
    }

    static func box(_ text: String, x: Double, y: Double, w: Double = 0.6, h: Double = 0.016, confidence: Double = 1) -> TextBox {
        TextBox(text, confidence, box: Box(x, y, w, h))
    }

    static func screen(_ rows: [(String, Double, Double, Double, Double)]) -> [TextBox] {
        rows.map { box($0.0, x: $0.1, y: $0.2, w: $0.3, h: $0.4) }
    }

    /// DoorDash-style card used as the base for noisy and incomplete variants.
    static func doorDashCard(
        payout: String = "A$10.25",
        stats: String = "2 stops  •  4.2 km  •  18 min",
        merchant: String = "Synthetic Kitchen",
        address: String = "10 Example Rd, Lane Cove",
        button: String = "Accept",
        decline: String? = "Decline",
        extra: [String] = []
    ) -> [TextBox] {
        Card(map: ["Lane Cove", "Example Rd"], payout: payout, body: [stats, merchant, address, "Customer drop-off"] + extra, button: button, countdown: "35", decline: decline).boxes
    }

    static func uberCard(
        payout: String = "$14.20",
        stats: String = "22 min (5.1 km) total",
        merchant: String = "Synthetic Grill",
        address: String = "Example Street & Sample Avenue, Newtown",
        button: String = "Accept",
        extra: [String] = []
    ) -> [TextBox] {
        Card(map: ["NEWTOWN", "Enmore"], payout: payout, body: ["Est. earnings for completed trip", stats, merchant, address] + extra, button: button, countdown: nil, decline: nil).boxes
    }

    static let all: [Case] = offers + incomplete + noisy + multiple + ambiguous + nonOffers

    static let offers: [Case] = [
        Case(id: "dd-single", label: "SYNTHETIC offer: DoorDash single restaurant", kind: .offer,
             boxes: doorDashCard(), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18, platform: .doorDash, merchants: ["Synthetic Kitchen"])),
        Case(id: "dd-shop", label: "SYNTHETIC offer: DoorDash Shop & Deliver", kind: .offer,
             boxes: Card(payout: "A$26.85", body: ["4 stops  •  7 km  •  1 hr 14 min", "Shop & Deliver", "Red Card required", "Synthetic Mart", "10 Example Hwy, Lane Cove", "3 orders  •  15 items (21 units)"]).boxes,
             cue: Card.orange,
             expect: Expect(announce: true, pay: 26.85, km: 7, minutes: 74, platform: .doorDash, merchants: ["Synthetic Mart"])),
        Case(id: "dd-stack", label: "SYNTHETIC offer: DoorDash two pickups", kind: .offer,
             boxes: Card(payout: "A$23.50", body: ["4 stops  •  7.6 km  •  33 min", "Synthetic Spices", "10 Example Rd, Lane Cove", "Synthetic Pizza", "12 Sample Rd, Lane Cove"]).boxes,
             cue: Card.orange,
             expect: Expect(announce: true, pay: 23.5, km: 7.6, minutes: 33, platform: .doorDash)),
        Case(id: "uber-single", label: "SYNTHETIC offer: Uber Eats single delivery", kind: .offer,
             boxes: uberCard(), cue: Card.green,
             expect: Expect(announce: true, pay: 14.20, km: 5.1, minutes: 22, platform: .uber, merchants: ["Synthetic Grill"])),
        Case(id: "uber-batch", label: "SYNTHETIC offer: Uber Eats batch from public exhibit wording", kind: .offer,
             boxes: Real.uberBatch.boxes, cue: Card.green,
             expect: Expect(announce: true, pay: 21.66, km: 7.4, minutes: 35, platform: .uber, merchants: ["Rooster & Grill"])),
        Case(id: "uber-addon", label: "SYNTHETIC offer: Uber Eats add-on, extra pay only", kind: .offer,
             boxes: Real.uberAddOn.boxes, cue: Card.green,
             expect: Expect(announce: true, pay: 4, km: 12, minutes: 6, platform: .uber)),
        Case(id: "dd-slide", label: "SYNTHETIC offer: DoorDash slide to accept", kind: .offer,
             boxes: doorDashCard(button: "Slide to accept"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18, platform: .doorDash)),
        Case(id: "uber-match", label: "SYNTHETIC offer: Uber Eats Match on a single card", kind: .offer,
             boxes: uberCard(button: "Match"), cue: Card.green,
             expect: Expect(announce: true, pay: 14.20, km: 5.1, minutes: 22, platform: .uber)),
        Case(id: "dd-peak-line", label: "SYNTHETIC offer: DoorDash with a Peak Pay line under the payout", kind: .offer,
             boxes: doorDashCard(extra: ["Peak Pay +A$2.00"]), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18, platform: .doorDash)),
        Case(id: "dd-guaranteed-beside-pay", label: "SYNTHETIC offer: guaranteed amount must not replace the trip payout", kind: .offer,
             boxes: {
                 var boxes = doorDashCard()
                 boxes.append(box("Guaranteed A$18.00", x: 0.06, y: 0.48, w: 0.5, h: 0.05))
                 return boxes
             }(), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18, platform: .doorDash)),
        Case(id: "dd-duplicate-accept", label: "SYNTHETIC offer: duplicate OCR boxes of one Accept button", kind: .offer,
             boxes: doorDashCard() + [box("Accept", x: 0.42, y: 0.876, w: 0.18, h: 0.02)], cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18, platform: .doorDash)),
        Case(id: "dd-map-noise", label: "SYNTHETIC offer: map pay and km must not replace the card", kind: .offer,
             boxes: {
                 var card = Card(map: ["$99.00", "12.0 km", "McDonald's"], payout: "A$10.25", body: ["2 stops  •  4.2 km  •  18 min", "Synthetic Kitchen", "10 Example Rd, Lane Cove", "Customer drop-off"])
                 return card.boxes
             }(), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18, merchants: ["Synthetic Kitchen"])),
    ]

    static let incomplete: [Case] = [
        Case(id: "missing-km", label: "SYNTHETIC incomplete: DoorDash card with km missing", kind: .incomplete,
             boxes: doorDashCard(stats: "2 stops  •  18 min"), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, minutes: 18, kmUnknown: true)),
        Case(id: "missing-pay", label: "SYNTHETIC incomplete: payout OCR is not a money amount", kind: .incomplete,
             boxes: doorDashCard(payout: "A$1O.25"), cue: Card.orange,
             expect: Expect(announce: false, km: 4.2, minutes: 18, payUnknown: true)),
        Case(id: "uber-missing-km", label: "SYNTHETIC incomplete: Uber card with km missing", kind: .incomplete,
             boxes: uberCard(stats: "22 min total"), cue: Card.green,
             expect: Expect(announce: false, pay: 14.20, minutes: 22, kmUnknown: true)),
        Case(id: "shop-missing-km", label: "SYNTHETIC incomplete: Shop & Deliver with km missing", kind: .incomplete,
             boxes: Card(payout: "A$26.85", body: ["4 stops  •  1 hr 14 min", "Shop & Deliver", "Red Card required", "Synthetic Mart", "10 Example Hwy, Lane Cove"]).boxes,
             cue: Card.orange,
             expect: Expect(announce: false, pay: 26.85, minutes: 74, kmUnknown: true)),
        Case(id: "no-button-no-cue", label: "SYNTHETIC incomplete: payout and km but no action button", kind: .incomplete,
             boxes: doorDashCard(button: "Continue", decline: nil), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "low-confidence", label: "SYNTHETIC incomplete: every box below the confidence floor", kind: .incomplete,
             boxes: doorDashCard().map { TextBox($0.text, 0.2, box: $0.box) }, cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "km-low-confidence", label: "SYNTHETIC incomplete: distance box below the confidence floor", kind: .incomplete,
             boxes: doorDashCard().map { $0.text.contains("4.2") ? TextBox($0.text, 0.2, box: $0.box) : $0 }, cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, kmUnknown: true)),
        Case(id: "split-payout", label: "SYNTHETIC incomplete: dollar sign and digits in separate boxes", kind: .incomplete,
             boxes: doorDashCard().filter { !$0.text.contains("A$10.25") } + [
                box("A$", x: 0.06, y: 0.52, w: 0.08, h: 0.036),
                box("10.25", x: 0.14, y: 0.52, w: 0.2, h: 0.036),
             ], cue: Card.orange,
             expect: Expect(announce: false, payUnknown: true)),
        Case(id: "miles-not-km", label: "SYNTHETIC incomplete: miles are not converted into kilometres", kind: .incomplete,
             boxes: doorDashCard(stats: "2 stops  •  2.6 mi  •  18 min"), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, minutes: 18, kmUnknown: true)),
        Case(id: "aud-without-dollar", label: "SYNTHETIC incomplete: AUD without a dollar sign is not treated as pay", kind: .incomplete,
             boxes: doorDashCard(payout: "AUD 10.25"), cue: Card.orange,
             expect: Expect(announce: false, payUnknown: true)),
    ]

    static let noisy: [Case] = [
        Case(id: "comma-decimals", label: "SYNTHETIC noisy: comma decimals in pay and km", kind: .noisy,
             boxes: doorDashCard(payout: "A$10,25", stats: "2 stops  •  4,2 km  •  18 min"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "as-dollar", label: "SYNTHETIC noisy: dollar sign read as S", kind: .noisy,
             boxes: doorDashCard(payout: "AS10.25"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "krn-distance", label: "SYNTHETIC noisy: km misread as krn is left unread", kind: .noisy,
             boxes: doorDashCard(stats: "2 stops  •  4.2 krn  •  18 min"), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, minutes: 18, kmUnknown: true)),
        Case(id: "mln-minutes", label: "SYNTHETIC noisy: min misread as mln leaves minutes empty", kind: .noisy,
             boxes: doorDashCard(stats: "2 stops  •  4.2 km  •  18 mln"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutesUnknown: true)),
        Case(id: "merchant-ocr", label: "SYNTHETIC noisy: one wrong letter in the restaurant name", kind: .noisy,
             boxes: doorDashCard(merchant: "Synthetic Kitchcn"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "uber-spaced-km", label: "SYNTHETIC noisy: Uber km with extra spaces", kind: .noisy,
             boxes: uberCard(stats: "22 min ( 5.1 km ) total"), cue: Card.green,
             expect: Expect(announce: true, pay: 14.20, km: 5.1, minutes: 22, platform: .uber)),
        Case(id: "accept-caps", label: "SYNTHETIC noisy: ACCEPT in capitals", kind: .noisy,
             boxes: doorDashCard(button: "ACCEPT"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "metres", label: "SYNTHETIC noisy: short trip printed in metres", kind: .noisy,
             boxes: doorDashCard(stats: "2 stops  •  850 m  •  8 min"), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 0.85, minutes: 8)),
        Case(id: "countdown-not-minutes", label: "SYNTHETIC noisy: countdown must not become trip time", kind: .noisy,
             boxes: doorDashCard(), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "split-stats-row", label: "SYNTHETIC noisy: stops, km and min as separate boxes", kind: .noisy,
             boxes: {
                 var boxes = doorDashCard().filter { !$0.text.contains("stops") }
                 boxes += [
                    box("2 stops", x: 0.06, y: 0.575, w: 0.15),
                    box("4.2 km", x: 0.26, y: 0.575, w: 0.15),
                    box("18 min", x: 0.46, y: 0.575, w: 0.15),
                 ]
                 return boxes
             }(), cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
    ]

    static let multiple: [Case] = [
        Case(id: "stacked-accepts", label: "SYNTHETIC multiple: two stacked DoorDash Accept cards", kind: .multiple,
             boxes: doorDashCard() + [
                box("A$18.00", x: 0.06, y: 0.70, w: 0.34, h: 0.036),
                box("3.1 km", x: 0.06, y: 0.74, w: 0.2, h: 0.016),
                box("Accept", x: 0.40, y: 0.78, w: 0.2, h: 0.02),
             ], cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "trip-radar-list", label: "SYNTHETIC multiple: Uber Trip Radar list with two Match buttons", kind: .multiple,
             boxes: screen([
                ("Trip Radar", 0.10, 0.08, 0.40, 0.020),
                ("$12.40", 0.06, 0.30, 0.30, 0.030),
                ("18 min (4.2 km)", 0.06, 0.34, 0.50, 0.016),
                ("Match", 0.40, 0.40, 0.20, 0.020),
                ("$9.10", 0.06, 0.55, 0.30, 0.030),
                ("12 min (2.8 km)", 0.06, 0.59, 0.50, 0.016),
                ("Match", 0.40, 0.70, 0.20, 0.020),
             ]), cue: Card.green,
             expect: Expect(announce: false)),
        Case(id: "accept-and-match", label: "SYNTHETIC multiple: Accept and Match on the same screen", kind: .multiple,
             boxes: Real.chineseKitchen.boxes + [box("Match", x: 0.40, y: 0.62, w: 0.20, h: 0.02)], cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "two-match-same-row", label: "SYNTHETIC multiple: two distinct Match buttons on one row", kind: .multiple,
             boxes: screen([
                ("$12.40", 0.06, 0.52, 0.30, 0.036),
                ("4.2 km   18 min", 0.06, 0.58, 0.50, 0.016),
                ("Synthetic Grill", 0.06, 0.62, 0.50, 0.016),
                ("Match", 0.15, 0.875, 0.20, 0.020),
                ("Match", 0.65, 0.878, 0.20, 0.020),
             ]), cue: Card.green,
             expect: Expect(announce: false)),
        Case(id: "uber-accept-and-match", label: "SYNTHETIC multiple: Uber card showing both Accept and Match", kind: .multiple,
             boxes: uberCard() + [box("Match", x: 0.40, y: 0.80, w: 0.20, h: 0.02)], cue: Card.green,
             expect: Expect(announce: false)),
    ]

    static let ambiguous: [Case] = [
        Case(id: "two-payouts", label: "SYNTHETIC ambiguous: two equally tall payouts", kind: .ambiguous,
             boxes: doorDashCard() + [box("A$18.50", x: 0.45, y: 0.52, w: 0.30, h: 0.034)], cue: Card.orange,
             expect: Expect(announce: false, payUnknown: true)),
        Case(id: "two-distances", label: "SYNTHETIC ambiguous: trip km and a second km on the card", kind: .ambiguous,
             boxes: doorDashCard(extra: ["2.1 km to restaurant"]), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, kmUnknown: true)),
        Case(id: "uber-two-distances", label: "SYNTHETIC ambiguous: Uber total km plus another km", kind: .ambiguous,
             boxes: uberCard(extra: ["2.1 km away"]), cue: Card.green,
             expect: Expect(announce: false, pay: 14.20, kmUnknown: true)),
        Case(id: "dd-pickup-km", label: "SYNTHETIC ambiguous: DoorDash total km plus km to pickup", kind: .ambiguous,
             boxes: doorDashCard(extra: ["1.4 km to pickup"]), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, kmUnknown: true)),
        Case(id: "hourly-beside-pay", label: "SYNTHETIC ambiguous: hourly rate beside the trip payout", kind: .ambiguous,
             boxes: doorDashCard() + [box("$24.50/hr", x: 0.50, y: 0.53, w: 0.30, h: 0.02)], cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "tip-line", label: "SYNTHETIC ambiguous: included tip must not replace trip pay", kind: .ambiguous,
             boxes: doorDashCard() + [box("Incl. tips A$2.00", x: 0.06, y: 0.555, w: 0.40, h: 0.014)], cue: Card.orange,
             expect: Expect(announce: true, pay: 10.25, km: 4.2, minutes: 18)),
        Case(id: "tiny-pay", label: "SYNTHETIC ambiguous: payout below the accepted range", kind: .ambiguous,
             boxes: doorDashCard(payout: "A$1.50"), cue: Card.orange,
             expect: Expect(announce: false, km: 4.2, payUnknown: true)),
        Case(id: "huge-km", label: "SYNTHETIC ambiguous: distance above the accepted range", kind: .ambiguous,
             boxes: doorDashCard(stats: "2 stops  •  80 km  •  90 min"), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, kmUnknown: true)),
        Case(id: "implausible-speed", label: "SYNTHETIC ambiguous: km and minutes imply an impossible speed", kind: .ambiguous,
             boxes: doorDashCard(stats: "2 stops  •  8.8 km  •  5 min"), cue: Card.orange,
             expect: Expect(announce: false, pay: 10.25, minutes: 5, kmUnknown: true)),
    ]

    static let nonOffers: [Case] = [
        Case(id: "dd-home", label: "SYNTHETIC non-offer: DoorDash home, looking for offers", kind: .nonOffer,
             boxes: screen([
                ("Looking for offers", 0.10, 0.20, 0.60, 0.016),
                ("Lane Cove", 0.10, 0.25, 0.40, 0.016),
                ("$0.00", 0.10, 0.12, 0.30, 0.030),
                ("Dash now", 0.20, 0.85, 0.50, 0.030),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "dd-earnings", label: "SYNTHETIC non-offer: DoorDash earnings summary", kind: .nonOffer,
             boxes: screen([
                ("Earnings", 0.10, 0.08, 0.40, 0.030),
                ("$148.20", 0.10, 0.18, 0.40, 0.050),
                ("This Dash", 0.10, 0.24, 0.40, 0.016),
                ("12.4 km", 0.10, 0.30, 0.40, 0.016),
                ("Acceptance rate 62%", 0.10, 0.40, 0.50, 0.016),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "dd-earnings-accept", label: "SYNTHETIC non-offer: earnings figures plus an Accept control", kind: .nonOffer,
             boxes: screen([
                ("Earnings", 0.10, 0.08, 0.40, 0.030),
                ("$148.20", 0.10, 0.18, 0.40, 0.050),
                ("12.4 km", 0.10, 0.30, 0.40, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "dd-earnings-decline", label: "SYNTHETIC non-offer: earnings with a coloured button and Decline", kind: .nonOffer,
             boxes: screen([
                ("Earnings", 0.10, 0.08, 0.40, 0.030),
                ("$148.20", 0.10, 0.18, 0.40, 0.050),
                ("12.4 km", 0.10, 0.30, 0.40, 0.016),
                ("Decline", 0.40, 0.94, 0.18, 0.018),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "today-earnings", label: "SYNTHETIC non-offer: Today total with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("Today", 0.10, 0.10, 0.30, 0.016),
                ("$86.40", 0.10, 0.20, 0.40, 0.050),
                ("22.0 km", 0.10, 0.30, 0.40, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "daily-goal", label: "SYNTHETIC non-offer: daily goal with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("Daily goal", 0.10, 0.10, 0.40, 0.016),
                ("$150.00", 0.10, 0.20, 0.40, 0.050),
                ("10.0 km", 0.10, 0.30, 0.40, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "weekly", label: "SYNTHETIC non-offer: weekly totals", kind: .nonOffer,
             boxes: screen([
                ("This week", 0.10, 0.10, 0.40, 0.016),
                ("$412.80", 0.10, 0.20, 0.40, 0.050),
                ("86.2 km", 0.10, 0.30, 0.40, 0.016),
                ("32 deliveries", 0.10, 0.35, 0.40, 0.016),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "uber-complete", label: "SYNTHETIC non-offer: Uber trip complete", kind: .nonOffer,
             boxes: screen([
                ("Trip complete", 0.10, 0.20, 0.60, 0.030),
                ("$12.40", 0.10, 0.30, 0.40, 0.050),
                ("7.4 km", 0.10, 0.40, 0.40, 0.016),
                ("Nice work", 0.10, 0.50, 0.40, 0.016),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "uber-complete-accept", label: "SYNTHETIC non-offer: trip complete with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("Trip complete", 0.10, 0.20, 0.60, 0.030),
                ("$12.40", 0.10, 0.30, 0.40, 0.050),
                ("7.4 km", 0.10, 0.40, 0.40, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: Card.green,
             expect: Expect(announce: false)),
        Case(id: "youve-earned", label: "SYNTHETIC non-offer: You've earned with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("You've earned", 0.10, 0.20, 0.50, 0.016),
                ("$12.40", 0.10, 0.30, 0.40, 0.050),
                ("7.4 km", 0.10, 0.40, 0.40, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: Card.green,
             expect: Expect(announce: false)),
        Case(id: "dd-complete", label: "SYNTHETIC non-offer: DoorDash delivery complete", kind: .nonOffer,
             boxes: screen([
                ("Delivery complete!", 0.10, 0.20, 0.60, 0.030),
                ("$12.40", 0.10, 0.30, 0.40, 0.050),
                ("Nice work", 0.10, 0.50, 0.40, 0.016),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "pickup-stage", label: "SYNTHETIC non-offer: heading to pickup", kind: .nonOffer,
             boxes: screen([
                ("Pick up by 6:45 PM", 0.10, 0.20, 0.50, 0.016),
                ("Synthetic Pizza", 0.10, 0.30, 0.50, 0.016),
                ("Arrived at store", 0.10, 0.40, 0.50, 0.016),
                ("$11.00", 0.10, 0.50, 0.30, 0.040),
                ("8.8 km", 0.10, 0.55, 0.30, 0.016),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "confirm-pickup", label: "SYNTHETIC non-offer: confirm pickup", kind: .nonOffer,
             boxes: screen([
                ("Order for collect", 0.10, 0.20, 0.50, 0.016),
                ("Confirm pickup", 0.20, 0.85, 0.50, 0.030),
                ("$11.00", 0.10, 0.40, 0.30, 0.040),
                ("8.8 km", 0.10, 0.50, 0.30, 0.016),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "navigate", label: "SYNTHETIC non-offer: navigation with pay and km", kind: .nonOffer,
             boxes: screen([
                ("$10.25", 0.10, 0.25, 0.30, 0.040),
                ("4.2 km", 0.10, 0.30, 0.30, 0.016),
                ("18 min", 0.10, 0.35, 0.30, 0.016),
                ("Navigate", 0.20, 0.85, 0.50, 0.030),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "bank", label: "SYNTHETIC non-offer: bank balance with Accept", kind: .nonOffer,
             boxes: screen([
                ("$1,240.55", 0.10, 0.20, 0.40, 0.050),
                ("Terms and conditions", 0.10, 0.50, 0.50, 0.016),
                ("Accept", 0.40, 0.80, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "bank-km", label: "SYNTHETIC non-offer: bank balance with Accept and a km label", kind: .nonOffer,
             boxes: screen([
                ("$1,240.55", 0.10, 0.20, 0.40, 0.050),
                ("4.2 km", 0.10, 0.40, 0.30, 0.016),
                ("Accept", 0.40, 0.80, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "settings", label: "SYNTHETIC non-offer: settings with Accept", kind: .nonOffer,
             boxes: screen([
                ("Settings", 0.10, 0.10, 0.40, 0.016),
                ("Wi-Fi", 0.10, 0.20, 0.40, 0.016),
                ("Accept", 0.40, 0.80, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "terms", label: "SYNTHETIC non-offer: terms prompt with a zero amount", kind: .nonOffer,
             boxes: screen([
                ("Please accept the updated terms", 0.10, 0.30, 0.80, 0.016),
                ("$0.00", 0.10, 0.40, 0.30, 0.040),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "peak-promo", label: "SYNTHETIC non-offer: Peak Pay promo, not a trip card", kind: .nonOffer,
             boxes: screen([
                ("Peak Pay", 0.10, 0.20, 0.40, 0.016),
                ("+$3.00", 0.10, 0.30, 0.30, 0.040),
                ("Lane Cove", 0.10, 0.35, 0.40, 0.016),
                ("Very busy", 0.10, 0.40, 0.40, 0.016),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "peak-promo-accept", label: "SYNTHETIC non-offer: Peak Pay amount with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("Peak Pay", 0.10, 0.20, 0.40, 0.016),
                ("+$3.00", 0.10, 0.30, 0.30, 0.040),
                ("4.0 km", 0.10, 0.40, 0.30, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: Card.orange,
             expect: Expect(announce: false)),
        Case(id: "challenge", label: "SYNTHETIC non-offer: challenge bonus with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("Challenge", 0.10, 0.15, 0.40, 0.016),
                ("$20.00", 0.10, 0.25, 0.30, 0.040),
                ("Complete 5 deliveries", 0.10, 0.32, 0.60, 0.016),
                ("6.0 km", 0.10, 0.40, 0.30, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "ratings", label: "SYNTHETIC non-offer: rate this delivery with Accept and km", kind: .nonOffer,
             boxes: screen([
                ("Rate this delivery", 0.10, 0.20, 0.60, 0.016),
                ("$11.00", 0.10, 0.30, 0.30, 0.040),
                ("8.8 km", 0.10, 0.40, 0.30, 0.016),
                ("Accept", 0.40, 0.85, 0.20, 0.020),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "lime", label: "SYNTHETIC non-offer: share-bike unlock screen", kind: .nonOffer,
             boxes: screen([
                ("Scan to ride", 0.20, 0.80, 0.50, 0.030),
                ("$1.00", 0.10, 0.30, 0.30, 0.040),
                ("Unlock", 0.20, 0.85, 0.40, 0.030),
             ]), cue: Card.green,
             expect: Expect(announce: false)),
        Case(id: "decline-only", label: "SYNTHETIC non-offer: Decline without Accept or a coloured button", kind: .nonOffer,
             boxes: screen([
                ("A$10.25", 0.06, 0.52, 0.34, 0.036),
                ("4.2 km", 0.06, 0.58, 0.30, 0.016),
                ("Decline", 0.40, 0.94, 0.18, 0.018),
             ]), cue: nil,
             expect: Expect(announce: false)),
        Case(id: "uber-confirm", label: "SYNTHETIC non-offer: Confirm is not an offer action", kind: .nonOffer,
             boxes: uberCard(button: "Confirm"), cue: Card.green,
             expect: Expect(announce: false)),
        Case(id: "stats-no-button", label: "SYNTHETIC non-offer: acceptance stats without a button", kind: .nonOffer,
             boxes: screen([
                ("Acceptance rate 62%", 0.10, 0.60, 0.50, 0.016),
                ("$148.20", 0.10, 0.20, 0.40, 0.050),
                ("12.4 km", 0.10, 0.40, 0.40, 0.016),
             ]), cue: nil,
             expect: Expect(announce: false)),
    ]
}
