import DashCore
import DashVision
import Foundation
import Testing

struct Fixture: Decodable, Sendable, CustomTestStringConvertible {
    struct Expect: Decodable, Sendable { var platform: String, pay: Double, km: Double, minutes: Double, pickups: Int, drops: Int?, merchants: [String], items: Int?, units: Int? }
    var file: String, me: [Double], pickups: [[Double]], drops: [[Double]], timer: Int?, expect: Expect
    var testDescription: String { file }
    static let all: [Fixture] = {
        let url = Bundle.module.url(forResource: "cards", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
    }()
    func point(_ v: [Double]) -> Point { Point(lat: v[0], lon: v[1]) }
}

#if canImport(Vision)
import CoreGraphics
import ImageIO

/// Runs Apple's real text recognition over the fixture cards. Only possible on macOS or iOS, so this suite runs in CI.
@Suite(.serialized) struct VisionTests {
    func image(_ f: Fixture) -> CGImage {
        let url = Bundle.module.url(forResource: f.file, withExtension: "png", subdirectory: "Fixtures")!
        return CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
    }
    @Test(arguments: Fixture.all) func readsTheWholeCard(_ f: Fixture) throws {
        let img = image(f), grid = PixelGrid(img)!, cue = SceneCue(grid), start = Date()
        let boxes = try ScreenText.read(img)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        print("OCR \(f.file) \(ms) ms:", boxes.map { "\($0.text) [\(String(format: "%.2f", $0.confidence))]" }.joined(separator: " | "))
        var tracker = OfferTracker()
        let reading = OfferReader.read(boxes, cue: cue)
        print("CUE \(f.file):", cue.button.map { "\($0.tint) \($0.box)" } ?? "no button", "READING:", reading.map { "pay \(String(describing: $0.pay)) km \(String(describing: $0.km)) min \(String(describing: $0.minutes)) merchants \($0.merchants.map(\.name))" } ?? "nil")
        _ = tracker.ingest(reading, at: Date())
        let o = try #require(tracker.live, "one still frame must be enough")
        #expect(o.platform.rawValue == f.expect.platform && o.pay == f.expect.pay && o.km == f.expect.km && o.minutes == f.expect.minutes)
        #expect(o.pickups == f.expect.pickups && o.merchants.count == f.expect.merchants.count, "\(o.merchants)")
        for (a, b) in zip(o.merchants, f.expect.merchants) { #expect(Names.similarity(a, b) > 0.9, "\(a)") }
        if let d = f.expect.drops { #expect(o.drops == d && o.dropsCertain) }
        #expect(o.items == f.expect.items && o.units == f.expect.units)
        if let timer = f.timer { #expect(o.expires.map { abs($0.timeIntervalSinceNow - Double(timer)) < 3 } == true) }

        let card = try #require(reading, "the still frame must read as an offer")
        let marks = MapMarks(grid, mapBottom: card.panelTop, avoiding: card.labels.map(\.box))
        print("PINS \(f.file):", marks.pins.map { "(\(String(format: "%.2f %.2f x%.1f", $0.x, $0.y, $0.weight)))" }.joined(separator: " "), "you:", marks.you != nil)
        #expect(marks.you != nil)
        if f.drops.count == 1 {
            let s = try #require(MapSolver.solve(marks, aspect: Double(grid.height) / Double(grid.width), me: f.point(f.me), pickups: f.pickups.map(f.point), drops: 1))
            let miss = s.drops[0].km(to: f.point(f.drops[0])) * 1000
            print("DROP \(f.file): off by \(Int(miss)) m, claimed ±\(Int(s.radius)) m")
            #expect(miss < 250)
        }
    }
    @Test func carefulCropAgrees() throws {
        let f = Fixture.all[0]
        let boxes = try ScreenText.read(image(f), region: Box(0, 0.4, 1, 0.6), careful: true)
        print("CROP:", boxes.map { "\($0.text) @\(String(format: "%.2f", $0.box.midY))" }.joined(separator: " | "))
        #expect(OfferReader.read(boxes)?.pay?.value == f.expect.pay)
    }
}
#else
@Test func fixturesDecode() { #expect(Fixture.all.count == 5) }
#endif
