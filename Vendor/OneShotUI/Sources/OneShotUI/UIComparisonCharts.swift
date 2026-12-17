import Foundation

private enum ComparisonChart {
    static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    static func number(_ value: Double) -> String {
        value.isFinite ? value.formatted(.number.precision(.fractionLength(0...1))) : "—"
    }
    static func group<L: ControlDrawing>(_ rect: Rect, id: String, label: String, focused: Bool, into list: inout L) {
        let hit = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: label,
                help: "Arrow keys inspect values. Home and End jump to the ends; Escape clears selection.", role: .group
            ))
        list.hits.append(hit)
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 2, .accent)) }
    }
    static func dash<L: ControlDrawing>(
        _ a: UIChartVertex, _ b: UIChartVertex, ink: Ink, width: Double = 1, into list: inout L
    ) {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0 else { return }
        var position = 0.0
        while position < length {
            let end = min(length, position + 3)
            list.commands.append(
                .line(
                    a.x + (b.x - a.x) * position / length, a.y + (b.y - a.y) * position / length,
                    a.x + (b.x - a.x) * end / length, a.y + (b.y - a.y) * end / length, width, ink))
            position += 6
        }
    }
    static func tip<L: ControlDrawing>(_ title: String, detail: String, in rect: Rect, into list: inout L) {
        let box = Rect(rect.x + max(0, (rect.width - 236) / 2), rect.y + rect.height - 46, min(236, rect.width), 44)
        list.commands.append(.rounded(box, 6, .raised))
        list.commands.append(.roundedStroke(box.inset(0.5), 6, 1, .line))
        list.text(title, box.x + 8, box.y + 5, box.width - 16, size: 11)
        list.text(detail, box.x + 8, box.y + 23, box.width - 16, size: 10, ink: .muted)
    }
}
public struct UIChartVertex: Codable, Sendable, Equatable {
    public let x, y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}
