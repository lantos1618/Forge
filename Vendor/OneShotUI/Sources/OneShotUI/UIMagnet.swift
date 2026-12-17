import Foundation

/// Pure native translation of src/lib/magnet.tsx in OneShot UI0.13.0,
/// commit83a885a0c3893547752ca8f33aea8c3add2ede92. Distances are track
/// pixels. Native host clocks use seconds, so speed is px/s (source px/ms×1000).
public enum UIMagnet {
    public enum Pull: String, CaseIterable, Sendable { case edges, center, inside }
    public enum Mark: Sendable, Equatable {
        case point(Double, label: String? = nil, radius: Double? = nil, strength: Double = 1)
        case zone(from: Double, to: Double, label: String? = nil, pull: Pull = .edges, strength: Double? = nil)
    }
    public enum Kind: String, Sendable { case point, edge, center }
    public struct Hit: Sendable, Equatable {
        public let value: Double
        public let label: String?
        public let kind: Kind
        public let index: Int
        public let magnet: Mark
    }
    public struct Zone: Sendable, Equatable {
        public let lower, upper: Double
        public let label: String?
        public let pull: Pull
        public let strength: Double?
        public let index: Int
    }
    public struct State: Sendable, Equatable {
        public fileprivate(set) var held: Hit?
        public fileprivate(set) var raw: Double?
        public fileprivate(set) var time: Double?
        public fileprivate(set) var speed = 0.0
        public init() {}
    }
    public struct Options: Sendable {
        public let range: ClosedRange<Double>
        public let step: Double?
        public let pixels, radius, release, flick: Double
        public init(
            range: ClosedRange<Double>, step: Double? = nil, pixels: Double = 240,
            radius: Double = 8, release: Double? = nil, flick: Double = 1000
        ) {
            let valid =
                range.lowerBound.isFinite && range.upperBound.isFinite && (range.upperBound - range.lowerBound).isFinite
            self.range = valid ? range : 0...100
            self.step = step.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            self.pixels = pixels.isFinite && pixels > 0 ? pixels : 240
            self.radius = radius.isFinite && radius >= 0 ? radius : 8
            self.release = max(self.radius, release.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? self.radius + 10)
            self.flick = flick.isFinite && flick >= 0 ? flick : 1000
        }
        fileprivate var scale: Double {
            pixels / (range.upperBound - range.lowerBound == 0 ? 1 : range.upperBound - range.lowerBound)
        }
        fileprivate func quantize(_ value: Double) -> Double {
            let value = value.isFinite ? value : range.lowerBound
            if let step { return UISliderValue(value, range: range, step: step).value }
            return min(range.upperBound, max(range.lowerBound, value))
        }
    }
    public struct Result: Sendable {
        public let value: Double
        public let snapped: Hit?
        public let zone: Zone?
        public let state: State
        public let captured, released, fast: Bool
    }
    private struct Anchor {
        let hit: Hit
        var capture, release: Double
    }
    private static func strength(_ value: Double?, fallback: Double) -> Double {
        value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? fallback
    }
    public static func zones(_ marks: [Mark]) -> [Zone] {
        marks.enumerated().compactMap { index, mark in
            guard case .zone(let from, let to, let label, let pull, let strength) = mark, from.isFinite, to.isFinite
            else { return nil }
            return Zone(
                lower: min(from, to), upper: max(from, to), label: label, pull: pull, strength: strength, index: index)
        }
    }
    private static func anchors(_ marks: [Mark], options o: Options) -> [Anchor] {
        var result: [Anchor] = []
        let extra = max(0, o.release - o.radius)
        for (index, mark) in marks.enumerated() {
            switch mark {
            case .point(let value, let label, let radius, let power):
                guard value.isFinite else { continue }
                let radius = radius.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? o.radius
                let k = strength(power, fallback: 1)
                result.append(
                    Anchor(
                        hit: Hit(value: o.quantize(value), label: label, kind: .point, index: index, magnet: mark),
                        capture: radius * k, release: (radius + extra) * k))
            case .zone(let from, let to, let label, let pull, let power):
                guard from.isFinite, to.isFinite else { continue }
                let a = min(from, to)
                let b = max(from, to)
                let k = strength(power, fallback: 1)
                if pull == .edges {
                    for value in [a, b] {
                        result.append(
                            Anchor(
                                hit: Hit(
                                    value: o.quantize(value), label: label, kind: .edge, index: index, magnet: mark),
                                capture: o.radius * k, release: o.release * k))
                    }
                } else if pull == .center {
                    let capture = max(o.radius, (b - a) * o.scale / 4) * k
                    result.append(
                        Anchor(
                            hit: Hit(
                                value: o.quantize((a + b) / 2), label: label, kind: .center, index: index, magnet: mark),
                            capture: capture, release: capture + extra))
                }
            }
        }
        let sorted = result.indices.sorted {
            result[$0].hit.value == result[$1].hit.value ? $0 < $1 : result[$0].hit.value < result[$1].hit.value
        }
        for (position, index) in sorted.enumerated() {
            let neighbours = [
                position > 0 ? sorted[position - 1] : nil, position + 1 < sorted.count ? sorted[position + 1] : nil,
            ].compactMap { $0 }
            let gaps = neighbours.map { abs(result[$0].hit.value - result[index].hit.value) * o.scale }.filter {
                $0 > 0
            }
            guard let gap = gaps.min() else { continue }
            result[index].capture = min(result[index].capture, gap * 0.3)
            result[index].release = max(result[index].capture, min(result[index].release, gap * 0.5))
        }
        return result
    }
    private static func sameKey(_ a: Hit, _ b: Hit) -> Bool {
        a.index == b.index && a.kind == b.kind && a.value == b.value
    }
    private static func zone(at value: Double, in zones: [Zone]) -> Zone? {
        zones.first { value >= $0.lower && value <= $0.upper }
    }
    private static func viscous(_ raw: Double, zones: [Zone], options o: Options) -> Double {
        var value = raw
        for zone in zones where zone.pull == .inside {
            let a = zone.lower
            let b = zone.upper
            let width = b - a
            guard width > 0 else { continue }
            let margin = max(width / 2, o.release / o.scale)
            let extra = min(strength(zone.strength, fallback: 0.5) * width, margin)
            let half = extra / 2
            let low = a - margin
            let high = b + margin
            guard value > low, value < high else { continue }
            if value < a - half {
                value = low + (value - low) * (margin / (margin - half))
            } else if value <= b + half {
                value = a + (value - (a - half)) * (width / (width + extra))
            } else {
                value = b + (value - (b + half)) * (margin / (margin - half))
            }
        }
        return value
    }
    public static func resolve(
        _ raw: Double, marks: [Mark], state: State = State(), options o: Options,
        at time: Double? = nil, bypass: Bool = false
    ) -> Result {
        guard raw.isFinite, time.map(\.isFinite) ?? true else {
            let value = state.held?.value ?? o.quantize(state.raw ?? o.range.lowerBound)
            return Result(
                value: value, snapped: state.held, zone: zone(at: value, in: zones(marks)), state: state,
                captured: false, released: false, fast: false)
        }
        var speed = state.speed
        if let time, let before = state.time, let previous = state.raw, time > before {
            let elapsed = time - before
            let alpha = 1 - exp(-elapsed / 0.012)
            speed += alpha * (abs(raw - previous) * o.scale / elapsed - speed)
        }
        let fast = speed > o.flick
        let zones = zones(marks)
        var next = State()
        next.raw = raw
        next.time = time ?? state.time
        next.speed = speed
        if bypass {
            let value = o.quantize(raw)
            return Result(
                value: value, snapped: nil, zone: zone(at: value, in: zones), state: next, captured: false,
                released: state.held != nil, fast: fast)
        }
        let mapped = min(o.range.upperBound, max(o.range.lowerBound, viscous(raw, zones: zones, options: o)))
        let anchors = anchors(marks, options: o)
        func distance(_ anchor: Anchor) -> Double { abs(mapped - anchor.hit.value) * o.scale }
        var near: Anchor?
        for anchor in anchors where distance(anchor) <= anchor.capture {
            if near.map({ distance(anchor) < distance($0) }) ?? true { near = anchor }
        }
        var held = state.held.flatMap { old in anchors.first { sameKey($0.hit, old) } }
        if let anchor = held, fast || distance(anchor) > anchor.release { held = nil }
        let hit = (!fast && near != nil && (held.map { distance(near!) < distance($0) } ?? true)) ? near : held
        next.held = hit?.hit
        let captured = next.held.map { mark in state.held.map { !sameKey(mark, $0) } ?? true } ?? false
        let released = state.held.map { previous in next.held.map { !sameKey(previous, $0) } ?? true } ?? false
        let value = hit?.hit.value ?? o.quantize(mapped)
        return Result(
            value: value, snapped: hit?.hit, zone: zone(at: value, in: zones), state: next, captured: captured,
            released: released, fast: fast)
    }
    public static func at(_ value: Double, marks: [Mark], options: Options) -> (hit: Hit?, zone: Zone?, label: String?)
    {
        let epsilon =
            1e-9
            * (options.range.upperBound - options.range.lowerBound == 0
                ? 1 : options.range.upperBound - options.range.lowerBound)
        let hit = anchors(marks, options: options).first { abs($0.hit.value - value) <= epsilon }?.hit
        let zone = zone(at: value, in: zones(marks))
        return (hit, zone, hit?.label ?? zone?.label)
    }
    public static func stops(_ marks: [Mark], options o: Options) -> [Double] {
        var values: [Double] = []
        for mark in marks {
            switch mark {
            case .point(let value, _, _, _): if value.isFinite { values.append(o.quantize(value)) }
            case .zone(let a, let b, _, let pull, _):
                guard a.isFinite, b.isFinite else { continue }
                values += [o.quantize(a), o.quantize(b)]
                if pull == .center { values.append(o.quantize((a + b) / 2)) }
            }
        }
        return Array(Set(values)).sorted()
    }
    public static func next(_ value: Double, direction: Int, marks: [Mark], options o: Options) -> Double? {
        let epsilon =
            1e-9 * (o.range.upperBound - o.range.lowerBound == 0 ? 1 : o.range.upperBound - o.range.lowerBound)
        let stops = stops(marks, options: o)
        return direction > 0 ? stops.first { $0 > value + epsilon } : stops.reversed().first { $0 < value - epsilon }
    }
}
