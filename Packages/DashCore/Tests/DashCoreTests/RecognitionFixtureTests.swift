import Foundation
import Testing
@testable import DashCore

@Suite struct RecognitionFixtureTests {
    @Test func fixturesAreLabelledSynthetic() {
        #expect(!RecognitionFixture.all.isEmpty)
        #expect(RecognitionFixture.all.allSatisfy { $0.label.hasPrefix("SYNTHETIC") })
        #expect(Set(RecognitionFixture.all.map(\.id)).count == RecognitionFixture.all.count)
        for kind in [RecognitionFixture.Kind.offer, .incomplete, .noisy, .multiple, .ambiguous, .nonOffer] {
            #expect(RecognitionFixture.all.contains { $0.kind == kind }, "missing \(kind.rawValue) fixtures")
        }
    }

    @Test(arguments: RecognitionFixture.all)
    func readsLabelledFixture(_ fixture: RecognitionFixture.Case) {
        let reading = OfferReader.read(fixture.boxes, cue: fixture.cue)
        var tracker = OfferTracker()
        _ = tracker.ingest(reading, at: at("2026-12-30 18:30"))
        let announced = tracker.live != nil
        #expect(announced == fixture.expect.announce, "\(fixture.label): announced=\(announced) usable=\(reading?.usable == true) pay=\(String(describing: reading?.pay?.value)) km=\(String(describing: reading?.km?.value))")

        if fixture.expect.payUnknown {
            #expect(reading?.pay == nil, "\(fixture.label): pay must stay empty")
        } else if let pay = fixture.expect.pay {
            #expect(reading?.pay?.value == pay, "\(fixture.label)")
        }
        if fixture.expect.kmUnknown {
            #expect(reading?.km == nil, "\(fixture.label): km must stay empty")
        } else if let km = fixture.expect.km {
            #expect(reading?.km?.value == km, "\(fixture.label)")
        }
        if fixture.expect.minutesUnknown {
            #expect(reading?.minutes == nil, "\(fixture.label): minutes must stay empty")
        } else if let minutes = fixture.expect.minutes {
            #expect(reading?.minutes?.value == minutes, "\(fixture.label)")
        }
        if let platform = fixture.expect.platform {
            #expect(reading?.platform.value == platform, "\(fixture.label)")
        }
        if let merchants = fixture.expect.merchants {
            #expect(reading?.merchants.map(\.name) == merchants, "\(fixture.label): \(reading?.merchants.map(\.name) ?? [])")
        }
        if fixture.kind == .nonOffer || fixture.kind == .multiple {
            #expect(reading?.usable != true, "\(fixture.label): a non-offer or blended list must not look usable")
        }
    }

    @Test func nonOfferScreensNeverAnnounce() {
        for fixture in RecognitionFixture.nonOffers {
            var tracker = OfferTracker()
            _ = tracker.ingest(OfferReader.read(fixture.boxes, cue: fixture.cue), at: at("2026-12-30 18:30"))
            #expect(tracker.live == nil, "\(fixture.label)")
        }
    }

    @Test func multipleOffersAreNeverBlended() {
        for fixture in RecognitionFixture.multiple {
            #expect(OfferReader.read(fixture.boxes, cue: fixture.cue) == nil, "\(fixture.label)")
        }
    }
}

extension RecognitionFixture.Case: CustomTestStringConvertible {
    var testDescription: String { label }
}
