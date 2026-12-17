import Foundation

private enum ChartDetail {
    static func number(_ n: Double) -> String {
        n.isFinite ? n.formatted(.number.precision(.fractionLength(0...1))) : "—"
    }
    static func unit(_ n: Double) -> Double { n.isFinite ? min(1, max(0, n)) : 1 }
    static func group<List: ControlDrawing>(
        _ rect: Rect, id: String, label: String, focused: Bool, into list: inout List
    ) {
        let hit = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: label, help: "Use arrow keys, Home and End to inspect values; Escape clears the selection.",
                role: .group))
        list.hits.append(hit)
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 2, .accent)) }
    }
}
public struct UIPlotPoint: Sendable {
    public let id, label, group: String
    public let x, y: Double
    public let radius: Double?
    public init(_ id: String, _ label: String, x: Double, y: Double, radius: Double? = nil, group: String = "") {
        self.id = id
        self.label = label
        self.x = x
        self.y = y
        self.radius = radius
        self.group = group
    }
}
public struct UIPlotDomain: Sendable {
    public let lower, upper, step: Double
    public init(_ values: [Double], includeZero: Bool = false, range: ClosedRange<Double>? = nil) {
        let values = values.filter(\.isFinite)
        var lo = range?.lowerBound ?? values.min() ?? 0
        var hi = range?.upperBound ?? values.max() ?? 1
        if includeZero, range == nil {
            lo = min(0, lo)
            hi = max(0, hi)
        }
        if lo == hi {
            let pad = max(1, abs(lo) * 0.1)
            lo -= pad
            hi += pad
        }
        let rough = (hi - lo) / 4
        guard rough.isFinite, rough > 0 else {
            lower = 0
            upper = 1
            step = 0.25
            return
        }
        let magnitude = pow(10, floor(log10(rough)))
        let fraction = rough / magnitude
        let unit = fraction >= 7.5 ? 10.0 : (fraction >= 3.5 ? 5 : (fraction >= 1.5 ? 2 : 1))
        let s = unit * magnitude
        guard s.isFinite, s > 0 else {
            lower = 0
            upper = 1
            step = 0.25
            return
        }
        step = s
        lower = floor(lo / s) * s
        upper = ceil(hi / s) * s
    }
    public var ticks: [Double] {
        (0...min(10, max(1, Int(((upper - lower) / step).rounded())))).map { lower + Double($0) * step }
    }
    public func fraction(_ value: Double) -> Double {
        (value - lower) / max(Double.leastNormalMagnitude, upper - lower)
    }
}
public enum UIBubbleChart {
    public struct Mark: Sendable {
        public let point: UIPlotPoint
        public let x, y, radius: Double
        public let color: Ink
    }
    private static let left = 36.0, top = 16.0, right = 12.0, bottom = 50.0
    private static func plotArea(in rect: Rect) -> Rect {
        Rect(rect.x + left, rect.y + top, max(0, rect.width - left - right), max(0, rect.height - top - bottom))
    }
    public static func points(_ all: [UIPlotPoint], maximum: Int? = nil) -> [UIPlotPoint] {
        let valid = all.filter { $0.x.isFinite && $0.y.isFinite && ($0.radius?.isFinite ?? true) }
        let sampled: [UIPlotPoint]
        if let maximum, maximum >= 2, maximum < valid.count {
            sampled = (0..<maximum).map {
                valid[Int((Double($0) * Double(valid.count - 1) / Double(maximum - 1)).rounded())]
            }
        } else {
            sampled = valid
        }
        return sampled
    }
    public static func order(_ data: [UIPlotPoint]) -> [Int] {
        data.indices.sorted { a, b in
            data[a].x == data[b].x ? (data[a].y == data[b].y ? a < b : data[a].y < data[b].y) : data[a].x < data[b].x
        }
    }
    public static func marks(
        _ data: [UIPlotPoint], in rect: Rect, xDomain: ClosedRange<Double>? = nil, yDomain: ClosedRange<Double>? = nil
    ) -> [Mark] {
        let x = UIPlotDomain(data.map(\.x), range: xDomain)
        let y = UIPlotDomain(data.map(\.y), includeZero: true, range: yDomain)
        var groups: [String] = []
        for p in data where !groups.contains(p.group) { groups.append(p.group) }
        let colors: [Ink] = [.accent, .syntaxNumber, .syntaxString, .success, .warning]
        let plot = plotArea(in: rect)
        return data.map { point in
            Mark(
                point: point, x: plot.x + x.fraction(point.x) * plot.width,
                y: plot.y + (1 - y.fraction(point.y)) * plot.height, radius: max(0, point.radius ?? 4),
                color: colors[(groups.firstIndex(of: point.group) ?? 0) % colors.count])
        }
    }
    public static func nearest(x: Double, y: Double, marks: [Mark], slop: Double = 6) -> Int? {
        var best: Int?
        var distance = Double.infinity
        for (i, mark) in marks.enumerated() {
            let d = hypot(mark.x - x, mark.y - y) - mark.radius
            if d < slop, d < distance {
                best = i
                distance = d
            }
        }
        return best
    }
    public static func describe(_ point: UIPlotPoint, xLabel: String = "x", yLabel: String = "y") -> String {
        point.label + ": " + xLabel + " " + ChartDetail.number(point.x) + ", " + yLabel + " "
            + ChartDetail.number(point.y) + (point.radius.map { ", size " + ChartDetail.number($0) } ?? "")
            + (point.group.isEmpty ? "" : ", " + point.group)
    }
    public static func draw<List: ControlDrawing>(
        _ input: [UIPlotPoint], id: String, in rect: Rect, selected: Int? = nil, focused: Bool = false,
        reveal: Double = 1, emphasis: [Double] = [], xLabel: String = "x", yLabel: String = "y", maximum: Int? = nil,
        xDomain: ClosedRange<Double>? = nil, yDomain: ClosedRange<Double>? = nil, into list: inout List
    ) {
        let data = points(input, maximum: maximum)
        let marks = marks(data, in: rect, xDomain: xDomain, yDomain: yDomain)
        let x = UIPlotDomain(data.map(\.x), range: xDomain)
        let y = UIPlotDomain(data.map(\.y), includeZero: true, range: yDomain)
        let chosen = selected.flatMap { data.indices.contains($0) ? $0 : nil }
        ChartDetail.group(
            rect, id: id,
            label: chosen.map { describe(data[$0], xLabel: xLabel, yLabel: yLabel) }
                ?? "Bubble chart, \(data.count) points. " + data.map(\.label).joined(separator: ", "), focused: focused,
            into: &list)
        let plot = plotArea(in: rect)
        let axis = rect.y + rect.height - bottom
        let labelWidth = rect.width - left - right
        for tick in y.ticks {
            let py = plot.y + (1 - y.fraction(tick)) * plot.height
            list.commands.append(.line(plot.x, py, rect.x + rect.width - right, py, 0.5, .line))
            list.commands.append(.rightText(Rect(rect.x, py - 7, 28, 14), ChartDetail.number(tick), 9, .muted, false))
        }
        for tick in x.ticks {
            let px = plot.x + x.fraction(tick) * plot.width
            list.commands.append(
                .centerText(Rect(px - 16, axis + 4, 32, 14), ChartDetail.number(tick), 9, .muted, false))
        }
        list.text(yLabel, plot.x, rect.y, labelWidth, size: 9, ink: .muted)
        list.commands.append(.rightText(Rect(plot.x, axis + 18, labelWidth, 14), xLabel, 9, .muted, false))
        for (i, mark) in marks.enumerated() {
            let p = ChartDetail.unit(reveal * 1.5 - Double(i) * 0.012)
            let r = mark.radius * p * (1 + 0.35 * (emphasis.indices.contains(i) ? emphasis[i] : (chosen == i ? 1 : 0)))
            let box = Rect(mark.x - r, mark.y - r, 2 * r, 2 * r)
            list.commands.append(.ellipse(box, mark.color.opacity(mark.point.radius == nil ? 0.7 : 0.35)))
            if r > 0 { list.commands.append(.arc(box, 0, 2 * Double.pi, 1.5, chosen == i ? .text : mark.color)) }
            list.hits.append(
                ControlRegion(
                    Rect(mark.x - mark.radius - 6, mark.y - mark.radius - 6, 2 * mark.radius + 12, 2 * mark.radius + 12)
                        .clipped(to: rect), .choose, id + ".\(i)", accessibility: .init(hidden: true)))
        }
        var groups: [String] = []
        for mark in marks where !groups.contains(mark.point.group) {
            groups.append(mark.point.group)
            if !mark.point.group.isEmpty {
                let gx = rect.x + Double(groups.count - 1) * rect.width / Double(max(1, Set(data.map(\.group)).count))
                list.commands.append(.ellipse(Rect(gx, rect.y + rect.height - 10, 6, 6), mark.color))
                list.text(
                    mark.point.group, gx + 10, rect.y + rect.height - 14,
                    rect.width / Double(max(1, Set(data.map(\.group)).count)) - 12, size: 10, ink: .muted)
            }
        }
        if let chosen {
            let mark = marks[chosen]
            let box = UIFloatingLayout(
                anchor: Rect(mark.x, mark.y, 1, 1), width: min(196, rect.width), height: 52, viewport: rect, side: .top
            ).rect
            list.commands.append(.rounded(box, 7, .raised))
            list.commands.append(.roundedStroke(box.inset(0.5), 7, 1, .line))
            list.text(mark.point.label, box.x + 8, box.y + 6, box.width - 16, size: 11)
            list.text(
                "\(xLabel) \(ChartDetail.number(mark.point.x)) · \(yLabel) \(ChartDetail.number(mark.point.y))",
                box.x + 8, box.y + 23, box.width - 16, size: 10, ink: .muted)
            if let radius = mark.point.radius {
                list.text(
                    "Size \(ChartDetail.number(radius))", box.x + 8, box.y + 37, box.width - 16, size: 9, ink: .muted)
            }
        }
    }
}
public struct UIBarListItem: Sendable {
    public let id, label: String
    public let value: Double
    public init(_ id: String, _ label: String, _ value: Double) {
        self.id = id
        self.label = label
        self.value = value.isFinite ? value : 0
    }
}
public enum UIBarList {
    public static func fractions(_ items: [UIBarListItem]) -> [Double] {
        let maximum = items.map(\.value).max() ?? 0
        return items.map { maximum > 0 ? max(0, $0.value / maximum) : 0 }
    }
    public static func draw<List: ControlDrawing>(
        _ items: [UIBarListItem], id: String, in rect: Rect, selected: Int? = nil, focused: Bool = false,
        reveal: Double = 1, widths: [Double]? = nil, rightToLeft: Bool = false, into list: inout List
    ) {
        ChartDetail.group(
            rect, id: id,
            label: (selected.flatMap {
                items.indices.contains($0) ? items[$0].label + ": " + ChartDetail.number(items[$0].value) + ". " : nil
            } ?? "Ranked values. ")
                + items.enumerated().map {
                    "\($0.offset+1). \($0.element.label), \(ChartDetail.number($0.element.value))"
                }.joined(separator: ". "), focused: focused, into: &list)
        let fractions = widths ?? fractions(items)
        for (i, item) in items.enumerated() {
            let row = Rect(rect.x, rect.y + Double(i) * 36, rect.width, 32)
            guard rect.contains(row) else { continue }
            if selected == i { list.commands.append(.rounded(row, 7, .raised)) }
            let width =
                rect.width * ChartDetail.unit(fractions.indices.contains(i) ? fractions[i] : 0)
                * ChartDetail.unit(reveal * 1.2 - Double(i) * 0.04)
            list.commands.append(
                .rounded(
                    Rect(rightToLeft ? row.x + row.width - width : row.x, row.y, width, row.height), 7,
                    .accent.opacity(0.16)))
            let value = ChartDetail.number(item.value)
            let label = Rect(row.x + 10, row.y + 7, max(0, row.width - 90), 20)
            let number = Rect(row.x + row.width - 72, row.y + 7, 62, 20)
            if rightToLeft {
                list.commands.append(
                    .rightText(Rect(row.x + 80, row.y + 7, max(0, row.width - 90), 20), item.label, 13, .text, false))
                list.text(value, row.x + 10, row.y + 7, 62, size: 12, ink: .muted)
            } else {
                list.text(item.label, label.x, label.y, label.width, size: 13)
                list.commands.append(.rightText(number, value, 12, .muted, false))
            }
            if focused, selected == i { list.commands.append(.roundedStroke(row.inset(1), 6, 1.5, .accent)) }
            list.hits.append(ControlRegion(row, .choose, id + ".\(i)", accessibility: .init(hidden: true)))
        }
    }
}
public struct UICalendarHeatmap: Sendable {
    public struct Day: Sendable {
        public let date: Date
        public let key, label: String
        public let count: Int
        public let row, column: Int
    }
    public let days: [Day]
    public let weeks: Int
    public let weekdayLabels: [String]
    public let monthLabels: [String]
    public init(values: [String: Int], weeks: Int = 26, end: Date, calendar supplied: Calendar = .current) {
        self.weeks = min(520, max(1, weeks))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = supplied.timeZone
        calendar.locale = supplied.locale
        calendar.firstWeekday = supplied.firstWeekday
        let end = calendar.startOfDay(for: end)
        let weekday = calendar.component(.weekday, from: end)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -offset - (self.weeks - 1) * 7, to: end)!
        let format = DateFormatter()
        format.locale = calendar.locale ?? .current
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.setLocalizedDateFormatFromTemplate("EEE MMM d yyyy")
        let weekdays = format.shortWeekdaySymbols!
        weekdayLabels = (0..<7).map { $0 % 2 == 0 && $0 < 5 ? weekdays[(calendar.firstWeekday - 1 + $0) % 7] : "" }
        var result: [Day] = []
        var months: [String] = []
        var lastMonth: Int?
        for column in 0..<self.weeks {
            let date = calendar.date(byAdding: .day, value: column * 7, to: start)!
            let month = calendar.component(.month, from: date)
            months.append(lastMonth == month ? "" : format.shortMonthSymbols[month - 1])
            lastMonth = month
            for row in 0..<7 {
                let date = calendar.date(byAdding: .day, value: column * 7 + row, to: start)!
                let c = calendar.dateComponents([.year, .month, .day], from: date)
                let key = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
                result.append(
                    Day(
                        date: date, key: key, label: format.string(from: date), count: max(0, values[key] ?? 0),
                        row: row, column: column))
            }
        }
        days = result.sorted { $0.row == ($1.row) ? $0.column < $1.column : $0.row < $1.row }
        monthLabels = months
    }
    private static let gutter = 34.0, header = 18.0, gap = 4.0
    public static func level(_ value: Int, maximum: Int) -> Int {
        guard value > 0, maximum > 0 else { return 0 }
        let t = Double(value) / Double(maximum)
        return t <= 0.4 ? 1 : (t <= 0.7 ? 2 : 3)
    }
    public func cellSize(width: Double) -> Double {
        max(8, min(14, floor((width - Self.gutter) / Double(weeks)) - Self.gap))
    }
    public func maximumScroll(width: Double) -> Double {
        max(0, Double(weeks) * (cellSize(width: width) + Self.gap) - Self.gap - max(0, width - Self.gutter))
    }
    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, selected: Int? = nil, focused: Bool = false, reveal: Double = 1,
        scroll: Double? = nil, into list: inout List
    ) {
        let cell = cellSize(width: rect.width)
        let stride = cell + Self.gap
        let available = max(0, rect.width - Self.gutter)
        let maximumScroll = maximumScroll(width: rect.width)
        var offset = min(maximumScroll, max(0, scroll ?? maximumScroll))
        if let selected, days.indices.contains(selected) {
            let x = Double(days[selected].column) * stride
            offset = min(maximumScroll, max(0, min(offset, x), x + cell - available))
        }
        let maxCount = days.map(\.count).max() ?? 0
        let chosen = selected.flatMap { days.indices.contains($0) ? days[$0] : nil }
        ChartDetail.group(
            rect, id: id,
            label: chosen.map { $0.label + ", \($0.count) contributions" }
                ?? "Contribution history, \(weeks) weeks. Use arrows to explore dates.", focused: focused, into: &list)
        for row in 0..<7 {
            list.text(weekdayLabels[row], rect.x, rect.y + Self.header + Double(row) * stride, 30, size: 9, ink: .muted)
        }
        let grid = Rect(rect.x + Self.gutter, rect.y, available, Self.header + 7 * stride)
        list.commands.append(.clip(grid))
        var lastLabel = -100
        for column in 0..<weeks {
            let x = grid.x + Double(column) * stride - offset
            if !monthLabels[column].isEmpty, x >= grid.x, x < grid.x + grid.width,
                column - lastLabel >= Int(ceil(30 / stride))
            {
                list.text(monthLabels[column], x, rect.y, 40, size: 9, ink: .muted)
                lastLabel = column
            }
        }
        let shades = [0.0, 0.35, 0.6, 1.0]
        for (i, day) in days.enumerated() {
            let x = grid.x + Double(day.column) * stride - offset
            let box = Rect(x, rect.y + Self.header + Double(day.row) * stride, cell, cell)
            let level = Self.level(day.count, maximum: maxCount)
            let p = ChartDetail.unit(reveal * 1.5 - Double(day.column) * 0.012 - Double(day.row) * 0.02)
            guard box.x + box.width > grid.x, box.x < grid.x + grid.width else { continue }
            list.commands.append(.rounded(box, 2, .raised))
            if level > 0 { list.commands.append(.rounded(box, 2, .syntaxNumber.opacity(shades[level] * p))) }
            if selected == i { list.commands.append(.roundedStroke(box.inset(-1), 3, 1.5, .text)) }
            let target = box.clipped(to: grid)
            list.hits.append(ControlRegion(target, .choose, id + ".\(i)", accessibility: .init(hidden: true)))
        }
        list.commands.append(.unclip)
        let footer = rect.y + Self.header + 7 * stride + 4
        list.text(
            chosen.map { "\($0.key) · \($0.count) contributions" } ?? "Explore contribution history.", rect.x, footer,
            rect.width, size: 10, ink: .muted)
        let legendY = footer + 17
        let start = rect.x + rect.width - 108
        list.text("Less", start, legendY, 28, size: 9, ink: .muted)
        for i in 0..<4 {
            let box = Rect(start + 30 + Double(i) * 12, legendY + 2, 9, 9)
            list.commands.append(.rounded(box, 2, .raised))
            if i > 0 { list.commands.append(.rounded(box, 2, .syntaxNumber.opacity(shades[i]))) }
        }
        list.text("More", start + 82, legendY, 26, size: 9, ink: .muted)
    }
}
