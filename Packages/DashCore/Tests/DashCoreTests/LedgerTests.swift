import Foundation
import Testing
@testable import DashCore

@Suite struct LedgerLifecycleTests {
    let now = at("2026-12-30 18:30")
    func t(_ s: Double) -> Date { now.addingTimeInterval(s) }
    let shop = Point(lat: -33.7990, lon: 151.1800)
    func seen(id: UUID = UUID(), drops: Int = 1, pay: Double = 12, status: Offer.Status = .seen) -> Offer {
        var o = Offer(offered: pay, km: 3, minutes: 18)
        o.id = id; o.status = status; o.merchants = ["I Love Pizza"]; o.pickup = shop
        o.dropoff = Point(lat: -33.8090, lon: 151.1700); o.drops = drops
        return o
    }
    func reading(_ s: Stage, _ amount: Double? = nil) -> StageReading { StageReading(stage: s, confidence: 0.9, amount: amount) }

    @Test func acceptDeclineAndExpireKeepTheOfferID() {
        var l = Lifecycle()
        let a = seen(), b = seen()
        _ = l.offerLeft(a, ending: .left, me: .chatswood, at: t(0))
        let accepted = l.screen(reading(.toPickup), text: ["Pick up by 6:45 PM", "I Love Pizza"], at: t(3))
        guard case .accept(let id, _)? = accepted.first else { Issue.record("\(accepted)"); return }
        #expect(id == a.id && id != b.id)

        l = Lifecycle()
        _ = l.offerLeft(a, ending: .left, me: nil, at: t(0))
        _ = l.screen(reading(.waiting), text: [], at: t(2))
        let declined = l.screen(reading(.waiting), text: [], at: t(4))
        guard case .decline(let declinedID, _)? = declined.first else { Issue.record("\(declined)"); return }
        #expect(declinedID == a.id)

        l = Lifecycle()
        let expired = l.offerLeft(a, ending: .expired, me: nil, at: t(0))
        #expect(expired == [.expire(a.id)])
        #expect(l.offerLeft(b, ending: .expired, me: nil, at: t(1)) == [.expire(b.id)])
    }

    @Test func duplicateLeaveDoesNotResetEvidenceOrAskAgain() {
        var l = Lifecycle()
        let o = seen()
        _ = l.offerLeft(o, ending: .left, me: .chatswood, at: t(0))
        _ = l.screen(reading(.waiting), text: [], at: t(2))
        #expect(l.offerLeft(o, ending: .left, me: .chatswood, at: t(5)).isEmpty)
        #expect(l.pendingOffer == o.id)
        let decline = l.screen(reading(.waiting), text: [], at: t(7))
        guard case .decline(let id, _)? = decline.first else { Issue.record("\(decline)"); return }
        #expect(id == o.id)

        l = Lifecycle()
        _ = l.offerLeft(o, ending: .left, me: nil, at: t(0))
        #expect(l.tick(t(31)) == [.ask(.accepted)])
        #expect(l.offerLeft(o, ending: .left, me: nil, at: t(32)).isEmpty)
        #expect(l.tick(t(63)).isEmpty, "a duplicate leave must not ask a second time")
        #expect(l.pendingOffer == o.id)
    }

    @Test func duplicateExpiryIsIgnored() {
        var l = Lifecycle()
        let o = seen()
        #expect(l.offerLeft(o, ending: .expired, me: nil, at: t(0)) == [.expire(o.id)])
        #expect(l.offerLeft(o, ending: .expired, me: nil, at: t(1)).isEmpty)
        #expect(l.pendingOffer == nil && l.tripOffer == nil)
    }

    @Test func laterOfferDoesNotStealThePendingID() {
        var l = Lifecycle()
        let a = seen(), b = seen()
        _ = l.offerLeft(a, ending: .left, me: nil, at: t(0))
        #expect(l.offerLeft(b, ending: .left, me: nil, at: t(4)).isEmpty)
        #expect(l.pendingOffer == a.id, "the unresolved offer keeps its ID")
        _ = l.screen(reading(.waiting), text: [], at: t(6))
        let declined = l.screen(reading(.waiting), text: [], at: t(8))
        guard case .decline(let id, _)? = declined.first else { Issue.record("\(declined)"); return }
        #expect(id == a.id)
    }

