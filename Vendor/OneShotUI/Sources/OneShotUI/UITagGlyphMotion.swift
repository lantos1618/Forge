import Foundation

/// Finite CSS-style transitions shared by chart and ribbon glyphs.
/// Relative positions stay independent of document scroll and card placement.
public struct UITagGlyphMotion: Sendable {
    public struct Frame: Sendable, Equatable {
        public var x, y, scale, halo: Double
        public init(x: Double, y: Double, scale: Double, halo: Double) {
            self.x = x
            self.y = y
            self.scale = scale
            self.halo = halo
        }
    }
    private struct Flight: Sendable {
        var from, target: Frame
        var positionAt: Double?, effectAt: Double?
        var frame: Frame
        var moving: Bool { positionAt != nil || effectAt != nil }
        mutating func advance(at now: Double, snap: Bool) {
            if snap {
                frame = target
                positionAt = nil
                effectAt = nil
                return
            }
            let p = positionAt.map { min(1, max(0, (now - $0) / 0.3)) } ?? 1
            let e = effectAt.map { min(1, max(0, (now - $0) / 0.15)) } ?? 1
            let pe = UITagGlyphMotion.ease(p)
            let ee = UITagGlyphMotion.ease(e)
            frame = Frame(
                x: from.x + (target.x - from.x) * pe, y: from.y + (target.y - from.y) * pe,
                scale: from.scale + (target.scale - from.scale) * ee, halo: from.halo + (target.halo - from.halo) * ee)
            if p >= 1 { positionAt = nil }
            if e >= 1 { effectAt = nil }
        }
    }
    private var entries: [String: Flight] = [:]
    public var isAnimating: Bool { entries.values.contains { $0.moving } }
    public init() {}
    private static func ease(_ x: Double) -> Double { UIFeedbackCurve.ease.value(x) }
    public mutating func prepare(_ targets: [String: Frame], at now: Double, snap: Bool) {
        var next: [String: Flight] = [:]
        for (key, target) in targets {
            var f = entries[key] ?? Flight(from: target, target: target, frame: target)
            f.advance(at: now, snap: snap)
            if target.x != f.target.x || target.y != f.target.y {
                f.from.x = f.frame.x
                f.from.y = f.frame.y
                f.positionAt = snap ? nil : now
            }
            if target.scale != f.target.scale || target.halo != f.target.halo {
                f.from.scale = f.frame.scale
                f.from.halo = f.frame.halo
                f.effectAt = snap ? nil : now
            }
            f.target = target
            f.advance(at: now, snap: snap)
            next[key] = f
        }
        entries = next
    }
    public mutating func advance(at now: Double, snap: Bool) {
        guard snap || isAnimating else { return }
        for key in entries.keys { entries[key]!.advance(at: now, snap: snap) }
    }
    public func frame(_ key: String) -> Frame? { entries[key]?.frame }
    public func offset(_ key: String) -> Frame? {
        entries[key].map {
            Frame(x: $0.frame.x - $0.target.x, y: $0.frame.y - $0.target.y, scale: $0.frame.scale, halo: $0.frame.halo)
        }
    }
}
