import Foundation

/// Fast fallback may vote only once for each live frame. The same buffer read again is not new evidence.
public struct DistinctFrames: Sendable {
    private var last: UInt64?
    public init() {}

    public mutating func accept(_ frame: UInt64) -> Bool {
        guard last != frame else { return false }
        last = frame
        return true
    }

    public mutating func reset() { last = nil }
}
