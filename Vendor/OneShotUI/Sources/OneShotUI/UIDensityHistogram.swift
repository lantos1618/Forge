import Foundation

/// DensityHistogram from OneShot UI 0.9.0 charts.tsx at
/// e264afeccfda37d0f828feabb68f981a0dc3839d. Statistical work happens once in
/// snapshot(); the host can interpolate that snapshot without recomputing KDE.
public enum UIDensityHistogram {
    public struct Snapshot: Sendable {
        public let domain: ClosedRange<Double>
        public let densities, kde: [Double]
        public let binCount, mean, median, standardDeviation, yMaximum: Double
        public let targetBins: Int
        public let targetCounts: [Int]
        public let targetDomain: ClosedRange<Double>
        public let targetMean, targetMedian, targetStandardDeviation: Double
        public let sampleCount, binnedCount, discardedCount: Int
        public var displayBins: Int { min(40, max(6, Int(binCount.rounded()))) }
        public var binWidth: Double { (domain.upperBound - domain.lowerBound) / Double(displayBins) }
        public var targetBinWidth: Double { (targetDomain.upperBound - targetDomain.lowerBound) / Double(targetBins) }
    }
    public struct Bar: Sendable {
        public let index: Int
        public let rect: Rect
        public let density: Double
    }
    public struct Bin: Sendable {
        public let index, count: Int
        public let lower, upper: Double
        public let rect: Rect
    }
    public struct Layout: Sendable {
        public let plot: Rect
        public let bars: [Bar]
        public let kdePoints: [UIChartVertex]
        /// Semantics and pointer geometry always follow actual target bins,
        /// even when the displayed number of bars is still morphing.
        public let targetBands: [Bin]
        public let meanX, medianX: Double
        public let sigmaBand: Rect
    }

    private static func finite(_ value: Double, fallback: Double = 0) -> Double { value.isFinite ? value : fallback }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    private static func validDomain(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        let lo = range.lowerBound
        let hi = range.upperBound
        let width = hi - lo
        guard lo.isFinite, hi.isFinite, width.isFinite else { return 0...1 }
        if width > 0 { return range }
        let pad = max(1, abs(lo) * 0.1)
        let lower = lo - pad
        let upper = hi + pad
        return lower.isFinite && upper.isFinite && lower < upper ? lower...upper : 0...1
    }

    /// Finite samples, including samples outside the domain, contribute to n,
    /// KDE and descriptive statistics. Histogram bins are [lower, upper): the
    /// exact domain upper endpoint is deliberately excluded, as in the source.
    /// Invalid/equal-width domains fall back to a finite padded range.
    public static func snapshot(values: [Double], bins: Int = 18, domain: ClosedRange<Double> = 20...100) -> Snapshot {
        let samples = values.filter(\.isFinite)
        let domain = validDomain(domain)
        let count = min(40, max(6, bins))
        let width = (domain.upperBound - domain.lowerBound) / Double(count)
        var counts = Array(repeating: 0, count: 40)
        for value in samples where value >= domain.lowerBound && value < domain.upperBound {
            let position = (value - domain.lowerBound) / width
            if position.isFinite, position >= 0, position < Double(count) { counts[Int(floor(position))] += 1 }
        }
        let denominator = Double(samples.count) * width
        let densities = counts.map { denominator > 0 ? finite(Double($0) / denominator) : 0 }
        let xs = (0...80).map { domain.lowerBound + (domain.upperBound - domain.lowerBound) * Double($0) / 80 }
        let kde = UIStatistics.density(samples, at: xs)
        let mean = finite(UIStatistics.mean(samples) ?? 0)
        let median = finite(UIStatistics.quantile(samples, probability: 0.5) ?? 0)
        let sd = max(0, finite(UIStatistics.standardDeviation(samples) ?? 0))
        let peak = max(densities.max() ?? 0, kde.max() ?? 0)
        return Snapshot(
            domain: domain, densities: densities, kde: kde, binCount: Double(count), mean: mean, median: median,
            standardDeviation: sd, yMaximum: finite(peak * 1.12, fallback: peak), targetBins: count,
            targetCounts: counts, targetDomain: domain, targetMean: mean, targetMedian: median,
            targetStandardDeviation: sd, sampleCount: samples.count, binnedCount: counts.reduce(0, +),
            discardedCount: values.count - samples.count)
    }

    /// The first appearance keeps scale, locations and bins stable while density
    /// rises from zero and the standard-deviation band expands from the mean.
    public static func collapsed(_ value: Snapshot) -> Snapshot {
        Snapshot(
            domain: value.domain, densities: Array(repeating: 0, count: 40), kde: Array(repeating: 0, count: 81),
            binCount: value.binCount, mean: value.mean, median: value.median, standardDeviation: 0,
            yMaximum: value.yMaximum, targetBins: value.targetBins, targetCounts: value.targetCounts,
            targetDomain: value.targetDomain, targetMean: value.targetMean, targetMedian: value.targetMedian,
            targetStandardDeviation: value.targetStandardDeviation, sampleCount: value.sampleCount,
            binnedCount: value.binnedCount, discardedCount: value.discardedCount)
    }

