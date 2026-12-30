import Foundation
import Testing
@testable import DashCore

func offer(_ pay: Double, _ km: Double, _ minutes: Double?, merchants: [String] = ["I Love Pizza"], platform: Platform = .doorDash) -> LiveOffer {
    var o = LiveOffer()
    o.pay = pay; o.km = km; o.minutes = minutes; o.merchants = merchants; o.platform = platform; o.pickups = merchants.count; o.dropsCertain = true
    return o
}
func done(_ pay: Double, _ minutes: Double, at d: Date, actual: Double? = nil, wait: Double? = nil, merchant: String = "I Love Pizza", platform: Platform = .doorDash, origin: Point? = .chatswood) -> Offer {
    var o = Offer(offered: pay, km: 3, minutes: minutes)
    o.date = d; o.status = .completed; o.platform = platform; o.merchants = [merchant]; o.actualMinutes = actual ?? minutes; o.waitMinutes = wait
    o.milestones.accepted = d; o.finished = d.addingTimeInterval((actual ?? minutes) * 60); o.origin = origin
    return o
}
let lane = Point(lat: -33.8155, lon: 151.1665)

@Suite struct DecisionTests {
    @Test func reservationIsTheFixedPoint() {
        // Two offers an hour, always $20 for 30 minutes: 60/2 waiting + 30 riding = $20 an hour.
        #expect(abs(Reservation.solve(offersPerHour: 2, payoffs: [.init(net: 20, minutes: 30)]) - 20) < 0.05)
        let mixed = [Reservation.Payoff(net: 20, minutes: 30), .init(net: 5, minutes: 40)]
        // Accepting the bad half would earn (20+5)/2 per (30 wait + 35 ride); skipping it earns 20 per (60 + 30).
        #expect(abs(Reservation.solve(offersPerHour: 2, payoffs: mixed) - 20.0 / 1.5) < 0.05)
        #expect(Reservation.solve(offersPerHour: 6, payoffs: mixed) > Reservation.solve(offersPerHour: 1, payoffs: mixed), "busier means pickier")
    }
    @Test func ranksTheRealOffersSensibly() {
        let c = context()
        func a(_ card: Card) -> Assessment { Analyst(router: shared).picture(live(card), journal: Journal(), context: c).assessment }
        let kitchen = a(Real.chineseKitchen), pizza = a(Real.pizza), shop = a(Real.woolworths), stack = a(Real.stacked)
        #expect(stack.surplus > pizza.surplus, "$23.50 in 33 min beats $11 for 8.8 km")
        #expect(pizza.verdict <= .close, "8.8 km for $11 is under the per-kilometre floor")
        #expect(kitchen.verdict >= .close && stack.verdict >= .good)
        #expect(shop.hourly.mid < 30, "over an hour of shopping for $26.85")
        for x in [kitchen, pizza, shop, stack] { #expect(x.hourly.low <= x.hourly.mid && x.hourly.mid <= x.hourly.high && !x.reasons.isEmpty) }
    }
    @Test func advertisedTimeIsNotCountedTwice() {
        let c = context()
        let a = Decision.assess(offer(15, 3, 25), context: c)
        #expect(a.minutes.mid > 18 && a.minutes.mid < 30, "waiting is already inside the advertised 25 min, got \(a.minutes.mid)")
    }
    @Test func learnsSlowRestaurantsAndSlowEstimates() {
        var j = Journal()
        let now = at("2026-12-30 18:30")
        for i in 1...8 { j.offers.append(done(12, 20, at: now.addingTimeInterval(Double(-i) * 86400), actual: 30, wait: 16, merchant: "Slow Wok")) }
        let slow = Decision.assess(offer(12, 3, 20, merchants: ["Slow Wok"]), context: context(journal: j)), fresh = Decision.assess(offer(12, 3, 20, merchants: ["Slow Wok"]), context: context())
        #expect(slow.minutes.mid > fresh.minutes.mid * 1.2)
        #expect(slow.reasons.contains { $0.text.contains("Slow Wok usually takes") })
    }

    func headingHome(to drop: Point, pay: Double = 12, finish: Date? = nil) -> Assessment {
        var j = Journal(); j.learn("I Love Pizza", at: Point(lat: -33.7990, lon: 151.1800))
        let c = context(.home, home: lane, journal: j) { $0.finishBy = finish }
        return Decision.assess(offer(pay, 4, 20), pickups: [j.learned("I Love Pizza", near: .chatswood)!], belief: .around(drop, radius: 200, method: .pins), context: c)
    }
    @Test func headingHomePrefersOffersThatEndNearHome() {
        let toward = headingHome(to: lane.moved(east: 200, north: 200)), away = headingHome(to: Point(lat: -33.760, lon: 151.205))
        #expect(toward.homeGain! > 5 && away.homeGain! < -5)
        #expect(toward.verdict >= .good && away.verdict <= .close)
        let rich = headingHome(to: Point(lat: -33.760, lon: 151.205), pay: 19)
        #expect(rich.verdict < toward.verdict, "a bigger payout that strands you must not win")
        #expect(toward.reasons.contains { $0.text.contains("closer to home") })
    }
    @Test func finishTimeIsRespected() {
        let now = at("2026-12-30 18:30")
        #expect(headingHome(to: lane, finish: now.addingTimeInterval(15 * 60)).verdict == .skip)
        #expect(headingHome(to: lane, finish: now.addingTimeInterval(120 * 60)).verdict >= .good)
    }
    @Test func unknownDropIsReportedAsARange() {
        var j = Journal(); j.learn("I Love Pizza", at: Point(lat: -33.7990, lon: 151.1800))
        let c = context(.home, home: lane, journal: j)
        let p = Analyst(router: shared).picture(offer(14, 5, 22), journal: j, context: c)
        #expect(p.belief.method == .ring && p.assessment.homeAfter!.high - p.assessment.homeAfter!.low > 8)
        #expect(p.assessment.verdict <= .close, "direction unknown, so no confident yes")
    }
    @Test func comparisonDoesNotInventAWinner() {
        let c = context()
        let a = offer(12, 3, 20), b = offer(12.1, 3, 20, platform: .uber), big = offer(24, 4, 26, platform: .uber)
        func pair(_ o: LiveOffer) -> (LiveOffer, Assessment) { (o, Decision.assess(o, context: c)) }
        #expect(Decision.compare(pair(a), pair(b)).winner == nil)
        #expect(Decision.compare(pair(a), pair(big)).winner == big.id)
    }
    @Test func speechLeadsWithTheVerdict() {
        let o = live(Real.stacked), a = Decision.assess(o, context: context())
        let s = Voice.offer(o, a, mode: .maximise)
        #expect(s.hasPrefix("DoorDash. \(a.verdict.title). ") && s.contains("2 drops") && s.count < 110)
        #expect(Voice.offer(live(Real.uberAddOn, cue: Card.green), a, mode: .maximise) == "Uber add-on. 4 dollars more. Check the combined trip.")
    }
}

@Suite struct LessonsArrivalTests {
    let now = at("2026-12-30 18:30")
    let prefs = Preferences()

