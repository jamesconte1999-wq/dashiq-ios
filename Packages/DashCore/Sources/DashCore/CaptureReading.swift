import Foundation

/// Privacy-safe capture outcomes. Diagnostics keep an error domain and code only: never OCR text or a frame.
public enum CaptureRead {
    public struct Fault: Equatable, Sendable {
        public var domain: String
        public var code: Int
        public init(domain: String, code: Int) { self.domain = domain; self.code = code }
        public init(_ error: Error) {
            let ns = error as NSError
            domain = ns.domain
            code = ns.code
        }
        public var summary: String { "Screen reading failed (\(domain) \(code))" }
    }

    /// Distinguishes a failed OCR pass from a successful read that simply found no offer.
    public static func seen(reading: OfferReading?, announced: Bool, fault: Fault?) -> String {
        if let fault { return fault.summary }
        guard reading != nil else { return "No offer on screen" }
        return announced ? "Offer read" : "Offer found, checking the figures"
    }
}

/// First-pass map scene for one held frame. The downsampled grid is kept; a second uncompressed frame is not.
public struct HeldMapScene: Sendable {
    public let grid: PixelGrid
    public let fingerprint: [UInt8]
    public init(_ grid: PixelGrid) {
        self.grid = grid
        fingerprint = grid.fingerprint
    }
    public var aspect: Double { Double(grid.height) / Double(max(1, grid.width)) }

    /// A later offer must not inherit this frame's pins.
    public func belongs(to other: PixelGrid) -> Bool {
        PixelGrid.difference(fingerprint, other.fingerprint) < SamplingPolicy.movement
    }

    public func map(reading: OfferReading) -> (MapMarks, Double, [TextBox]) {
        (MapMarks(grid, mapBottom: reading.panelTop, avoiding: reading.labels.map(\.box)), aspect, reading.labels)
    }
}
