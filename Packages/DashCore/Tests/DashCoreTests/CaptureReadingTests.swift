import Foundation
import Testing
@testable import DashCore

@Suite struct CaptureReadingTests {
    @Test func ocrFailureIsNotReportedAsNoOffer() {
        let fault = CaptureRead.Fault(domain: "DashIQ.Capture", code: 12)
        let failed = CaptureRead.seen(reading: nil, announced: false, fault: fault)
        let empty = CaptureRead.seen(reading: nil, announced: false, fault: nil)
        #expect(failed == "Screen reading failed (DashIQ.Capture 12)")
        #expect(empty == "No offer on screen")
        #expect(failed != empty)
        #expect(!failed.contains("Lane Cove") && !failed.contains("A$"))
    }

    @Test func faultKeepsDomainAndCodeOnly() {
        let error = NSError(domain: "VNErrorDomain", code: 3, userInfo: [NSLocalizedDescriptionKey: "Customer at 12 Example St"])
        let fault = CaptureRead.Fault(error)
        #expect(fault.domain == "VNErrorDomain" && fault.code == 3)
        #expect(fault.summary == "Screen reading failed (VNErrorDomain 3)")
        #expect(!fault.summary.contains("Example") && !fault.summary.contains("Customer"))
    }

    @Test func heldSceneBuildsMapFromTheFirstPassGrid() {
        var canvas = Canvas((28, 31, 36))
        canvas.rect(8, 364, 180, 23, (235, 48, 12))
        let held = HeldMapScene(canvas.grid)
        var reading = OfferReading()
        reading.panelTop = 0.45
        let scene = held.map(reading: reading)
        #expect(abs(scene.1 - Double(canvas.grid.height) / Double(canvas.grid.width)) < 0.000_001)
        #expect(held.belongs(to: canvas.grid))
        var other = Canvas((10, 10, 10))
        other.rect(0, 0, 40, 40, (200, 200, 200))
        #expect(!held.belongs(to: other.grid), "map data from one frame must not attach to a different screen")
    }

    @Test func secondLookConfirmKeepsTheHeldMapScene() {
        var k = OfferTracker(), card = Real.chineseKitchen
        card.payoutConfidence = 0.5
        let first = k.ingest(OfferReader.read(card.boxes), at: Date())
        #expect(first.isEmpty && k.isUndecided)
        var canvas = Canvas((28, 31, 36))
        canvas.rect(8, 364, 180, 23, (235, 48, 12))
        let held = HeldMapScene(canvas.grid)
        let second = k.ingest(OfferReader.read(card.boxes), at: Date().addingTimeInterval(0.4))
        guard case .confirmed(let live)? = second.first else { Issue.record("second look should confirm the weak first pass"); return }
        guard let reading = OfferReader.read(card.boxes) else { Issue.record("second look reading"); return }
        let scene = held.map(reading: reading)
        #expect(live.pay == 10.25)
        #expect(scene.1 > 1)
        #expect(scene.2.count == reading.labels.count)
    }
}