    /// One watched hour in Chatswood with six readable offers, then silence.
    func watchedHour() -> Journal {
        var j = Journal()
        let start = now.addingTimeInterval(-7200), end = now.addingTimeInterval(-3600)
        j.waits = [Wait(point: .chatswood, start: start, end: end, watched: true)]
        for k in 0..<6 {
            var o = done(12, 20, at: start.addingTimeInterval(Double(k) * 400 + 60))
            o.status = .declined
            j.offers.append(o)
        }
        return j
    }
    func lessons(_ j: Journal) -> Lessons { Lessons(j, preferences: prefs, now: now) }

    @Test func arrivalUsesWatchedWaitingOnly() {
        let learned = lessons(watchedHour())
        #expect(abs(learned.arrival - 4.2) < 0.001, "six offers in one watched hour, got \(learned.arrival)")
        #expect(learned.offersSeen == 6 && learned.payoffs.count == 6)
    }
    @Test func blindWaitingDoesNotLowerTheBar() {
        let watched = lessons(watchedHour())
        var blind = watchedHour()
        blind.waits.append(Wait(point: .chatswood, start: now.addingTimeInterval(-3500), end: now, watched: false))
        let after = lessons(blind)
        #expect(abs(after.arrival - watched.arrival) < 0.001, "screen reading was off, so those hours are not waiting evidence")
        #expect(after.offersSeen == watched.offersSeen)
        #expect(abs(after.worth(target: 35) - watched.worth(target: 35)) < 0.001)
    }
    @Test func offersSeenOnATripDoNotRaiseArrival() {
        let watched = lessons(watchedHour())
        var trip = watchedHour()
        let during = now.addingTimeInterval(-3000)
        for k in 0..<8 {
            var o = done(8, 18, at: during.addingTimeInterval(Double(k) * 120))
            o.status = .declined
            trip.offers.append(o)
        }
        let after = lessons(trip)
        #expect(after.offersSeen == 6 && after.payoffs.count == 6)
        #expect(abs(after.arrival - watched.arrival) < 0.001, "cards while delivering say nothing about waiting, got \(after.arrival)")
        #expect(abs(after.worth(target: 35) - watched.worth(target: 35)) < 0.001)
    }
    @Test func offersDuringUnwatchedHoursAreIgnored() {
        var j = watchedHour()
        let blindStart = now.addingTimeInterval(-3500)
        j.waits.append(Wait(point: .chatswood, start: blindStart, end: now, watched: false))
        var sneaky = done(30, 15, at: blindStart.addingTimeInterval(120))
        sneaky.status = .declined
        j.offers.append(sneaky)
        let learned = lessons(j)
        #expect(learned.offersSeen == 6 && abs(learned.arrival - 4.2) < 0.001)
        #expect(learned.payoffs.allSatisfy { $0.net == 12 })
    }
    @Test func importedWaitsWithoutAFlagStillCount() {
        var j = watchedHour()
        j.waits[0].watched = nil
        let learned = lessons(j)
        #expect(abs(learned.arrival - 4.2) < 0.001 && learned.offersSeen == 6)
    }
    @Test func waitBoundarySlackMatchesDemand() {
        var j = watchedHour()
        let end = j.waits[0].end
        var late = done(12, 20, at: end.addingTimeInterval(4))
        late.status = .declined
        j.offers.append(late)
        var tooLate = done(12, 20, at: end.addingTimeInterval(8))
        tooLate.status = .declined
        j.offers.append(tooLate)
        let learned = lessons(j)
        #expect(learned.offersSeen == 7, "a card four seconds after the wait still belongs to it")
        #expect(abs(learned.arrival - (7 + 4.5) / 2.5) < 0.001)
    }
    @Test func ledgerWithoutWaitsStillLearnsOffers() {
        var j = Journal()
        for k in 0..<6 { j.offers.append(done(12, 20, at: now.addingTimeInterval(Double(-k) * 600))) }
        let learned = lessons(j)
        #expect(learned.offersSeen == 6 && learned.payoffs.count == 6)
        #expect(abs(learned.arrival - 7) < 0.001, "no waiting clock yet, so the hour prior stays at 1.5 h")
    }
    @Test func onlyUnwatchedWaitsTeachNothing() {
        var j = Journal()
        j.waits = [Wait(point: .chatswood, start: now.addingTimeInterval(-7200), end: now, watched: false)]
        for k in 0..<6 { j.offers.append(done(12, 20, at: now.addingTimeInterval(Double(-k) * 600 - 60))) }
        let learned = lessons(j)
        #expect(learned.offersSeen == 0 && learned.payoffs.isEmpty)
        #expect(abs(learned.arrival - 3) < 0.001, "blind waiting leaves the starter arrival of 3 an hour")
        #expect(abs(learned.worth(target: 35) - Lessons(Journal(), preferences: prefs, now: now).worth(target: 35)) < 0.001)
    }
    @Test func busyWaitingRaisesTheReservation() {
        var quiet = Journal()
        quiet.waits = [Wait(point: .chatswood, start: now.addingTimeInterval(-4 * 3600), end: now, watched: true)]
        var busy = quiet
        for k in 0..<4 { var o = done(14, 20, at: now.addingTimeInterval(Double(-k) * 3000 - 30)); o.status = .declined; quiet.offers.append(o) }
        for k in 0..<16 { var o = done(14, 20, at: now.addingTimeInterval(Double(-k) * 800 - 30)); o.status = .declined; busy.offers.append(o) }
        #expect(lessons(busy).arrival > lessons(quiet).arrival)
        #expect(lessons(busy).worth(target: 35) > lessons(quiet).worth(target: 35), "more offers an hour means a pickier bar")
    }
    @Test func ancientOffersStayOutOfTheReservation() {
        var j = Journal()
        for k in 0..<6 { j.offers.append(done(12, 20, at: now.addingTimeInterval(Double(-k) * 600))) }
        j.offers.append(done(40, 10, at: now.addingTimeInterval(-60 * 86400)))
        let learned = lessons(j)
        #expect(learned.offersSeen == 6 && learned.payoffs.allSatisfy { $0.net == 12 })
    }
}

@Suite struct DemandTests {
    let now = at("2026-12-30 18:30")
    /// Six past Wednesdays of waiting: productive in Chatswood, dead in Greenwich.
    func history() -> Journal {
        var j = Journal()
        let quiet = Gazetteer.bundled.suburbs.first { $0.name == "Greenwich" }!.point
        for week in 1...6 {
            let day = now.addingTimeInterval(Double(-week) * 7 * 86400)
            j.waits.append(Wait(point: .chatswood, start: day.addingTimeInterval(-3600), end: day))
            for k in 0..<5 { j.offers.append(done(13, 20, at: day.addingTimeInterval(Double(-k) * 600 - 60))) }
            j.waits.append(Wait(point: quiet, start: day.addingTimeInterval(600), end: day.addingTimeInterval(3000)))
        }
        return j
    }
    @Test func quietWaitingLowersTheEstimate() {
        let d = Demand(history(), now: now), quiet = Gazetteer.bundled.suburbs.first { $0.name == "Greenwich" }!.point
        let busy = d.rate(at: .chatswood, on: now), dead = d.rate(at: quiet, on: now)
        #expect(busy.mean > 3.5 && dead.mean < 1.2, "\(busy.mean) and \(dead.mean)")
        #expect(busy.evidence == .solid && busy.low < busy.mean && busy.mean < busy.high)
        #expect(d.rate(at: .chatswood, on: at("2026-12-28 10:00")).evidence != .solid, "Wednesday dinner says little about Monday morning")
    }
    @Test func noHistoryIsLabelledAsAPattern() {
        let r = Demand(Journal(), now: now).rate(at: .chatswood, on: now)
        #expect(r.evidence == .pattern && r.high - r.low > r.mean * 0.8)
    }
    @Test func offersDuringATripAreNotWaitingEvidence() {
        var j = history()
        let before = Demand(j, now: now).rate(at: .chatswood, on: now).mean
        for k in 0..<20 { j.offers.append(done(13, 20, at: now.addingTimeInterval(-7 * 86400 + Double(k) * 60 + 7200))) }
        #expect(abs(Demand(j, now: now).rate(at: .chatswood, on: now).mean - before) < 0.01)
    }
    @Test func blindWaitingTeachesNothing() {
        var j = history()
        let before = Demand(j, now: now).rate(at: .chatswood, on: now).mean
        j.waits.append(Wait(point: .chatswood, start: now.addingTimeInterval(-7 * 86400 + 4000), end: now.addingTimeInterval(-7 * 86400 + 11000), watched: false))
        #expect(Demand(j, now: now).rate(at: .chatswood, on: now).mean == before, "screen reading was off, so silence is not evidence")
    }
    @Test func notificationAndCardAreOneOffer() {
        var j = history()
        let before = Demand(j, now: now).rate(at: .chatswood, on: now).mean, o = j.offers[0]
        j.sightings.append(Sighting(time: o.date.addingTimeInterval(-15), point: .chatswood, platform: o.platform))
        #expect(Demand(j, now: now).rate(at: .chatswood, on: now).mean == before)
        j.sightings.append(Sighting(time: o.date.addingTimeInterval(-15), point: .chatswood, platform: .uber))
        #expect(Demand(j, now: now).rate(at: .chatswood, on: now).mean > before)
    }
    @Test func platformSignalFades() {
        let place = Gazetteer.bundled.suburbs.first { $0.name == "Chatswood" }!
        func rate(_ age: Double) -> Double { Demand(history(), now: now, signals: [.init(place: place, level: .veryBusy, extra: nil, at: now.addingTimeInterval(-age))]).rate(at: place.point, on: now).mean }
        let plain = Demand(history(), now: now).rate(at: place.point, on: now).mean
        #expect(rate(60) > plain * 1.3 && rate(3600) < plain * 1.12 && rate(7200) == plain)
    }
    @Test func suggestsMovingOnlyWhenItPays() {
        let j = history(), d = Demand(j, now: now), quiet = Gazetteer.bundled.suburbs.first { $0.name == "Greenwich" }!.point
        let spots = [Place(name: "Chatswood", point: .chatswood), Place(name: "Greenwich", point: quiet)]
        func advise(_ p: Point, left: Double? = nil) -> Advice {
            Positioning.advise(here: p, name: "here", candidates: spots, demand: d, router: shared, payoffs: Lessons(j, preferences: Preferences(), now: now).blended(35),
                               speed: 18, costPerKM: 0, minutesLeft: left, idle: 5, now: now)
        }
        let mid = Point(lat: -33.8130, lon: 151.1850)
        #expect(advise(.chatswood).kind == .stay)
        #expect(advise(mid).kind == .move && advise(mid).place?.name == "Chatswood", "\(advise(mid))")
        #expect(advise(mid, left: 12).kind == .stay, "not worth it with twelve minutes left")
    }
}

@Suite struct MinimumEarningsTests {
    @Test func ratesFollowTheOrder() {
        #expect(MinimumEarnings.rate(on: at("2026-08-16 23:00")) == nil)
        #expect(MinimumEarnings.rate(on: at("2026-12-31 23:59")) == 31.30)
        #expect(MinimumEarnings.rate(on: at("2027-01-01 00:00")) == 31.80)
        #expect(!MinimumEarnings.isCurrent(at("2028-01-02 09:00")))
    }
    @Test func reproducesTheDoorDashWorkedExample() {
        // 40 engaged hours at $1,180 with $150 in tips gives a $72 top-up.
        var rows: [Offer] = []
        for i in 0..<40 { var o = done((1180.0 + 150) / 40, 60, at: at("2026-08-24 00:00").addingTimeInterval(Double(i) * 7200)); o.tip = 150.0 / 40; rows.append(o) }
        let w = MinimumEarnings.week(rows, platform: .doorDash, containing: at("2026-08-26 12:00"))!
        #expect(abs(w.engagedHours - 40) < 0.001 && abs(w.pay - 1180) < 0.01 && abs(w.floor - 1252) < 0.01 && abs(w.shortfall - 72) < 0.01)
    }
    @Test func stackedTripsCountOnce() {
        let a = done(10, 40, at: at("2026-12-29 18:00")), b = done(8, 40, at: at("2026-12-29 18:20"))
        #expect(abs(MinimumEarnings.week([a, b], platform: .doorDash, containing: at("2026-12-29 20:00"))!.engagedHours - 1) < 0.001)
        #expect(MinimumEarnings.week([a, b], platform: .uber, containing: at("2026-12-29 20:00")) == nil)
    }
}

@Suite struct LifecycleTests {
    let now = at("2026-12-30 18:30")
    func t(_ s: Double) -> Date { now.addingTimeInterval(s) }
    let shop = Point(lat: -33.7990, lon: 151.1800)
    func seen(drops: Int = 1) -> Offer {
        var o = Offer(offered: 12, km: 3, minutes: 18)
        o.merchants = ["I Love Pizza"]; o.pickup = shop; o.dropoff = Point(lat: -33.8090, lon: 151.1700); o.drops = drops
        return o
    }
    func reading(_ s: Stage, _ amount: Double? = nil) -> StageReading { StageReading(stage: s, confidence: 0.9, amount: amount) }