    @Test func decidedOffersAreNotReopened() {
        var l = Lifecycle()
        #expect(l.offerLeft(seen(status: .accepted), ending: .left, me: nil, at: t(0)).isEmpty)
        #expect(l.pendingOffer == nil)
        #expect(l.offerLeft(seen(status: .declined), ending: .expired, me: nil, at: t(1)).isEmpty)
        #expect(l.offerLeft(seen(status: .completed), ending: .left, me: nil, at: t(2)).isEmpty)
        #expect(l.offerLeft(seen(status: .cancelled), ending: .left, me: nil, at: t(3)).isEmpty)
    }

    @Test func duplicateAppearanceDoesNotDeclineByItself() {
        var l = Lifecycle()
        let pending = seen(), next = seen()
        _ = l.offerLeft(pending, ending: .left, me: nil, at: t(0))
        #expect(l.offerAppeared(next.id, at: t(1)).isEmpty)
        #expect(l.offerAppeared(next.id, at: t(2)).isEmpty, "the same later offer is one event")
        #expect(l.pendingOffer == pending.id)
        #expect(l.offerAppeared(pending.id, at: t(3)).isEmpty, "the pending offer reappearing is not a decline")
        #expect(l.pendingOffer == pending.id)
    }

    @Test func completionIsEmittedOnceForTheTripID() {
        var l = Lifecycle()
        let o = seen()
        l.began(o, at: t(0))
        let first = l.screen(reading(.completed, 12.4), text: [], at: t(600))
        #expect(first == [.complete(12.4, "completion screen shows $12.40")])
        #expect(l.tripOffer == o.id)
        _ = l.screen(reading(.waiting), text: [], at: t(601))
        #expect(l.screen(reading(.completed, 12.4), text: [], at: t(602)).isEmpty, "a duplicate completion screen is ignored")
        #expect(l.tripOffer == o.id)
        l.finished()
        #expect(l.screen(reading(.completed, 12.4), text: [], at: t(603)).isEmpty)
        #expect(l.tripOffer == nil)
    }

    @Test func outOfOrderStageDoesNotRewindASingleDrop() {
        var l = Lifecycle()
        l.began(seen(), at: t(0))
        l.move(to: .toDropoff, at: t(10))
        #expect(l.screen(reading(.atPickup), text: [], at: t(20)).isEmpty)
        #expect(l.screen(reading(.atPickup), text: [], at: t(22)).isEmpty)
        #expect(l.stage == .toDropoff)
        #expect(l.screen(reading(.toPickup), text: [], at: t(24)).isEmpty)
        #expect(l.screen(reading(.toPickup), text: [], at: t(26)).isEmpty)
        #expect(l.stage == .toDropoff)
    }

    @Test func oldLifecycleJSONStillLoads() throws {
        var l = Lifecycle()
        l.began(seen(), at: t(0))
        let encoded = try JSONEncoder().encode(l)
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "expired")
        if var trip = object["trip"] as? [String: Any] {
            trip.removeValue(forKey: "completionEmitted")
            object["trip"] = trip
        }
        let stripped = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Lifecycle.self, from: stripped)
        #expect(decoded.tripOffer == l.tripOffer && decoded.stage == .toPickup)
    }

    @Test func leaveDuringATripIsIgnored() {
        var l = Lifecycle()
        let trip = seen(), other = seen()
        l.began(trip, at: t(0))
        #expect(l.offerLeft(other, ending: .left, me: nil, at: t(5)).isEmpty)
        #expect(l.tripOffer == trip.id && l.pendingOffer == nil)
        #expect(l.offerLeft(other, ending: .expired, me: nil, at: t(6)).isEmpty)
        #expect(l.tripOffer == trip.id)
    }

    @Test func zeroDropTripStillCompletesOnce() {
        var l = Lifecycle()
        let o = seen(drops: 0)
        l.began(o, at: t(0))
        #expect(l.screen(reading(.completed, 12), text: [], at: t(30)) == [.complete(12, "completion screen shows $12.00")])
        #expect(l.screen(reading(.completed, 12), text: [], at: t(32)).isEmpty)
        #expect(l.tripOffer == o.id)
    }
}

@Suite struct LedgerMutationTests {
    let now = at("2026-12-30 18:30")
    func t(_ s: Double) -> Date { now.addingTimeInterval(s) }

