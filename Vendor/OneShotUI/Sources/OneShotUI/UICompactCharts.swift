import Foundation

public enum UIChartKey: Sendable { case previous, next, up, down, home, end, first, last }
public enum UIChartNavigation {
    public static func index(_ current: Int?, count: Int, columns: Int? = nil, key: UIChartKey, start: Int = 0) -> Int?
    {
        guard count > 0 else { return nil }
        let valid = current.flatMap { $0 >= 0 && $0 < count ? $0 : nil }
        let i = valid ?? min(count - 1, max(0, start))
        let cols = max(1, columns ?? count)
        switch key {
        case .previous: return valid == nil ? i : (columns != nil && i % cols == 0 ? i : max(0, i - 1))
        case .next: return valid == nil ? i : (columns != nil && i % cols == cols - 1 ? i : min(count - 1, i + 1))
        case .up:
            let next = i - (columns == nil ? 1 : cols)
            return valid == nil || next < 0 ? i : next
        case .down:
            let next = i + (columns == nil ? 1 : cols)
            return valid == nil || next >= count ? i : next
        case .home: return columns == nil ? 0 : (valid == nil ? 0 : (i / cols) * cols)
        case .end: return columns == nil ? count - 1 : min(count - 1, (valid == nil ? 1 : i / cols + 1) * cols - 1)
        case .first: return 0
        case .last: return count - 1
        }
    }
}
private enum CompactChart {
    static func progress(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    static func number(_ value: Double) -> String {
        value.isFinite ? value.formatted(.number.precision(.fractionLength(0...1))) : "—"
    }
    static func arc<List: ControlDrawing>(
        cx: Double, cy: Double, r: Double, start: Double, end: Double, width: Double, ink: Ink, round: Bool = false,
        into list: inout List
    ) {
        guard r > 0, end > start, width > 0 else { return }
        list.commands.append(.arc(Rect(cx - r, cy - r, 2 * r, 2 * r), start, end, width, ink))
        if round {
            for a in [start, end] {
                list.commands.append(
                    .ellipse(Rect(cx + r * cos(a) - width / 2, cy + r * sin(a) - width / 2, width, width), ink))
            }
        }
    }
    static func focus<List: ControlDrawing>(_ rect: Rect, selected: Bool, into list: inout List) {
        if selected { list.commands.append(.roundedStroke(rect.inset(1), 4, 1.5, .accent)) }
    }
}
public struct UIChartSlice: Sendable {
    public let label: String
    public let value: Double
    public let color: Ink
    public init(_ label: String, _ value: Double, color: Ink) {
        self.label = label
        self.value = value.isFinite ? max(0, value) : 0
        self.color = color
    }
}
public enum UIDonutChart {
    public static func plot(in rect: Rect) -> Rect {
        Rect(rect.x, rect.y, min(132, rect.width * 0.44), min(132, rect.width * 0.44))
    }
    public static func index(atX x: Double, y: Double, data: [UIChartSlice], in rect: Rect, thickness: Double = 20)
        -> Int?
    {
        let box = plot(in: rect)
        let cx = box.x + box.width / 2
        let cy = box.y + box.height / 2
        let r = (box.width - thickness) / 2 - 2
        let d = hypot(x - cx, y - cy)
        let total = data.reduce(0) { $0 + $1.value }
        guard total > 0, d >= r - thickness / 2 - 3, d <= r + thickness / 2 + 3 else { return nil }
        var angle = atan2(y - cy, x - cx) + Double.pi / 2
        if angle < 0 { angle += 2 * Double.pi }
        var sum = 0.0
        for (i, item) in data.enumerated() {
            sum += item.value / total * 2 * Double.pi
            if angle < sum { return i }
        }
        return nil
    }
    public static func draw<List: ControlDrawing>(
        _ data: [UIChartSlice], id: String, in rect: Rect, selected: Int? = nil, focused: Bool = false,
        reveal: Double = 1, into list: inout List
    ) {
        let box = plot(in: rect)
        let cx = box.x + box.width / 2
        let cy = box.y + box.height / 2
        let r = (box.width - 20) / 2 - 2
        let total = data.reduce(0) { $0 + $1.value }
        let p = CompactChart.progress(reveal)
        CompactChart.arc(
            cx: cx, cy: cy, r: r, start: -Double.pi / 2, end: 1.5 * Double.pi, width: 20, ink: .raised, into: &list)
        var angle = -Double.pi / 2
        for (i, item) in data.enumerated() {
            let span = total > 0 ? item.value / total * 2 * Double.pi : 0
            let end = angle + span
            let visibleEnd = min(end, -Double.pi / 2 + 2 * Double.pi * p)
            let on = selected == i
            if visibleEnd > angle {
                CompactChart.arc(
                    cx: cx, cy: cy, r: r, start: angle + 0.02, end: max(angle + 0.02, visibleEnd - 0.02),
                    width: on ? 26 : 20, ink: item.color.opacity(selected == nil || on ? 1 : 0.4), into: &list)
            }
            // Pointer targets follow the annulus; legend rows supply the accessible controls.
            if span > 0 {
                for step in 0..<max(1, Int(span * r / 6)) {
                    let a = angle + span * (Double(step) + 0.5) / Double(max(1, Int(span * r / 6)))
                    list.hits.append(
                        ControlRegion(
                            Rect(cx + r * cos(a) - 7, cy + r * sin(a) - 7, 14, 14), .choose, id + ".\(i)",
                            accessibility: .init(hidden: true)))
                }
            }
            let row = Rect(box.x + box.width + 12, rect.y + Double(i) * 32, max(0, rect.width - box.width - 12), 30)
            list.commands.append(.rounded(Rect(row.x, row.y + 9, 9, 9), 2, item.color))
            list.text(
                item.label, row.x + 16, row.y + 4, max(0, row.width - 72), size: 12,
                ink: selected == nil || on ? .text : .muted)
            let pct = total > 0 ? item.value / total * 100 : 0
            list.commands.append(
                .rightText(
                    Rect(row.x + row.width - 64, row.y + 5, 60, 20),
                    "\(CompactChart.number(item.value)) · \(Int(pct.rounded()))%", 10, .muted, false))
            CompactChart.focus(row, selected: focused && on, into: &list)
            list.hits.append(
                ControlRegion(
                    row, .choose, id + ".\(i)",
                    accessibility: .init(
                        label: "\(item.label), \(CompactChart.number(item.value)), \(Int(pct.rounded())) percent",
                        role: .button, checked: on)))
            angle = end
        }
        let item = selected.flatMap { data.indices.contains($0) ? data[$0] : nil }
        list.commands.append(
            .centerText(Rect(box.x + 16, cy - 21, box.width - 32, 18), item?.label ?? "Total", 11, .muted, false))
        list.commands.append(
            .centerText(
                Rect(box.x + 16, cy - 2, box.width - 32, 27), CompactChart.number((item?.value ?? total) * p), 21,
                .text, false))
    }
}
public enum UIGauge {
    public static func fraction(_ value: Double, min lower: Double = 0, max upper: Double = 100) -> Double {
        guard value.isFinite, lower.isFinite, upper.isFinite, upper > lower else { return 0 }
        return Swift.min(1, Swift.max(0, (value - lower) / (upper - lower)))
    }
    public static func draw<List: ControlDrawing>(
        _ value: Double, min lower: Double = 0, max upper: Double = 100, label: String, id: String, in rect: Rect,
        shown: Double? = nil, reveal: Double = 1, into list: inout List
    ) {
        let w = min(220, rect.width)
        let r = (w - 28) / 2
        let cx = rect.x + rect.width / 2
        let cy = rect.y + r + 12
        let t = fraction(shown ?? value, min: lower, max: upper) * CompactChart.progress(reveal)
        let tone: Ink = t <= 0.6 ? .success : (t <= 0.85 ? .warning : .danger)
        CompactChart.arc(
            cx: cx, cy: cy, r: r, start: Double.pi, end: 2 * Double.pi, width: 14, ink: .raised, round: true,
            into: &list)
        CompactChart.arc(
            cx: cx, cy: cy, r: r, start: Double.pi, end: Double.pi + Double.pi * t, width: 14, ink: tone, round: true,
            into: &list)
        list.commands.append(
            .centerText(
                Rect(cx - 70, cy - 42, 140, 32), CompactChart.number((shown ?? value) * CompactChart.progress(reveal)),
                28, .text, false))
        list.commands.append(.centerText(Rect(cx - w / 2, cy - 7, w, 22), label, 12, .muted, false))
        list.hits.append(
            ControlRegion(
                Rect(cx - w / 2, rect.y, w, r + 36), .choose, id,
                accessibility: .init(label: label + ": " + CompactChart.number(value), role: .staticText)))
    }
}
public enum UISparkline {
    /// Shape-preserving cubic interpolation: local extrema remain within the input range.
    public static func samples(_ data: [Double], perSegment: Int = 10) -> [Double] {
        guard data.count >= 2, data.allSatisfy(\.isFinite) else { return [] }
        let slopes = zip(data.dropFirst(), data).map(-)
        let n = data.count
        var tangents = Array(repeating: 0.0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                let a = slopes[i - 1]
                let b = slopes[i]
                tangents[i] = a * b <= 0 ? 0 : 2 * a * b / (a + b)
            }
        }
        var result: [Double] = []
        let steps = max(1, min(64, perSegment))
        for i in 0..<(n - 1) {
            for j in 0..<steps {
                let t = Double(j) / Double(steps)
                let t2 = t * t
                let t3 = t2 * t
                let value =
                    (2 * t3 - 3 * t2 + 1) * data[i] + (t3 - 2 * t2 + t) * tangents[i] + (-2 * t3 + 3 * t2) * data[i + 1]
                    + (t3 - t2) * tangents[i + 1]
                result.append(min(max(data[i], data[i + 1]), max(min(data[i], data[i + 1]), value)))
            }
        }
        result.append(data[n - 1])
        return result
    }
    public static func area<List: ControlDrawing>(
        _ data: [Double], in plot: Rect, reveal: Double = 1, color: Ink = .success, into list: inout List
    ) {
        guard plot.width > 0, plot.height > 0 else { return }
        let p = CompactChart.progress(reveal)
        let low = data.filter(\.isFinite).min() ?? 0
        let high = data.filter(\.isFinite).max() ?? 0
        func y(_ value: Double) -> Double {
            plot.y + plot.height - 4 - (value - low) / (high - low == 0 ? 1 : high - low) * max(0, plot.height - 8) * p
        }
        let points = samples(data)
        if points.count > 1 {
            for i in 0..<(points.count - 1) {
                let x = plot.x + Double(i) / Double(points.count - 1) * plot.width
                let next = plot.x + Double(i + 1) / Double(points.count - 1) * plot.width
                list.commands.append(
                    .fill(
                        Rect(x, y(points[i]), next - x, max(0, plot.y + plot.height - y(points[i]))),
                        color.opacity(0.15)))
                list.commands.append(.line(x, y(points[i]), next, y(points[i + 1]), 1.6, color))
            }
            list.commands.append(.ellipse(Rect(plot.x + plot.width - 2.6, y(data.last!) - 2.6, 5.2, 5.2), color))
        }
    }
    public static func draw<List: ControlDrawing>(
        _ data: [Double], label: String, value: Double, id: String, in rect: Rect, selected: Int? = nil,
        focused: Bool = false, reveal: Double = 1, color: Ink = .success, into list: inout List
    ) {
        let p = CompactChart.progress(reveal)
        let plot = Rect(rect.x, rect.y + 58, rect.width, max(0, rect.height - 90))
        let valid = data.allSatisfy(\.isFinite)
        let low = data.filter(\.isFinite).min() ?? 0
        let high = data.filter(\.isFinite).max() ?? 0
        list.text(label, rect.x, rect.y, rect.width, size: 12, ink: .muted)
        list.text(CompactChart.number(value * p), rect.x, rect.y + 20, rect.width, size: 27)
        func y(_ value: Double) -> Double {
            plot.y + plot.height - 4 - (value - low) / (high - low == 0 ? 1 : high - low) * max(0, plot.height - 8) * p
        }
        area(data, in: plot, reveal: p, color: color, into: &list)
        if valid, !data.isEmpty {
            for (i, value) in data.enumerated() {
                let x = plot.x + Double(i) / Double(max(1, data.count - 1)) * plot.width
                let half = plot.width / Double(max(1, data.count - 1)) / 2
                let hit = Rect(
                    max(plot.x, x - half), plot.y, min(plot.x + plot.width, x + half) - max(plot.x, x - half),
                    plot.height)
                list.hits.append(
                    ControlRegion(
                        hit, .choose, id + ".\(i)",
                        accessibility: .init(
                            label: "\(label), point \(i+1) of \(data.count), \(CompactChart.number(value))",
                            checked: selected == i)))
                if selected == i {
                    list.commands.append(.line(x, plot.y, x, plot.y + plot.height, 1, .line))
                    list.commands.append(.ellipse(Rect(x - 4, y(value) - 4, 8, 8), color))
                    list.text(
                        "Point \(i+1) · \(CompactChart.number(value))", rect.x, rect.y + rect.height - 23, rect.width,
                        size: 11, ink: .muted)
                    CompactChart.focus(hit, selected: focused, into: &list)
                }
            }
        } else {
            list.text("No trend data", rect.x, plot.y, rect.width, size: 12, ink: .muted)
        }
    }
}
public enum UIHeatmap {
    public static func draw<List: ControlDrawing>(
        rows: [String], columns: [String], values: [[Double]], id: String, in rect: Rect, selected: Int? = nil,
        focused: Bool = false, reveal: Double = 1, into list: inout List
    ) {
        guard !rows.isEmpty, !columns.isEmpty else {
            list.text("No heatmap data", rect.x, rect.y, rect.width, ink: .muted)
            return
        }
        let cell = min(18, max(4, (rect.width - 48) / Double(columns.count) - 3))
        let top = rect.y + 20
        let p = CompactChart.progress(reveal)
        let maximum = values.flatMap { $0 }.filter(\.isFinite).max() ?? 0
        for (c, label) in columns.enumerated() {
            if c % max(1, Int(ceil(30 / (cell + 3)))) == 0 {
                list.text(label, rect.x + 48 + Double(c) * (cell + 3), rect.y, 32, size: 10, ink: .muted)
            }
        }
        for (r, label) in rows.enumerated() {
            list.text(label, rect.x, top + Double(r) * (cell + 3) + 2, 44, size: 10, ink: .muted)
            for c in columns.indices {
                let value = values.indices.contains(r) && values[r].indices.contains(c) ? values[r][c] : 0
                let v = value.isFinite ? value : 0
                let t = maximum > 0 ? min(1, max(0, v / maximum)) : 0
                let index = r * columns.count + c
                let on = selected == index
                let box = Rect(rect.x + 48 + Double(c) * (cell + 3), top + Double(r) * (cell + 3), cell, cell)
                let cellP = CompactChart.progress(p * 1.5 - Double(c) * 0.012 - Double(r) * 0.02)
                let s = (0.6 + 0.4 * cellP) * (on ? 1.2 : 1)
                list.commands.append(.rounded(box, 3, .raised))
                if t > 0 {
                    list.commands.append(
                        .rounded(
                            Rect(box.x + cell * (1 - s) / 2, box.y + cell * (1 - s) / 2, cell * s, cell * s), 3,
                            .accent.opacity((0.15 + t * 0.85) * cellP)))
                }
                if on { list.commands.append(.roundedStroke(box.inset(-1.5), 4, 1.5, .text)) }
                CompactChart.focus(box, selected: on && focused, into: &list)
                list.hits.append(
                    ControlRegion(
                        box, .choose, id + ".\(index)",
                        accessibility: .init(label: "\(label), \(columns[c]), \(CompactChart.number(v))", checked: on)))
            }
        }
        let footerY = top + Double(rows.count) * (cell + 3) + 8
        if let selected, selected >= 0, selected < rows.count * columns.count {
            let r = selected / columns.count
            let c = selected % columns.count
            let v = values.indices.contains(r) && values[r].indices.contains(c) ? values[r][c] : 0
            list.text(
                "\(rows[r]) · \(columns[c]) · \(CompactChart.number(v))", rect.x, footerY, rect.width, size: 11,
                ink: .muted)
        } else {
            list.text("Explore with the pointer or arrow keys.", rect.x, footerY, rect.width, size: 11, ink: .muted)
        }
    }
}
