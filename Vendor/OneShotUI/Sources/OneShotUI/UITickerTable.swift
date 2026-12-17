import Foundation

public struct UITickerRow: Sendable {
    public let symbol, name: String, prices: [Double]
    public init(_ symbol: String, name: String, prices: [Double]) {
        self.symbol = symbol
        self.name = name
        self.prices = prices.filter(\.isFinite)
    }
    public init(symbol: String, name: String, prices: [Double]) { self.init(symbol, name: name, prices: prices) }
}

/// Source TickerTable, oneshot-ui 0.9.0 charts.tsx:1920–1943,
/// e264afeccfda37d0f828feabb68f981a0dc3839d. The host feeds exact live data
/// and presentation progress; this reusable table never starts a timer.
public enum UITickerTable {
    public struct Snapshot: Sendable {
        public let rows: [UITickerRow], sparks: [UISparkChart.Snapshot]
    }
    public struct Columns: Sendable { public let symbol, name, spark, price, change: Rect }
    public static func snapshot(_ rows: [UITickerRow]) -> Snapshot {
        Snapshot(rows: rows, sparks: rows.map { UISparkChart.snapshot($0.prices) })
    }
    public static func interpolated(from: Snapshot, to: Snapshot, progress: Double) -> Snapshot {
        let charts = to.rows.enumerated().map { i, row in
            let old = from.rows.firstIndex { $0.symbol == row.symbol }.map { from.sparks[$0] } ?? to.sparks[i].collapsed
            return UISparkChart.interpolated(from: old, to: to.sparks[i], progress: progress)
        }
        return Snapshot(rows: to.rows, sparks: charts)
    }
    public static func rowRect(_ index: Int, count: Int, in rect: Rect) -> Rect {
        guard count > 0, (0..<count).contains(index) else { return Rect(rect.x, rect.y, 0, 0) }
        let height = max(0, rect.height) / Double(count)
        return Rect(rect.x, rect.y + Double(index) * height, max(0, rect.width), height)
    }
    public static func columns(in row: Rect) -> Columns {
        let wide = row.width >= 400
        let gap = wide ? 8.0 : 6
        let symbol = min(44, max(0, row.width * 0.16))
        let price = min(62, max(0, row.width * 0.22))
        let change = min(66, max(0, row.width * 0.23))
        let chart =
            wide
            ? min(110, max(0, row.width - symbol - price - change - gap * 4))
            : max(0, row.width - symbol - price - change - gap * 3)
        let name = wide ? max(0, row.width - symbol - price - change - chart - gap * 4) : 0
        let height = min(28, max(0, row.height))
        let top = row.y + (row.height - height) / 2
        let a = Rect(row.x, row.y, symbol, row.height)
        let b = Rect(a.x + a.width + (wide ? gap : 0), row.y, name, row.height)
        let c = Rect(wide ? b.x + b.width + gap : a.x + a.width + gap, top, chart, height)
        let d = Rect(c.x + c.width + gap, row.y, price, row.height)
        let e = Rect(d.x + d.width + gap, row.y, change, row.height)
        return Columns(symbol: a, name: b, spark: c, price: d, change: e)
    }
    public static func change(_ prices: [Double]) -> Double {
        guard let first = prices.first, let last = prices.last, first != 0 else { return 0 }
        let result = (last / first - 1) * 100
        return result.isFinite ? result : 0
    }
    private static func price(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) }
    private static func delta(_ value: Double) -> String {
        (value > 0 ? "+" : "") + value.formatted(.number.precision(.fractionLength(2))) + "%"
    }
    public static func summary(_ snapshot: Snapshot, selectedIndex: Int? = nil) -> String {
        func describe(_ i: Int) -> String {
            let row = snapshot.rows[i]
            return row.symbol + ", " + row.name + ", price " + price(row.prices.last ?? 0) + ", change "
                + delta(change(row.prices)) + " since first observation."
        }
        if let i = selectedIndex, snapshot.rows.indices.contains(i) { return describe(i) }
        return "Ticker table. \(snapshot.rows.count) rows. "
            + snapshot.rows.indices.map(describe).joined(separator: " ")
    }
    public static func draw<L: ControlDrawing>(
        _ snapshot: Snapshot, id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        reveal: Double = 1, accessible: Bool = true, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(snapshot, selectedIndex: selectedIndex),
                help: "Arrow keys inspect ticker rows; Home and End jump to the ends. Escape clears selection.",
                role: .group, hidden: !accessible))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 5, 1.5, .accent)) }
        for (i, row) in snapshot.rows.enumerated() {
            let box = rowRect(i, count: snapshot.rows.count, in: rect)
            let columns = columns(in: box)
            let chart = snapshot.sparks[i]
            let values = chart.shown
            let current = values.last ?? 0
            let ch = change(values)
            let tone: Ink = ch >= 0 ? .success : .danger
            if selectedIndex == i { list.commands.append(.rounded(box.inset(1), 4, .selected)) }
            if i + 1 < snapshot.rows.count {
                list.commands.append(
                    .line(box.x, box.y + box.height, box.x + box.width, box.y + box.height, 0.5, .line))
            }
            list.text(
                row.symbol, columns.symbol.x, box.y + box.height / 2 - 7, columns.symbol.width, size: 11, ink: .text,
                mono: true)
            if columns.name.width > 0 {
                list.text(
                    row.name, columns.name.x, box.y + box.height / 2 - 7, columns.name.width, size: 11, ink: .muted)
            }
            UISparkChart.draw(chart, in: columns.spark, color: tone, endDot: true, reveal: reveal, into: &list)
            list.commands.append(
                .rightText(
                    Rect(columns.price.x, box.y + box.height / 2 - 7, columns.price.width, 16), price(current), 10,
                    .text, true))
            let badge = Rect(columns.change.x, box.y + box.height / 2 - 10, columns.change.width, 20)
            list.commands.append(.rounded(badge, 4, tone.opacity(0.12)))
            list.commands.append(.centerText(badge, delta(ch), 10, tone, true))
            list.hits.append(
                ControlRegion(
                    box, .choose, id + ".\(i)",
                    accessibility: .init(label: summary(snapshot, selectedIndex: i), hidden: true)))
        }
        list.commands.append(.unclip)
    }
}
