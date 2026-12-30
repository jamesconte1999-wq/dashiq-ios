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
import Vision

/// Runs Apple's real text recognition over the fixture cards. Only possible on macOS or iOS, so this suite runs in CI.
@Suite(.serialized) struct VisionTests {
    func fixtureURL(_ f: Fixture) -> URL {
        Bundle.module.url(forResource: f.file, withExtension: "png", subdirectory: "Fixtures")!
    }
    func image(_ f: Fixture) -> CGImage {
        CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(fixtureURL(f) as CFURL, nil)!, 0, nil)!
    }
    @Test(arguments: Fixture.all) func readsTheWholeCard(_ f: Fixture) throws {
        let img = image(f), grid = PixelGrid(img)!, cue = SceneCue(grid), start = Date()
        let boxes: [TextBox]
        do {
            boxes = try ScreenText.read(img)
        } catch {
            probeVisionEngine(fixture: f, image: img, cue: cue)
            throw error
        }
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
        let img = image(f)
        let boxes: [TextBox]
        do {
            boxes = try ScreenText.read(img, region: Box(0, 0.4, 1, 0.6), careful: true)
        } catch {
            probeVisionEngine(fixture: f, image: img, cue: SceneCue(PixelGrid(img)!))
            throw error
        }
        print("CROP:", boxes.map { "\($0.text) @\(String(format: "%.2f", $0.box.midY))" }.joined(separator: " | "))
        #expect(OfferReader.read(boxes)?.pay?.value == f.expect.pay)
    }

    /// Prints engine health only: error identity, sizes, timings, box counts, and whether pay/km/minutes matched.
    /// Never prints recognized strings, merchants, or addresses.
    func probeVisionEngine(fixture f: Fixture, image img: CGImage, cue: SceneCue) {
        if ProbeGate.done { return }
        ProbeGate.done = true
        let os = ProcessInfo.processInfo.operatingSystemVersion
        print("Vision probe os=\(os.majorVersion).\(os.minorVersion).\(os.patchVersion) image=\(img.width)x\(img.height) fixture=\(f.file)")
        probe(label: "accurate-cgimage", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .accurate, revision: nil, cue: cue, expect: f.expect)
        probe(label: "accurate-url", handler: VNImageRequestHandler(url: fixtureURL(f), options: [:]), level: .accurate, revision: nil, cue: cue, expect: f.expect)
        probe(label: "accurate-rev2", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .accurate, revision: VNRecognizeTextRequestRevision2, cue: cue, expect: f.expect)
        probe(label: "fast-cgimage", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .fast, revision: nil, cue: cue, expect: f.expect)
    }

    func probe(label: String, handler: VNImageRequestHandler, level: VNRequestTextRecognitionLevel, revision: Int?, cue: SceneCue, expect: Fixture.Expect) {
        let captured = ProbeFailure()
        let request = VNRecognizeTextRequest { _, error in captured.error = error }
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = 0
        if let revision { request.revision = revision }
        let start = Date()
        var thrown: Error?
        do { try handler.perform([request]) } catch { thrown = error }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let reported = ((captured.error ?? thrown) as NSError?)
        if let reported {
            print("Vision probe \(label) failed domain=\(reported.domain) code=\(reported.code) description=\(reported.localizedDescription) level=\(level == .fast ? "fast" : "accurate") ms=\(ms)")
            return
        }
        let boxes = (request.results ?? []).compactMap { item -> TextBox? in
            guard let top = item.topCandidates(1).first else { return nil }
            let b = item.boundingBox
            return TextBox(top.string, Double(top.confidence), box: Box(b.minX, 1 - b.maxY, b.width, b.height))
        }
        let reading = OfferReader.read(boxes, cue: cue)
        let fieldsMatch = reading?.platform.rawValue == expect.platform && reading?.pay?.value == expect.pay && reading?.km?.value == expect.km && reading?.minutes?.value == expect.minutes
        print("Vision probe \(label) ok boxes=\(boxes.count) fieldsMatch=\(fieldsMatch) level=\(level == .fast ? "fast" : "accurate") ms=\(ms)")
    }
}

private enum ProbeGate { static var done = false }
private final class ProbeFailure: @unchecked Sendable { var error: Error? }
#else
@Test func fixturesDecode() { #expect(Fixture.all.count == 5) }
#endif
