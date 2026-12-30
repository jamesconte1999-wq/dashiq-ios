import Foundation
import Testing
@testable import DashCore

@Suite struct RecognitionTests {
    @Test func singleRestaurantOffer() {
        let o = live(Real.chineseKitchen)
        #expect(o.pay == 10.25 && o.km == 4.2 && o.minutes == 18 && o.stops == 2)
        #expect(o.merchants == ["Lane Cove Chinese Kitchen"])
        #expect(o.pickups == 1 && o.drops == 1 && o.dropsCertain)
        #expect(o.platform == .doorDash, "the card never says DoorDash")
        #expect(o.doubts.isEmpty)
    }
    @Test func pizzaOffer() {
        let o = live(Real.pizza)
        #expect(o.pay == 11 && o.km == 8.8 && o.minutes == 20 && o.merchants == ["I Love Pizza"] && o.drops == 1)
    }
    @Test func shopAndDeliverWithCompoundDuration() {
        let o = live(Real.woolworths)
        #expect(o.pay == 26.85 && o.km == 7 && o.minutes == 74)
        #expect(o.shopping && o.redCard && o.orders == 3 && o.items == 15 && o.units == 21)
        #expect(o.merchants == ["Woolworths"] && o.pickups == 1 && o.drops == 3 && o.dropsCertain)
        #expect(o.platform == .doorDash)
    }
    @Test func twoRestaurantsTwoCustomers() {
        let o = live(Real.stacked)
        #expect(o.pay == 23.5 && o.km == 7.6 && o.minutes == 33)
        #expect(o.merchants == ["Seven Spices Modern Indian Restaurant", "I Love Pizza"], "a wrapped name is one restaurant")
        #expect(o.pickups == 2 && o.drops == 2 && o.dropsCertain)
    }
    @Test func uberBatchFromTribunalExhibit() {
        let o = live(Real.uberBatch, cue: Card.green)
        #expect(o.platform == .uber && o.pay == 21.66 && o.km == 7.4 && o.minutes == 35)
        #expect(o.merchants == ["Rooster & Grill"])
        #expect(!o.addOn)
    }
    @Test func uberAddOnIsNeverTreatedAsAWholeTrip() {
        let o = live(Real.uberAddOn, cue: Card.green)
        #expect(o.addOn && o.pay == 4 && o.km == 12 && o.platform == .uber)
        #expect(o.merchants == ["Friendly Grocer (Hurlstone Park)"])
        #expect(o.doubts.contains("combined trip total"))
    }

