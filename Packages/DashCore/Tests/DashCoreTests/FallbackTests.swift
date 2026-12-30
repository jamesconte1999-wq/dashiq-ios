import Foundation
import Testing
@testable import DashCore

@Suite struct FallbackTests {
    let now = at("2026-12-30 18:30")
    func t(_ s: Double) -> Date { now.addingTimeInterval(s) }

    func weak(_ card: Card = Real.chineseKitchen) -> OfferReading? {
        var card = card
        card.payoutConfidence = 0.5
        return OfferReader.read(card.boxes, cue: Card.orange)
    }

    @Test func oneFastFrameDoesNotConfirm() {
        var tracker = OfferTracker()
        let reading = weak()
        #expect(reading?.pay?.confidence == 0.5)
        #expect(reading?.buttonSeen == true)
        let events = tracker.ingest(reading, at: t(0))
        #expect(events.isEmpty && tracker.isUndecided && tracker.live == nil)
    }

    @Test func twoMatchingFastFramesWithTheButtonConfirm() {
        var tracker = OfferTracker()
        _ = tracker.ingest(weak(), at: t(0))
        let events = tracker.ingest(weak(), at: t(0.4))
        guard case .confirmed(let offer)? = events.first else { Issue.record("two fast frames with the button should confirm"); return }
        #expect(offer.pay == 10.25 && offer.km == 4.2)
    }

    @Test func threeFastFramesWithoutTheButtonConfirm() {
        var tracker = OfferTracker()
        var reading = weak()!
        reading.buttonSeen = false
        #expect(tracker.ingest(reading, at: t(0)).isEmpty)
        #expect(tracker.ingest(reading, at: t(0.4)).isEmpty)
        let events = tracker.ingest(reading, at: t(0.8))
        guard case .confirmed(let offer)? = events.first else { Issue.record("three fast frames without the button should confirm"); return }
        #expect(offer.pay == 10.25)
    }

    @Test func twoFastFramesWithoutTheButtonStayUnconfirmed() {
        var tracker = OfferTracker()
        var reading = weak()!
        reading.buttonSeen = false
        _ = tracker.ingest(reading, at: t(0))
        let events = tracker.ingest(reading, at: t(0.4))
        #expect(events.isEmpty && tracker.live == nil)
    }

    @Test func aConflictingPriceDoesNotConfirmTheWrongPay() {
        var tracker = OfferTracker()
        var wrong = Real.chineseKitchen
        wrong.payout = "A$18.25"
        wrong.payoutConfidence = 0.5
        _ = tracker.ingest(weak(), at: t(0))
        _ = tracker.ingest(OfferReader.read(wrong.boxes, cue: Card.orange), at: t(0.4))
        _ = tracker.ingest(weak(), at: t(0.8))
        #expect(tracker.live?.pay != 18.25)
    }

    @Test func aDecimalMisreadDoesNotReplaceTheAgreedPay() {
        var tracker = OfferTracker()
        var slipped = Real.chineseKitchen
        slipped.payout = "A$102.50"
        slipped.payoutConfidence = 0.5
        _ = tracker.ingest(weak(), at: t(0))
        _ = tracker.ingest(weak(), at: t(0.4))
        #expect(tracker.live?.pay == 10.25)
        _ = tracker.ingest(OfferReader.read(slipped.boxes, cue: Card.orange), at: t(0.8))
        #expect(tracker.live?.pay == 10.25)
    }

    @Test func aNonOfferScreenDoesNotConfirm() {
        var tracker = OfferTracker()
        let boxes = [TextBox("Today's earnings", box: Box(0.1, 0.2, 0.5, 0.03)), TextBox("A$84.20", box: Box(0.1, 0.3, 0.3, 0.04))]
        let events = tracker.ingest(OfferReader.read(boxes), at: t(0))
        #expect(events.isEmpty && tracker.live == nil)
    }

    @Test func theSameFrameIsNotCountedTwice() {
        var frames = DistinctFrames()
        let first = frames.accept(1)
        let again = frames.accept(1)
        let next = frames.accept(2)
        #expect(first && !again && next)
    }

    @Test func lookingAwayDoesNotAnnounceTheSameOfferAgain() {
        var tracker = OfferTracker()
        _ = tracker.ingest(weak(), at: t(0))
        _ = tracker.ingest(weak(), at: t(0.4))
        let id = tracker.live!.id
        _ = tracker.ingest(nil, at: t(1))
        _ = tracker.ingest(nil, at: t(2))
        let again = tracker.ingest(weak(), at: t(3))
        #expect(again.allSatisfy { if case .confirmed = $0 { return false }; return true })
        #expect(tracker.live?.id == id)
    }

    @Test func fastFallbackRereadsAnUnchangedScreen() {
        var policy = SamplingPolicy()
        let quiet = [UInt8](repeating: 40, count: 288)
        let start = policy.shouldRead(at: 0, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let still = policy.shouldRead(at: 0.4, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let fallback = policy.shouldRead(at: 0.4, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false, fallback: true)
        #expect(start && !still && fallback)
    }
}
