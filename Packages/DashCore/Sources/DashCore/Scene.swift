import Foundation

/// A small RGB copy of the screen. Cheap enough to check every frame before any text recognition runs.
public struct PixelGrid: Sendable {
    public let width: Int
    public let height: Int
    public var rgb: [UInt8]
    public init(width: Int, height: Int, rgb: [UInt8]) {
        precondition(rgb.count == width * height * 3)
        self.width = width; self.height = height; self.rgb = rgb
    }
    @inline(__always) func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let i = (y * width + x) * 3
        return (Int(rgb[i]), Int(rgb[i + 1]), Int(rgb[i + 2]))
    }
    /// Average brightness of a 12 x 24 grid. Two equal fingerprints mean nothing worth reading has changed.
    public var fingerprint: [UInt8] {
        let nx = 12, ny = 24
        var sums = [Int](repeating: 0, count: nx * ny), counts = sums
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let p = at(x, y), k = y * ny / height * nx + x * nx / width
                sums[k] += p.r * 3 + p.g * 6 + p.b
                counts[k] += 10
            }
        }
        return zip(sums, counts).map { UInt8($0 / max(1, $1)) }
    }
    public static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return zip(a, b).map { abs(Double($0) - Double($1)) }.max() ?? 255
    }
}

public struct SceneCue: Equatable, Sendable {
    public enum Tint: String, Sendable { case orangeRed, green }
    public struct Button: Equatable, Sendable { public var box: Box; public var tint: Tint
        public init(box: Box, tint: Tint) { self.box = box; self.tint = tint } }
    public var button: Button?
    public init(button: Button?) { self.button = button }

    public init(_ grid: PixelGrid) {
        func scan(_ tint: Tint, _ test: (Int, Int, Int) -> Bool) -> Button? {
            var best: (Int, Int, Int, Int)?
            var run: (Int, Int, Int, Int)?
            for y in Int(Double(grid.height) * 0.45)..<grid.height {
                var n = 0, lo = grid.width, hi = 0
                for x in 0..<grid.width {
                    let p = grid.at(x, y)
                    if test(p.r, p.g, p.b) { n += 1; lo = min(lo, x); hi = max(hi, x) }
                }
                // Wide and mostly filled. The countdown may have drained part of the button.
                if Double(n) >= Double(grid.width) * 0.24, Double(n) >= Double(hi - lo + 1) * 0.55 {
                    run = run.map { (min($0.0, lo), $0.1, max($0.2, hi), y) } ?? (lo, y, hi, y)
                    if let r = run, r.3 - r.1 > (best.map { $0.3 - $0.1 } ?? 0) { best = r }
                } else { run = nil }
            }
            guard let b = best else { return nil }
            let share = Double(b.3 - b.1 + 1) / Double(grid.height)
            guard share >= 0.018, share <= 0.13 else { return nil }
            return Button(box: Box(Double(b.0) / Double(grid.width), Double(b.1) / Double(grid.height),
                                   Double(b.2 - b.0 + 1) / Double(grid.width), share), tint: tint)
        }
        button = scan(.orangeRed) { r, g, b in r > 185 && g < 130 && b < 100 && r - g > 85 }
            ?? scan(.green) { r, g, b in g > 125 && r < 110 && b < 165 && g - r > 65 && g - b > 20 }
    }
}

public struct MapMarks: Equatable, Sendable {
    public struct Mark: Equatable, Sendable {
        public enum Kind: Sendable { case place, pickup, dropoff }
        public var x, y: Double
        public var kind: Kind
        /// How many single pins would fill this blob. Overlapping pins merge into one.
        public var weight: Double
        public init(x: Double, y: Double, kind: Kind, weight: Double = 1) { self.x = x; self.y = y; self.kind = kind; self.weight = weight }
    }
    public var you: Mark?
    public var pins: [Mark]
    public init(you: Mark?, pins: [Mark]) { self.you = you; self.pins = pins }

