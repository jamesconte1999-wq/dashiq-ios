import Foundation
import Testing
@testable import DashCore

@Suite struct AlertFilterTests {
    let now = at("2026-12-30 18:30")

    func doorDash(_ title: String, _ body: String = "") -> DriverAlert {
        DriverAlert(at: now, platform: .doorDash, title: title, body: body)
    }

    /// The owner's four real DoorDash tests are offer-card readings, not push title/body.
    static let offerCards = [
        "A$10.25, 2 stops, 4.2 km, 18 min, Lane Cove Chinese Kitchen, 1 restaurant, 1 customer.",
        "A$11.00, 2 stops, 8.8 km, 20 min, I Love Pizza, 1 restaurant, 1 customer.",
        "A$26.85, 4 stops, 7 km, 1 hr 14 min, Woolworths, Shop & Deliver, Red Card, 3 orders, 15 items, 21 units, 1 pickup, 3 customer drop-offs.",
        "A$23.50, 4 stops, 7.6 km, 33 min, Seven Spices Modern Indian Restaurant and I Love Pizza, 2 pickups, 2 customer drop-offs.",
    ]

    /// Card lines rebuilt from those descriptions. Still offer-card text, not notification wording.
    static let offerCardLines = [
        "A$10.25\n2 stops  •  4.2 km  •  18 min\nLane Cove Chinese Kitchen",
        "A$11.00\n2 stops  •  8.8 km  •  20 min\nI Love Pizza",
        "A$26.85\n4 stops  •  7 km  •  1 hr 14 min\nShop & Deliver\nRed Card required\nWoolworths\n3 orders  •  15 items (21 units)",
        "A$23.50\n4 stops  •  7.6 km  •  33 min\nSeven Spices Modern Indian Restaurant\nI Love Pizza",
    ]

    @Test func newOrderIsADoorDashOfferAlert() {
        #expect(DoorDashAlertFilter.isOfferAlert(title: "New Order", body: ""))
        #expect(doorDash("New Order").kind == .offer)
        #expect(AlertAdvice.shouldExpectOffer(doorDash("New Order")))
        #expect(AlertAdvice.shouldOpenDriver(doorDash("New Order"), onShift: true, busy: false))
    }

    @Test func productOfferAlertWordingStillCounts() {
        // Already used by DashIQ as offer-alert classification. Not collected from this phone.
        #expect(DriverAlert.classify("Delivery request nearby", platform: .doorDash) == .offer)
        #expect(DriverAlert.classify("You have an order", platform: .doorDash) == .offer)
        #expect(DriverAlert.classify("Offer available", platform: .doorDash) == .offer)
    }

    @Test func syntheticTapToViewIsNotTreatedAsCollectedWording() {
        // Sample.swift and older tests use these strings. They are synthetic unless a later collection proves otherwise.
        #expect(doorDash("New Order", "Tap to view").kind == .offer, "New Order is the official opportunity name")
        #expect(doorDash("New Order", "Tap to view the details").kind == .offer)
        #expect(!DoorDashAlertFilter.isOfferAlert(title: "Tap to view", body: "the details"), "tap-to-view alone is not offer-alert wording")
    }

    @Test func offerCardDumpsAreNotPushAlerts() {
        for text in Self.offerCards + Self.offerCardLines {
            #expect(!DoorDashAlertFilter.isOfferAlert(title: text, body: ""), "card dump classified as offer: \(text)")
            #expect(doorDash(text).kind != .offer, "card dump classified as offer: \(text)")
        }
        #expect(DoorDashAlertFilter.isOfferAlert(title: "New Order", body: Self.offerCards[0]), "offer-alert wording still counts when card text is also present")
    }

    @Test func promotionsCustomerMessagesAndDashStatusAreIgnored() {
        let noise = [
            doorDash("Peak pay +$3 in Chatswood tonight"),
            doorDash("Bonus available"),
            doorDash("Promo nearby"),
            doorDash("Your customer sent a message"),
            doorDash("Looking for offers"),
            doorDash("You're online"),
        ]
        for alert in noise {
            #expect(alert.kind != .offer && alert.kind != .other, "\(alert.title) treated as \(alert.kind)")
            #expect(!AlertAdvice.shouldExpectOffer(alert), "\(alert.title) started offer capture")
            #expect(!AlertAdvice.shouldOpenDriver(alert, onShift: true, busy: false), "\(alert.title) opened Dasher")
        }
        #expect(doorDash("Peak pay +$3").kind == .promotion)
        #expect(doorDash("Your customer sent a message").kind == .delivery)
        #expect(doorDash("Looking for offers").kind == .status)
    }

    @Test func unknownWordingMustNotLoseAnOrder() {
        let unknown = doorDash("Something new")
        #expect(unknown.kind == .other)
        #expect(AlertAdvice.shouldExpectOffer(unknown), "unknown wording must not lose an order")
        #expect(AlertAdvice.shouldOpenDriver(unknown, onShift: true, busy: false), "unknown wording must not lose an order")
        #expect(!AlertAdvice.shouldOpenDriver(unknown, onShift: false, busy: false))
    }

    @Test func uberClassificationStaysShared() {
        #expect(DriverAlert.classify("Looking for offers", platform: .uber) == .other)
        #expect(DriverAlert(at: now, platform: .uber, title: "Delivery request nearby", body: "").kind == .offer)
        #expect(DriverAlert.classify("New Order\nTap to view") == .offer)
    }

    @Test func cardDumpsDoNotSuggestAShortcutsFilter() {
        let alerts = Self.offerCards.enumerated().map { i, text in
            DriverAlert(at: now.addingTimeInterval(Double(i)), platform: .doorDash, title: text, body: "")
        }
        #expect(AlertAdvice.filterSuggestion(alerts, platform: .doorDash) == nil)
        let offers = (0..<2).map { DriverAlert(at: now.addingTimeInterval(Double($0)), platform: .doorDash, title: "New Order", body: "Offer \($0)") }
        #expect(AlertAdvice.filterSuggestion(offers, platform: .doorDash)?.text == "New Order")
    }
}