    func seen(_ pay: Double = 12) -> Offer {
        var o = Offer(offered: pay, km: 3, minutes: 18)
        o.date = now; o.merchants = ["I Love Pizza"]; o.cost = 1
        return o
    }

    @Test func acceptAndCompleteAttributePayToTheOfferID() {
        var j = Journal()
        let a = seen(12), b = seen(20)
        j.offers = [a, b]
        let accepted = j.acceptOffer(a.id, at: t(0), why: "Confirmed by you", automatic: false)
        #expect(accepted)
        #expect(j.offers[0].status == .accepted && j.offers[1].status == .seen)
        #expect(j.active?.id == a.id)
        let wrong = j.completeOffer(b.id, pay: 20, at: t(600), why: "wrong id", automatic: true)
        #expect(!wrong)
        #expect(j.offers[1].status == .seen && j.offers[0].status == .accepted)
        let completed = j.completeOffer(a.id, pay: 13.5, at: t(600), why: "completion screen", automatic: true)
        #expect(completed)
        #expect(j.offers[0].status == .completed && j.offers[0].pay == 13.5 && j.offers[0].finished == t(600))
        #expect(j.offers[0].actualMinutes == 10)
        let duplicate = j.completeOffer(a.id, pay: 99, at: t(700), why: "duplicate", automatic: true)
        #expect(!duplicate)
        #expect(j.offers[0].pay == 13.5, "a duplicate completion must not rewrite pay")
        #expect(j.offers[1].pay == 20 && j.offers[1].status == .seen)
    }