    /// Finds the location dot and place pins in the map part of an offer card.
    /// DoorDash draws white pins on a dark map. Uber draws green pickup bags and black drop-off squares on a light one.
    public init(_ grid: PixelGrid, mapBottom: Double, avoiding text: [Box] = []) {
        let bottom = min(grid.height, Int(Double(grid.height) * mapBottom)), top = Int(Double(grid.height) * 0.06)
        guard bottom - top > 12 else { self.init(you: nil, pins: []); return }
        let unit = Double(grid.width) / 196
        struct Blob { var x0, y0, x1, y1, area: Int; var sx, sy: Double }

        func blobs(erode: Bool, _ test: (Int, Int, Int) -> Bool) -> [Blob] {
            let w = grid.width, h = bottom - top
            var mask = [Bool](repeating: false, count: w * h)
            for y in 0..<h { for x in 0..<w { let p = grid.at(x, y + top); mask[y * w + x] = test(p.r, p.g, p.b) } }
            if erode {
                // Removes route lines and lettering, which are thinner than any pin.
                var thin = mask
                for y in 0..<h {
                    for x in 0..<w where mask[y * w + x] {
                        let inside = x > 0 && y > 0 && x < w - 1 && y < h - 1
                        thin[y * w + x] = inside && mask[y * w + x - 1] && mask[y * w + x + 1] && mask[(y - 1) * w + x] && mask[(y + 1) * w + x]
                            && mask[(y - 1) * w + x - 1] && mask[(y + 1) * w + x + 1] && mask[(y - 1) * w + x + 1] && mask[(y + 1) * w + x - 1]
                    }
                }
                mask = thin
            }
            var out: [Blob] = [], stack: [Int] = []
            for seed in mask.indices where mask[seed] {
                mask[seed] = false
                stack = [seed]
                var b = Blob(x0: w, y0: h, x1: 0, y1: 0, area: 0, sx: 0, sy: 0)
                while let i = stack.popLast() {
                    let x = i % w, y = i / w
                    b.x0 = min(b.x0, x); b.x1 = max(b.x1, x); b.y0 = min(b.y0, y); b.y1 = max(b.y1, y)
                    b.area += 1; b.sx += Double(x); b.sy += Double(y)
                    for dy in -1...1 {
                        for dx in -1...1 where dx != 0 || dy != 0 {
                            let nx = x + dx, ny = y + dy
                            if nx >= 0, ny >= 0, nx < w, ny < h, mask[ny * w + nx] { mask[ny * w + nx] = false; stack.append(ny * w + nx) }
                        }
                    }
                }
                out.append(b)
            }
            return out
        }
        func mark(_ b: Blob, _ kind: Mark.Kind) -> Mark {
            Mark(x: (b.sx / Double(b.area) + 0.5) / Double(grid.width), y: (b.sy / Double(b.area) + 0.5 + Double(top)) / Double(grid.height), kind: kind)
        }
        func plausible(_ b: Blob, _ low: Double, _ high: Double) -> Bool {
            let w = Double(b.x1 - b.x0 + 1) / unit, h = Double(b.y1 - b.y0 + 1) / unit
            let m = mark(b, .place)
            return w >= low && h >= low && w <= high && h <= high && Double(b.area) >= 0.42 * w * h * unit * unit
                && m.x > 0.03 && m.x < 0.97 && !text.contains { $0.contains(m.x, m.y) && $0.w > 0.06 }
        }

        let dots = blobs(erode: false) { r, g, b in b > 165 && r < 120 && b - r > 85 && g > 70 && b >= g }.filter { plausible($0, 2, 12) }
        let here = dots.max { $0.area < $1.area }.map { mark($0, .place) }

        var dark = 0, seen = 0
        for y in stride(from: top, to: bottom, by: 3) { for x in stride(from: 0, to: grid.width, by: 3) { let p = grid.at(x, y); seen += 1; if p.r + p.g + p.b < 260 { dark += 1 } } }
        var list: [(Blob, Mark.Kind)] = []
        if dark * 2 > seen {
            list = blobs(erode: true) { r, g, b in r > 208 && g > 208 && b > 208 }.filter { plausible($0, 2.5, 22) }.map { ($0, .place) }
        } else {
            list = blobs(erode: true) { r, g, b in g > 110 && r < 90 && g - r > 55 && g - b > 10 }.filter { plausible($0, 2.5, 22) }.map { ($0, .pickup) }
                + blobs(erode: true) { r, g, b in r < 45 && g < 45 && b < 45 }.filter { plausible($0, 2.5, 22) }.map { ($0, .dropoff) }
        }
        let areas = list.map { Double($0.0.area) }.sorted()
        let single = areas.isEmpty ? 1 : areas[areas.count / 2]
        let found = list.map { b, kind -> Mark in
            var m = mark(b, kind)
            m.weight = min(4, max(1, Double(b.area) / single))
            return m
        }.filter { m in here.map { hypot($0.x - m.x, ($0.y - m.y) * 2) > 0.02 } ?? true }
        self.init(you: here, pins: found)
    }
}