    @Test func acceptanceNeedsMatchingEvidence() {
        var l = Lifecycle()
        let o = seen(), left = l.offerLeft(o, ending: .left, me: .chatswood, at: t(0))
        let a = l.screen(reading(.toPickup), text: ["Pick up by 6:45 PM", "I Love Pizza"], at: t(3))
        #expect(left.isEmpty)
        guard case .accept(let id, let why)? = a.first else { Issue.record("\(a)"); return }
        #expect(id == o.id && why.contains("I Love Pizza"))
    }
    @Test func stillWaitingMeansDeclined() {
        var l = Lifecycle()
        _ = l.offerLeft(seen(), ending: .left, me: nil, at: t(0))
        let one = l.screen(reading(.waiting), text: [], at: t(2)), two = l.screen(reading(.waiting), text: [], at: t(4))
        #expect(one.isEmpty, "one frame is not proof")
        guard case .decline? = two.first else { Issue.record("\(two)"); return }
    }
    @Test func silenceBecomesAQuestionNotALog() {
        var l = Lifecycle()
        _ = l.offerLeft(seen(), ending: .left, me: .chatswood, at: t(0))
        let early = l.tick(t(10)), asked = l.tick(t(31)), again = l.tick(t(60)), late = l.tick(t(700))
        #expect(early.isEmpty && asked == [.ask(.accepted)] && again.isEmpty && late.isEmpty && l.pendingOffer == nil)
    }
    @Test func ridingToTheRestaurantOnlyRaisesSuspicion() {
        var l = Lifecycle()
        _ = l.offerLeft(seen(), ending: .left, me: Point(lat: -33.7900, lon: 151.1800), at: t(0))
        let moving = l.location(Point(lat: -33.7955, lon: 151.1800), speed: 5, at: t(60))
        #expect(moving == [.ask(.accepted)], "movement alone must not log an acceptance")
    }
    @Test func expiryIsAutomatic() {
        var l = Lifecycle()
        let o = seen(), gone = l.offerLeft(o, ending: .expired, me: nil, at: t(0))
        #expect(gone == [.expire(o.id)] && l.pendingOffer == nil)
    }
    @Test func gpsMovesTheDeliveryAlong() {
        var l = Lifecycle(), o = seen()
        o.status = .accepted
        l.began(o, at: t(0))
        let a = l.location(shop, speed: 0.2, at: t(300)), b = l.location(shop, speed: 0, at: t(330))
        #expect(a.isEmpty && b == [.reached(.atPickup, "stopped at the restaurant")])
        let c = l.location(shop.moved(east: -250, north: 0), speed: 5, at: t(600)), d = l.location(shop.moved(east: -400, north: 0), speed: 5, at: t(625))
        #expect(c.isEmpty && d == [.reached(.toDropoff, "left the restaurant")])
        let e = l.location(o.dropoff!, speed: 0, at: t(1200)), f = l.location(o.dropoff!, speed: 0, at: t(1295)), g = l.location(o.dropoff!, speed: 0, at: t(1400))
        #expect(e.isEmpty && f == [.ask(.completed)] && g.isEmpty, "asks once, never completes from GPS alone")
    }
    @Test func pickupScreenNamingThePendingMerchantAccepts() {
        let cases: [(Offer, [TextBox])] = [
            {
                var o = seen(); o.merchants = ["Lane Cove Chinese Kitchen"]; o.offered = 10.25; return (o, StageScreen.chinesePickup)
            }(),
            {
                var o = seen(); o.merchants = ["I Love Pizza"]; o.offered = 11; return (o, StageScreen.pizzaPickup)
            }(),
            {
                var o = seen(); o.merchants = ["Woolworths"]; o.offered = 26.85; return (o, StageScreen.woolworthsPickup)
            }(),
            {
                var o = seen(); o.merchants = ["Seven Spices Modern Indian Restaurant", "I Love Pizza"]; o.offered = 23.5; return (o, StageScreen.stackedPickup)
            }(),
        ]
        for (offer, boxes) in cases {
            var l = Lifecycle()
            _ = l.offerLeft(offer, ending: .left, me: .chatswood, at: t(0))
            let reading = StageReading.read(boxes)!
            let named = offer.merchants.contains { m in reading.merchants.contains { Names.similarity($0, m) > 0.8 } }
            #expect(named, "\(offer.merchants) vs \(reading.merchants)")
            let actions = l.screen(reading, text: boxes.map(\.text), at: t(3))
            guard case .accept(let id, let why)? = actions.first else { Issue.record("\(offer.merchants) \(actions)"); continue }
            #expect(id == offer.id && why.contains(offer.merchants.first!))
        }
    }
    @Test func pickupScreenForADifferentRestaurantDoesNotAccept() {
        var l = Lifecycle()
        _ = l.offerLeft(seen(), ending: .left, me: .chatswood, at: t(0))
        let reading = StageReading.read(StageScreen.chinesePickup)!
        let first = l.screen(reading, text: StageScreen.chinesePickup.map(\.text), at: t(3))
        let second = l.screen(reading, text: StageScreen.chinesePickup.map(\.text), at: t(5))
        #expect(first.isEmpty && second.isEmpty, "a mismatched pickup screen is not proof")
        #expect(l.pendingOffer != nil)
        let asked = l.tick(t(31))
        #expect(asked == [.ask(.accepted)])
    }
    @Test func lookalikeScreensDoNotFinishATrip() {
        var l = Lifecycle()
        l.began(seen(), at: t(0))
        l.move(to: .atDropoff, at: t(10))
        for lines in [["Earnings history", "This week", "A$12.00", "You've earned"], ["Weekly summary", "A$12.00"], ["Challenges", "Complete 8 deliveries", "A$20.00"]] {
            let boxes = lines.enumerated().map { TextBox($1, box: Box(0.1, 0.1 + Double($0) * 0.05, 0.6, $1.contains("$") ? 0.05 : 0.02)) }
            #expect(StageReading.read(boxes) == nil)
        }
        #expect(l.tripOffer != nil)
    }
    @Test func completionReadsFinalPayOnce() {
        var l = Lifecycle()
        l.began(seen(drops: 2), at: t(0))
        l.move(to: .toDropoff, at: t(10))
        let first = l.screen(reading(.completed, 12.4), text: [], at: t(600))
        _ = l.screen(reading(.toDropoff), text: [], at: t(610))
        let second = l.screen(reading(.completed, 14.2), text: [], at: t(900))
        #expect(first.isEmpty, "the first of two drops does not end the trip")
        #expect(second == [.complete(14.2, "completion screen shows $14.20")])
        l.finished()
        let repeated = l.screen(reading(.completed, 14.2), text: [], at: t(903))
        #expect(repeated.isEmpty)
    }
    @Test func implausiblePayIsNotRecorded() {
        var l = Lifecycle()
        l.began(seen(), at: t(0))
        let r = l.screen(reading(.completed, 148.2), text: [], at: t(600))
        #expect(r == [.complete(nil, "completion screen shown")], "a daily total is not this trip's pay")
    }
    @Test func survivesRelaunch() throws {
        var l = Lifecycle()
        l.began(seen(), at: t(0))
        #expect(try JSONDecoder().decode(Lifecycle.self, from: JSONEncoder().encode(l)) == l)
    }
}