    /// Target metadata is never interpolated: a pointer or keyboard inspection
    /// reports the requested bins and real counts throughout the visual morph.
    public static func interpolate(from: Snapshot, to: Snapshot, progress: Double) -> Snapshot {
        let p = unit(progress)
        func mix(_ a: Double, _ b: Double) -> Double { finite(a * (1 - p) + b * p, fallback: b) }
        return Snapshot(
            domain: mix(
                from.domain.lowerBound, to.domain.lowerBound)...mix(from.domain.upperBound, to.domain.upperBound),
            densities: zip(from.densities, to.densities).map { mix($0.0, $0.1) },
            kde: zip(from.kde, to.kde).map { mix($0.0, $0.1) }, binCount: mix(from.binCount, to.binCount),
            mean: mix(from.mean, to.mean), median: mix(from.median, to.median),
            standardDeviation: mix(from.standardDeviation, to.standardDeviation),
            yMaximum: mix(from.yMaximum, to.yMaximum), targetBins: to.targetBins, targetCounts: to.targetCounts,
            targetDomain: to.targetDomain, targetMean: to.targetMean, targetMedian: to.targetMedian,
            targetStandardDeviation: to.targetStandardDeviation, sampleCount: to.sampleCount,
            binnedCount: to.binnedCount, discardedCount: to.discardedCount)
    }

