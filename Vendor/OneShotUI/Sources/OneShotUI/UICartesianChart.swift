import Foundation

public struct UICartesianRow: Sendable {
    public let label: String, values: [String: Double?]
    public init(_ label: String, values: [String: Double?]) {
        self.label = label
        self.values = values
    }
    public func value(_ key: String) -> Double? { (values[key] ?? nil).flatMap { $0.isFinite ? $0 : nil } }
}
public struct UICartesianFormat: Sendable {
    public let scale: Double, digits: Int, suffix: String, isPercent: Bool
    public init(scale: Double = 1, digits: Int = 0, suffix: String = "") {
        self.scale = scale.isFinite ? scale : 1
        self.digits = min(8, max(0, digits))
        self.suffix = suffix
        isPercent = false
    }
    private init(percentScale: Double, digits: Int) {
        scale = percentScale.isFinite ? percentScale : 1
        self.digits = min(8, max(0, digits))
        suffix = "%"
        isPercent = true
    }
    public static func percent(scale: Double = 1, digits: Int = 0) -> Self { Self(percentScale: scale, digits: digits) }
    public func string(_ value: Double) -> String {
        let shown = value * scale * (isPercent ? 100 : 1)
        guard shown.isFinite else { return "—" }
        return shown.formatted(.number.precision(.fractionLength(digits))) + suffix
    }
}
public struct UICartesianSeries: Sendable {
    public enum Kind: Sendable { case line, bar }
    public enum Axis: Sendable { case left, right }
    public enum Curve: Sendable { case linear, monotone }
    public let key, label: String, type: Kind, axis: Axis, color: Ink, dashed: Bool, points: Bool, curve: Curve
    public init(
        _ key: String, _ label: String, type: Kind = .line, axis: Axis = .left, color: Ink = .accent,
        dashed: Bool = false, points: Bool = false, curve: Curve = .linear
    ) {
        self.key = key
        self.label = label
        self.type = type
        self.axis = axis
        self.color = color
        self.dashed = dashed
        self.points = points
        self.curve = curve
    }
}
public struct UICartesianBand: Sendable {
    public let lower, upper, label: String, color: Ink, curve: UICartesianSeries.Curve
    public init(
        lower: String, upper: String, label: String = "Range", color: Ink = .accent,
        curve: UICartesianSeries.Curve = .monotone
    ) {
        self.lower = lower
        self.upper = upper
        self.label = label
        self.color = color
        self.curve = curve
    }
}

