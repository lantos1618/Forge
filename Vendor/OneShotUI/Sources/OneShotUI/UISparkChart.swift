import Foundation

/// SparkChart from oneshot-ui 0.9.0 primitives.tsx:448–505, commit
/// e264afeccfda37d0f828feabb68f981a0dc3839d (blob aedf487bbf71edcb2e7457279a36f9baf79d87c0).
/// Geometry and data transitions are host-clocked; no timers or app dependencies.
public enum UISparkChart {
    public enum Variant: String, Sendable, CaseIterable { case line, bars, winloss, area }
    public enum Curve: Sendable { case linear, monotone }
    public struct Snapshot: Sendable {
        public let values, shown: [Double], lower, upper, amplitude: Double
        fileprivate let directions: [Double]
        public var collapsed: Self {
            Self(values: values, shown: shown, lower: lower, upper: upper, amplitude: 0, directions: directions)
        }
    }
    public struct Bar: Sendable {
        public let index: Int, rect: Rect, direction: Double
        public let last: Bool
    }
    public struct Layout: Sendable {
        public let points: [UIChartVertex], bars: [Bar], baseline: Double, targetY: Double?
        public let minimumIndex, maximumIndex: Int?
    }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    private static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double {
        a == b ? a : (a >= 0 && b >= 0 || a <= 0 && b <= 0 ? a + (b - a) * p : a * (1 - p) + b * p)
    }
    public static func snapshot(_ data: [Double]) -> Snapshot {
        let values = data.filter(\.isFinite)
        let directions = values.indices.map { $0 == 0 ? 0 : (values[$0] >= values[$0 - 1] ? 1.0 : -1.0) }
        return Snapshot(
            values: values, shown: values, lower: values.min() ?? 0, upper: values.max() ?? 0, amplitude: 1,
            directions: directions)
    }
    /// New arrays of a different length snap, as source path interpolation does.
    public static func interpolated(from: Snapshot, to: Snapshot, progress: Double) -> Snapshot {
        let p = unit(progress)
        guard from.shown.count == to.shown.count, p < 1 else { return to }
        return Snapshot(
            values: to.values, shown: zip(from.shown, to.shown).map { mix($0, $1, p) },
            lower: mix(from.lower, to.lower, p), upper: mix(from.upper, to.upper, p),
            amplitude: mix(from.amplitude, to.amplitude, p),
            directions: zip(from.directions, to.directions).map { mix($0, $1, p) })
    }
    public static func layout(
        _ snapshot: Snapshot, variant: Variant = .line, in rect: Rect, reveal: Double = 1, target: Double? = nil
    ) -> Layout {
        let line = variant == .line || variant == .area
        let pad = line ? min(4, max(0, rect.height / 2)) : 0
        let base = rect.y + rect.height - pad
        guard snapshot.shown.count >= 2, rect.isFiniteAndNonEmpty
        else { return Layout(points: [], bars: [], baseline: base, targetY: nil, minimumIndex: nil, maximumIndex: nil) }
        let target = target.flatMap { $0.isFinite ? $0 : nil }
        let lo = min(snapshot.lower, target ?? snapshot.lower)
        let hi = max(snapshot.upper, target ?? snapshot.upper)
        let magnitude = max(abs(lo), abs(hi))
        let scale = magnitude > 1e100 ? magnitude : 1
        let span = hi / scale - lo / scale
        let denominator = span > 0 ? span : 1 / scale
        let progress = unit(reveal) * snapshot.amplitude
        let n = snapshot.shown.count
        func fraction(_ value: Double) -> Double {
            min(1, max(0, (value / scale - lo / scale) / max(Double.leastNonzeroMagnitude, denominator)))
        }
        // Native canvases reserve marker radius horizontally instead of relying
        // on SVG overflow-visible, so first/last dots remain completely visible.
        let side = line ? min(3, rect.width / 2) : 0
        let width = max(0, rect.width - side * 2)
        let points = snapshot.shown.enumerated().map { i, value in
            UIChartVertex(
                rect.x + side + Double(i) / Double(n - 1) * width,
                base - fraction(value) * max(0, rect.height - pad * 2) * progress)
        }
        let slot = rect.width / Double(n)
        let barWidth = max(0, slot - 1.2)
        var bars: [Bar] = []
        if variant == .bars {
            for i in snapshot.shown.indices {
                let height = (min(4, rect.height) + fraction(snapshot.shown[i]) * max(0, rect.height - 6)) * progress
                bars.append(
                    Bar(
                        index: i,
                        rect: Rect(
                            rect.x + Double(i) * slot + min(0.6, slot / 2), rect.y + rect.height - height, barWidth,
                            height), direction: 1, last: i == n - 1))
            }
        } else if variant == .winloss {
            let baseline = rect.y + rect.height / 2
            let h = rect.height * 0.3
            for i in snapshot.shown.indices where i > 0 {
                let direction = snapshot.directions[i] * progress
                let k = abs(direction)
                let top = direction >= 0 ? baseline - (h + 1) * k : baseline + k
                bars.append(
                    Bar(
                        index: i, rect: Rect(rect.x + Double(i) * slot + min(0.6, slot / 2), top, barWidth, h * k),
                        direction: direction, last: i == n - 1))
            }
        }
        let minimum = snapshot.values.min().flatMap { snapshot.values.firstIndex(of: $0) }
        let maximum = snapshot.values.max().flatMap { snapshot.values.firstIndex(of: $0) }
        return Layout(
            points: points, bars: bars, baseline: variant == .winloss ? rect.y + rect.height / 2 : rect.y + rect.height,
            targetY: target.map { base - fraction($0) * max(0, rect.height - pad * 2) }, minimumIndex: minimum,
            maximumIndex: maximum)
    }
    public static func summary(_ snapshot: Snapshot, variant: Variant = .line, target: Double? = nil) -> String {
        func number(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(0...2))) }
        guard let first = snapshot.values.first, let last = snapshot.values.last else {
            return "\(variant.rawValue) sparkline. No finite observations."
        }
        return "\(variant.rawValue) sparkline. \(snapshot.values.count) observations. First " + number(first)
            + ", last " + number(last) + ", minimum " + number(snapshot.values.min()!) + ", maximum "
            + number(snapshot.values.max()!) + "."
            + (target.flatMap { $0.isFinite ? " Target " + number($0) + "." : nil } ?? "")
    }
    public static func draw<L: ControlDrawing>(
        _ snapshot: Snapshot, id: String? = nil, in rect: Rect, variant: Variant = .line, color: Ink = .accent,
        curve: Curve = .linear, endDot: Bool = false, minMax: Bool = false, target: Double? = nil, reveal: Double = 1,
        focused: Bool = false, accessible: Bool = true, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        if let id {
            let hit = ControlRegion<L.Action>(
                rect, .choose, id,
                accessibility: .init(
                    label: summary(snapshot, variant: variant, target: target), role: .group, hidden: !accessible))
            list.hits.append(hit)
        }
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 4, 1.5, .accent)) }
        let geometry = layout(snapshot, variant: variant, in: rect, reveal: reveal, target: target)
        guard geometry.points.count >= 2 else {
            list.commands.append(.unclip)
            return
        }
        if variant == .line || variant == .area {
            let points: [UIChartVertex]
            if curve == .monotone {
                let ys = UIStackedAreaChart.monotone(geometry.points.map(\.y), perSegment: 8)
                let first = geometry.points[0]
                let last = geometry.points[geometry.points.count - 1]
                points = ys.enumerated().map {
                    UIChartVertex(
                        first.x + Double($0.offset) / Double(max(1, ys.count - 1)) * (last.x - first.x), $0.element)
                }
            } else {
                points = geometry.points
            }
            if variant == .area {
                for (a, b) in zip(points, points.dropFirst()) {
                    list.commands.append(
                        .triangle(a.x, a.y, a.x, rect.y + rect.height, b.x, rect.y + rect.height, color.opacity(0.15)))
                    list.commands.append(.triangle(a.x, a.y, b.x, rect.y + rect.height, b.x, b.y, color.opacity(0.15)))
                }
                if let y = geometry.targetY {
                    for x in stride(from: rect.x, to: rect.x + rect.width, by: 6) {
                        list.commands.append(.line(x, y, min(x + 3, rect.x + rect.width), y, 1, .muted))
                    }
                }
            }
            for (a, b) in zip(points, points.dropFirst()) {
                list.commands.append(.line(a.x, a.y, b.x, b.y, 1.6, color))
            }
            func dot(_ index: Int, ink: Ink) {
                let p = geometry.points[index]
                list.commands.append(.ellipse(Rect(p.x - 2.6, p.y - 2.6, 5.2, 5.2), ink))
            }
            if variant == .line, minMax, unit(reveal) * snapshot.amplitude > 0 {
                if let i = geometry.minimumIndex { dot(i, ink: .danger) }
                if let i = geometry.maximumIndex { dot(i, ink: .success) }
            }
            if endDot || minMax { dot(geometry.points.count - 1, ink: minMax ? .accent : color) }
        } else {
            if variant == .winloss {
                list.commands.append(.line(rect.x, geometry.baseline, rect.x + rect.width, geometry.baseline, 1, .line))
            }
            for bar in geometry.bars {
                let ink: Ink =
                    variant == .winloss ? (bar.direction >= 0 ? .success : .danger) : (bar.last ? color : .line)
                list.commands.append(.fill(bar.rect, variant == .winloss ? ink.opacity(0.85) : ink))
            }
        }
        list.commands.append(.unclip)
    }
}
