import CoreGraphics
import CoreVideo
import DashCore
import DashVision
import Foundation
import ImageIO

/// On-device check of the five synthetic offer cards. Results stay on this phone.
struct OCRSelfTest {
    struct Card: Decodable {
        struct Expect: Decodable { var platform: String, pay: Double, km: Double, minutes: Double }
        var file: String
        var expect: Expect
    }

    struct Line: Identifiable {
        var id: String
        var title: String
        var detail: String
    }

    static func run() -> [Line] {
        guard let cards = loadCards() else { return [Line(id: "missing", title: "Fixtures", detail: "The synthetic cards are missing from this build.")] }
        var lines: [Line] = []
        for card in cards {
            guard let image = loadImage(card.file) else {
                lines.append(Line(id: card.file, title: card.file, detail: "Could not open the fixture image."))
                continue
            }
            lines.append(measure(card: card, image: image, pixels: nil, fast: false))
            lines.append(measure(card: card, image: image, pixels: nil, fast: true))
            if let pixels = buffer(from: image) {
                lines.append(measure(card: card, image: image, pixels: pixels, fast: false))
                lines.append(measure(card: card, image: image, pixels: pixels, fast: true))
            } else {
                lines.append(Line(id: card.file + "-buffer", title: card.file + " buffer", detail: "Could not make a capture buffer."))
            }
        }
        return lines
    }

    private static func measure(card: Card, image: CGImage, pixels: CVPixelBuffer?, fast: Bool) -> Line {
        let path = pixels == nil ? "image" : "buffer"
        let level = fast ? "fast" : "accurate"
        let title = "\(card.file) \(level) \(path)"
        let start = Date()
        do {
            let boxes: [TextBox]
            if let pixels {
                boxes = try fast ? ScreenText.readFast(pixels) : ScreenText.read(pixels)
            } else {
                boxes = try fast ? ScreenText.readFast(image) : ScreenText.read(image)
            }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if boxes.isEmpty {
                return Line(id: title, title: title, detail: "\(ms) ms. OCR ran and found no text.")
            }
            let grid = pixels.flatMap { PixelGrid($0) } ?? PixelGrid(image)
            let cue = grid.map(SceneCue.init)
            guard let reading = OfferReader.read(boxes, cue: cue) else {
                let confidence = boxes.map(\.confidence).max() ?? 0
                return Line(id: title, title: title, detail: "\(ms) ms. Parser rejected the text. Highest confidence \(String(format: "%.2f", confidence)).")
            }
            var tracker = OfferTracker()
            _ = tracker.ingest(reading, at: Date())
            let confirmed = tracker.live != nil
            let pay = reading.pay.map { String(format: "%.2f", $0.value) } ?? "none"
            let km = reading.km.map { String(format: "%.1f", $0.value) } ?? "none"
            let minutes = reading.minutes.map { String(format: "%.0f", $0.value) } ?? "none"
            let confidence = max(reading.pay?.confidence ?? 0, reading.km?.confidence ?? 0)
            let fields = reading.pay?.value == card.expect.pay && reading.km?.value == card.expect.km && reading.minutes?.value == card.expect.minutes
            let state = confirmed ? "tracker confirmed" : "tracker still checking"
            return Line(id: title, title: title, detail: "\(ms) ms. Pay \(pay), \(km) km, \(minutes) min. Confidence \(String(format: "%.2f", confidence)). Fields \(fields ? "match" : "differ"). \(state).")
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let ns = error as NSError
            return Line(id: title, title: title, detail: "\(ms) ms. OCR failed \(ns.domain) \(ns.code).")
        }
    }

    private static func loadCards() -> [Card]? {
        guard let url = Bundle.main.url(forResource: "cards", withExtension: "json", subdirectory: "OCRFixtures")
                ?? Bundle.main.url(forResource: "cards", withExtension: "json") else { return nil }
        return try? JSONDecoder().decode([Card].self, from: Data(contentsOf: url))
    }

    private static func loadImage(_ name: String) -> CGImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "OCRFixtures")
            ?? Bundle.main.url(forResource: name, withExtension: "png")
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func buffer(from image: CGImage) -> CVPixelBuffer? {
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
}
