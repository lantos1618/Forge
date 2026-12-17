import Foundation

/// Direct radial variant of DonutChart in oneshot-ui 0.9.0, charts.tsx
/// (e264afeccfda37d0f828feabb68f981a0dc3839d, blob
/// 0529734599f0a0a705a8ade60d5029ec2de9086f). Each category has an equal angle;
/// radius is linear in value/max, exactly as in the source (not area-scaled).
/// The host owns reveal timing, keyboard inspection and precise pointer routing.
public enum UIPolarAreaChart {
    public struct Mark: Sendable {
        public let index: Int, start, end, radius: Double
    }
    public struct LegendRow: Sendable { public let index: Int, rect: Rect }
    public struct Layout: Sendable {
        public let center: UIChartVertex, radius: Double, marks: [Mark], legend: [LegendRow]
    }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }
    private static func number(_ value: Double) -> String {
        value.isFinite ? value.formatted(.number.precision(.fractionLength(0...1))) : "—"
    }
    private static func totals(_ data: [UIChartSlice]) -> (maximum: Double, scaled: Double, total: Double) {
        let maximum = data.map(\.value).max() ?? 0
        guard maximum > 0 else { return (1, 0, 0) }
        let sum = data.reduce(0.0) { $0 + $1.value / maximum }
        return (maximum, sum, maximum * sum)
    }
    private static func percent(_ value: Double, totals: (maximum: Double, scaled: Double, total: Double)) -> Int {
        totals.scaled > 0 ? Int((value / totals.maximum / totals.scaled * 100).rounded()) : 0
    }
    public static var example: [UIChartSlice] {
        [
            .init("Email", 42, color: .accent), .init("Chat", 30, color: .syntaxNumber),
            .init("Phone", 18, color: .syntaxString), .init("Social", 24, color: .muted),
            .init("Docs", 12, color: .line),
        ]
    }
    public static func layout(_ data: [UIChartSlice], in rect: Rect, selectedIndex: Int? = nil, reveal: Double = 1)
        -> Layout
    {
        guard rect.isFiniteAndNonEmpty else {
            return Layout(center: UIChartVertex(0, 0), radius: 0, marks: [], legend: [])
        }
        let height = max(0, rect.height - 46)
        let size = min(170, min(rect.width * 0.45, height))
        let center = UIChartVertex(rect.x + size / 2, rect.y + height / 2)
        let radius = max(0, size / 2 - 6)
        let chosen = selectedIndex.flatMap { data.indices.contains($0) ? $0 : nil }
        let total = totals(data)
        let progress = unit(reveal)
        let marks = data.enumerated().map { i, slice in
            let p = chosen == nil ? unit(progress * 1.3 - min(0.3, Double(i) * 0.06)) : progress
            return Mark(
                index: i, start: Double(i) / Double(data.count) * 2 * Double.pi - Double.pi / 2,
                end: Double(i + 1) / Double(data.count) * 2 * Double.pi - Double.pi / 2,
                radius: (slice.value / total.maximum * radius + (chosen == i ? 4 : 0)) * p)
        }
        let x = rect.x + size + 12
        let width = max(0, rect.x + rect.width - x)
        let top = rect.y + max(0, (height - Double(data.count) * 30) / 2)
        let legend = data.indices.map {
            LegendRow(index: $0, rect: Rect(x, top + Double($0) * 30, width, 30).clipped(to: rect))
        }
        return Layout(center: center, radius: radius, marks: marks, legend: legend)
    }
    /// Legend rows select their category. Within the circular plot, a point must
    /// lie inside its actual revealed wedge radius; empty outer sectors do not hit.
    public static func index(
        atX x: Double, y: Double, data: [UIChartSlice], in rect: Rect, selectedIndex: Int? = nil, reveal: Double = 1
    ) -> Int? {
        guard x.isFinite, y.isFinite, rect.contains(x, y), !data.isEmpty else { return nil }
        let geometry = layout(data, in: rect, selectedIndex: selectedIndex, reveal: reveal)
        if let row = geometry.legend.last(where: { $0.rect.height >= 30 && $0.rect.width > 0 && $0.rect.contains(x, y) }
        ) {
            return row.index
        }
        let dx = x - geometry.center.x
        let dy = y - geometry.center.y
        let distance = hypot(dx, dy)
        guard distance > 0.00000001 else { return nil }
        var angle = atan2(dy, dx) + Double.pi / 2
        if angle < 0 { angle += 2 * Double.pi }
        let i = min(data.count - 1, max(0, Int(floor(angle / (2 * Double.pi) * Double(data.count)))))
        guard geometry.marks.indices.contains(i), geometry.marks[i].radius > 0, distance <= geometry.marks[i].radius
        else { return nil }
        return i
    }
    public static func summary(_ data: [UIChartSlice], selectedIndex: Int? = nil) -> String {
        let total = totals(data)
        func describe(_ i: Int) -> String {
            data[i].label + ", " + number(data[i].value) + ", \(percent(data[i].value,totals:total)) percent"
        }
        if let i = selectedIndex, data.indices.contains(i) {
            return describe(i) + " of total " + number(total.total) + "."
        }
        guard !data.isEmpty else { return "Polar area chart. No data." }
        return "Polar area chart. Total " + number(total.total) + ". "
            + data.indices.map(describe).joined(separator: "; ") + "."
    }
    public static func draw<L: ControlDrawing>(
        _ data: [UIChartSlice], id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        reveal: Double = 1, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let chosen = selectedIndex.flatMap { data.indices.contains($0) ? $0 : nil }
        let geometry = layout(data, in: rect, selectedIndex: chosen, reveal: reveal)
        let total = totals(data)
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(data, selectedIndex: chosen),
                help:
                    "Arrow keys inspect categories. Home and End jump to the ends; Escape clears selection. Equal angles; radius follows value.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        let c = geometry.center
        if geometry.radius > 0 {
            for f in [0.25, 0.5, 0.75, 1.0] {
                let r = geometry.radius * f
                list.commands.append(.arc(Rect(c.x - r, c.y - r, r * 2, r * 2), 0, 2 * Double.pi, 1, .line))
            }
        }
        for mark in geometry.marks where mark.radius > 0 {
            let count = max(2, min(256, Int(ceil((mark.end - mark.start) * mark.radius / 3))))
            let color = data[mark.index].color.opacity(chosen == nil || chosen == mark.index ? 0.8 : 0.36)
            for step in 0..<count {
                let a = mark.start + (mark.end - mark.start) * Double(step) / Double(count)
                let b = mark.start + (mark.end - mark.start) * Double(step + 1) / Double(count)
                list.commands.append(
                    .triangle(
                        c.x, c.y, c.x + cos(a) * mark.radius, c.y + sin(a) * mark.radius, c.x + cos(b) * mark.radius,
                        c.y + sin(b) * mark.radius, color))
            }
            list.commands.append(
                .arc(
                    Rect(c.x - mark.radius, c.y - mark.radius, mark.radius * 2, mark.radius * 2), mark.start, mark.end,
                    2, .panel))
            for angle in [mark.start, mark.end] {
                list.commands.append(
                    .line(c.x, c.y, c.x + cos(angle) * mark.radius, c.y + sin(angle) * mark.radius, 2, .panel))
            }
        }
        for row in geometry.legend where row.rect.width > 0 && row.rect.height >= 30 {
            let slice = data[row.index]
            let r = row.rect
            let ink: Ink = chosen == nil || chosen == row.index ? .text : .muted
            list.commands.append(.rounded(Rect(r.x + 1, r.y + 10, 9, 9), 2, slice.color))
            list.text(slice.label, r.x + 16, r.y + 7, max(0, r.width - 91), size: 11, ink: ink)
            list.commands.append(
                .rightText(
                    Rect(max(r.x, r.x + r.width - 76), r.y + 7, min(76, r.width), 17),
                    number(slice.value) + " · \(percent(slice.value,totals:total))%", 10, .muted, false))
            if chosen == row.index { list.commands.append(.roundedStroke(r.inset(1), 4, 1, .accent)) }
            list.hits.append(
                ControlRegion(
                    r, .choose, id + ".\(row.index)",
                    accessibility: .init(label: summary(data, selectedIndex: row.index), hidden: true)))
        }
        if let chosen {
            let box = Rect(rect.x + 4, rect.y + max(0, rect.height - 41), max(0, rect.width - 8), 37)
            let slice = data[chosen]
            list.commands.append(.rounded(box, 5, .raised))
            list.commands.append(.roundedStroke(box.inset(0.5), 5, 1, .line))
            list.text(
                slice.label + " · " + number(slice.value) + " · \(percent(slice.value,totals:total))%", box.x + 8,
                box.y + 10, box.width - 16, size: 11, ink: slice.color)
        } else if data.isEmpty {
            list.commands.append(.centerText(rect.inset(8), UIStrings.Status.noData, 11, .muted, false))
        }
        list.commands.append(.unclip)
    }
}
