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
import CoreVideo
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
    @Test func recordsVisionEngineHealth() async {
        let f = Fixture.all[0]
        let img = image(f)
        probeVisionEngine(fixture: f, image: img, cue: SceneCue(PixelGrid(img)!))
        await probeModern(image: img, cue: SceneCue(PixelGrid(img)!), expect: f.expect, fast: false)
        await probeModern(image: img, cue: SceneCue(PixelGrid(img)!), expect: f.expect, fast: true)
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
        guard f.file == Fixture.all[0].file else { return }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        print("Vision probe os=\(os.majorVersion).\(os.minorVersion).\(os.patchVersion) image=\(img.width)x\(img.height) fixture=\(f.file)")
        probe(label: "accurate-cgimage", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .accurate, revision: nil, cpuOnly: false, cue: cue, expect: f.expect)
        probe(label: "accurate-url", handler: VNImageRequestHandler(url: fixtureURL(f), options: [:]), level: .accurate, revision: nil, cpuOnly: false, cue: cue, expect: f.expect)
        probe(label: "accurate-rev3", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .accurate, revision: VNRecognizeTextRequestRevision3, cpuOnly: false, cue: cue, expect: f.expect)
        probe(label: "accurate-cpu", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .accurate, revision: nil, cpuOnly: true, cue: cue, expect: f.expect)
        probe(label: "fast-cgimage", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .fast, revision: nil, cpuOnly: false, cue: cue, expect: f.expect)
        let revisions = VNRecognizeTextRequest.supportedRevisions
        print("Vision probe supported-revisions \(revisions.sorted())")
        for revision in revisions.sorted() where revision != VNRecognizeTextRequestRevision3 {
            probe(label: "accurate-rev\(revision)", handler: VNImageRequestHandler(cgImage: img, options: [:]), level: .accurate, revision: revision, cpuOnly: false, cue: cue, expect: f.expect)
        }
        if let pixels = pixelBuffer(from: img) {
            probePixels(label: "accurate-buffer", pixels: pixels, level: .accurate, cue: cue, expect: f.expect)
            probePixels(label: "fast-buffer", pixels: pixels, level: .fast, cue: cue, expect: f.expect)
        } else {
            print("Vision probe buffer failed to create a capture buffer")
        }
    }

    func probePixels(label: String, pixels: CVPixelBuffer, level: VNRequestTextRecognitionLevel, cue: SceneCue, expect: Fixture.Expect) {
        let start = Date()
        do {
            let boxes = try level == .fast ? ScreenText.readFast(pixels) : ScreenText.read(pixels)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            reportBoxes(label: label, boxes: boxes, cue: cue, expect: expect, level: level == .fast ? "fast" : "accurate", ms: ms)
        } catch {
            let ns = error as NSError
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            print("Vision probe \(label) failed domain=\(ns.domain) code=\(ns.code) description=\(ns.localizedDescription) level=\(level == .fast ? "fast" : "accurate") ms=\(ms)")
        }
    }

    func pixelBuffer(from image: CGImage) -> CVPixelBuffer? {
        var pixels: CVPixelBuffer?
        let attrs = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA, attrs, &pixels) == kCVReturnSuccess, let pixels else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    func probe(label: String, handler: VNImageRequestHandler, level: VNRequestTextRecognitionLevel, revision: Int?, cpuOnly: Bool, cue: SceneCue, expect: Fixture.Expect) {
        let captured = ProbeFailure()
        let request = VNRecognizeTextRequest { _, error in captured.error = error }
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = 0
        request.usesCPUOnly = cpuOnly
        if let revision { request.revision = revision }
        let start = Date()
        var thrown: Error?
        do { try handler.perform([request]) } catch { thrown = error }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        reportProbe(label: label, results: request.results, thrown: captured.error ?? thrown, cue: cue, expect: expect, level: level == .fast ? "fast" : "accurate", ms: ms)
    }

    func probeModern(image img: CGImage, cue: SceneCue, expect: Fixture.Expect, fast: Bool) async {
        var request = RecognizeTextRequest()
        request.recognitionLevel = fast ? .fast : .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        let start = Date()
        let label = fast ? "fast-modern" : "accurate-modern"
        let level = fast ? "fast" : "accurate"
        do {
            let observations = try await request.perform(on: img)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let boxes = observations.compactMap { item -> TextBox? in
                guard let top = item.topCandidates(1).first else { return nil }
                let b = item.boundingBox.cgRect
                return TextBox(top.string, Double(top.confidence), box: Box(b.minX, 1 - b.maxY, b.width, b.height))
            }
            reportBoxes(label: label, boxes: boxes, cue: cue, expect: expect, level: level, ms: ms)
        } catch {
            let ns = error as NSError
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            print("Vision probe \(label) failed domain=\(ns.domain) code=\(ns.code) description=\(ns.localizedDescription) level=\(level) ms=\(ms)")
        }
    }

    func reportProbe(label: String, results: [VNRecognizedTextObservation]?, thrown: Error?, cue: SceneCue, expect: Fixture.Expect, level: String, ms: Int) {
        if let thrown {
            let ns = thrown as NSError
            print("Vision probe \(label) failed domain=\(ns.domain) code=\(ns.code) description=\(ns.localizedDescription) level=\(level) ms=\(ms)")
            return
        }
        let boxes = (results ?? []).compactMap { item -> TextBox? in
            guard let top = item.topCandidates(1).first else { return nil }
            let b = item.boundingBox
            return TextBox(top.string, Double(top.confidence), box: Box(b.minX, 1 - b.maxY, b.width, b.height))
        }
        reportBoxes(label: label, boxes: boxes, cue: cue, expect: expect, level: level, ms: ms)
    }

    func reportBoxes(label: String, boxes: [TextBox], cue: SceneCue, expect: Fixture.Expect, level: String, ms: Int) {
        let reading = OfferReader.read(boxes, cue: cue)
        let fieldsMatch = reading?.platform.value.rawValue == expect.platform && reading?.pay?.value == expect.pay && reading?.km?.value == expect.km && reading?.minutes?.value == expect.minutes
        let maxConfidence = boxes.map(\.confidence).max() ?? 0
        print("Vision probe \(label) ok boxes=\(boxes.count) fieldsMatch=\(fieldsMatch) maxConfidence=\(String(format: "%.2f", maxConfidence)) level=\(level) ms=\(ms)")
    }
}

private final class ProbeFailure: @unchecked Sendable { var error: Error? }
#else
@Test func fixturesDecode() { #expect(Fixture.all.count == 5) }
#endif
