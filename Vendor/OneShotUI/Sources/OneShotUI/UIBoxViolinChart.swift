import Foundation

/// Box/violin distributions from OneShot UI v0.9.0 charts.tsx:2091–2176,
/// commit e264afeccfda37d0f828feabb68f981a0dc3839d. Statistics are computed once
/// per snapshot; drawing and interpolation never recompute a KDE.
public enum UIBoxViolinChart {
    public enum Mode: String, CaseIterable, Sendable { case box, violin, both }
    public struct Statistics: Sendable {
        public let q1, median, q3, lower, upper: Double
        public let positions, density, outliers: [Double]
        public let totalOutlierCount: Int
    }
    public struct Group: Sendable {
        public let label: String, color: Ink, count: Int
        /// Destination values for inspection; `shape` contains current presentation values.
        public let statistics, shape: Statistics?
    }
    public struct Snapshot: Sendable {
        public let groups: [Group], domain: ClosedRange<Double>
        /// Matches the source intro: box/whiskers/outliers collapse to the median,
        /// while all 41 density samples become zero.
        public var collapsed: Snapshot { UIBoxViolinChart.collapsed(self) }
    }
    public struct OutlierMark: Sendable {
        public let groupIndex, outlierIndex: Int
        public let x, y, value: Double
    }
    private static let jitter = [-4.0, 3, -2, 5, -5, 2]
    private static func finite(_ values: [Double]) -> [Double] { values.filter(\.isFinite) }
    private static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a * (1 - t) + b * t }
    private static func progress(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    /// Type-7 quartiles, source fence-clipped whiskers and KDE restricted to inner values.
    /// The whiskers are numerical fences, rather than the nearest observed samples.
    public static func statistics(_ input: [Double]) -> Statistics? {
        let values = finite(input)
        guard let minimum = values.min(), let maximum = values.max(),
            let q1 = UIStatistics.quantile(values, probability: 0.25),
            let median = UIStatistics.quantile(values, probability: 0.5),
            let q3 = UIStatistics.quantile(values, probability: 0.75)
        else { return nil }
        let iqr = q3 - q1
        let lower = max(minimum, q1 - 1.5 * iqr)
        let upper = min(maximum, q3 + 1.5 * iqr)
        let inner = values.filter { $0 >= lower && $0 <= upper }
        let outliers = values.filter { $0 < lower || $0 > upper }
        let positions = (0...40).map { mix(lower, upper, Double($0) / 40) }
        let density = UIStatistics.density(inner, at: positions, bandwidth: UIStatistics.bandwidth(inner))
        return Statistics(
            q1: q1, median: median, q3: q3, lower: lower, upper: upper, positions: positions, density: density,
            outliers: Array(outliers.prefix(6)), totalOutlierCount: outliers.count)
    }
    public static func snapshot(_ groups: [UIStatisticalGroup], domain: ClosedRange<Double>? = nil) -> Snapshot {
        let all = groups.flatMap { finite($0.values) }
        let low = domain?.lowerBound ?? all.min() ?? 0
        let high = domain?.upperBound ?? all.max() ?? 1
        let range: ClosedRange<Double>
        if low.isFinite, high.isFinite, low <= high {
            if low == high {
                let pad = max(1, abs(low) * 0.1)
                let lo = low - pad
                let hi = high + pad
                range = (lo.isFinite ? lo : low)...(hi.isFinite ? hi : high)
            } else {
                range = low...high
            }
        } else {
            range = 0...1
        }
        return Snapshot(
            groups: groups.map { group in
                let stats = statistics(group.values)
                return Group(
                    label: group.label, color: group.color, count: finite(group.values).count, statistics: stats,
                    shape: stats)
            }, domain: range)
    }
    public static func collapsed(_ snapshot: Snapshot) -> Snapshot {
        Snapshot(
            groups: snapshot.groups.map { group in
                let shape = group.statistics.map { s in
                    Statistics(
                        q1: s.median, median: s.median, q3: s.median, lower: s.median, upper: s.median,
                        positions: s.positions.map { _ in s.median }, density: s.density.map { _ in 0 },
                        outliers: s.outliers.map { _ in s.median }, totalOutlierCount: s.totalOutlierCount)
                }
                return Group(
                    label: group.label, color: group.color, count: group.count, statistics: group.statistics,
                    shape: shape)
            }, domain: snapshot.domain)
    }
    /// Host supplies the easing/time. Changed group counts or missing-value shapes snap,
    /// matching useTween's shape rule; changed outlier counts snap only that dot array.
    public static func interpolated(from: Snapshot, to: Snapshot, progress value: Double) -> Snapshot {
        let t = progress(value)
        guard from.groups.count == to.groups.count, t < 1 else { return to }
        func tween(_ a: Statistics, _ b: Statistics) -> Statistics {
            guard a.positions.count == b.positions.count, a.density.count == b.density.count else { return b }
            let out =
                a.outliers.count == b.outliers.count ? zip(a.outliers, b.outliers).map { mix($0, $1, t) } : b.outliers
            return Statistics(
                q1: mix(a.q1, b.q1, t), median: mix(a.median, b.median, t), q3: mix(a.q3, b.q3, t),
                lower: mix(a.lower, b.lower, t), upper: mix(a.upper, b.upper, t),
                positions: zip(a.positions, b.positions).map { mix($0, $1, t) },
                density: zip(a.density, b.density).map { mix($0, $1, t) },
                outliers: out, totalOutlierCount: b.totalOutlierCount)
        }
        let groups = to.groups.enumerated().map { i, group in
            let shape: Statistics?
            if let a = from.groups[i].shape, let b = group.shape { shape = tween(a, b) } else { shape = group.shape }
            return Group(
                label: group.label, color: group.color, count: group.count, statistics: group.statistics, shape: shape)
        }
        return Snapshot(groups: groups, domain: to.domain)
    }
    public static func plot(in rect: Rect) -> Rect {
        Rect(
            rect.x + min(30, max(0, rect.width)), rect.y + min(8, max(0, rect.height)), max(0, rect.width - 40),
            max(0, rect.height - 32))
    }
    private static func y(_ value: Double, domain: ClosedRange<Double>, plot: Rect) -> Double {
        // Normalize first so finite extreme/signed domains cannot overflow their span.
        let scale = max(1, max(abs(domain.lowerBound), abs(domain.upperBound)))
        let lower = domain.lowerBound / scale
        let upper = domain.upperBound / scale
        let f = (value / scale - lower) / max(Double.leastNormalMagnitude, upper - lower)
        return plot.y + (1 - min(1, max(0, f))) * plot.height
    }
    public static func outlierMarks(_ snapshot: Snapshot, in rect: Rect) -> [OutlierMark] {
        let plot = plot(in: rect)
        let slot = plot.width / Double(max(1, snapshot.groups.count))
        return snapshot.groups.enumerated().flatMap { i, group -> [OutlierMark] in
            guard let shape = group.shape else { return [] }
            let cx = plot.x + slot * (Double(i) + 0.5)
            return shape.outliers.enumerated().map { j, value in
                OutlierMark(
                    groupIndex: i, outlierIndex: j, x: cx + jitter[j % jitter.count] * min(1, slot / 16),
                    y: y(value, domain: snapshot.domain, plot: plot), value: value)
            }
        }
    }
    public static func summary(_ snapshot: Snapshot, selectedIndex: Int? = nil, selectedOutlier: Int? = nil) -> String {
        if let i = selectedIndex, snapshot.groups.indices.contains(i) {
            let group = snapshot.groups[i]
            guard let stats = group.statistics else { return group.label + ": no finite observations." }
            if let j = selectedOutlier, stats.outliers.indices.contains(j) {
                return group.label + ": outlier " + number(stats.outliers[j]) + "."
            }
            return group.label + ": median " + number(stats.median) + ", IQR " + number(stats.q1) + " to "
                + number(stats.q3) + ", whiskers " + number(stats.lower) + " to " + number(stats.upper)
                + ", \(stats.totalOutlierCount) outliers, \(group.count) observations."
        }
        guard !snapshot.groups.isEmpty else { return "Box and violin chart. No data." }
        return "Box and violin chart. "
            + snapshot.groups.map { group in
                group.label + ": "
                    + (group.statistics.map { "median " + number($0.median) } ?? "no finite observations")
            }.joined(separator: ". ") + "."
    }
    public static func draw<L: ControlDrawing>(
        _ snapshot: Snapshot, id: String, in rect: Rect, mode: Mode = .both, selectedIndex: Int? = nil,
        selectedOutlier: Int? = nil, focused: Bool = false, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let plot = plot(in: rect)
        let slot = plot.width / Double(max(1, snapshot.groups.count))
        let selected = selectedIndex.flatMap { snapshot.groups.indices.contains($0) ? $0 : nil }
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(snapshot, selectedIndex: selected, selectedOutlier: selectedOutlier),
                help:
                    "Arrow keys inspect groups; Home and End jump to the ends. Hover an outlier for its value. Escape clears selection.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 5, 1.5, .accent)) }
        guard plot.width > 0, plot.height > 0, !snapshot.groups.isEmpty else {
            list.commands.append(
                .centerText(
                    rect.inset(min(8, min(rect.width, rect.height) / 2)), UIStrings.Status.noData, 11, .muted, false))
            list.commands.append(.unclip)
            return
        }
        for i in 0...4 {
            let value = mix(snapshot.domain.lowerBound, snapshot.domain.upperBound, Double(i) / 4)
            list.drawLeadingGridLine(
                at: y(value, domain: snapshot.domain, plot: plot), label: number(value), plot: plot, bounds: rect)
        }
        for (i, group) in snapshot.groups.enumerated() {
            let cx = plot.x + slot * (Double(i) + 0.5)
            let opacity = selected == nil || selected == i ? 1.0 : 0.5
            let color = group.color.opacity(opacity)
            let band = Rect(plot.x + Double(i) * slot, plot.y, slot, plot.height)
            list.hits.append(
                ControlRegion(
                    band, .choose, id + ".\(i)",
                    accessibility: .init(label: summary(snapshot, selectedIndex: i), hidden: true)))
            list.commands.append(
                .centerText(
                    Rect(band.x, plot.y + plot.height + 8, band.width, 14), group.label, 10,
                    selected == i ? .text : .muted, false))
            guard let s = group.shape else { continue }
            if mode != .box, s.positions.count == s.density.count, !s.positions.isEmpty {
                let maximum = s.density.max() ?? 0
                let denominator = maximum > 0 ? maximum : 1
                let half = slot * 0.36
                let widths = s.density.map { min(1, max(0, $0 / denominator)) * half }
                let ys = s.positions.map { y($0, domain: snapshot.domain, plot: plot) }
                for j in 0..<max(0, widths.count - 1) {
                    let ay = ys[j]
                    let by = ys[j + 1]
                    let aw = widths[j]
                    let bw = widths[j + 1]
                    let fill = color.opacity(mode == .both ? 0.16 : 0.3)
                    list.commands.append(.triangle(cx - aw, ay, cx + aw, ay, cx + bw, by, fill))
                    list.commands.append(.triangle(cx - aw, ay, cx + bw, by, cx - bw, by, fill))
                    list.commands.append(.line(cx - aw, ay, cx - bw, by, 1.2, color.opacity(0.7)))
                    list.commands.append(.line(cx + aw, ay, cx + bw, by, 1.2, color.opacity(0.7)))
                }
                for j in [0, widths.count - 1] {
                    list.commands.append(.line(cx - widths[j], ys[j], cx + widths[j], ys[j], 1.2, color.opacity(0.7)))
                }
            }
            let median = y(s.median, domain: snapshot.domain, plot: plot)
            if mode != .violin {
                let low = y(s.lower, domain: snapshot.domain, plot: plot)
                let high = y(s.upper, domain: snapshot.domain, plot: plot)
                let cap = min(5, slot * 0.15)
                let half = min(mode == .both ? 9 : 16, slot * 0.25)
                list.commands.append(.line(cx, low, cx, high, 1, .muted.opacity(opacity)))
                for py in [low, high] {
                    list.commands.append(.line(cx - cap, py, cx + cap, py, 1, .muted.opacity(opacity)))
                }
                let top = y(s.q3, domain: snapshot.domain, plot: plot)
                let bottom = y(s.q1, domain: snapshot.domain, plot: plot)
                let box = Rect(cx - half, top, half * 2, max(0, bottom - top))
                list.commands.append(.rounded(box, 3, .panel.opacity(opacity)))
                list.commands.append(.roundedStroke(box, 3, 1.6, color))
                list.commands.append(.line(cx - half, median, cx + half, median, 1.5, .text.opacity(opacity)))
            } else {
                list.commands.append(.ellipse(Rect(cx - 3, median - 3, 6, 6), .text.opacity(opacity)))
            }
        }
        for mark in outlierMarks(snapshot, in: rect) {
            let emphasis = selected == nil || selected == mark.groupIndex ? 0.9 : 0.45
            list.commands.append(.ellipse(Rect(mark.x - 2.8, mark.y - 2.8, 5.6, 5.6), .danger.opacity(emphasis)))
            let hit = Rect(mark.x - 9, mark.y - 9, 18, 18).clipped(to: rect)
            list.hits.append(
                ControlRegion(
                    hit, .choose, id + ".outlier.\(mark.groupIndex).\(mark.outlierIndex)",
                    accessibility: .init(
                        label: summary(snapshot, selectedIndex: mark.groupIndex, selectedOutlier: mark.outlierIndex),
                        hidden: true)))
            if selected == mark.groupIndex, selectedOutlier == mark.outlierIndex {
                list.commands.append(.arc(Rect(mark.x - 5, mark.y - 5, 10, 10), 0, 2 * Double.pi, 1, .danger))
            }
        }
        if let selected, let stats = snapshot.groups[selected].statistics {
            let group = snapshot.groups[selected]
            let cx = plot.x + slot * (Double(selected) + 0.5)
            let outlier = selectedOutlier.flatMap { stats.outliers.indices.contains($0) ? stats.outliers[$0] : nil }
            let width = min(210, rect.width)
            let height = min(outlier == nil ? 80 : 46, rect.height)
            let px = cx + 12 + width <= rect.x + rect.width ? cx + 12 : cx - 12 - width
            let anchor = y(outlier ?? stats.median, domain: snapshot.domain, plot: plot)
            let tip = Rect(
                min(rect.x + rect.width - width, max(rect.x, px)),
                min(rect.y + rect.height - height, max(rect.y, anchor - height / 2)), width, height)
            list.commands.append(.rounded(tip, 6, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
            list.text(group.label, tip.x + 8, tip.y + 5, max(0, width - 16), size: 10)
            let rows: [String]
            if let outlier {
                rows = ["Outlier " + number(outlier)]
            } else {
                rows = [
                    "Median " + number(stats.median), "IQR " + number(stats.q1) + " – " + number(stats.q3),
                    "Whiskers " + number(stats.lower) + " – " + number(stats.upper),
                ]
            }
            for (i, text) in rows.enumerated() where 22 + Double(i) * 17 + 16 <= height {
                list.text(text, tip.x + 8, tip.y + 22 + Double(i) * 17, max(0, width - 16), size: 10, ink: .muted)
            }
        }
        list.commands.append(.unclip)
    }
}