    @Test func countdownIsNotTripTime() {
        let now = at("2026-12-30 18:30")
        var card = Real.chineseKitchen
        for (button, extra) in [("Accept", "35"), ("Accept 0:35", nil), ("Accept (35s)", nil), ("Accept", "0:35")] {
            card.button = button; card.countdown = extra
            let r = OfferReader.read(card.boxes, cue: Card.orange)!
            #expect(r.countdown == 35 && r.minutes?.value == 18, "\(button) \(extra ?? "-")")
        }
        #expect(abs(live(Real.chineseKitchen, at: now).expires!.timeIntervalSince(now) - 35.4) < 0.1)
    }
    @Test(arguments: [("1 hr 14 min", 74.0), ("1h 14m", 74), ("1 hour 5 mins", 65), ("2 hrs", 120), ("45 min", 45), ("10-20 min", 20), ("1 hr 14 mins total", 74)])
    func durations(_ text: String, _ expected: Double) { #expect(OfferReader.minutes(text) == [expected]) }

    @Test(arguments: [("A$10.25", 10.25), ("$7,50", 7.5), ("AS10.25", 10.25), ("A$ 26.85", 26.85), ("$ 12", 12), ("A$1025", 10.25), ("$21.66", 21.66), ("$8.5", 8.5)])
    func money(_ text: String, _ expected: Double) { #expect(OfferReader.money(text)?.value == expected) }
    @Test func repairedMoneyIsLessTrusted() {
        var card = Real.chineseKitchen
        card.payout = "A$1025"
        #expect(OfferReader.read(card.boxes)!.pay!.confidence < 0.6)
    }

    @Test func mapLabelsNeverBecomeRestaurants() {
        var card = Real.chineseKitchen
        card.map = ["Thai Riffic", "Sushi Hub", "McDonald's", "4.2 km", "$5.00"]
        let r = OfferReader.read(card.boxes, cue: Card.orange)!
        #expect(r.merchants.map(\.name) == ["Lane Cove Chinese Kitchen"])
        #expect(r.pay?.value == 10.25 && r.km?.value == 4.2)
        #expect(r.labels.count == 6)
    }
    @Test func misplacedDecimalIsCaughtBySpeed() {
        var card = Real.chineseKitchen
        card.body[0] = "2 stops  •  42 km  •  18 min"
        let km = OfferReader.read(card.boxes)!.km!
        #expect(km.value == 4.2 && km.confidence <= 0.5)
    }
    @Test func splitBoxesOnOneRow() {
        var boxes = Real.chineseKitchen.boxes.filter { !$0.text.contains("stops") }
        for (i, t) in ["2 stops", "4.2 km", "18 min"].enumerated() { boxes.append(TextBox(t, box: Box(0.06 + Double(i) * 0.2, 0.575, 0.15, 0.016))) }
        let r = OfferReader.read(boxes, cue: Card.orange)!
        #expect(r.stops?.value == 2 && r.km?.value == 4.2 && r.minutes?.value == 18)
    }

    @Test func ordinaryScreensAreNotOffers() {
        let bank = [TextBox("$1,240.55", box: Box(0.1, 0.2, 0.4, 0.05)), TextBox("Accept", box: Box(0.4, 0.8, 0.2, 0.02)), TextBox("Terms and conditions", box: Box(0.1, 0.5, 0.5, 0.02))]
        #expect(OfferReader.read(bank)?.usable != true)
        let stats = [TextBox("Acceptance rate 62%", box: Box(0.1, 0.6, 0.5, 0.02)), TextBox("$148.20", box: Box(0.1, 0.2, 0.4, 0.05)), TextBox("12.4 km", box: Box(0.1, 0.4, 0.4, 0.02))]
        #expect(OfferReader.read(stats) == nil)
        var list = Real.chineseKitchen.boxes
        list.append(TextBox("Match", box: Box(0.4, 0.62, 0.2, 0.02)))
        #expect(OfferReader.read(list) == nil, "a list of several offers must not be blended")
    }
    @Test func unknownPlatformStaysUnknown() {
        let card = Card(payout: "$12.00", body: ["3.1 km", "15 min", "Thai Pothong", "294 King St, Newtown"], countdown: nil, decline: nil)
        #expect(OfferReader.read(card.boxes)!.platform.value == .unknown)
        #expect(OfferReader.read(card.boxes, expecting: .uber)!.platform.value == .unknown, "a notification alone is not proof")
    }

    @Test func stopArithmetic() {
        func r(_ stops: Int?, _ orders: Int? = nil, _ pickups: Int? = nil, _ drops: Int? = nil, _ merchants: Int = 1, _ shop: Bool = false) -> StopCounts {
            .resolve(stops: stops, orders: orders, pickups: pickups, drops: drops, merchants: merchants, shopping: shop)
        }
        #expect(r(2) == .init(pickups: 1, drops: 1, certain: true))
        #expect(r(4, 3) == .init(pickups: 1, drops: 3, certain: true))
        #expect(r(4, nil, nil, nil, 2) == .init(pickups: 2, drops: 2, certain: true))
        #expect(r(4, 2) == .init(pickups: 2, drops: 2, certain: true), "one restaurant name was missed")
        #expect(r(3).drops == 2 && !r(3).certain, "one name and three stops could be either")
        #expect(r(nil, 2) == .init(pickups: 1, drops: 2, certain: false))
    }
}

@Suite struct TrackerTests {
    let now = at("2026-12-30 18:30")
    func t(_ s: Double) -> Date { now.addingTimeInterval(s) }

    @Test func oneClearFrameIsEnough() {
        var k = OfferTracker()
        let events = k.ingest(OfferReader.read(Real.chineseKitchen.boxes, cue: Card.orange), at: t(0))
        guard case .confirmed(let o)? = events.first else { Issue.record("static screenshots deliver a single frame"); return }
        #expect(o.pay == 10.25)
    }
    @Test func weakFrameNeedsASecond() {
        var k = OfferTracker(), card = Real.chineseKitchen
        card.payoutConfidence = 0.5
        let first = k.ingest(OfferReader.read(card.boxes), at: t(0))
        #expect(first.isEmpty && k.isUndecided)
        let second = k.ingest(OfferReader.read(card.boxes), at: t(0.4))
        #expect(second.count == 1)
    }
    @Test func nameWobbleDoesNotRepeatTheAnnouncement() {
        var k = OfferTracker(), wobble = Real.chineseKitchen
        wobble.body[1] = "Lane Cove Chinese Kitchcn"
        var confirmed = 0
        for i in 0..<8 {
            for e in k.ingest(OfferReader.read((i % 2 == 0 ? Real.chineseKitchen : wobble).boxes, cue: Card.orange), at: t(Double(i) * 0.5)) { if case .confirmed = e { confirmed += 1 } }
        }
        #expect(confirmed == 1 && k.live!.merchants.count == 1)
    }
    @Test func singleMisreadIsOutvoted() {
        var k = OfferTracker(), bad = Real.chineseKitchen
        bad.payout = "A$18.25"; bad.body[0] = "2 stops • 4.7 km • 18 min"
        for (i, card) in [Real.chineseKitchen, Real.chineseKitchen, bad, Real.chineseKitchen].enumerated() { _ = k.ingest(OfferReader.read(card.boxes, cue: Card.orange), at: t(Double(i))) }
        #expect(k.live!.pay == 10.25 && k.live!.km == 4.2)
    }
    @Test func newOfferReplacesOldOne() {
        var k = OfferTracker()
        _ = k.ingest(OfferReader.read(Real.chineseKitchen.boxes, cue: Card.orange), at: t(0))
        let first = k.ingest(OfferReader.read(Real.pizza.boxes, cue: Card.orange), at: t(1))
        let second = k.ingest(OfferReader.read(Real.pizza.boxes, cue: Card.orange), at: t(1.5))
        #expect(first.isEmpty && second.count == 2 && k.live!.pay == 11)
    }
    @Test func lookingAwayDoesNotDuplicate() {
        var k = OfferTracker()
        _ = k.ingest(OfferReader.read(Real.pizza.boxes, cue: Card.orange), at: t(0))
        let id = k.live!.id
        let glance = k.ingest(nil, at: t(1)), away = k.ingest(nil, at: t(2))
        #expect(glance.isEmpty && away.count == 1)
        _ = k.ingest(OfferReader.read(Real.pizza.boxes, cue: Card.orange), at: t(9))
        #expect(k.live!.id == id)
    }
    @Test func countdownDecidesExpiry() {
        for (gone, expected) in [(12.0, OfferTracker.Ending.left), (35.0, .expired)] {
            var k = OfferTracker()
            _ = k.ingest(OfferReader.read(Real.pizza.boxes, cue: Card.orange), at: t(0))
            guard case .ended(_, let why)? = k.close(at: t(gone)).first else { Issue.record("no ending"); return }
            #expect(why == expected)
        }
    }
    @Test func samplingSavesPowerAndReactsFast() {
        var p = SamplingPolicy()
        let quiet = [UInt8](repeating: 40, count: 288)
        var changed = quiet; changed[200] = 180
        func ask(_ time: Double, _ print: [UInt8], button: Bool = false, undecided: Bool = false) -> Bool {
            p.shouldRead(at: time, fingerprint: print, button: button, undecided: undecided, tracking: undecided, expecting: false)
        }
        let start = ask(0, quiet), still = (1..<50).filter { ask(Double($0) * 0.1, quiet) }
        #expect(start && still.isEmpty, "an unchanged screen costs nothing")
        let button = ask(5.3, changed, button: true), again = ask(5.65, changed, button: true, undecided: true)
        #expect(button, "an Accept button is read at once")
        #expect(again, "and again if still unsure")
        p.heat = .critical
        let hot = ask(60, quiet, button: true, undecided: true)
        #expect(!hot && p.reads == 3)
    }
}

/// Draws a card at the resolution the phone analyses.
struct Canvas {
    var grid: PixelGrid
    init(width: Int = 196, height: Int = 425, _ colour: (UInt8, UInt8, UInt8)) {
        grid = PixelGrid(width: width, height: height, rgb: (0..<width * height).flatMap { _ in [colour.0, colour.1, colour.2] })
    }
    mutating func set(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
        guard x >= 0, y >= 0, x < grid.width, y < grid.height else { return }
        let i = (y * grid.width + x) * 3
        grid.rgb[i] = c.0; grid.rgb[i + 1] = c.1; grid.rgb[i + 2] = c.2
    }
    mutating func disc(_ x: Double, _ y: Double, _ r: Double, _ c: (UInt8, UInt8, UInt8)) {
        for py in Int(y - r)...Int(y + r + 1) { for px in Int(x - r)...Int(x + r + 1) where hypot(Double(px) - x, Double(py) - y) <= r { set(px, py, c) } }
    }
    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: (UInt8, UInt8, UInt8)) { for py in y..<y + h { for px in x..<x + w { set(px, py, c) } } }
    mutating func line(_ a: (Double, Double), _ b: (Double, Double), _ c: (UInt8, UInt8, UInt8)) {
        let n = Int(max(abs(a.0 - b.0), abs(a.1 - b.1))) + 1
        for i in 0...n { let t = Double(i) / Double(n); set(Int(a.0 + (b.0 - a.0) * t), Int(a.1 + (b.1 - a.1) * t), c); set(Int(a.0 + (b.0 - a.0) * t) + 1, Int(a.1 + (b.1 - a.1) * t), c) }
    }
}

@Suite struct SceneTests {
    static let white: (UInt8, UInt8, UInt8) = (255, 255, 255), blue: (UInt8, UInt8, UInt8) = (40, 120, 250)

