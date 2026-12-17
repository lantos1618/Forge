import Foundation

/// Procedural artwork from OneShot UI 0.13.0 examples/media.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Preparation only, never a draw-loop API.
public enum UIMediaArtwork {
    public enum Kind: String, CaseIterable, Codable, Sendable { case mountains, sea, city, dunes, abstract }
    public struct Recipe: Hashable, Codable, Sendable {
        public let kind: Kind, width: Int, height: Int, seed: UInt32, palette: Int, quality: Double
        public init(kind: Kind, width: Int, height: Int, seed: UInt32, palette: Int, quality: Double = 0.82) {
            self.kind = kind
            self.width = width
            self.height = height
            self.seed = seed
            self.palette = palette
            self.quality = quality
        }
        public var key: String {
            "media.art.v1.\(kind.rawValue).\(width)x\(height).s\(seed).p\(palette).q\(quality.bitPattern)"
        }
        public var isValid: Bool {
            width > 0 && height > 0 && width <= 4096 && height <= 4096 && palette >= 0 && quality.isFinite
                && quality >= 0 && quality <= 1
        }
    }
    public static let maximumAxis = 4096
    public static let palettes: [[UInt32]] = [
        [0x0F172A, 0xF97316, 0xFDBA74, 0x7C2D12, 0x1E293B, 0xFEF3C7],
        [0xE0F2FE, 0xBAE6FD, 0x0EA5E9, 0x075985, 0x0C4A6E, 0xFFFFFF],
        [0xFDF2F8, 0xFBCFE8, 0xF472B6, 0x9D174D, 0x500724, 0xFFF7ED],
        [0xECFDF5, 0xA7F3D0, 0x10B981, 0x065F46, 0x022C22, 0xFEF9C3],
        [0x1E1B4B, 0x3B82F6, 0x93C5FD, 0x1E3A8A, 0x0F172A, 0xE0E7FF],
        [0xFEF3C7, 0xFCD34D, 0xD97706, 0x78350F, 0x451A03, 0xFFFBEB],
        [0x111827, 0x374151, 0x9CA3AF, 0x4B5563, 0x030712, 0xF3F4F6],
        [0xFFF1F2, 0xFECDD3, 0xFB7185, 0x9F1239, 0x4C0519, 0xFFE4E6],
    ]
    struct Random {
        var state: UInt32
        mutating func next() -> Double {
            state &+= 0x6d2b_79f5
            var t = (state ^ (state >> 15)) &* (1 | state)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }
    static func ink(_ hex: UInt32, alpha: Double = 1) -> Ink {
        .init(Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255, Double(hex & 255) / 255, alpha)
    }
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Ink {
        func channel(_ shift: UInt32) -> Double {
            let x = Double((a >> shift) & 255)
            let y = Double((b >> shift) & 255)
            return floor(x + (y - x) * t + 0.5) / 255
        }
        return .init(channel(16), channel(8), channel(0))
    }
    /// Exact source dimensions and random-consumption order. Quality is a recipe
    /// identity only; commands retain RGBA, not a browser-specific JPEG encoding.
    public static func commands(for recipe: Recipe) -> [DrawCommand]? {
        guard recipe.isValid else { return nil }
        let w = Double(recipe.width)
        let h = Double(recipe.height)
        let p = palettes[recipe.palette % palettes.count]
        let rect = Rect(0, 0, w, h)
        let minimum = min(w, h)
        var random = Random(state: recipe.seed &* 97 &+ 13)
        var out: [DrawCommand] = [
            .linearGradient(rect, .init(0, 0), .init(0, 1), [.init(0, ink(p[0])), .init(1, ink(p[1]))])
        ]
        func radial(_ x: Double, _ y: Double, _ radius: Double, _ stops: [UIGradientStop]) -> DrawCommand {
            .radialGradient(rect, .init(x / w, y / h), 0, .init(x / w, y / h), radius / minimum, stops)
        }
        if recipe.kind == .abstract {
            for i in 0..<6 {
                let x = random.next() * w
                let y = random.next() * h
                let r = (0.25 + random.next() * 0.45) * max(w, h)
                let color = p[2 + i % 4]
                out.append(radial(x, y, r, [.init(0, ink(color, alpha: 221.0 / 255)), .init(1, ink(color, alpha: 0))]))
            }
            return out
        }
        let sunY = h * (0.25 + random.next() * 0.2)
        let sunX = w * (0.2 + random.next() * 0.6)
        out.append(
            radial(
                sunX, sunY, w * 0.5,
                [
                    .init(0, ink(p[5], alpha: 238.0 / 255)), .init(0.12, ink(p[5], alpha: 204.0 / 255)),
                    .init(0.13, ink(p[5], alpha: 85.0 / 255)), .init(1, ink(p[5], alpha: 0)),
                ]))
        if recipe.kind == .mountains {
            for layer in 0..<5 {
                let t = Double(layer) / 4
                var y = h * (0.5 + t * 0.28)
                var strip: [UIChartVertex] = []
                for px in stride(from: 0, through: recipe.width, by: 6) {
                    y += (random.next() - 0.5) * 22 * (1 - t * 0.5)
                    y = max(h * (0.34 + t * 0.25), min(h * (0.66 + t * 0.25), y))
                    strip.append(.init(Double(px), y))
                    strip.append(.init(Double(px), h))
                }
                // Monotone top/bottom strip, including the source's final slope
                // to (w,h). Concave ridges never use a center fan.
                strip.append(.init(w, h))
                out.append(.triangleStrip(strip, mix(p[2], p[4], t)))
            }
        }
        if recipe.kind == .dunes {
            for layer in 0..<5 {
                let t = Double(layer) / 4
                let f = 0.004 + random.next() * 0.006
                let phase = random.next() * 6
                let b = h * (0.55 + t * 0.1)
                var strip: [UIChartVertex] = []
                for px in stride(from: 0, through: recipe.width, by: 4) {
                    strip.append(
                        .init(Double(px), b + sin(Double(px) * f + phase) * h * 0.05 + Double(layer) * h * 0.06))
                    strip.append(.init(Double(px), h))
                }
                strip.append(.init(w, h))
                out.append(.triangleStrip(strip, mix(p[2], p[4], t)))
            }
        }
        if recipe.kind == .sea {
            let horizon = h * 0.6
            out.append(
                .linearGradient(
                    Rect(0, horizon, w, h - horizon), .init(0, 0), .init(0, 1),
                    [.init(0, ink(p[3])), .init(1, ink(p[4]))]))
            for i in 0..<26 {
                let y = horizon + pow(Double(i) / 26, 1.5) * (h - horizon)
                let width = (1 - Double(i) / 30) * w * 0.25 * (0.5 + random.next())
                let x = sunX - width / 2 + (random.next() - 0.5) * 20
                out.append(.fill(Rect(x, y, width, 1.5 + Double(i) * 0.12), ink(p[5], alpha: 102.0 / 255)))
            }
        }
        if recipe.kind == .city {
            var x = 0.0
            while x < w {
                let width = 14 + random.next() * 36
                let height = h * (0.18 + random.next() * 0.45)
                let color = mix(p[3], p[4], random.next() * 0.6)
                out.append(.fill(Rect(x, h - height, width, height), color))
                var y = h - height + 6
                while y < h - 6 {
                    var wx = x + 4
                    while wx < x + width - 4 {
                        if random.next() < 0.35 { out.append(.fill(Rect(wx, y, 3, 4), ink(p[5], alpha: 170.0 / 255))) }
                        wx += 7
                    }
                    y += 9
                }
                x += width + 2
            }
        }
        return out
    }
}
