import Foundation
import Testing
@testable import DashCore

@Suite struct SamplingPolicyTests {
    let quiet = [UInt8](repeating: 40, count: 288)
    var moved: [UInt8] {
        var print = quiet
        print[200] = 180
        return print
    }

    @Test func thermalRawValuesMatchProcessInfo() {
        #expect(SamplingPolicy.Heat(thermalRawValue: 0) == .normal)
        #expect(SamplingPolicy.Heat(thermalRawValue: 1) == .warm)
        #expect(SamplingPolicy.Heat(thermalRawValue: 2) == .hot)
        #expect(SamplingPolicy.Heat(thermalRawValue: 3) == .critical)
        #expect(SamplingPolicy.Heat(thermalRawValue: 99) == .normal)
    }

    @Test func idleObservationIsAboutOneReadPerSecond() {
        var p = SamplingPolicy()
        #expect(p.gap(moved: false, button: false, undecided: false, tracking: false, expecting: false) == 1.0)
        var reads: [Double] = []
        for step in 0...50 {
            let t = Double(step) * 0.1
            if p.shouldRead(at: t, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false) {
                reads.append(t)
            }
        }
        let gaps = zip(reads, reads.dropFirst()).map { $1 - $0 }
        #expect(reads.first == 0)
        #expect(reads.count == 6, "five seconds of a still screen is about 1 fps, not every frame and not a 6 s stall")
        #expect(gaps.allSatisfy { $0 >= 0.99 })
    }

    @Test func movementAndOfferCuesRampUp() {
        var p = SamplingPolicy()
        let start = p.shouldRead(at: 0, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let tooSoon = p.shouldRead(at: 0.2, fingerprint: moved, button: false, undecided: false, tracking: false, expecting: false)
        let changed = p.shouldRead(at: 0.45, fingerprint: moved, button: false, undecided: false, tracking: false, expecting: false)
        #expect(start)
        #expect(!tooSoon)
        #expect(changed, "a changed screen is read sooner than idle")
        #expect(p.gap(moved: false, button: true, undecided: false, tracking: false, expecting: false) == 0.3)
        #expect(p.gap(moved: false, button: false, undecided: true, tracking: true, expecting: false) == 0.3)
        #expect(p.gap(moved: false, button: false, undecided: false, tracking: false, expecting: true) == 0.4)
        let button = p.shouldRead(at: 0.75, fingerprint: moved, button: true, undecided: false, tracking: false, expecting: false)
        let unsure = p.shouldRead(at: 1.05, fingerprint: moved, button: true, undecided: true, tracking: true, expecting: false)
        #expect(button)
        #expect(unsure)
    }

    @Test func expectingANotificationReadsFasterThanIdle() {
        var p = SamplingPolicy()
        let start = p.shouldRead(at: 0, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: true)
        let tooSoon = p.shouldRead(at: 0.3, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: true)
        let ready = p.shouldRead(at: 0.4, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: true)
        #expect(start)
        #expect(!tooSoon)
        #expect(ready)
    }

    @Test func warmAndLowPowerStretchEveryGap() {
        var p = SamplingPolicy()
        p.heat = .warm
        #expect(p.pace == 1.5)
        #expect(p.gap(moved: false, button: false, undecided: false, tracking: false, expecting: false) == 1.5)
        #expect(abs(p.gap(moved: false, button: true, undecided: false, tracking: false, expecting: false) - 0.45) < 0.000_001)
        p.heat = .normal
        p.lowPower = true
        #expect(p.pace == 1.5)
        let start = p.shouldRead(at: 0, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let idleTooSoon = p.shouldRead(at: 1.0, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let stretched = p.shouldRead(at: 1.5, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        #expect(start)
        #expect(!idleTooSoon)
        #expect(stretched)
    }

    @Test func hotStretchesFurtherThanWarm() {
        var p = SamplingPolicy()
        p.heat = .hot
        #expect(p.pace == 2.5)
        #expect(p.gap(moved: false, button: false, undecided: false, tracking: false, expecting: false) == 2.5)
        #expect(abs(p.gap(moved: true, button: false, undecided: false, tracking: false, expecting: false) - 1.125) < 0.000_001)
        let start = p.shouldRead(at: 0, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let tooSoon = p.shouldRead(at: 2.4, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        let ready = p.shouldRead(at: 2.5, fingerprint: quiet, button: false, undecided: false, tracking: false, expecting: false)
        #expect(start)
        #expect(!tooSoon)
        #expect(ready)
    }

    @Test func criticalHeatStopsOCRUntilItCools() {
        var p = SamplingPolicy()
        let start = p.shouldRead(at: 0, fingerprint: quiet, button: true, undecided: true, tracking: true, expecting: true)
        p.heat = .critical
        let hotSoon = p.shouldRead(at: 1, fingerprint: moved, button: true, undecided: true, tracking: true, expecting: true)
        let stillHot = p.shouldRead(at: 10, fingerprint: moved, button: true, undecided: true, tracking: true, expecting: true)
        #expect(start)
        #expect(p.pace.isInfinite)
        #expect(!hotSoon)
        #expect(!stillHot)
        #expect(p.reads == 1)
        p.heat = .normal
        let cooled = p.shouldRead(at: 10.1, fingerprint: moved, button: true, undecided: true, tracking: true, expecting: true)
        #expect(cooled)
        #expect(p.reads == 2)
    }

    @Test func droppedFramesCountAsSkipped() {
        var p = SamplingPolicy()
        p.noteDropped()
        p.noteDropped()
        #expect(p.skipped == 2 && p.reads == 0)
    }
}