    @Test func cancellationDoesNotPayAndDoesNotTouchAnotherTrip() {
        var j = Journal()
        var a = seen(12), b = seen(18)
        a.status = .accepted; a.milestones.accepted = t(0)
        b.status = .seen
        j.offers = [a, b]
        let cancelOther = j.cancelOffer(b.id, at: t(60), why: "Cancelled by you")
        #expect(!cancelOther)
        #expect(j.offers[0].status == .accepted)
        let cancelled = j.cancelOffer(a.id, at: t(90), why: "Cancelled by you")
        #expect(cancelled)
        #expect(j.offers[0].status == .cancelled && j.active == nil)
        let cancelAgain = j.cancelOffer(a.id, at: t(120), why: "again")
        let lateComplete = j.completeOffer(a.id, pay: 12, at: t(150), why: "late complete", automatic: true)
        #expect(!cancelAgain && !lateComplete)
        #expect(j.offers[0].status == .cancelled)
        let day = DateInterval(start: at("2026-12-30 00:00"), duration: 86400)
        j.shifts = [Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 20:00"))]
        let r = Summary(j, period: day, now: at("2026-12-30 22:00"))
        #expect(r.gross == 0 && r.trips == 0 && r.drops == 0 && r.km == 0)
        #expect(r.accepted == 1 && r.seen == 2)
    }

    @Test func waitTimeUsesArriveAndCollectOnTheSameOffer() {
        var j = Journal()
        var a = seen(12), b = seen(9)
        a.status = .accepted; a.milestones.accepted = t(0)
        j.offers = [a, b]
        let earlyCollect = j.reach(.toDropoff, offer: a.id, at: t(300), why: "left early", automatic: true)
        #expect(earlyCollect)
        #expect(j.offers[0].waitMinutes == nil, "collecting before arrival does not invent a wait")
        let arrived = j.reach(.atPickup, offer: a.id, at: t(120), why: "arrived", automatic: true)
        #expect(arrived)
        #expect(j.offers[0].milestones.atPickup == t(120))
        let other = j.reach(.toDropoff, offer: b.id, at: t(400), why: "other id", automatic: true)
        #expect(!other)
        #expect(j.offers[0].waitMinutes == nil)
        let collected = j.reach(.toDropoff, offer: a.id, at: t(420), why: "collected", automatic: true)
        #expect(collected)
        #expect(j.offers[0].waitMinutes == 5)
        let collectAgain = j.reach(.toDropoff, offer: a.id, at: t(900), why: "duplicate collect", automatic: true)
        #expect(collectAgain)
        #expect(j.offers[0].waitMinutes == 5, "duplicate collect keeps the first wait")
        #expect(j.offers[1].waitMinutes == nil && j.offers[1].status == .seen)
    }

    @Test func zeroAndBackwardsWaitStayNonNegative() {
        var j = Journal()
        var o = seen()
        o.status = .accepted; o.milestones.accepted = t(0)
        j.offers = [o]
        let arrived = j.reach(.atPickup, offer: o.id, at: t(60), why: "arrived", automatic: false)
        let instant = j.reach(.toDropoff, offer: o.id, at: t(60), why: "instant", automatic: false)
        #expect(arrived && instant)
        #expect(j.offers[0].waitMinutes == 0)

        var late = seen()
        late.status = .accepted; late.milestones.accepted = t(0); late.milestones.atPickup = t(120)
        j.offers = [late]
        let backwards = j.reach(.toDropoff, offer: late.id, at: t(90), why: "clock went backwards", automatic: true)
        #expect(backwards)
        #expect(j.offers[0].waitMinutes == 0)
    }

    @Test func outOfOrderCompleteBeforeAcceptIsIgnored() {
        var j = Journal()
        let o = seen()
        j.offers = [o]
        let earlyComplete = j.completeOffer(o.id, pay: 12, at: t(10), why: "too early", automatic: true)
        #expect(!earlyComplete)
        #expect(j.offers[0].status == .seen && j.offers[0].finished == nil)
        let earlyCancel = j.cancelOffer(o.id, at: t(11), why: "not active")
        let earlyReach = j.reach(.atPickup, offer: o.id, at: t(12), why: "not active", automatic: true)
        #expect(!earlyCancel && !earlyReach)
    }

    @Test func secondAcceptIsRejectedWhileATripIsOpen() {
        var j = Journal()
        let a = seen(12), b = seen(15)
        j.offers = [a, b]
        let first = j.acceptOffer(a.id, at: t(0), why: "yes", automatic: false)
        let second = j.acceptOffer(b.id, at: t(5), why: "also yes", automatic: false)
        #expect(first && !second)
        #expect(j.active?.id == a.id && j.offers[1].status == .seen)
        let again = j.acceptOffer(a.id, at: t(6), why: "duplicate", automatic: true)
        #expect(!again)
        #expect(j.offers[0].milestones.accepted == t(0))
    }

    @Test func zeroPayCompletionStillCountsAsATrip() {
        var j = Journal()
        var o = seen(0)
        o.cost = 0
        j.offers = [o]
        j.shifts = [Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 20:00"))]
        let accepted = j.acceptOffer(o.id, at: t(0), why: "yes", automatic: false)
        let completed = j.completeOffer(o.id, pay: 0, at: t(60), why: "zero", automatic: false)
        #expect(accepted && completed)
        let r = Summary(j, period: DateInterval(start: at("2026-12-30 00:00"), duration: 86400), now: at("2026-12-30 22:00"))
        #expect(r.gross == 0 && r.trips == 1 && r.net == 0)
        #expect(j.offers[0].actualMinutes == 1, "engaged time stays at least one minute")
    }
}

@Suite struct ShiftTotalTests {
    let now = at("2026-12-30 22:00")
    let day = DateInterval(start: at("2026-12-30 00:00"), duration: 86400)

    @Test func overlappingBreaksAreNotSubtractedTwice() {
        var s = Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 20:00"))
        s.breaks = [
            DateInterval(start: at("2026-12-30 18:30"), end: at("2026-12-30 18:50")),
            DateInterval(start: at("2026-12-30 18:40"), end: at("2026-12-30 19:00")),
        ]
        #expect(s.seconds(in: day, now: now) == 90 * 60)
    }

    @Test func pauseOverlappingABreakIsCountedOnce() {
        var s = Shift(start: at("2026-12-30 18:00"))
        s.breaks = [DateInterval(start: at("2026-12-30 18:30"), end: at("2026-12-30 18:45"))]
        s.pausedSince = at("2026-12-30 18:40")
        #expect(s.seconds(in: day, now: at("2026-12-30 19:00")) == 30 * 60)
    }

    @Test func zeroInvertedAndEmptyWindowsAreZero() {
        let zero = Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 18:00"))
        #expect(zero.seconds(in: day, now: now) == 0)
        let inverted = Shift(start: at("2026-12-30 20:00"), end: at("2026-12-30 18:00"))
        #expect(inverted.seconds(in: day, now: now) == 0)
        let open = Shift(start: at("2026-12-30 18:00"))
        #expect(open.seconds(in: DateInterval(start: at("2026-12-31 00:00"), duration: 86400), now: now) == 0)
        #expect(Shift(start: now).seconds(in: day, now: now) == 0)
    }

    @Test func overlappingWaitsAreNotIdleTwice() {
        var j = Journal()
        j.shifts = [Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 20:00"))]
        j.waits = [
            Wait(point: .chatswood, start: at("2026-12-30 18:00"), end: at("2026-12-30 18:40")),
            Wait(point: .chatswood, start: at("2026-12-30 18:20"), end: at("2026-12-30 19:00")),
            Wait(point: .chatswood, start: at("2026-12-30 19:10"), end: at("2026-12-30 19:10")),
            Wait(point: .chatswood, start: at("2026-12-30 19:30"), end: at("2026-12-30 19:20")),
        ]
        #expect(j.idle(day) == 60 * 60)
        let r = Summary(j, period: day, now: now)
        #expect(r.online == 120 * 60 && r.idle == 60 * 60)
        #expect(abs(r.idleShare! - 0.5) < 0.001)
    }

    @Test func cancelledDeclinedAndDuplicateIDsDoNotInflateGross() {
        var j = Journal()
        j.shifts = [Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 20:00"))]
        let kept = done(15, 20, at: at("2026-12-30 18:10"))
        var cancelled = done(25, 30, at: at("2026-12-30 19:10")); cancelled.status = .cancelled
        var declined = done(40, 10, at: at("2026-12-30 19:20")); declined.status = .declined
        var duplicate = kept; duplicate.pay = 15
        j.offers = [kept, cancelled, declined, duplicate]
        let r = Summary(j, period: day, now: now)
        #expect(r.gross == 15 && r.trips == 1 && r.engaged == 20)
        #expect(r.seen == 3, "a repeated ID is one offer")
        #expect(r.accepted == 2, "cancelled still counts as accepted, the duplicate does not")
    }

    @Test func periodBoundsAndMissingFinishStayStable() {
        var j = Journal()
        var edge = done(10, 10, at: at("2026-12-30 23:50"))
        edge.finished = at("2026-12-31 00:00")
        var openFinish = done(11, 10, at: at("2026-12-30 18:10"))
        openFinish.finished = nil
        j.offers = [edge, openFinish]
        #expect(Summary(j, period: day, now: at("2026-12-31 01:00")).gross == 11)
        #expect(Summary(Journal(), period: day, now: now).gross == 0)
        #expect(Summary(Journal(), period: day, now: now).perHour == nil)
        #expect(Summary(Journal(), period: day, now: now).idleShare == nil)
    }

    @Test func shortShiftHidesHourlyRateButKeepsGross() {
        var j = Journal()
        j.shifts = [Shift(start: at("2026-12-30 18:00"), end: at("2026-12-30 18:10"))]
        j.offers = [done(20, 8, at: at("2026-12-30 18:01"))]
        let r = Summary(j, period: day, now: now)
        #expect(r.gross == 20 && r.online == 600 && r.perHour == nil)
    }

    @Test func forgottenShiftEndsAtTheLatestWait() {
        var j = Journal()
        j.shifts = [Shift(start: at("2026-12-30 12:00"))]
        j.waits = [
            Wait(point: .chatswood, start: at("2026-12-30 14:00"), end: at("2026-12-30 15:00")),
            Wait(point: .chatswood, start: at("2026-12-30 12:00"), end: at("2026-12-30 13:00")),
        ]
        let closed = j.closeForgottenShift(at("2026-12-30 20:00"))
        #expect(closed && j.shifts[0].end == at("2026-12-30 15:00"))
    }

    @Test func existingBreakAccountingStillHolds() {
        var s = Shift(start: at("2026-12-30 18:00"))
        s.breaks = [DateInterval(start: at("2026-12-30 18:30"), end: at("2026-12-30 18:45"))]
        s.pausedSince = at("2026-12-30 19:50")
        #expect(s.seconds(in: day, now: at("2026-12-30 20:00")) == 95 * 60)
        #expect(s.seconds(in: DateInterval(start: at("2026-12-30 18:40"), end: at("2026-12-30 19:00")), now: at("2026-12-30 20:00")) == 15 * 60)
    }
}