    /// Projects real coordinates the way a north-up map does, so the solver can be checked against known answers.
    static func scene(me: Point, pickups: [Point], drops: [Point], width metres: Double, shift: (Double, Double) = (0.5, 0.25)) -> PixelGrid {
        var c = Canvas((28, 31, 36))
        let all = [me] + pickups + drops
        let mid = Point(lat: all.map(\.lat).reduce(0, +) / Double(all.count), lon: all.map(\.lon).reduce(0, +) / Double(all.count))
        func px(_ p: Point) -> (Double, Double) {
            let o = mid.offset(to: p)
            return ((o.east / metres + shift.0) * 196, shift.1 * 425 - o.north / metres * 196)
        }
        let path = all.map(px)
        for (a, b) in zip(path, path.dropFirst()) { c.line(a, b, white) }
        c.disc(path[0].0, path[0].1, 4, white); c.disc(path[0].0, path[0].1, 3, blue)
        for p in path.dropFirst() { c.disc(p.0, p.1, 6, white); c.rect(Int(p.0) - 1, Int(p.1) - 1, 2, 3, (30, 30, 30)) }
        c.rect(8, 364, 180, 23, (235, 48, 12))
        return c.grid
    }
    let me = Point(lat: -33.7969, lon: 151.1832), kitchen = Point(lat: -33.8147, lon: 151.1690), door = Point(lat: -33.8060, lon: 151.1560)