    public static func layout(_ value: Snapshot, in rect: Rect) -> Layout {
        let plot = Rect(rect.x + 12, rect.y + 10, max(0, rect.width - 20), max(0, rect.height - 34))
        let span = value.domain.upperBound - value.domain.lowerBound
        let denominator = value.yMaximum > 0 ? value.yMaximum : 1
        let nb = value.displayBins
        let step = plot.width / Double(nb)
        let bottom = plot.y + plot.height
        func x(_ v: Double) -> Double {
            finite(plot.x + (v - value.domain.lowerBound) / span * plot.width, fallback: plot.x)
        }
        func y(_ v: Double) -> Double { bottom - min(1, max(0, v / denominator)) * plot.height }
        let bars = (0..<nb).map { i in
            Bar(
                index: i,
                rect: Rect(
                    plot.x + Double(i) * step + min(1, step / 2), y(value.densities[i]), max(0, step - 2),
                    max(0, bottom - y(value.densities[i]))), density: value.densities[i])
        }
        let curve = value.kde.enumerated().map { i, density in
            UIChartVertex(plot.x + Double(i) / 80 * plot.width, y(density))
        }
        let targetStep = plot.width / Double(value.targetBins)
        let target = value.targetDomain.lowerBound
        let targetWidth = value.targetBinWidth
        let bands = (0..<value.targetBins).map { i in
            Bin(
                index: i, count: value.targetCounts[i], lower: target + Double(i) * targetWidth,
                upper: target + Double(i + 1) * targetWidth,
                rect: Rect(plot.x + Double(i) * targetStep, plot.y, targetStep, plot.height))
        }
        let left = min(plot.x + plot.width, max(plot.x, x(value.mean - value.standardDeviation)))
        let right = min(plot.x + plot.width, max(plot.x, x(value.mean + value.standardDeviation)))
        return Layout(
            plot: plot, bars: bars, kdePoints: curve, targetBands: bands, meanX: x(value.mean),
            medianX: x(value.median), sigmaBand: Rect(left, plot.y, max(0, right - left), plot.height))
    }
    public static func index(atX x: Double, y: Double, layout: Layout) -> Int? {
        guard x.isFinite, y.isFinite, layout.plot.width > 0, layout.plot.contains(x, y), !layout.targetBands.isEmpty
        else { return nil }
        return min(
            layout.targetBands.count - 1,
            max(0, Int(floor((x - layout.plot.x) / layout.plot.width * Double(layout.targetBands.count)))))
    }
    private static func number(_ value: Double, locale: Locale, decimals: Int = 1) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(decimals)))
    }
    private static func range(_ lower: Double, _ upper: Double, locale: Locale) -> String {
        number(lower, locale: locale, decimals: 0) + "–" + number(upper, locale: locale, decimals: 0)
    }
    public static func summary(_ value: Snapshot, selectedIndex: Int? = nil, locale: Locale = .current) -> String {
        guard value.sampleCount > 0 else { return "Density histogram. No finite samples." }
        var text =
            "Density histogram, \(value.sampleCount) samples, \(value.targetBins) bins from "
            + range(value.targetDomain.lowerBound, value.targetDomain.upperBound, locale: locale) + ". Mean "
            + number(value.targetMean, locale: locale) + ", median " + number(value.targetMedian, locale: locale)
            + ", standard deviation " + number(value.targetStandardDeviation, locale: locale) + "."
        if let index = selectedIndex, index >= 0, index < value.targetBins {
            let lower = value.targetDomain.lowerBound + Double(index) * value.targetBinWidth
            let upper = lower + value.targetBinWidth
            text += " Selected " + range(lower, upper, locale: locale) + ": \(value.targetCounts[index]) values."
        }
        if value.binnedCount < value.sampleCount {
            text +=
                " \(value.sampleCount-value.binnedCount) samples outside the lower-inclusive, upper-exclusive bin domain."
        }
        if value.discardedCount > 0 { text += " \(value.discardedCount) nonfinite samples omitted." }
        return text
    }

    public static func draw<List: ControlDrawing>(
        _ value: Snapshot, id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        locale: Locale = .current, into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let geometry = layout(value, in: rect)
        let plot = geometry.plot
        let selected = selectedIndex.flatMap { index in geometry.targetBands.indices.contains(index) ? index : nil }
        let group = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(value, selectedIndex: selected, locale: locale),
                help:
                    "Left and Right inspect bin ranges and counts. Home and End jump to the first and last bin; Escape clears selection.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        list.commands.append(.line(plot.x, plot.y + plot.height, plot.x + plot.width, plot.y + plot.height, 1, .line))
        guard value.sampleCount > 0 else {
            list.text("No finite samples", plot.x, plot.y + 12, plot.width, size: 11, ink: .muted)
            list.commands.append(.unclip)
            return
        }
        list.commands.append(.clip(plot))
        list.fill(geometry.sigmaBand, .text.opacity(0.06))
        for bar in geometry.bars where bar.rect.height > 0 {
            list.commands.append(.rounded(bar.rect, 2, .accent.opacity(selected == bar.index ? 0.5 : 0.22)))
        }
        for i in 1..<geometry.kdePoints.count {
            let a = geometry.kdePoints[i - 1]
            let b = geometry.kdePoints[i]
            list.commands.append(.line(a.x, a.y, b.x, b.y, 2, .accent))
        }
        if geometry.meanX >= plot.x, geometry.meanX <= plot.x + plot.width {
            for y in stride(from: plot.y, to: plot.y + plot.height, by: 7) {
                list.commands.append(
                    .line(geometry.meanX, y, geometry.meanX, min(y + 4, plot.y + plot.height), 1.5, .danger))
            }
        }
        if geometry.medianX >= plot.x, geometry.medianX <= plot.x + plot.width {
            list.commands.append(.line(geometry.medianX, plot.y, geometry.medianX, plot.y + plot.height, 1.5, .text))
        }
        list.commands.append(.unclip)
        let ticks = UIPlotDomain([value.domain.lowerBound, value.domain.upperBound]).ticks.filter {
            $0 >= value.domain.lowerBound && $0 <= value.domain.upperBound
        }
        let span = value.domain.upperBound - value.domain.lowerBound
        for tick in ticks {
            let x = plot.x + (tick - value.domain.lowerBound) / span * plot.width
            let w = min(54, rect.width)
            let left = max(rect.x, min(rect.x + rect.width - w, x - w / 2))
            list.commands.append(
                .centerText(
                    Rect(left, rect.y + rect.height - 19, w, 16), number(tick, locale: locale, decimals: 0), 9, .muted,
                    false))
        }
        for (i, label, ink) in [
            (0, "Mean " + number(value.mean, locale: locale), Ink.danger),
            (1, "Median " + number(value.median, locale: locale), Ink.text),
            (2, "±1σ " + number(value.standardDeviation, locale: locale), Ink.muted),
        ] {
            let labelRect = Rect(
                max(plot.x, plot.x + plot.width - 118), plot.y + Double(i) * 14, max(0, min(118, plot.width)), 14)
            list.commands.append(.rounded(labelRect, 2, .panel.opacity(0.85)))
            list.commands.append(.rightText(labelRect, label, 10, ink, false))
        }
        for bin in geometry.targetBands {
            list.hits.append(
                ControlRegion(
                    bin.rect.clipped(to: rect), .choose, id + ".\(bin.index)", accessibility: .init(hidden: true)))
        }
        if let selected {
            let bin = geometry.targetBands[selected]
            let width = min(156, max(0, rect.width - 8))
            let height = min(48, max(0, rect.height - 8))
            let center = bin.rect.x + bin.rect.width / 2
            let x = max(rect.x + 4, min(rect.x + rect.width - width - 4, center + 12))
            let tip = Rect(x, rect.y + max(4, rect.height - height - 28), width, height)
            list.commands.append(.rounded(tip, 6, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
            list.text(
                range(bin.lower, bin.upper, locale: locale), tip.x + 8, tip.y + 6, max(0, tip.width - 16), size: 11)
            list.text("\(bin.count) values", tip.x + 8, tip.y + 26, max(0, tip.width - 16), size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