public struct UIWaterfallItem: Sendable {
    public let label: String, value: Double, total: Bool
    public init(_ label: String, _ value: Double, total: Bool = false) {
        self.label = label
        self.value = value.isFinite ? value : 0
        self.total = total
    }
}
public enum UIWaterfallChart {
    public struct Span: Sendable {
        public let from, to: Double
        public var delta: Double { to - from }
    }
    public static func spans(_ items: [UIWaterfallItem]) -> [Span] {
        var running = 0.0
        return items.map { item in
            let from = item.total ? 0 : running
            let to = item.total ? item.value : running + item.value
            running = to.isFinite ? to : from
            return Span(from: from, to: running)
        }
    }
    public static func draw<L: ControlDrawing>(
        _ items: [UIWaterfallItem], id: String, in rect: Rect, selected: Int? = nil, focused: Bool = false,
        reveal: Double = 1, shown: [Double]? = nil, into list: inout L
    ) {
        let target = spans(items)
        let display =
            shown.map { values in
                spans(
                    items.enumerated().map {
                        UIWaterfallItem(
                            $0.element.label, values.indices.contains($0.offset) ? values[$0.offset] : $0.element.value,
                            total: $0.element.total)
                    })
            } ?? target
        let domain = UIPlotDomain(target.flatMap { [$0.from, $0.to] }, includeZero: true)
        let plot = Rect(rect.x + 30, rect.y + 22, max(0, rect.width - 42), max(0, rect.height - 54))
        let slot = plot.width / Double(max(1, items.count))
        let bar = slot * 0.62
        func y(_ value: Double) -> Double { plot.y + (1 - domain.fraction(value)) * plot.height }
        let chosen = selected.flatMap { items.indices.contains($0) ? $0 : nil }
        let label =
            chosen.map {
                items[$0].label + ": " + ComparisonChart.number(target[$0].from) + " → "
                    + ComparisonChart.number(target[$0].to)
            } ?? "Waterfall. "
            + items.enumerated().map { $0.element.label + " " + ComparisonChart.number(target[$0.offset].to) }.joined(
                separator: ", ")
        ComparisonChart.group(rect, id: id, label: label, focused: focused, into: &list)
        list.commands.append(.clip(rect))
        for tick in domain.ticks {
            let py = y(tick)
            list.commands.append(.line(plot.x, py, plot.x + plot.width, py, 0.5, .line))
            list.commands.append(
                .rightText(Rect(rect.x, py - 6, 24, 14), ComparisonChart.number(tick), 9, .muted, false))
        }
        for (i, item) in items.enumerated() {
            let span = display[i]
            let p = ComparisonChart.unit(reveal * 1.3 - Double(i) * 0.04)
            let from = y(span.from)
            let to = from + (y(span.to) - from) * p
            let x = plot.x + Double(i) * slot + (slot - bar) / 2
            let tone: Ink = item.total ? (i == 0 ? .muted : .accent) : (target[i].delta >= 0 ? .success : .danger)
            let box = Rect(x, min(from, to), bar, max(p > 0 ? 1 : 0, abs(to - from)))
            list.commands.append(.rounded(box, 3, tone.opacity(chosen == nil || chosen == i ? 0.9 : 0.45)))
            if chosen == i { list.commands.append(.roundedStroke(box.inset(-2), 4, 1.5, .text)) }
            if i + 1 < items.count {
                ComparisonChart.dash(
                    UIChartVertex(x + bar, y(span.to)), UIChartVertex(x + slot, y(span.to)),
                    ink: .muted.opacity(ComparisonChart.unit(reveal * 2 - 0.6)), into: &list)
            }
            let text = (item.total || item.value <= 0 ? "" : "+") + ComparisonChart.number(item.value)
            list.commands.append(.centerText(Rect(x - 8, min(from, to) - 18, bar + 16, 16), text, 10, tone, false))
            list.commands.append(
                .centerText(
                    Rect(plot.x + Double(i) * slot, plot.y + plot.height + 6, slot, 16), item.label, 10, .muted, false))
            list.hits.append(
                ControlRegion(
                    Rect(plot.x + Double(i) * slot, plot.y, slot, plot.height).clipped(to: rect), .choose, id + ".\(i)",
                    accessibility: .init(hidden: true)))
        }
        if let chosen {
            ComparisonChart.tip(
                items[chosen].label,
                detail: items[chosen].total
                    ? "Total " + ComparisonChart.number(target[chosen].to)
                    : "Change " + ComparisonChart.number(target[chosen].delta) + " · running "
                        + ComparisonChart.number(target[chosen].to),
                in: Rect(rect.x, rect.y, rect.width, rect.height - 26), into: &list)
        }
        list.commands.append(.unclip)
    }
}
public struct UIFunnelStep: Sendable {
    public let label: String, value: Double
    public init(_ label: String, _ value: Double) {
        self.label = label
        self.value = value.isFinite ? max(0, value) : 0
    }
}
public enum UIFunnelChart {
    public struct Metric: Sendable { public let share: Double, conversion: Double? }
    public static func metrics(_ steps: [UIFunnelStep]) -> [Metric] {
        let first = (steps.first?.value ?? 0) > 0 ? steps[0].value : 1
        return steps.enumerated().map { i, step in
            Metric(
                share: step.value / first,
                conversion: i > 0 && steps[i - 1].value > 0 ? step.value / steps[i - 1].value : nil)
        }
    }
    public static func draw<L: ControlDrawing>(
        _ steps: [UIFunnelStep], id: String, in rect: Rect, selected: Int? = nil, focused: Bool = false,
        reveal: Double = 1, shown: [Double]? = nil, into list: inout L
    ) {
        let metrics = metrics(steps)
        let chosen = selected.flatMap { steps.indices.contains($0) ? $0 : nil }
        let label =
            chosen.map {
                steps[$0].label + ": " + ComparisonChart.number(steps[$0].value) + ", "
                    + ComparisonChart.number(metrics[$0].share * 100) + "% of first"
                    + (metrics[$0].conversion.map { ", " + ComparisonChart.number($0 * 100) + "% of previous" } ?? "")
            } ?? "Funnel. " + steps.map { $0.label + " " + ComparisonChart.number($0.value) }.joined(separator: ", ")
        ComparisonChart.group(rect, id: id, label: label, focused: focused, into: &list)
        list.commands.append(.clip(rect))
        let rowHeight = 32.0
        let gap = 20.0
        let barX = rect.x + 86
        let barWidth = max(0, rect.width - 144)
        for (i, step) in steps.enumerated() {
            let y = rect.y + Double(i) * (rowHeight + gap)
            guard y + rowHeight <= rect.y + rect.height else { break }
            if i > 0 {
                list.commands.append(
                    .centerText(
                        Rect(barX, y - 18, barWidth, 14),
                        "↓ " + (metrics[i].conversion.map { ComparisonChart.number($0 * 100) + "%" } ?? "—"), 10,
                        .muted, false))
            }
            let row = Rect(rect.x, y, rect.width, rowHeight)
            let fraction = shown.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? metrics[i].share
            let p = ComparisonChart.unit(reveal * 1.4 - Double(i) * 0.08)
            let width = barWidth * ComparisonChart.unit(fraction) * p
            list.commands.append(
                .rounded(
                    Rect(barX + (barWidth - width) / 2, y + 2, width, 28), 7,
                    .accent.opacity(max(0.15, 1 - Double(i) * 0.2) * (chosen == nil || chosen == i ? 1 : 0.6))))
            list.text(step.label, rect.x, y + 8, 80, size: 12, ink: .muted)
            list.commands.append(
                .rightText(
                    Rect(rect.x + rect.width - 54, y + 8, 54, 18), ComparisonChart.number(step.value), 12, .text, false)
            )
            if chosen == i { list.commands.append(.roundedStroke(row.inset(1), 6, 1.5, .accent)) }
            list.hits.append(ControlRegion(row, .choose, id + ".\(i)", accessibility: .init(hidden: true)))
        }
        if let chosen {
            ComparisonChart.tip(
                steps[chosen].label,
                detail: ComparisonChart.number(steps[chosen].value) + " · "
                    + ComparisonChart.number(metrics[chosen].share * 100) + "% of first step", in: rect, into: &list)
        }
        list.commands.append(.unclip)
    }
}
public struct UIBulletRow: Sendable {
    public let label: String, value, target: Double
    public init(_ label: String, _ value: Double, target: Double) {
        self.label = label
        self.value = value.isFinite ? value : 0
        self.target = target.isFinite ? target : 0
    }
}
public enum UIBulletChart {
    public static func fraction(_ value: Double, maximum: Double) -> Double {
        maximum.isFinite && maximum > 0 && value.isFinite ? min(1, max(0, value / maximum)) : 0
    }
    public static func draw<L: ControlDrawing>(
        _ rows: [UIBulletRow], maximum: Double = 100, bands: [Double] = [0.5, 0.75], id: String, in rect: Rect,
        selected: Int? = nil, focused: Bool = false, reveal: Double = 1, shown: [Double]? = nil, into list: inout L
    ) {
        let chosen = selected.flatMap { rows.indices.contains($0) ? $0 : nil }
        let label =
            chosen.map {
                rows[$0].label + ": actual " + ComparisonChart.number(rows[$0].value) + ", target "
                    + ComparisonChart.number(rows[$0].target) + ", target "
                    + (rows[$0].value >= rows[$0].target ? "met" : "not met")
            } ?? "Bullet chart, \(rows.count) measures; \(rows.filter{$0.value >= $0.target}.count) meet their target."
        ComparisonChart.group(rect, id: id, label: label, focused: focused, into: &list)
        list.commands.append(.clip(rect))
        let x = rect.x + 76
        let width = max(0, rect.width - 80)
        let fills: [Ink] = [.line, .raised, .muted.opacity(0.15)]
        for (i, row) in rows.enumerated() {
            let y = rect.y + Double(i) * 40
            guard y + 32 <= rect.y + rect.height else { break }
            let box = Rect(x, y + 6, width, 18)
            list.commands.append(.rounded(box, 3, .muted.opacity(0.12)))
            for (j, band) in bands.filter(\.isFinite).sorted(by: >).enumerated() {
                list.commands.append(
                    .rounded(Rect(x, box.y, width * ComparisonChart.unit(band), 18), 3, fills[j % fills.count]))
            }
            let p = ComparisonChart.unit(reveal * 1.4 - Double(i) * 0.08)
            let v = shown.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? row.value
            list.commands.append(
                .rounded(
                    Rect(x, y + 12, width * fraction(v, maximum: maximum) * p, 6), 2,
                    row.value >= row.target ? .success : .muted))
            let target = x + width * fraction(row.target, maximum: maximum)
            list.commands.append(.line(target, y + 8, target, y + 22, 2.5, .text))
            list.text(row.label, rect.x, y + 8, 70, size: 12, ink: chosen == i ? .text : .muted)
            if chosen == i { list.commands.append(.roundedStroke(box.inset(-2), 4, 1.5, .accent)) }
            list.hits.append(
                ControlRegion(
                    Rect(rect.x, y, rect.width, 32), .choose, id + ".\(i)", accessibility: .init(hidden: true)))
        }
        if let chosen {
            ComparisonChart.tip(
                rows[chosen].label,
                detail: "Actual " + ComparisonChart.number(rows[chosen].value) + " · target "
                    + ComparisonChart.number(rows[chosen].target), in: rect, into: &list)
        } else {
            list.text(
                "━ Actual     │ Target", rect.x + 76, rect.y + rect.height - 22, rect.width - 80, size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
public struct UIRadarSeries: Sendable {
    public let label: String, values: [Double], color: Ink, dashed: Bool, fill: Bool
    public init(_ label: String, _ values: [Double], color: Ink = .accent, dashed: Bool = false, fill: Bool = true) {
        self.label = label
        self.values = values.map { $0.isFinite ? max(0, $0) : 0 }
        self.color = color
        self.dashed = dashed
        self.fill = fill
    }
}
public enum UIRadarChart {
    public static func geometry(in rect: Rect) -> (center: UIChartVertex, radius: Double) {
        (
            UIChartVertex(rect.x + rect.width / 2, rect.y + max(0, rect.height - 26) / 2),
            max(0, min(rect.width, rect.height - 26) / 2 - 34)
        )
    }
    public static func vertex(_ index: Int, count: Int, fraction: Double, in rect: Rect) -> UIChartVertex {
        let g = geometry(in: rect)
        let a = 2 * Double.pi * Double(index) / Double(max(1, count)) - Double.pi / 2
        let r = g.radius * max(0, fraction)
        return UIChartVertex(g.center.x + cos(a) * r, g.center.y + sin(a) * r)
    }
    public static func index(x: Double, y: Double, count: Int, in rect: Rect) -> Int? {
        let g = geometry(in: rect)
        guard count > 0, g.radius > 0, hypot(x - g.center.x, y - g.center.y) <= g.radius * 1.3 else { return nil }
        var angle = atan2(y - g.center.y, x - g.center.x) + Double.pi / 2
        if angle < 0 { angle += 2 * Double.pi }
        return Int((angle / (2 * Double.pi) * Double(count)).rounded()) % count
    }
    public static func draw<L: ControlDrawing>(
        axes: [String], series: [UIRadarSeries], maximum: Double? = nil, id: String, in rect: Rect,
        selected: Int? = nil, focused: Bool = false, reveal: Double = 1, shown: [Double]? = nil, into list: inout L
    ) {
        let inferred = series.flatMap(\.values).max() ?? 1
        let m = maximum.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? max(1, inferred)
        let g = geometry(in: rect)
        let chosen = selected.flatMap { axes.indices.contains($0) ? $0 : nil }
        let label =
            chosen.map { i in
                axes[i] + ": "
                    + series.map {
                        $0.label + " " + ComparisonChart.number($0.values.indices.contains(i) ? $0.values[i] : 0)
                    }.joined(separator: ", ")
            } ?? "Radar chart. " + axes.joined(separator: ", ") + ". " + series.map(\.label).joined(separator: ", ")
        ComparisonChart.group(rect, id: id, label: label, focused: focused, into: &list)
        list.commands.append(.clip(rect))
        guard !axes.isEmpty else {
            list.commands.append(.unclip)
            return
        }
        for f in [0.25, 0.5, 0.75, 1] {
            for i in axes.indices {
                let a = vertex(i, count: axes.count, fraction: f, in: rect)
                let b = vertex((i + 1) % axes.count, count: axes.count, fraction: f, in: rect)
                list.commands.append(.line(a.x, a.y, b.x, b.y, 1, .line))
            }
        }
        for i in axes.indices {
            let end = vertex(i, count: axes.count, fraction: 1, in: rect)
            let label = vertex(i, count: axes.count, fraction: 1.18, in: rect)
            list.commands.append(.line(g.center.x, g.center.y, end.x, end.y, 1, chosen == i ? .muted : .line))
            list.commands.append(
                .centerText(Rect(label.x - 32, label.y - 7, 64, 16), axes[i], 11, chosen == i ? .text : .muted, false))
        }
        for (si, s) in series.enumerated() {
            let p = ComparisonChart.unit(reveal * 1.2 - Double(si) * 0.08)
            let points = axes.indices.map { i in
                vertex(
                    i, count: axes.count,
                    fraction: (shown.flatMap {
                        $0.indices.contains(si * axes.count + i) ? $0[si * axes.count + i] : nil
                    } ?? (s.values.indices.contains(i) ? s.values[i] : 0)) / m * p, in: rect)
            }
            if s.fill, points.count >= 3 {
                for i in points.indices {
                    let a = points[i]
                    let b = points[(i + 1) % points.count]
                    list.commands.append(.triangle(g.center.x, g.center.y, a.x, a.y, b.x, b.y, s.color.opacity(0.15)))
                }
            }
            for i in points.indices {
                let a = points[i]
                let b = points[(i + 1) % points.count]
                if s.dashed {
                    ComparisonChart.dash(a, b, ink: s.color, width: 2, into: &list)
                } else {
                    list.commands.append(.line(a.x, a.y, b.x, b.y, 2, s.color))
                }
                let r = chosen == i ? 4.5 : 2.5
                list.commands.append(.ellipse(Rect(a.x - r, a.y - r, 2 * r, 2 * r), s.color))
                list.commands.append(.arc(Rect(a.x - r, a.y - r, 2 * r, 2 * r), 0, 2 * Double.pi, 1, .raised))
            }
            let w = rect.width / Double(max(1, series.count))
            let lx = rect.x + Double(si) * w
            if s.dashed {
                ComparisonChart.dash(
                    UIChartVertex(lx, rect.y + rect.height - 10), UIChartVertex(lx + 16, rect.y + rect.height - 10),
                    ink: s.color, width: 2, into: &list)
            } else {
                list.commands.append(
                    .line(lx, rect.y + rect.height - 10, lx + 16, rect.y + rect.height - 10, 2, s.color))
            }
            list.text(s.label, lx + 22, rect.y + rect.height - 17, w - 22, size: 10, ink: .muted)
        }
        if let chosen {
            ComparisonChart.tip(
                axes[chosen],
                detail: series.map {
                    $0.label + " " + ComparisonChart.number($0.values.indices.contains(chosen) ? $0.values[chosen] : 0)
                }.joined(separator: " · "), in: Rect(rect.x, rect.y, rect.width, rect.height - 26), into: &list)
        }
        list.commands.append(.unclip)
    }
}
