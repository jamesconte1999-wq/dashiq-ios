import DashCore
import Foundation

#if canImport(Vision)
import CoreGraphics
import CoreVideo
import Vision
import VideoToolbox

public enum ScreenText {
    /// Reads all text with its position. `region` is in top-left screen fractions; restricting it raises accuracy
    /// because Vision scales the region, not the whole screen, to its working size.
    public static func read(_ handler: VNImageRequestHandler, region: Box = Box(0, 0, 1, 1), careful: Bool = false) throws -> [TextBox] {
        try read(makeHandler: { handler }, region: region, careful: careful, imageWidth: nil, imageHeight: nil)
    }
    public static func read(_ image: CGImage, region: Box = Box(0, 0, 1, 1), careful: Bool = false) throws -> [TextBox] {
        try read(makeHandler: { VNImageRequestHandler(cgImage: image, options: [:]) }, region: region, careful: careful, imageWidth: image.width, imageHeight: image.height)
    }
    public static func read(_ pixels: CVPixelBuffer, region: Box = Box(0, 0, 1, 1), careful: Bool = false) throws -> [TextBox] {
        try read(makeHandler: { VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]) }, region: region, careful: careful,
                 imageWidth: CVPixelBufferGetWidth(pixels), imageHeight: CVPixelBufferGetHeight(pixels))
    }

    /// Accurate recognition first. If that engine cannot run, retry once with the fast model.
    /// Fixture assertions still have to pass on whichever result is returned.
    static func read(makeHandler: () -> VNImageRequestHandler, region: Box, careful: Bool, imageWidth: Int?, imageHeight: Int?) throws -> [TextBox] {
        do {
            return try recognize(makeHandler(), region: region, careful: careful, level: .accurate, imageWidth: imageWidth, imageHeight: imageHeight)
        } catch {
            let accurateError = error
            let size = imageWidth.flatMap { w in imageHeight.map { "\(w)x\($0)" } } ?? "unknown"
            let os = ProcessInfo.processInfo.operatingSystemVersion
            print("Vision OCR retrying level=fast image=\(size) os=\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
            do {
                return try recognize(makeHandler(), region: region, careful: careful, level: .fast, imageWidth: imageWidth, imageHeight: imageHeight)
            } catch {
                throw accurateError
            }
        }
    }

    static func recognize(_ handler: VNImageRequestHandler, region: Box, careful: Bool, level: VNRequestTextRecognitionLevel, imageWidth: Int?, imageHeight: Int?) throws -> [TextBox] {
        let captured = RequestFailure()
        let request = VNRecognizeTextRequest { _, error in captured.error = error }
        request.recognitionLevel = level
        request.usesLanguageCorrection = careful
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = 0
        request.regionOfInterest = CGRect(x: region.x, y: 1 - region.maxY, width: region.w, height: region.h)
        do {
            try handler.perform([request])
        } catch {
            logFailure(completion: captured.error, thrown: error, width: imageWidth, height: imageHeight, level: level)
            throw captured.error ?? error
        }
        if let error = captured.error {
            logFailure(completion: error, thrown: error, width: imageWidth, height: imageHeight, level: level)
            throw error
        }
        return (request.results ?? []).compactMap { item in
            guard let top = item.topCandidates(1).first else { return nil }
            let b = item.boundingBox
            return TextBox(top.string, Double(top.confidence),
                           box: Box(region.x + b.minX * region.w, region.y + (1 - b.maxY) * region.h, b.width * region.w, b.height * region.h))
        }
    }

    /// Privacy-safe: domain, code, description, image size, recognition level, OS. Never logs recognized text.
    static func logFailure(completion: Error?, thrown: Error, width: Int?, height: Int?, level: VNRequestTextRecognitionLevel) {
        let reported = (completion ?? thrown) as NSError
        let thrownNS = thrown as NSError
        let size = width.flatMap { w in height.map { "\(w)x\($0)" } } ?? "unknown"
        let levelName = level == .fast ? "fast" : "accurate"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var line = "Vision OCR failed domain=\(reported.domain) code=\(reported.code) description=\(reported.localizedDescription) image=\(size) level=\(levelName) os=\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        if thrownNS.domain != reported.domain || thrownNS.code != reported.code {
            line += " thrownDomain=\(thrownNS.domain) thrownCode=\(thrownNS.code) thrownDescription=\(thrownNS.localizedDescription)"
        }
        if let underlying = reported.userInfo[NSUnderlyingErrorKey] as? NSError {
            line += " underlyingDomain=\(underlying.domain) underlyingCode=\(underlying.code) underlyingDescription=\(underlying.localizedDescription)"
        }
        print(line)
    }
}

private final class RequestFailure: @unchecked Sendable {
    var error: Error?
}

extension PixelGrid {
    public init?(_ image: CGImage, width: Int = 196) {
        let height = max(1, image.height * width / max(1, image.width))
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, rgb: rgba.enumerated().compactMap { $0.offset % 4 == 3 ? nil : $0.element })
    }

    /// Samples a BGRA frame directly. Falls back to a Core Graphics conversion for other formats.
    public init?(_ pixels: CVPixelBuffer, width: Int = 196) {
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA else {
            var image: CGImage?
            VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
            guard let image else { return nil }
            self.init(image, width: width)
            return
        }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels), stride = CVPixelBufferGetBytesPerRow(pixels)
        guard w >= width else { return nil }
        let height = h * width / w
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        let sx = Double(w) / Double(width), sy = Double(h) / Double(height)
        // Averages four samples per output pixel, which keeps thin anti-aliased edges from flickering.
        let ox = [Int(sx * 0.25), Int(sx * 0.75)], oy = [Int(sy * 0.25), Int(sy * 0.75)]
        for y in 0..<height {
            for x in 0..<width {
                let bx = Int(Double(x) * sx), by = Int(Double(y) * sy)
                var r = 0, g = 0, b = 0
                for dy in oy {
                    for dx in ox {
                        let p = base + min(h - 1, by + dy) * stride + min(w - 1, bx + dx) * 4
                        b += Int(p[0]); g += Int(p[1]); r += Int(p[2])
                    }
                }
                let i = (y * width + x) * 3
                rgb[i] = UInt8(r / 4); rgb[i + 1] = UInt8(g / 4); rgb[i + 2] = UInt8(b / 4)
            }
        }
        self.init(width: width, height: height, rgb: rgb)
    }
}
#endif
