import Foundation

/// Resolved sRGB theme samples. Hosts inject a new palette when appearance changes;
/// no color resolution or content scan occurs during drawing. RGB arithmetic matches
/// the reference Canvas ImageData (including Uint8ClampedArray rounding).
public struct UIBinaryPalette: Sendable, Equatable {
    public let card, muted, text, accent, line, c2, c3, c4, bad: Ink
    public let fingerprint: UInt64
    private let roleColors: [Ink]
    public init(resolveInk: (Ink) -> Ink = { $0 }) {
        func resolved(_ ink: Ink) -> Ink {
            let c = resolveInk(ink)
            func finite(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }
            return Ink(finite(c.r), finite(c.g), finite(c.b), finite(c.a))
        }
        let defaults: [Ink] = [
            .background, .panel, .raised, .line, .text, .muted, .accent, .selected, .syntaxString, .syntaxNumber,
            .success, .warning, .danger, .onPrimary, .opaquePanel,
        ]
        roleColors = defaults.map(resolved)
        card = resolved(.panel)
        muted = resolved(.muted)
        text = resolved(.text)
        accent = resolved(.accent)
        line = resolved(.line)
        c2 = resolved(.success)
        c3 = resolved(.syntaxString)
        c4 = resolved(.accent)
        bad = resolved(.danger)
        var hash: UInt64 = 14_695_981_039_346_656_037
        for c in roleColors + [card, muted, text, accent, line, c2, c3, c4, bad] {
            for v in [c.r, c.g, c.b, c.a] {
                var bits = v.bitPattern
                for _ in 0..<8 {
                    hash = (hash ^ (bits & 255)) &* 1_099_511_628_211
                    bits >>= 8
                }
            }
        }
        fingerprint = hash
    }
    public static func mix(_ a: Ink, _ b: Ink, _ fraction: Double) -> Ink {
        let f = fraction.isFinite ? min(1, max(0, fraction)) : 0
        return Ink(a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f, a.a + (b.a - a.a) * f)
    }
    /// The strip quantizes the interpolation fraction to10% within its current
    /// neighboring stops. ByteMap instead chooses one of65 continuous samples.
    public func entropyColor(_ bits: Double, quantized: Bool = false) -> Ink {
        let value = bits.isFinite ? min(8, max(0, bits)) : 0
        let stops: [(Double, Ink)] = [(0, muted), (4, Self.mix(muted, c2, 0.45)), (6.4, c2), (7.2, c3), (8, bad)]
        var i = 0
        while i < stops.count - 2 && value > stops[i + 1].0 { i += 1 }
        let a = stops[i]
        let z = stops[i + 1]
        var fraction = (value - a.0) / (z.0 - a.0)
        if quantized { fraction = floor(fraction * 10 + 0.5) / 10 }
        return Self.mix(a.1, z.1, fraction)
    }
    public func mapEntropyColor(_ bits: Double) -> Ink {
        let bits = bits.isFinite ? bits : 0
        let value = floor(min(8, max(0, bits)) * 8 + 0.5) / 8
        let stops: [(Double, Ink)] = [
            (0, pixel(muted)), (4, pixel(Self.mix(muted, c2, 0.45))), (6.4, pixel(c2)), (7.2, pixel(c3)),
            (8, pixel(bad)),
        ]
        var i = 0
        while i < stops.count - 2 && value > stops[i + 1].0 { i += 1 }
        return pixel(Self.mix(stops[i].1, stops[i + 1].1, (value - stops[i].0) / (stops[i + 1].0 - stops[i].0)))
    }
    public var classColors: [Ink] { [line, c2, c4, c3].map(pixel) }
    public func resolve(_ ink: Ink) -> Ink {
        guard let role = ink.role, let i = ColorRole.allCases.firstIndex(of: role), roleColors.indices.contains(i)
        else { return ink }
        return roleColors[i].opacity(ink.a)
    }
    public func sectionColor(_ index: Int, sections: [UIBinarySection]) -> Ink {
        if sections.indices.contains(index), let c = sections[index].color { return resolve(c) }
        let colors = [c2, c4, c3, resolve(.warning), muted, bad, resolve(.syntaxNumber), Self.mix(c2, c4, 0.5)]
        return colors[max(0, index) % colors.count]
    }
    public func pixel(_ c: Ink) -> Ink {
        func channel(_ x: Double) -> Double {
            ((x.isFinite ? min(1, max(0, x)) : 0) * 255).rounded(.toNearestOrEven) / 255
        }
        return Ink(channel(c.r), channel(c.g), channel(c.b), 1)
    }
    public func classColor(weights: [Float]) -> Ink {
        let colors = classColors
        var r = 0.0
        var g = 0.0
        var b = 0.0
        for i in 0..<min(4, weights.count) {
            r += colors[i].r * Double(weights[i])
            g += colors[i].g * Double(weights[i])
            b += colors[i].b * Double(weights[i])
        }
        return pixel(Ink(r, g, b))
    }
    public var gradient: [UIGradientStop] {
        [.init(0, muted), .init(0.5, Self.mix(muted, c2, 0.45)), .init(0.8, c2), .init(0.9, c3), .init(1, bad)]
    }
}
