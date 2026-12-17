import Foundation

public struct UIForestRow: Sendable, Equatable {
    public let label: String
    public let effect, se: Double
    public init(_ label: String, effect: Double, se: Double) {
        self.label = label
        self.effect = effect
        self.se = se
    }
    /// A standard error must be positive; both 95% interval endpoints must be
    /// representable. Invalid rows are omitted from the canonical snapshot.
    public var isValid: Bool {
        effect.isFinite && se.isFinite && se > 0 && (effect - 1.96 * se).isFinite && (effect + 1.96 * se).isFinite
    }
}

/// ForestPlot from OneShot UI 0.9.0, charts.tsx at
/// e264afeccfda37d0f828feabb68f981a0dc3839d. Snapshots cache exact inverse-
/// variance estimates; interpolation changes presentation without changing
/// the target values announced by accessibility or shown in tooltips.
public enum UIForestPlot {
    public struct Estimate: Sendable {
        public let label: String
        public let effect, se, lower, upper: Double
        /// Fraction of the total inverse-variance weight (sums to one).
        public let weight: Double
        /// Inverse-variance weight divided by the largest row weight.
        public let relativeWeight: Double
        public let sourceIndex: Int?
        public var significant: Bool { lower > 0 || upper < 0 }
    }
    fileprivate struct Visual: Sendable { let effect, se: Double }
    public struct Snapshot: Sendable {
        /// Canonical valid-row order; pointer/keyboard indices address this array.
        /// The pooled row, when available, has index rows.count.
        public let rows: [Estimate]
        public let pooled: Estimate?
        public let domain: ClosedRange<Double>
        public let ticks: [Double]
        public let discardedCount: Int
        fileprivate let visuals: [Visual]
        fileprivate let pooledVisual: Visual?
        public var collapsed: Self { UIForestPlot.collapsed(self) }
    }
    public struct Mark: Sendable {
        public let index: Int
        public let body, hitRect: Rect
        public let centerX, centerY, lowerX, upperX: Double
        public let significant: Bool
        public let diamond: [UIChartVertex]
    }
    public struct Layout: Sendable {
        public let plot: Rect
        public let marks: [Mark]
        public let pooled: Mark?
        public let narrow: Bool
        public let zeroX, rowHeight: Double
    }
    private static func normalizedDomain(_ input: ClosedRange<Double>) -> ClosedRange<Double> {
        let lo = input.lowerBound
        let hi = input.upperBound
        guard lo.isFinite, hi.isFinite, (hi - lo).isFinite else { return -0.1...0.2 }
        if lo < hi { return input }
        let pad = max(0.1, abs(lo) * 0.1)
        return (lo - pad).isFinite && (hi + pad).isFinite ? (lo - pad)...(hi + pad) : (-0.1...0.2)
    }
    private static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double {
        if p == 0 { return a }
        if p == 1 { return b }
        return a >= 0 && b >= 0 || a <= 0 && b <= 0 ? a + (b - a) * p : a * (1 - p) + b * p
    }
    /// Scaling by the smallest SE avoids overflowing 1/(SE²) for precise rows.
    private static func weights(_ errors: [Double]) -> [Double] {
        guard let smallest = errors.min(), smallest > 0 else { return Array(repeating: 0, count: errors.count) }
        return errors.map {
            let ratio = smallest / $0
            return ratio * ratio
        }
    }
    public static func snapshot(rows: [UIForestRow], domain input: ClosedRange<Double> = -0.1...0.2) -> Snapshot {
        let valid = rows.enumerated().filter { $0.element.isValid }
        let domain = normalizedDomain(input)
        let relative = weights(valid.map { $0.element.se })
        let sum = relative.reduce(0, +)
        let estimates = valid.enumerated().map { i, pair in
            Estimate(
                label: pair.element.label, effect: pair.element.effect, se: pair.element.se,
                lower: pair.element.effect - 1.96 * pair.element.se,
                upper: pair.element.effect + 1.96 * pair.element.se, weight: relative[i] / sum,
                relativeWeight: relative[i], sourceIndex: pair.offset)
        }
        var pooled: Estimate?
        if let minimum = valid.map({ $0.element.se }).min(), sum > 0 {
            let effect = estimates.reduce(0.0) { $0 + $1.effect * $1.weight }
            let se = minimum / sqrt(sum)
            if effect.isFinite, (effect - 1.96 * se).isFinite, (effect + 1.96 * se).isFinite {
                pooled = Estimate(
                    label: "Pooled (inverse variance)", effect: effect, se: se, lower: effect - 1.96 * se,
                    upper: effect + 1.96 * se, weight: 1, relativeWeight: 1, sourceIndex: nil)
            }
        }
        let epsilon = (domain.upperBound - domain.lowerBound) * 1e-9
        let ticks = UIPlotDomain([domain.lowerBound, domain.upperBound]).ticks.filter {
            $0 >= domain.lowerBound - epsilon && $0 <= domain.upperBound + epsilon
        }.map { min(domain.upperBound, max(domain.lowerBound, $0)) }
        return Snapshot(
            rows: estimates, pooled: pooled, domain: domain, ticks: ticks, discardedCount: rows.count - estimates.count,
            visuals: estimates.map { Visual(effect: $0.effect, se: $0.se) },
            pooledVisual: pooled.map { Visual(effect: $0.effect, se: $0.se) })
    }
    public static func collapsed(_ snapshot: Snapshot) -> Snapshot {
        let visuals = snapshot.visuals.map { Visual(effect: 0, se: max(Double.leastNonzeroMagnitude, $0.se * 0.001)) }
        let pooled = snapshot.pooledVisual.map {
            Visual(effect: 0, se: max(Double.leastNonzeroMagnitude, $0.se * 0.001))
        }
        return Snapshot(
            rows: snapshot.rows, pooled: snapshot.pooled, domain: snapshot.domain, ticks: snapshot.ticks,
            discardedCount: snapshot.discardedCount, visuals: visuals, pooledVisual: pooled)
    }
    public static func interpolate(from: Snapshot, to: Snapshot, progress: Double) -> Snapshot {
        let p = progress.isFinite ? min(1, max(0, progress)) : 1
        let visuals = to.rows.enumerated().map { i, row -> Visual in
            let oldIndex =
                from.rows.indices.contains(i) && from.rows[i].label == row.label
                ? i : from.rows.firstIndex(where: { $0.label == row.label })
            let old =
                oldIndex.map { from.visuals[$0] }
                ?? Visual(effect: 0, se: max(Double.leastNonzeroMagnitude, to.visuals[i].se * 0.001))
            let target = to.visuals[i]
            return Visual(effect: mix(old.effect, target.effect, p), se: mix(old.se, target.se, p))
        }
        let pooled = to.pooledVisual.map { target -> Visual in
            let old = from.pooledVisual ?? Visual(effect: 0, se: max(Double.leastNonzeroMagnitude, target.se * 0.001))
            return Visual(effect: mix(old.effect, target.effect, p), se: mix(old.se, target.se, p))
        }
        let lower = mix(from.domain.lowerBound, to.domain.lowerBound, p)
        let upper = mix(from.domain.upperBound, to.domain.upperBound, p)
        return Snapshot(
            rows: to.rows, pooled: to.pooled, domain: lower...upper, ticks: to.ticks, discardedCount: to.discardedCount,
            visuals: visuals, pooledVisual: pooled)
    }
    public static func layout(_ snapshot: Snapshot, in rect: Rect) -> Layout {
        let narrow = rect.width < 400
        let left = min(72, max(0, rect.width))
        let right = narrow ? 50.0 : 118
        let plot = Rect(rect.x + left, rect.y + 18, max(0, rect.width - left - right), max(0, rect.height - 52))
        let rowHeight = plot.height / (Double(snapshot.rows.count) + 1.4)
        let relative = weights(snapshot.visuals.map(\.se))
        let lo = snapshot.domain.lowerBound
        let span = snapshot.domain.upperBound - lo
        func x(_ value: Double) -> Double {
            plot.x + (min(snapshot.domain.upperBound, max(lo, value)) - lo) / span * plot.width
        }
        let marks = snapshot.visuals.enumerated().map { i, value -> Mark in
            let cy = plot.y + rowHeight * (Double(i) + 0.5)
            let low = value.effect - 1.96 * value.se
            let high = value.effect + 1.96 * value.se
            let size = 4 + 4 * sqrt(relative[i])
            let cx = x(value.effect)
            return Mark(
                index: i, body: Rect(cx - size / 2, cy - size / 2, size, size),
                hitRect: Rect(rect.x, cy - rowHeight / 2, rect.width, rowHeight).clipped(to: rect), centerX: cx,
                centerY: cy, lowerX: x(low), upperX: x(high), significant: low > 0 || high < 0, diamond: [])
        }
        let pooled = snapshot.pooledVisual.map { value -> Mark in
            let cy = plot.y + rowHeight * (Double(snapshot.rows.count) + 0.9)
            let cx = x(value.effect)
            let low = value.effect - 1.96 * value.se
            let high = value.effect + 1.96 * value.se
            let lx = x(low)
            let hx = x(high)
            return Mark(
                index: snapshot.rows.count, body: Rect(lx, cy - 6, max(0, hx - lx), 12),
                hitRect: Rect(rect.x, cy - rowHeight / 2, rect.width, rowHeight).clipped(to: rect), centerX: cx,
                centerY: cy, lowerX: lx, upperX: hx, significant: low > 0 || high < 0,
                diamond: [.init(lx, cy), .init(cx, cy - 6), .init(hx, cy), .init(cx, cy + 6)])
        }
        return Layout(plot: plot, marks: marks, pooled: pooled, narrow: narrow, zeroX: x(0), rowHeight: rowHeight)
    }
    public static func index(atX x: Double, y: Double, layout: Layout) -> Int? {
        guard x.isFinite, y.isFinite else { return nil }
        return (layout.marks + (layout.pooled.map { [$0] } ?? [])).first(where: { $0.hitRect.contains(x, y) })?.index
    }