/// Native Chart core for the Forecast and two-axis Combo specimens in OneShot UI
/// v0.9.0 charts.tsx:1055–1325, e264afeccfda37d0f828feabb68f981a0dc3839d.
/// This specialization provides line/bar series, gaps, independent axes and a range band;
/// table/export UI, time annotations and other Chart series types remain host concerns.
public enum UICartesianChart {
    public struct Point: Sendable, Equatable { public let x, y: Double }
    public struct AreaSample: Sendable { public let x, lower, upper: Double }
    public struct SeriesShape: Sendable {
        public let runs: [[Point]], values: [Double?]
    }
    public struct AxisScale: Sendable {
        public let lower, upper: Double, ticks: [Double], format: UICartesianFormat
        public var rest: Double { lower <= 0 && upper >= 0 ? 0 : lower }
    }
    public struct Snapshot: Sendable {
        public let rows: [UICartesianRow], series: [UICartesianSeries], band: UICartesianBand?
        public let leftAxis, rightAxis: AxisScale?, shapes: [SeriesShape], bandRuns: [[AreaSample]], bandOpacity: Double
        public var collapsed: Snapshot { UICartesianChart.collapsed(self) }
    }
    public struct LegendItem: Sendable { public let index: Int, rect: Rect }
    public struct Layout: Sendable { public let plot: Rect, legend: [LegendItem] }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    private static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double { a == b ? a : a * (1 - p) + b * p }
    private static func scale(_ values: [Double], includeZero: Bool, format: UICartesianFormat) -> AxisScale {
        let magnitude = values.map { abs($0) }.max() ?? 0
        let normalization = magnitude > 1e100 ? magnitude : 1
        let domain = UIPlotDomain(
            values.map { $0 / normalization }, includeZero: includeZero, range: magnitude == 0 ? 0...1 : nil)
        func restore(_ value: Double) -> Double {
            let n = value * normalization
            return n.isFinite ? n : (value < 0 ? -Double.greatestFiniteMagnitude : Double.greatestFiniteMagnitude)
        }
        return AxisScale(
            lower: restore(domain.lower), upper: restore(domain.upper), ticks: domain.ticks.map(restore), format: format
        )
    }
    private static func axis(_ series: UICartesianSeries, in snapshot: Snapshot) -> AxisScale? {
        series.axis == .left ? snapshot.leftAxis : snapshot.rightAxis
    }
    private static func curve(_ run: [Point], kind: UICartesianSeries.Curve) -> [Point] {
        guard kind == .monotone, run.count > 1 else { return run }
        let values = UIStackedAreaChart.monotone(run.map(\.y), perSegment: 12)
        return values.enumerated().map { Point(x: run[0].x + Double($0.offset) / 12, y: $0.element) }
    }
    private static func runs(_ values: [Double?], curve kind: UICartesianSeries.Curve) -> [[Point]] {
        var runs: [[Point]] = []
        var run: [Point] = []
        for (i, value) in values.enumerated() {
            if let value {
                run.append(Point(x: Double(i), y: value))
            } else if !run.isEmpty {
                runs.append(curve(run, kind: kind))
                run = []
            }
        }
        if !run.isEmpty { runs.append(curve(run, kind: kind)) }
        return runs
    }
    /// Expensive curve sampling and domain selection are cached once per data change.
    public static func snapshot(
        rows: [UICartesianRow], series: [UICartesianSeries], band: UICartesianBand? = nil, includeZero: Bool = true,
        leftFormat: UICartesianFormat = .init(), rightFormat: UICartesianFormat = .init()
    ) -> Snapshot {
        let values = series.map { s in rows.map { $0.value(s.key) } }
        var left: [Double] = []
        var right: [Double] = []
        for (i, s) in series.enumerated() {
            if s.axis == .left { left += values[i].compactMap { $0 } } else { right += values[i].compactMap { $0 } }
        }
        var areaRuns: [[AreaSample]] = []
        if let band {
            var current: [AreaSample] = []
            func appendRun() {
                guard !current.isEmpty else { return }
                let low = curve(current.map { Point(x: $0.x, y: $0.lower) }, kind: band.curve)
                let high = curve(current.map { Point(x: $0.x, y: $0.upper) }, kind: band.curve)
                areaRuns.append(
                    zip(low, high).map { AreaSample(x: $0.x, lower: min($0.y, $1.y), upper: max($0.y, $1.y)) })
                current = []
            }
            for (i, row) in rows.enumerated() {
                if let a = row.value(band.lower), let b = row.value(band.upper) {
                    left += [a, b]
                    current.append(AreaSample(x: Double(i), lower: min(a, b), upper: max(a, b)))
                } else {
                    appendRun()
                }
            }
            appendRun()
        }
        let hasLeft = series.contains { $0.axis == .left } || band != nil
        let hasRight = series.contains { $0.axis == .right }
        return Snapshot(
            rows: rows, series: series, band: band,
            leftAxis: hasLeft ? scale(left, includeZero: includeZero, format: leftFormat) : nil,
            rightAxis: hasRight ? scale(right, includeZero: includeZero, format: rightFormat) : nil,
            shapes: series.enumerated().map {
                SeriesShape(runs: runs(values[$0.offset], curve: $0.element.curve), values: values[$0.offset])
            }, bandRuns: areaRuns, bandOpacity: 1)
    }
    public static func collapsed(_ snapshot: Snapshot) -> Snapshot {
        let shapes = snapshot.series.enumerated().map { i, s -> SeriesShape in
            let rest = axis(s, in: snapshot)?.rest ?? 0
            let shape = snapshot.shapes[i]
            return SeriesShape(
                runs: shape.runs.map { $0.map { Point(x: $0.x, y: rest) } },
                values: shape.values.map { $0.map { _ in rest } })
        }
        return Snapshot(
            rows: snapshot.rows, series: snapshot.series, band: snapshot.band, leftAxis: snapshot.leftAxis,
            rightAxis: snapshot.rightAxis, shapes: shapes, bandRuns: snapshot.bandRuns, bandOpacity: 0)
    }
    /// Host supplies eased progress. Lines/bars grow from their own axis rest;
    /// Entrance bar delays follow category order. Data changes morph their axes
    /// with their values. Changed topology snaps safely to the target.
    public static func interpolated(from: Snapshot, to: Snapshot, progress value: Double) -> Snapshot {
        let p = unit(value)
        guard p < 1, from.rows.count == to.rows.count, from.series.count == to.series.count else { return to }
        let compatibleSeries = to.series.enumerated().allSatisfy { i, s in
            let old = from.series[i]
            let a = from.shapes[i]
            let b = to.shapes[i]
            return s.key == old.key && s.axis == old.axis && s.type == old.type
                && a.runs.map(\.count) == b.runs.map(\.count)
                && a.values.map({ $0 != nil }) == b.values.map({ $0 != nil })
        }
        let compatibleBand: Bool
        switch (from.band, to.band) {
        case (nil, nil): compatibleBand = true
        case (.some(let a), .some(let b)):
            compatibleBand =
                a.lower == b.lower && a.upper == b.upper && a.curve == b.curve
                && from.bandRuns.map(\.count) == to.bandRuns.map(\.count)
                && from.bandRuns.map({ $0.first?.x }) == to.bandRuns.map({ $0.first?.x })
        default: compatibleBand = false
        }
        guard compatibleSeries, compatibleBand else { return to }
        func axisFrame(_ old: AxisScale?, _ target: AxisScale?) -> AxisScale? {
            guard let target, let old else { return target }
            if p == 0 { return AxisScale(lower: old.lower, upper: old.upper, ticks: old.ticks, format: target.format) }
            let lower = mix(old.lower, target.lower, p)
            let upper = mix(old.upper, target.upper, p)
            let largest = max(abs(lower), abs(upper))
            let normalization = largest > 1e100 ? largest : 1
            let ticks = UIPlotDomain([lower / normalization, upper / normalization]).ticks.map { $0 * normalization }
                .filter { $0.isFinite && $0 >= lower && $0 <= upper }
            return AxisScale(lower: lower, upper: upper, ticks: ticks, format: target.format)
        }
        let shapes = to.series.enumerated().map { i, s -> SeriesShape in
            let a = from.shapes[i]
            let b = to.shapes[i]
            let oldAxis = axis(s, in: from)
            let newAxis = axis(s, in: to)
            let entrance =
                s.type == .bar && oldAxis?.lower == newAxis?.lower && oldAxis?.upper == newAxis?.upper
                && a.values.allSatisfy { $0 == nil || $0 == oldAxis?.rest }
            let values = zip(a.values, b.values).enumerated().map { index, pair -> Double? in
                guard let x = pair.0, let y = pair.1 else { return pair.1 }
                let progress = entrance ? unit(p * 1.3 - min(0.3, Double(index) * 0.025)) : p
                return mix(x, y, progress)
            }
            let lines = zip(a.runs, b.runs).map {
                zip($0, $1).map { Point(x: mix($0.x, $1.x, p), y: mix($0.y, $1.y, p)) }
            }
            return SeriesShape(runs: lines, values: values)
        }
        let bandRuns: [[AreaSample]]
        if from.bandRuns.map(\.count) == to.bandRuns.map(\.count),
            from.bandRuns.map({ $0.first?.x }) == to.bandRuns.map({ $0.first?.x })
        {
            bandRuns = zip(from.bandRuns, to.bandRuns).map {
                zip($0, $1).map {
                    AreaSample(
                        x: mix($0.x, $1.x, p), lower: mix($0.lower, $1.lower, p), upper: mix($0.upper, $1.upper, p))
                }
            }
        } else {
            bandRuns = to.bandRuns
        }
        return Snapshot(
            rows: to.rows, series: to.series, band: to.band, leftAxis: axisFrame(from.leftAxis, to.leftAxis),
            rightAxis: axisFrame(from.rightAxis, to.rightAxis), shapes: shapes, bandRuns: bandRuns,
            bandOpacity: mix(from.bandOpacity, to.bandOpacity, p))
    }
    public static func layout(_ snapshot: Snapshot, in rect: Rect) -> Layout {
        let labels = snapshot.series.map(\.label) + (snapshot.band.map { [$0.label] } ?? [])
        let width = max(0, rect.width)
        var cells: [Rect] = []
        var x = 0.0
        var row = 0
        for label in labels {
            let cell = min(width, max(38, Double(label.count) * 5.6 + 24))
            if x > 0, x + cell > width {
                row += 1
                x = 0
            }
            cells.append(Rect(rect.x + x, Double(row) * 17, cell, 17))
            x += cell + 10
        }
        let legendHeight = cells.isEmpty ? 0 : Double(row + 1) * 17
        let legendTop = rect.y + max(0, rect.height - legendHeight)
        func pad(_ axis: AxisScale?) -> Double {
            guard let axis else { return 10 }
            return min(70, max(28, Double(axis.ticks.map { axis.format.string($0).count }.max() ?? 1) * 5.5 + 10))
        }
        let left = pad(snapshot.leftAxis)
        let right = pad(snapshot.rightAxis)
        let plot = Rect(
            rect.x + min(left, width), rect.y + min(10, max(0, rect.height)), max(0, width - left - right),
            max(0, rect.height - legendHeight - 36))
        return Layout(
            plot: plot,
            legend: cells.enumerated().map {
                LegendItem(
                    index: $0.offset,
                    rect: Rect($0.element.x, legendTop + $0.element.y, $0.element.width, $0.element.height).clipped(
                        to: rect))
            })
    }
    private static func x(_ category: Double, snapshot: Snapshot, plot: Rect) -> Double {
        let bars = snapshot.series.contains { $0.type == .bar }
        let fraction =
            bars
            ? (category + 0.5) / Double(max(1, snapshot.rows.count))
            : (snapshot.rows.count == 1 ? 0.5 : category / Double(max(1, snapshot.rows.count - 1)))
        return plot.x + fraction * plot.width
    }
    private static func y(_ value: Double, axis: AxisScale, plot: Rect) -> Double {
        let scale = max(1, max(abs(axis.lower), abs(axis.upper)))
        let lower = axis.lower / scale
        let span = max(Double.leastNormalMagnitude, axis.upper / scale - lower)
        return plot.y + (1 - min(1, max(0, (value / scale - lower) / span))) * plot.height
    }
    public static func index(x px: Double, y py: Double, snapshot: Snapshot, in rect: Rect) -> Int? {
        let plot = layout(snapshot, in: rect).plot
        let n = snapshot.rows.count
        guard px.isFinite, py.isFinite, n > 0, plot.width > 0, plot.height > 0, plot.contains(px, py) else {
            return nil
        }
        let fraction = (px - plot.x) / plot.width
        let index =
            snapshot.series.contains { $0.type == .bar }
            ? Int(floor(fraction * Double(n))) : Int((fraction * Double(max(1, n - 1))).rounded())
        return min(n - 1, max(0, index))
    }
    private static func details(_ snapshot: Snapshot, index: Int) -> [String] {
        let row = snapshot.rows[index]
        var details = snapshot.series.compactMap { s -> String? in
            guard let value = row.value(s.key) else { return nil }
            return s.label + " " + (axis(s, in: snapshot)?.format.string(value) ?? String(value))
        }
        if let band = snapshot.band, let a = row.value(band.lower), let b = row.value(band.upper) {
            let format = snapshot.leftAxis?.format ?? .init()
            details.append(band.label + " " + format.string(min(a, b)) + " – " + format.string(max(a, b)))
        }
        return details
    }
    public static func summary(_ snapshot: Snapshot, selectedIndex: Int? = nil) -> String {
        if let i = selectedIndex, snapshot.rows.indices.contains(i) {
            let info = details(snapshot, index: i)
            return snapshot.rows[i].label + ": " + (info.isEmpty ? "no values" : info.joined(separator: ", ")) + "."
        }
        guard !snapshot.rows.isEmpty, !snapshot.series.isEmpty else { return "Cartesian chart. No data." }
        return snapshot.series.map(\.label).joined(separator: ", ") + " chart. \(snapshot.rows.count) categories, "
            + snapshot.rows.first!.label + " to " + snapshot.rows.last!.label + "."
            + (snapshot.rightAxis == nil ? "" : " Independent left and right axes.")
    }
    private static func stroke<L: ControlDrawing>(_ points: [Point], dashed: Bool, color: Ink, into list: inout L) {
        var travelled = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0 else { continue }
            if !dashed {
                list.commands.append(.line(a.x, a.y, b.x, b.y, 2, color))
                continue
            }
            var offset = 0.0
            while offset < length {
                let phase = (travelled + offset).truncatingRemainder(dividingBy: 9)
                let end = min(length, offset + (phase < 5 ? 5 - phase : 9 - phase))
                if phase < 5, end > offset {
                    list.commands.append(
                        .line(
                            mix(a.x, b.x, offset / length), mix(a.y, b.y, offset / length), mix(a.x, b.x, end / length),
                            mix(a.y, b.y, end / length), 2, color))
                }
                if end <= offset { break }
                offset = end
            }
            travelled += length
        }
    }
    public static func draw<L: ControlDrawing>(
        _ snapshot: Snapshot, id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(snapshot, in: rect)
        let plot = geometry.plot
        let selected = selectedIndex.flatMap { snapshot.rows.indices.contains($0) ? $0 : nil }
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(snapshot, selectedIndex: selected),
                help: "Arrow keys inspect categories. Home and End jump to the ends; Escape clears selection.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        guard plot.width > 0, plot.height > 0, !snapshot.rows.isEmpty, !snapshot.series.isEmpty else {
            list.commands.append(
                .centerText(
                    rect.inset(min(8, min(rect.width, rect.height) / 2)), UIStrings.Status.noData, 11, .muted, false))
            list.commands.append(.unclip)
            return
        }
        let primary = snapshot.leftAxis ?? snapshot.rightAxis
        if let primary {
            for tick in primary.ticks {
                let py = y(tick, axis: primary, plot: plot)
                list.commands.append(.line(plot.x, py, plot.x + plot.width, py, 0.5, .line))
            }
        }
        if let left = snapshot.leftAxis {
            for tick in left.ticks {
                list.commands.append(
                    .rightText(
                        Rect(rect.x, y(tick, axis: left, plot: plot) - 6, max(0, plot.x - rect.x - 7), 14),
                        left.format.string(tick), 9, .muted, false))
            }
        }
        if let right = snapshot.rightAxis {
            for tick in right.ticks {
                list.text(
                    right.format.string(tick), plot.x + plot.width + 7, y(tick, axis: right, plot: plot) - 6,
                    max(0, rect.x + rect.width - plot.x - plot.width - 7), size: 9, ink: .muted)
            }
        }
        list.commands.append(.clip(plot))
        if let left = snapshot.leftAxis, let band = snapshot.band {
            for run in snapshot.bandRuns {
                for (a, b) in zip(run, run.dropFirst()) {
                    let ax = x(a.x, snapshot: snapshot, plot: plot)
                    let bx = x(b.x, snapshot: snapshot, plot: plot)
                    let al = y(a.lower, axis: left, plot: plot)
                    let au = y(a.upper, axis: left, plot: plot)
                    let bl = y(b.lower, axis: left, plot: plot)
                    let bu = y(b.upper, axis: left, plot: plot)
                    let ink = band.color.opacity(0.12 * snapshot.bandOpacity)
                    list.commands.append(.triangle(ax, al, ax, au, bx, bu, ink))
                    list.commands.append(.triangle(ax, al, bx, bu, bx, bl, ink))
                }
            }
        }
        let bars = snapshot.series.indices.filter { snapshot.series[$0].type == .bar }
        let step = plot.width / Double(max(1, snapshot.rows.count))
        let barSlot = step * 0.7 / Double(max(1, bars.count))
        for (si, s) in snapshot.series.enumerated() {
            guard let axis = axis(s, in: snapshot) else { continue }
            let shape = snapshot.shapes[si]
            if s.type == .bar, let slot = bars.firstIndex(of: si) {
                for (i, value) in shape.values.enumerated() {
                    if let value {
                        let bx = x(Double(i), snapshot: snapshot, plot: plot) - step * 0.35 + Double(slot) * barSlot
                        let top = y(value, axis: axis, plot: plot)
                        let base = y(axis.rest, axis: axis, plot: plot)
                        let box = Rect(bx, min(top, base), max(0, barSlot - 1), abs(base - top))
                        list.commands.append(
                            .rounded(
                                box, min(4, box.width / 4), s.color.opacity(selected == nil || selected == i ? 1 : 0.55)
                            ))
                    }
                }
            } else {
                for run in shape.runs {
                    stroke(
                        run.map {
                            Point(x: x($0.x, snapshot: snapshot, plot: plot), y: y($0.y, axis: axis, plot: plot))
                        }, dashed: s.dashed, color: s.color, into: &list)
                }
                if s.points {
                    for (i, value) in shape.values.enumerated() {
                        if let value {
                            let px = x(Double(i), snapshot: snapshot, plot: plot)
                            let py = y(value, axis: axis, plot: plot)
                            list.commands.append(.ellipse(Rect(px - 3, py - 3, 6, 6), .panel))
                            list.commands.append(.arc(Rect(px - 3, py - 3, 6, 6), 0, 2 * Double.pi, 2, s.color))
                        }
                    }
                }
            }
        }
        if let selected {
            let px = x(Double(selected), snapshot: snapshot, plot: plot)
            list.commands.append(.line(px, plot.y, px, plot.y + plot.height, 1, .muted))
            for (si, s) in snapshot.series.enumerated() where s.type == .line {
                if let value = snapshot.shapes[si].values[selected], let axis = axis(s, in: snapshot) {
                    let py = y(value, axis: axis, plot: plot)
                    list.commands.append(.ellipse(Rect(px - 4, py - 4, 8, 8), s.color))
                }
            }
        }
        list.commands.append(.unclip)
        let labelWidth = Double(snapshot.rows.map { $0.label.count }.max() ?? 0) * 5.5 + 12
        let spacing = plot.width / Double(max(1, snapshot.rows.count - 1))
        let every = max(1, Int(ceil(labelWidth / max(1, spacing))))
        var labels = Array(stride(from: 0, to: snapshot.rows.count, by: every))
        if let last = snapshot.rows.indices.last, labels.last != last {
            while let previous = labels.last,
                x(Double(last), snapshot: snapshot, plot: plot) - x(Double(previous), snapshot: snapshot, plot: plot)
                    < labelWidth
            { labels.removeLast() }
            labels.append(last)
        }
        for i in labels {
            let width = min(rect.width, max(24, labelWidth))
            let px = x(Double(i), snapshot: snapshot, plot: plot)
            let left = min(rect.x + rect.width - width, max(rect.x, px - width / 2))
            list.commands.append(
                .centerText(Rect(left, plot.y + plot.height + 7, width, 14), snapshot.rows[i].label, 10, .muted, false))
        }
        for i in snapshot.rows.indices {
            let left =
                i == 0
                ? plot.x
                : (x(Double(i - 1), snapshot: snapshot, plot: plot) + x(Double(i), snapshot: snapshot, plot: plot)) / 2
            let right =
                i == snapshot.rows.count - 1
                ? plot.x + plot.width
                : (x(Double(i), snapshot: snapshot, plot: plot) + x(Double(i + 1), snapshot: snapshot, plot: plot)) / 2
            list.hits.append(
                ControlRegion(
                    Rect(left, plot.y, max(0, right - left), plot.height).clipped(to: rect), .choose, id + ".\(i)",
                    accessibility: .init(label: summary(snapshot, selectedIndex: i), hidden: true)))
        }
        for item in geometry.legend where item.rect.width >= 16 && item.rect.height >= 17 {
            let box = item.rect
            if snapshot.series.indices.contains(item.index) {
                let s = snapshot.series[item.index]
                if s.dashed {
                    list.commands.append(.line(box.x, box.y + 8, box.x + 5, box.y + 8, 2, s.color))
                    list.commands.append(.line(box.x + 9, box.y + 8, box.x + 14, box.y + 8, 2, s.color))
                } else {
                    list.commands.append(.rounded(Rect(box.x, box.y + 4, 8, 8), 2, s.color))
                }
                list.text(s.label, box.x + 18, box.y + 1, max(0, box.width - 18), size: 10, ink: .muted)
            } else if let band = snapshot.band {
                list.commands.append(.rounded(Rect(box.x, box.y + 3, 12, 9), 2, band.color.opacity(0.2)))
                list.text(band.label, box.x + 18, box.y + 1, max(0, box.width - 18), size: 10, ink: .muted)
            }
        }
        if let selected {
            let lines = details(snapshot, index: selected)
            let width = min(222, rect.width)
            let height = min(rect.height, Double(lines.count + 1) * 16 + 12)
            let px = x(Double(selected), snapshot: snapshot, plot: plot)
            let left = px + 12 + width <= rect.x + rect.width ? px + 12 : px - 12 - width
            let tip = Rect(min(rect.x + rect.width - width, max(rect.x, left)), plot.y + 4, width, height)
            list.commands.append(.rounded(tip, 6, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
            list.text(snapshot.rows[selected].label, tip.x + 8, tip.y + 5, max(0, width - 16), size: 10)
            for (i, line) in lines.enumerated() where Double(i + 2) * 16 + 5 <= height {
                list.text(line, tip.x + 8, tip.y + 21 + Double(i) * 16, max(0, width - 16), size: 10, ink: .muted)
            }
        }
        list.commands.append(.unclip)
    }
}
