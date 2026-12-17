import Foundation

public struct UIStackedAreaRow: Sendable {
    public let label: String, values: [String: Double]
    /// Missing/nonfinite values leave a gap in that series and contribute zero to later baselines.
    public init(_ label: String, values: [String: Double]) {
        self.label = label
        self.values = values
    }
}
public struct UIStackedAreaSeries: Sendable {
    public let key, label: String, color: Ink
    public init(_ key: String, _ label: String, color: Ink) {
        self.key = key
        self.label = label
        self.color = color
    }
}

/// Native stacked-area specialization of OneShot UI v0.9.0 Chart:
/// charts.tsx + primitives.tsx chartPath, commit e264afeccfda37d0f828feabb68f981a0dc3839d.
/// Cumulative boundaries are interpolated with the source's Fritsch–Carlson cubic;
/// the resulting curved bands are tessellated into Metal's existing triangle commands.
public enum UIStackedAreaChart {
    public struct Sample: Sendable, Equatable {
        /// Fractional category index, not a pixel coordinate.
        public let x, lower, upper: Double
    }
    public struct Band: Sendable { public let seriesIndex: Int, runs: [[Sample]] }
    public struct LegendItem: Sendable { public let seriesIndex: Int, rect: Rect }
    public struct Layout: Sendable { public let plot: Rect, legend: [LegendItem] }
    private static func number(_ value: Double) -> String {
        value.isFinite ? value.formatted(.number.precision(.fractionLength(0...1))) : "—"
    }
    private static func finite(_ value: Double?) -> Double? { value.flatMap { $0.isFinite ? $0 : nil } }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    public static var exampleSeries: [UIStackedAreaSeries] {
        [
            .init("web", "Web", color: .accent), .init("mobile", "Mobile", color: .syntaxNumber),
            .init("api", "API", color: .syntaxString),
        ]
    }
    public static var exampleRows: [UIStackedAreaRow] {
        let labels = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug"]
        let web = [12.0, 15, 14, 18, 20, 24, 23, 27]
        let mobile = [8.0, 9, 11, 10, 13, 14, 16, 17]
        let api = [5.0, 6, 6, 8, 9, 9, 11, 12]
        return labels.indices.map { .init(labels[$0], values: ["web": web[$0], "mobile": mobile[$0], "api": api[$0]]) }
    }
    /// Exact source stacking order: each band's baseline is the sum of preceding series.
    public static func stack(_ rows: [UIStackedAreaRow], series: [UIStackedAreaSeries]) -> [[Sample?]] {
        var bands = Array(repeating: [Sample?](), count: series.count)
        for (i, row) in rows.enumerated() {
            var total: Double? = 0
            for (si, s) in series.enumerated() {
                let value = finite(row.values[s.key])
                if let base = total, let value {
                    let top = base + value
                    if top.isFinite {
                        bands[si].append(Sample(x: Double(i), lower: base, upper: top))
                        total = top
                    } else {
                        bands[si].append(nil)
                        total = nil
                    }
                } else {
                    bands[si].append(nil)
                }
            }
        }
        return bands
    }
    /// Shape-preserving cubic interpolation, matching chartPath's harmonic tangents.
    /// Every sample remains between that segment's endpoint values, including extrema.
    public static func monotone(_ values: [Double], perSegment: Int = 12) -> [Double] {
        guard !values.isEmpty, values.allSatisfy(\.isFinite) else { return [] }
        guard values.count > 1 else { return values }
        let n = values.count
        let steps = min(64, max(1, perSegment))
        let slopes = zip(values.dropFirst(), values).map(-)
        var tangent = Array(repeating: 0.0, count: n)
        tangent[0] = slopes[0]
        tangent[n - 1] = slopes[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                let a = slopes[i - 1]
                let b = slopes[i]
                // 2*a*b/(a+b), written to avoid overflowing the product on large inputs.
                tangent[i] =
                    (a > 0 && b > 0 || a < 0 && b < 0)
                    ? (abs(a) < abs(b) ? 2 * a / (1 + a / b) : 2 * b / (1 + b / a)) : 0
            }
        }
        var output: [Double] = []
        for i in 0..<(n - 1) {
            for j in 0..<steps {
                let t = Double(j) / Double(steps)
                let t2 = t * t
                let t3 = t2 * t
                let y =
                    (2 * t3 - 3 * t2 + 1) * values[i] + (t3 - 2 * t2 + t) * tangent[i] + (-2 * t3 + 3 * t2)
                    * values[i + 1] + (t3 - t2) * tangent[i + 1]
                output.append(
                    y.isFinite ? min(max(values[i], values[i + 1]), max(min(values[i], values[i + 1]), y)) : values[i])
            }
        }
        output.append(values[n - 1])
        return output
    }
    public static func samples(_ rows: [UIStackedAreaRow], series: [UIStackedAreaSeries], perSegment: Int = 12)
        -> [Band]
    {
        let steps = min(64, max(1, perSegment))
        return stack(rows, series: series).enumerated().map { si, values in
            var groups: [[Sample]] = []
            var run: [Sample] = []
            for value in values {
                if let value {
                    run.append(value)
                } else if !run.isEmpty {
                    groups.append(run)
                    run = []
                }
            }
            if !run.isEmpty { groups.append(run) }
            let curves = groups.map { run -> [Sample] in
                let low = monotone(run.map(\.lower), perSegment: steps)
                let high = monotone(run.map(\.upper), perSegment: steps)
                return low.indices.map {
                    Sample(x: run[0].x + Double($0) / Double(steps), lower: low[$0], upper: high[$0])
                }
            }
            return Band(seriesIndex: si, runs: curves)
        }
    }
    public static func layout(in rect: Rect, series: [UIStackedAreaSeries]) -> Layout {
        let width = max(0, rect.width)
        let rowHeight = 17.0
        var items: [LegendItem] = []
        var x = 0.0
        var row = 0
        for (i, s) in series.enumerated() {
            let w = min(width, max(40, Double(s.label.count) * 6 + 26))
            if x > 0, x + w > width {
                row += 1
                x = 0
            }
            items.append(LegendItem(seriesIndex: i, rect: Rect(rect.x + x, 0, w, rowHeight)))
            x += w + 10
        }
        let legendHeight = series.isEmpty ? 0 : Double(row + 1) * rowHeight
        let legendTop = rect.y + max(0, rect.height - legendHeight)
        // Position rows in a second pass to keep each item's authored width and wrap offset.
        var legends: [LegendItem] = []
        x = 0
        row = 0
        for item in items {
            if x > 0, x + item.rect.width > width {
                row += 1
                x = 0
            }
            legends.append(
                LegendItem(
                    seriesIndex: item.seriesIndex,
                    rect: Rect(rect.x + x, legendTop + Double(row) * rowHeight, item.rect.width, rowHeight).clipped(
                        to: rect)))
            x += item.rect.width + 10
        }
        return Layout(
            plot: Rect(
                rect.x + min(32, width), rect.y + min(12, max(0, rect.height)), max(0, width - 44),
                max(0, rect.height - legendHeight - 44)), legend: legends)
    }
    public static func hit(x: Double, y: Double, rows: [UIStackedAreaRow], series: [UIStackedAreaSeries], in rect: Rect)
        -> Int?
    {
        let plot = layout(in: rect, series: series).plot
        guard !rows.isEmpty, plot.width > 0, plot.height > 0, plot.contains(x, y), x.isFinite, y.isFinite else {
            return nil
        }
        return min(rows.count - 1, max(0, Int(((x - plot.x) / plot.width * Double(max(1, rows.count - 1))).rounded())))
    }
    public static func summary(_ rows: [UIStackedAreaRow], series: [UIStackedAreaSeries], selected: Int? = nil)
        -> String
    {
        if let i = selected, rows.indices.contains(i) {
            let row = rows[i]
            let parts = series.map { $0.label + " " + (finite(row.values[$0.key]).map(number) ?? "—") }
            let sum = series.reduce(0.0) { $0 + (finite(row.values[$1.key]) ?? 0) }
            return row.label + ": " + parts.joined(separator: ", ") + ". Total " + number(sum) + "."
        }
        guard !rows.isEmpty, !series.isEmpty else { return "Stacked area chart. No data." }
        return "Stacked area chart. \(rows.count) points, \(rows.first!.label) to \(rows.last!.label). "
            + series.map { s in
                let values = rows.compactMap { finite($0.values[s.key]) }
                return s.label + ": " + (values.min().map(number) ?? "—") + " to " + (values.max().map(number) ?? "—")
                    + "."
            }.joined(separator: " ")
    }
    public static func draw<L: ControlDrawing>(
        _ rows: [UIStackedAreaRow], series: [UIStackedAreaSeries], id: String, in rect: Rect, selected: Int? = nil,
        focused: Bool = false, reveal: Double = 1, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(in: rect, series: series)
        let plot = geometry.plot
        let chosen = selected.flatMap { rows.indices.contains($0) ? $0 : nil }
        let progress = unit(reveal)
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(rows, series: series, selected: chosen),
                help: "Arrow keys inspect months; Home and End jump to the ends. Escape clears selection.", role: .group
            ))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        let raw = stack(rows, series: series)
        let boundaries = raw.flatMap { $0.compactMap { $0 }.flatMap { [$0.lower, $0.upper] } }
        let magnitude = boundaries.map { abs($0) }.max() ?? 0
        let normalization = magnitude > 1e100 ? magnitude : 1
        let normalized = boundaries.map { $0 / normalization }
        let domain = UIPlotDomain(normalized, includeZero: true, range: magnitude == 0 ? 0...1 : nil)
        func x(_ index: Double) -> Double {
            plot.x + (rows.count == 1 ? plot.width / 2 : index / Double(max(1, rows.count - 1)) * plot.width)
        }
        func y(_ value: Double) -> Double {
            plot.y + (1 - domain.fraction((value / normalization) * progress)) * plot.height
        }
        if plot.width > 0, plot.height > 0, !rows.isEmpty, !series.isEmpty {
            for tick in domain.ticks {
                let py = plot.y + (1 - domain.fraction(tick)) * plot.height
                list.drawLeadingGridLine(at: py, label: number(tick * normalization), plot: plot, bounds: rect)
            }
            let steps = min(64, max(8, Int(ceil(plot.width / Double(max(1, rows.count - 1)) / 3))))
            for band in samples(rows, series: series, perSegment: steps) {
                let color = series[band.seriesIndex].color
                for run in band.runs {
                    for (a, b) in zip(run, run.dropFirst()) {
                        let ax = x(a.x)
                        let bx = x(b.x)
                        let al = y(a.lower)
                        let au = y(a.upper)
                        let bl = y(b.lower)
                        let bu = y(b.upper)
                        list.commands.append(.triangle(ax, al, ax, au, bx, bu, color.opacity(0.18)))
                        list.commands.append(.triangle(ax, al, bx, bu, bx, bl, color.opacity(0.18)))
                        list.commands.append(.line(ax, au, bx, bu, 2, color))
                    }
                    if rows.count == 1, let sample = run.first {
                        list.commands.append(.line(x(0), y(sample.lower), x(0), y(sample.upper), 3, color.opacity(0.5)))
                    }
                }
            }
            let labelWidth = Double(rows.map { $0.label.count }.max() ?? 0) * 6 + 10
            let spacing = plot.width / Double(max(1, rows.count - 1))
            let every = max(1, Int(ceil(labelWidth / max(1, spacing))))
            var labelIndices = Array(stride(from: 0, to: rows.count, by: every))
            if let last = rows.indices.last, labelIndices.last != last {
                while let previous = labelIndices.last, x(Double(last)) - x(Double(previous)) < labelWidth {
                    labelIndices.removeLast()
                }
                labelIndices.append(last)
            }
            for i in rows.indices {
                if labelIndices.contains(i) {
                    let w = min(rect.width, max(28, labelWidth))
                    let lx = min(rect.x + rect.width - w, max(rect.x, x(Double(i)) - w / 2))
                    list.commands.append(
                        .centerText(Rect(lx, plot.y + plot.height + 7, w, 14), rows[i].label, 10, .muted, false))
                }
                let left = i == 0 ? plot.x : (x(Double(i - 1)) + x(Double(i))) / 2
                let right = i == rows.count - 1 ? plot.x + plot.width : (x(Double(i)) + x(Double(i + 1))) / 2
                list.hits.append(
                    ControlRegion(
                        Rect(left, plot.y, max(1, right - left), plot.height).clipped(to: rect), .choose, id + ".\(i)",
                        accessibility: .init(label: summary(rows, series: series, selected: i), hidden: true)))
            }
            if let chosen {
                let px = x(Double(chosen))
                list.commands.append(.line(px, plot.y, px, plot.y + plot.height, 1, .muted))
                for (si, band) in raw.enumerated() {
                    if let sample = band[chosen] {
                        list.commands.append(.ellipse(Rect(px - 3, y(sample.upper) - 3, 6, 6), series[si].color))
                    }
                }
                let w = min(174, rect.width)
                let h = min(plot.height, Double(series.count + 2) * 16 + 10)
                let left = min(
                    rect.x + rect.width - w, max(rect.x, px + 12 + w <= rect.x + rect.width ? px + 12 : px - 12 - w))
                let tip = Rect(left, plot.y + 4, w, h)
                list.commands.append(.rounded(tip, 6, .raised))
                list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
                list.text(rows[chosen].label, tip.x + 8, tip.y + 5, tip.width - 16, size: 10)
                let row = rows[chosen]
                for (si, s) in series.enumerated() where Double(si + 2) * 16 + 5 <= h {
                    let py = tip.y + 21 + Double(si) * 16
                    list.commands.append(.rounded(Rect(tip.x + 8, py + 3, 6, 6), 2, s.color))
                    list.text(s.label, tip.x + 20, py, tip.width - 72, size: 10, ink: .muted)
                    list.commands.append(
                        .rightText(
                            Rect(tip.x + tip.width - 52, py, 44, 14), finite(row.values[s.key]).map(number) ?? "—", 10,
                            .text, false))
                }
                let total = series.reduce(0.0) { $0 + (finite(row.values[$1.key]) ?? 0) }
                list.text("Total " + number(total), tip.x + 8, tip.y + h - 17, tip.width - 16, size: 10)
            }
        } else {
            list.commands.append(
                .centerText(
                    rect.inset(min(8, min(rect.width, rect.height) / 2)), UIStrings.Status.noData, 11, .muted, false))
        }
        for item in geometry.legend where item.rect.width >= 12 && item.rect.height >= 17 {
            let series = series[item.seriesIndex]
            let box = item.rect
            list.commands.append(.rounded(Rect(box.x, box.y + 4, 7, 7), 2, series.color))
            list.text(series.label, box.x + 12, box.y + 1, max(0, box.width - 12), size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