    private struct Formats {
        let percent: NumberFormatter, number: NumberFormatter
        init(locale: Locale) {
            percent = NumberFormatter()
            percent.locale = locale
            percent.numberStyle = .percent
            percent.minimumFractionDigits = 1
            percent.maximumFractionDigits = 1
            number = NumberFormatter()
            number.locale = locale
            number.numberStyle = .decimal
            number.minimumFractionDigits = 1
            number.maximumFractionDigits = 1
        }
        func pct(_ value: Double, decimals: Int = 1, signed: Bool = true) -> String {
            percent.minimumFractionDigits = decimals
            percent.maximumFractionDigits = decimals
            let zero = abs(value) < 0.5 / pow(10, Double(decimals + 2))
            let n = zero ? 0 : value
            let result = percent.string(from: NSNumber(value: n)) ?? "—"
            return n > 0 && signed ? (percent.plusSign ?? "+") + result : result
        }
        func ci(_ value: Double) -> String {
            number.string(from: NSNumber(value: abs(value) < 0.0005 ? 0 : value * 100)) ?? "—"
        }
        func column(_ effect: Double, _ low: Double, _ high: Double, narrow: Bool) -> String {
            pct(effect) + (narrow ? "" : " [" + ci(low) + ", " + ci(high) + "]")
        }
        func interval(_ row: Estimate) -> String {
            pct(row.effect) + " [95% CI " + pct(row.lower) + ", " + pct(row.upper) + "]"
        }
    }
    public static func summary(_ snapshot: Snapshot, selectedIndex: Int? = nil, locale: Locale = .current) -> String {
        let formats = Formats(locale: locale)
        guard let pooled = snapshot.pooled else { return "Forest plot. No valid effect and standard-error rows." }
        if let index = selectedIndex {
            if snapshot.rows.indices.contains(index) {
                let row = snapshot.rows[index]
                return row.label + ": " + formats.interval(row) + "; "
                    + (row.significant ? "significant" : "not significant") + "; inverse-variance weight "
                    + formats.pct(row.weight, decimals: 0, signed: false) + "."
            }
            if index == snapshot.rows.count { return pooled.label + ": " + formats.interval(pooled) + "." }
        }
        return "Forest plot, \(snapshot.rows.count) segments; pooled " + formats.pct(pooled.effect)
            + "; \(snapshot.rows.filter(\.significant).count) significant."
            + (snapshot.discardedCount > 0 ? " \(snapshot.discardedCount) invalid rows omitted." : "")
    }
    public static func draw<List: ControlDrawing>(
        _ snapshot: Snapshot, id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        locale: Locale = .current, into list: inout List
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(snapshot, in: rect)
        let plot = geometry.plot
        let all = geometry.marks + (geometry.pooled.map { [$0] } ?? [])
        let selected = selectedIndex.flatMap { i in all.contains(where: { $0.index == i }) ? i : nil }
        let formats = Formats(locale: locale)
        let group = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(snapshot, selectedIndex: selected, locale: locale),
                help:
                    "Arrow keys inspect rows and the pooled estimate. Home and End jump to the ends; Escape clears selection. Intervals are 95% confidence intervals.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        list.commands.append(.rightText(Rect(rect.x + 2, rect.y, 62, 14), "Segment", 10, .muted, false))
        list.commands.append(
            .rightText(
                Rect(plot.x + plot.width, rect.y, max(0, rect.x + rect.width - plot.x - plot.width - 2), 14),
                geometry.narrow ? "Lift" : "Lift [95% CI]", 10, .muted, false))
        guard !snapshot.rows.isEmpty else {
            list.commands.append(.centerText(plot, "No valid estimates", 11, .muted, false))
            list.commands.append(.unclip)
            return
        }
        let span = snapshot.domain.upperBound - snapshot.domain.lowerBound
        for tick in snapshot.ticks where tick >= snapshot.domain.lowerBound && tick <= snapshot.domain.upperBound {
            let x = plot.x + (tick - snapshot.domain.lowerBound) / span * plot.width
            if abs(tick) < Double.ulpOfOne {
                list.commands.append(.line(x, plot.y, x, plot.y + plot.height, 1.2, .muted))
            } else {
                for y in stride(from: plot.y, to: plot.y + plot.height, by: 5) {
                    list.commands.append(.line(x, y, x, min(y + 2, plot.y + plot.height), 1, .line))
                }
            }
            list.commands.append(
                .centerText(
                    Rect(x - 20, plot.y + plot.height + 5, 40, 14), formats.pct(tick, decimals: 0), 9, .muted, false))
        }
        list.commands.append(
            .rightText(
                Rect(plot.x, rect.y + rect.height - 16, max(0, geometry.zeroX - plot.x - 4), 14), "Worse", 9, .muted,
                false))
        list.text(
            "Better", geometry.zeroX + 4, rect.y + rect.height - 16, max(0, plot.x + plot.width - geometry.zeroX - 4),
            size: 9, ink: .muted)
        for mark in all {
            let pooled = mark.index == snapshot.rows.count
            let estimate = pooled ? snapshot.pooled! : snapshot.rows[mark.index]
            let visual = pooled ? snapshot.pooledVisual! : snapshot.visuals[mark.index]
            let ink = pooled ? Ink.text : (mark.significant ? .accent : .muted)
            if selected == mark.index {
                list.commands.append(.rounded(mark.hitRect.inset(1), 4, .selected.opacity(0.6)))
            }
            let label = pooled ? "Pooled" : estimate.label
            list.commands.append(.rightText(Rect(rect.x + 2, mark.centerY - 7, 62, 16), label, 10, .text, false))
            if pooled {
                let d = mark.diamond
                list.commands.append(
                    .line(
                        rect.x + 8, mark.centerY - geometry.rowHeight * 0.6, rect.x + rect.width - 2,
                        mark.centerY - geometry.rowHeight * 0.6, 1, .line))
                list.commands.append(.triangle(d[0].x, d[0].y, d[1].x, d[1].y, d[2].x, d[2].y, ink))
                list.commands.append(.triangle(d[0].x, d[0].y, d[2].x, d[2].y, d[3].x, d[3].y, ink))
            } else {
                list.commands.append(.line(mark.lowerX, mark.centerY, mark.upperX, mark.centerY, 1.6, ink))
                list.commands.append(.rounded(mark.body, 1.5, ink))
            }
            let low = visual.effect - 1.96 * visual.se
            let high = visual.effect + 1.96 * visual.se
            list.commands.append(
                .rightText(
                    Rect(
                        plot.x + plot.width + 4, mark.centerY - 7,
                        max(0, rect.x + rect.width - plot.x - plot.width - 6), 16),
                    formats.column(visual.effect, low, high, narrow: geometry.narrow), 9,
                    mark.significant || pooled ? .text : .muted, true))
            list.hits.append(
                ControlRegion(
                    mark.hitRect.clipped(to: rect), .choose, id + ".\(mark.index)", accessibility: .init(hidden: true)))
        }
        if let selected {
            let estimate = selected == snapshot.rows.count ? snapshot.pooled! : snapshot.rows[selected]
            let width = min(250, max(0, rect.width - 12))
            let tip = Rect(rect.x + (rect.width - width) / 2, rect.y + 24, width, 64)
            list.commands.append(.rounded(tip, 6, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
            list.text(estimate.label, tip.x + 8, tip.y + 6, max(0, tip.width - 16), size: 11)
            list.text(formats.interval(estimate), tip.x + 8, tip.y + 25, max(0, tip.width - 16), size: 10)
            let detail =
                selected == snapshot.rows.count
                ? "Inverse-variance pooled estimate"
                : (estimate.significant ? "Significant" : "Not significant") + " · weight "
                    + formats.pct(estimate.weight, decimals: 0, signed: false)
            list.text(detail, tip.x + 8, tip.y + 44, max(0, tip.width - 16), size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