    @Test func findsTheAcceptButton() {
        let g = Self.scene(me: me, pickups: [kitchen], drops: [door], width: 6000)
        let cue = SceneCue(g)
        #expect(cue.button?.tint == .orangeRed && abs(cue.button!.box.midY - 0.883) < 0.01)
        #expect(SceneCue(Canvas((28, 31, 36)).grid).button == nil)
        var drained = Canvas((28, 31, 36)); drained.rect(8, 364, 60, 23, (235, 48, 12))
        #expect(SceneCue(drained.grid).button != nil, "a half-elapsed countdown still counts")
        var sunset = Canvas((240, 90, 40)); sunset.rect(0, 0, 10, 10, Self.white)
        #expect(SceneCue(sunset.grid).button == nil, "an orange photo is not a button")
    }
    @Test func findsDotAndPinsButNotRouteLines() {
        let m = MapMarks(Self.scene(me: me, pickups: [kitchen], drops: [door], width: 6000), mapBottom: 0.45)
        #expect(m.you != nil && m.pins.count == 2)
    }
    @Test func pinpointsTheCustomer() {
        let g = Self.scene(me: me, pickups: [kitchen], drops: [door], width: 6000)
        let s = MapSolver.solve(MapMarks(g, mapBottom: 0.45), aspect: 425.0 / 196, me: me, pickups: [kitchen], drops: 1)
        #expect(s != nil && s!.drops.count == 1 && s!.drops[0].km(to: door) < 0.12, "off by \((s?.drops.first?.km(to: door) ?? 9) * 1000) m")
        #expect(s!.radius < 300)
    }
    @Test func worksAcrossTheServiceArea() {
        let places = ["Chatswood", "Artarmon", "Willoughby", "Crows Nest", "Greenwich", "North Ryde", "Lane Cove"].compactMap { n in Gazetteer.bundled.suburbs.first { $0.name == n }?.point }
        var good = 0, total = 0
        for a in places { for b in places { for c in places where a != b && b != c && a != c {
            total += 1
            let span = max(a.km(to: b), b.km(to: c), a.km(to: c)) * 1000 * 1.5
            let g = Self.scene(me: a, pickups: [b], drops: [c], width: span)
            if let s = MapSolver.solve(MapMarks(g, mapBottom: 0.5), aspect: 425.0 / 196, me: a, pickups: [b], drops: 1), let d = s.drops.first, d.km(to: c) * 1000 < max(220, s.radius * 1.3) { good += 1 }
        } } }
        #expect(Double(good) / Double(total) > 0.9, "\(good) of \(total)")
    }
    @Test func unrelatedPinsAreRejected() {
        let marks = MapMarks(you: .init(x: 0.5, y: 0.2, kind: .place), pins: [.init(x: 0.9, y: 0.1, kind: .place), .init(x: 0.8, y: 0.12, kind: .place)])
        let s = MapSolver.solve(marks, aspect: 2.17, me: me, pickups: [Point(lat: -33.83, lon: 151.13)], drops: 1)
        #expect(s == nil, "pins on the wrong side of the dot cannot be the restaurant")
    }
}

/// Synthetic Dasher stage screens. Pickup names come from the four reported offers; the owner did not supply
/// photographs of pickup, completion or earnings screens.
enum StageScreen {
    static func boxes(_ lines: [(String, Double)]) -> [TextBox] {
        lines.enumerated().map { i, line in TextBox(line.0, box: Box(0.08, 0.12 + Double(i) * 0.055, 0.8, line.1)) }
    }
    static func pickup(_ merchants: [(String, String)], extra: [String] = ["Confirm pickup"]) -> [TextBox] {
        var lines: [(String, Double)] = [("9:41", 0.016)]
        for (name, address) in merchants {
            lines.append((name, 0.022))
            lines.append((address, 0.016))
        }
        lines.append(("Order for Sam", 0.016))
        for e in extra { lines.append((e, 0.02)) }
        return boxes(lines)
    }
    static let chinesePickup = pickup([("Lane Cove Chinese Kitchen", "105 Burns Bay Rd, Lane Cove")])
    static let pizzaPickup = pickup([("I Love Pizza", "34 Willoughby Rd, Crows Nest")])
    static let woolworthsPickup = pickup([("Woolworths", "150 Pacific Hwy, Lane Cove")], extra: ["Start shopping", "Receipt photo"])
    static let stackedPickup = boxes([
        ("9:41", 0.016),
        ("Seven Spices Modern Indian", 0.022),
        ("Restaurant", 0.022),
        ("12 Longueville Rd, Lane Cove", 0.016),
        ("I Love Pizza", 0.022),
        ("34 Willoughby Rd, Crows Nest", 0.016),
        ("Order for Sam", 0.016),
        ("Confirm pickup", 0.02),
    ])
    static func completion(amount: String? = nil, time: String? = nil, extra: [String] = []) -> [TextBox] {
        var lines: [(String, Double)] = [("Delivery complete!", 0.028)]
        if let time { lines.append((time, 0.018)) }
        if let amount { lines.append((amount, 0.05)) }
        lines.append(("Nice work", 0.02))
        for e in extra { lines.append((e, 0.016)) }
        return boxes(lines)
    }
    static func earnings(_ amount: String, extra: [String] = ["You've earned", "This delivery"]) -> [TextBox] {
        boxes(([("Delivery Completed", 0.028), (amount, 0.055)] + extra.map { ($0, 0.018) }).map { $0 })
    }
}

@Suite struct StageTests {
    func boxes(_ lines: [String]) -> [TextBox] { lines.enumerated().map { TextBox($1, box: Box(0.1, 0.1 + Double($0) * 0.05, 0.6, $1.contains("$") ? 0.05 : 0.02)) } }
    @Test func recognisesStages() {
        #expect(StageReading.read(boxes(["Looking for offers", "Chatswood"]))?.stage == .waiting)
        #expect(StageReading.read(boxes(["Pick up by 6:45 PM", "I Love Pizza", "Arrived at store"]))?.stage == .toPickup)
        #expect(StageReading.read(boxes(["Order for Sam", "Confirm pickup"]))?.stage == .atPickup)
        #expect(StageReading.read(boxes(["Leave it at the door", "Complete delivery"]))?.stage == .atDropoff)
        let done = StageReading.read(boxes(["Delivery complete!", "$12.40", "Nice work"]))
        #expect(done?.stage == .completed && done?.amount == 12.4)
        #expect(done?.completedAt == nil, "a completion screen with no printed time stays empty")
        #expect(StageReading.read(boxes(["Settings", "Wi-Fi"])) == nil)
    }
    @Test func realOfferCardsAreNotStageScreens() {
        for card in [Real.chineseKitchen, Real.pizza, Real.woolworths, Real.stacked] {
            #expect(OfferReader.read(card.boxes, cue: Card.orange)?.usable == true)
            #expect(StageReading.read(card.boxes) == nil, "\(card.payout) is an offer card")
        }
    }
    @Test func pickupScreensNameTheReportedMerchants() {
        let kitchen = StageReading.read(StageScreen.chinesePickup)!
        #expect(kitchen.stage == .atPickup && kitchen.merchants == ["Lane Cove Chinese Kitchen"] && kitchen.place == "105 Burns Bay Rd, Lane Cove")
        let pizza = StageReading.read(StageScreen.pizzaPickup)!
        #expect(pizza.stage == .atPickup && pizza.merchants == ["I Love Pizza"])
        let shop = StageReading.read(StageScreen.woolworthsPickup)!
        #expect(shop.stage == .atPickup && shop.merchants == ["Woolworths"] && shop.place == "150 Pacific Hwy, Lane Cove")
        let stacked = StageReading.read(StageScreen.stackedPickup)!
        #expect(stacked.stage == .atPickup)
        #expect(stacked.merchants.contains { Names.similarity($0, "Seven Spices Modern Indian Restaurant") > 0.8 })
        #expect(stacked.merchants.contains { Names.similarity($0, "I Love Pizza") > 0.8 })
        #expect(StageReading.read(boxes(["Pick up by 6:45 PM", "I Love Pizza", "Arrived at store"]))?.merchants == ["I Love Pizza"])
    }
    @Test func completionTimeIsReadOnlyWhenPrinted() {
        let timed = StageReading.read(StageScreen.completion(amount: "$12.40", time: "Completed at 6:45 PM"))!
        #expect(timed.stage == .completed && timed.amount == 12.4)
        #expect(timed.completedAt?.hour == 18 && timed.completedAt?.minute == 45)
        #expect(timed.completedAt?.day == nil && timed.completedAt?.year == nil, "a clock without a date must not invent one")
        let dated = StageReading.read(StageScreen.completion(time: "Delivered at 6:45 PM", extra: ["30 December 2026"]))!
        #expect(dated.completedAt?.hour == 18 && dated.completedAt?.day == 30 && dated.completedAt?.month == 12 && dated.completedAt?.year == 2026)
        let bare = StageReading.read(StageScreen.completion())!
        #expect(bare.stage == .completed && bare.amount == nil && bare.completedAt == nil)
        let statusBar = StageReading.read(boxes(["Delivery complete!", "9:41", "Nice work"]))!
        #expect(statusBar.completedAt == nil, "the status-bar clock is not a completion time")
        let deadline = StageReading.read(boxes(["Delivery complete!", "Pick up by 6:45 PM"]))!
        #expect(deadline.completedAt == nil, "a pickup deadline is not a completion time")
    }
    @Test func finalEarningsAmountIsReadWhenClear() {
        let earned = StageReading.read(StageScreen.earnings("A$10.25"))!
        #expect(earned.stage == .completed && earned.amount == 10.25)
        let split = StageReading.read([
            TextBox("Delivery Completed", box: Box(0.1, 0.15, 0.6, 0.03)),
            TextBox("A$10.25", box: Box(0.1, 0.25, 0.4, 0.055)),
            TextBox("DoorDash pay", box: Box(0.1, 0.35, 0.4, 0.018)),
            TextBox("A$8.00", box: Box(0.1, 0.40, 0.3, 0.02)),
            TextBox("Customer tip", box: Box(0.1, 0.45, 0.4, 0.018)),
            TextBox("A$2.25", box: Box(0.1, 0.50, 0.3, 0.02)),
        ])!
        #expect(split.amount == 10.25, "the tall trip total wins over the breakdown")
        let repaired = StageReading.read(boxes(["Delivery complete!", "A$1025", "Nice work"]))
        #expect(repaired?.amount == nil, "a lost decimal is not a reliable earnings figure")
        let disagree = [
            TextBox("Delivery complete!", box: Box(0.1, 0.2, 0.6, 0.03)),
            TextBox("A$10.25", box: Box(0.1, 0.3, 0.3, 0.05)),
            TextBox("A$11.00", box: Box(0.1, 0.4, 0.3, 0.05)),
        ]
        #expect(StageReading.read(disagree)?.amount == nil, "two equally large amounts are not a single trip total")
    }
    @Test func lookalikesDoNotCompleteATrip() {
        #expect(StageReading.read(boxes(["Earnings history", "This week", "A$148.20", "You've earned"])) == nil)
        #expect(StageReading.read(boxes(["Weekly summary", "A$412.00", "12 deliveries", "You've earned"])) == nil)
        #expect(StageReading.read(boxes(["Challenges", "Complete 8 deliveries", "A$20.00 bonus"])) == nil)
        #expect(StageReading.read(boxes(["This dash", "A$64.10", "You've earned"])) == nil)
        #expect(StageReading.read(boxes(["Acceptance rate 62%", "A$148.20", "12.4 km"])) == nil)
        let stillDone = StageReading.read(boxes(["Delivery complete!", "A$10.25", "You've earned", "This delivery"]))
        #expect(stillDone?.stage == .completed && stillDone?.amount == 10.25)
    }
    @Test func readsBusyLabelsOnlyNextToASuburb() {
        let seen = [TextBox("Very busy", box: Box(0.4, 0.3, 0.2, 0.02)), TextBox("Chatswood", box: Box(0.4, 0.33, 0.2, 0.02)), TextBox("+$3.00", box: Box(0.62, 0.3, 0.1, 0.02))]
        let s = PlatformSignal.read(seen, at: at("2026-12-30 18:30"))
        #expect(s.count == 1 && s[0].level == .veryBusy && s[0].place.name == "Chatswood" && s[0].extra == 3)
        #expect(PlatformSignal.read([TextBox("Very busy", box: Box(0.4, 0.3, 0.2, 0.02))], at: Date()).isEmpty)
    }
}
