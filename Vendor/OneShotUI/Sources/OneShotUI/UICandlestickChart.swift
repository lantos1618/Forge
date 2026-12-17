import Foundation

public struct UICandle: Sendable, Equatable {
    public let date: Date
    public let open, close, high, low: Double
    public init(date: Date, open: Double, close: Double, high: Double, low: Double) {
        self.date = date
        self.open = open
        self.close = close
        self.high = high
        self.low = low
    }
    /// Invalid rows leave an empty category slot. They never become zero prices,
    /// affect the scale, receive pointer hits, or change other rows' indices.
    public var isValid: Bool {
        date.timeIntervalSince1970.isFinite && [open, close, high, low].allSatisfy(\.isFinite)
            && low <= min(open, close) && high >= max(open, close)
    }
    public var rising: Bool { close >= open }
}

/// OHLC floating bars and uncapped whiskers from OneShot UI 0.9.0's Chart,
/// src/lib/charts.tsx at e264afeccfda37d0f828feabb68f981a0dc3839d.
/// The price axis is on the physical right and dates advance left to right in
/// every locale. The host owns reveal motion and the selected input index.
public enum UICandlestickChart {
    public struct Mark: Sendable {
        public let index: Int
        public let candle: UICandle
        public let body, hitRect: Rect
        public let centerX, openY, closeY, highY, lowY, wickHighY, wickLowY, progress: Double
        public var color: Ink { candle.rising ? .success : .danger }
    }
    public struct Layout: Sendable {
        public let plot: Rect
        public let domain: UIPlotDomain
        public let marks: [Mark]
        public let count: Int
        public let axisWidth: Double
    }
    private struct Formats {
        let number: NumberFormatter, axis: NumberFormatter, date: DateFormatter, shortDate: DateFormatter
        init(locale: Locale, step: Double = 1) {
            number = NumberFormatter()
            number.locale = locale
            number.numberStyle = .decimal
            number.minimumFractionDigits = 1
            number.maximumFractionDigits = 1
            axis = NumberFormatter()
            axis.locale = locale
            axis.numberStyle = .decimal
            axis.minimumFractionDigits = 0
            axis.maximumFractionDigits = min(8, max(0, Int(-floor(log10(max(Double.leastNormalMagnitude, step))))))
            date = DateFormatter()
            date.locale = locale
            date.timeZone = TimeZone(secondsFromGMT: 0)
            date.setLocalizedDateFormatFromTemplate("yMMMd")
            shortDate = DateFormatter()
            shortDate.locale = locale
            shortDate.timeZone = TimeZone(secondsFromGMT: 0)
            shortDate.setLocalizedDateFormatFromTemplate("MMMd")
        }
        func price(_ value: Double) -> String { number.string(from: NSNumber(value: value)) ?? "—" }
        func tick(_ value: Double) -> String { axis.string(from: NSNumber(value: value)) ?? "—" }
    }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }

    /// Exact seed-3 LCG and October 2026 UTC dates from ChartsSection's CANDLES.
    public static var example: [UICandle] {
        var seed = 3
        var p = 100.0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        func random() -> Double {
            seed = (seed * 9301 + 49297) % 233280
            return Double(seed) / 233280
        }
        return (0..<22).map { i in
            let open = p
            let close = p + (random() - 0.45) * 7
            let high = max(open, close) + random() * 3
            let low = min(open, close) - random() * 3
            p = close
            return UICandle(
                date: start.addingTimeInterval(Double(i) * 86_400), open: open, close: close, high: high, low: low)
        }
    }

    public static func layout(_ data: [UICandle], in rect: Rect, reveal: Double = 1, locale: Locale = .current)
        -> Layout
    {
        let valid = data.filter(\.isValid)
        let domain = UIPlotDomain(valid.flatMap { [$0.low, $0.high] }, includeZero: false)
        let formats = Formats(locale: locale, step: domain.step)
        let widest = domain.ticks.map { Double(formats.tick($0).count) * 6 + 14 }.max() ?? 34
        let axis = min(max(0, rect.width * 0.4), max(34, widest))
        let plot = Rect(rect.x + 8, rect.y + 10, max(0, rect.width - 8 - axis), max(0, rect.height - 36))
        let slot = plot.width / Double(max(1, data.count))
        let bar = max(1, slot * 0.7 - 1)
        let p = unit(reveal)
        func y(_ price: Double) -> Double { plot.y + (1 - domain.fraction(price)) * plot.height }
        let marks = data.enumerated().compactMap { i, candle -> Mark? in
            guard candle.isValid else { return nil }
            let weight = unit(p * 1.3 - min(0.3, Double(i) * 0.025))
            let wick = p >= 1 ? 1 : unit(p * 1.15 - 0.15)
            let open = y(candle.open)
            let close = y(candle.close)
            let high = y(candle.high)
            let low = y(candle.low)
            let shown = weight >= 1 ? close : open + (close - open) * weight
            let x = plot.x + Double(i) * slot + slot * 0.15
            let body = Rect(x, min(open, shown), bar, weight > 0 ? max(1, abs(open - shown)) : 0)
            return Mark(
                index: i, candle: candle, body: body,
                hitRect: Rect(plot.x + Double(i) * slot, plot.y, slot, plot.height), centerX: x + bar / 2, openY: open,
                closeY: close, highY: high, lowY: low, wickHighY: wick >= 1 ? high : close + (high - close) * wick,
                wickLowY: wick >= 1 ? low : close + (low - close) * wick, progress: weight)
        }
        return Layout(plot: plot, domain: domain, marks: marks, count: data.count, axisWidth: axis)
    }

    public static func index(atX x: Double, y: Double, layout: Layout) -> Int? {
        guard x.isFinite, y.isFinite, layout.plot.width > 0, layout.plot.contains(x, y), layout.count > 0 else {
            return nil
        }
        let i = min(
            layout.count - 1, max(0, Int(floor((x - layout.plot.x) / layout.plot.width * Double(layout.count)))))
        return layout.marks.contains(where: { $0.index == i }) ? i : nil
    }
    public static func navigate(_ selected: Int?, in data: [UICandle], key: UIChartKey) -> Int? {
        let valid = data.indices.filter { data[$0].isValid }
        let position = selected.flatMap { valid.firstIndex(of: $0) }
        return UIChartNavigation.index(position, count: valid.count, key: key).map { valid[$0] }
    }
    public static func summary(_ data: [UICandle], index: Int? = nil, locale: Locale = .current) -> String {
        let formats = Formats(locale: locale)
        if let index, data.indices.contains(index), data[index].isValid {
            let candle = data[index]
            return formats.date.string(from: candle.date) + ": O " + formats.price(candle.open) + ", C "
                + formats.price(candle.close) + ", H " + formats.price(candle.high) + ", L " + formats.price(candle.low)
                + (candle.rising ? ", rising" : ", falling")
        }
        let valid = data.filter(\.isValid)
        guard let first = valid.first, let last = valid.last else { return "Candlestick chart. No valid OHLC data." }
        let omitted = data.count - valid.count
        let low = valid.map(\.low).min() ?? 0
        let high = valid.map(\.high).max() ?? 0
        return "Candlestick chart, \(valid.count) candles, " + formats.date.string(from: first.date) + " to "
            + formats.date.string(from: last.date) + ". Low " + formats.price(low) + ", high " + formats.price(high)
            + "." + (omitted > 0 ? " \(omitted) invalid rows omitted." : "")
    }

    public static func draw<List: ControlDrawing>(
        _ data: [UICandle], id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        reveal: Double = 1, locale: Locale = .current, into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let geometry = layout(data, in: rect, reveal: reveal, locale: locale)
        let plot = geometry.plot
        let formats = Formats(locale: locale, step: geometry.domain.step)
        let chosen = selectedIndex.flatMap { index in geometry.marks.first(where: { $0.index == index }) }
        let p = unit(reveal)
        let group = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(data, index: chosen?.index, locale: locale),
                help:
                    "Left and Right inspect candles in date order. Home and End jump to the first and last candle; Escape clears selection. Prices use the right axis.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        guard !geometry.marks.isEmpty else {
            list.text("No valid OHLC data", rect.x + 8, rect.y + 16, max(0, rect.width - 16), ink: .muted)
            list.commands.append(.unclip)
            return
        }
        for tick in geometry.domain.ticks {
            let y = plot.y + (1 - geometry.domain.fraction(tick)) * plot.height
            var x = plot.x
            while x < plot.x + plot.width {
                list.commands.append(.line(x, y, min(x + 3, plot.x + plot.width), y, 0.5, .line))
                x += 6
            }
            list.text(
                formats.tick(tick), plot.x + plot.width + 8, y - 6, max(0, geometry.axisWidth - 8), size: 9, ink: .muted
            )
        }
        if let chosen {
            list.fill(chosen.hitRect, .selected.opacity(0.35))
            list.commands.append(
                .line(chosen.centerX, plot.y, chosen.centerX, plot.y + plot.height, 0.75, .muted.opacity(0.5)))
        }
        for mark in geometry.marks where p > 0 {
            list.commands.append(
                .line(
                    mark.centerX, mark.wickHighY, mark.centerX, mark.wickLowY, 1.5,
                    mark.color.opacity(chosen == nil || chosen?.index == mark.index ? 1 : 0.55)))
        }
        for mark in geometry.marks {
            if mark.progress > 0 {
                list.commands.append(
                    .rounded(
                        mark.body, min(4, mark.body.width / 4),
                        mark.color.opacity(chosen == nil || chosen?.index == mark.index ? 1 : 0.55)))
            }
            list.hits.append(
                ControlRegion(
                    mark.hitRect.clipped(to: rect), .choose, id + ".\(mark.index)", accessibility: .init(hidden: true)))
        }
        let slot = plot.width / Double(max(1, data.count))
        let maxText = geometry.marks.map { formats.shortDate.string(from: $0.candle.date).count }.max() ?? 1
        let need = max(1, Int(ceil((Double(maxText) * 5.5 + 10) / max(1, slot))))
        let every = [1, 2, 3, 4, 5, 6, 10, 12, 15, 20, 25, 50, 100].first(where: { $0 >= need }) ?? need
        for mark in geometry.marks where mark.index % every == 0 {
            let labelWidth = min(66, max(slot, Double(maxText) * 5.5 + 6))
            let center = plot.x + (Double(mark.index) + 0.5) * slot
            let x = min(rect.x + rect.width - labelWidth, max(rect.x, center - labelWidth / 2))
            list.commands.append(
                .centerText(
                    Rect(x, plot.y + plot.height + 7, labelWidth, 16), formats.shortDate.string(from: mark.candle.date),
                    9, .muted, false))
        }
        if let chosen {
            let width = min(190, rect.width - 8)
            let height = min(70, rect.height - 8)
            let preferLeft = locale.language.characterDirection == .rightToLeft
            let anchor = chosen.centerX
            let candidate = preferLeft ? anchor - width - 12 : anchor + 12
            let flipped = preferLeft ? anchor + 12 : anchor - width - 12
            let proposed = candidate >= rect.x + 4 && candidate + width <= rect.x + rect.width - 4 ? candidate : flipped
            let x = max(rect.x + 4, min(rect.x + rect.width - width - 4, proposed))
            let tip = Rect(x, rect.y + 14, width, height)
            let candle = chosen.candle
            list.commands.append(.rounded(tip, 7, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 7, 1, .line))
            list.text(formats.date.string(from: candle.date), tip.x + 8, tip.y + 7, tip.width - 16, size: 11)
            list.text(
                "O " + formats.price(candle.open) + "   C " + formats.price(candle.close), tip.x + 8, tip.y + 27,
                tip.width - 16, size: 10, ink: .text, mono: true)
            list.text(
                "H " + formats.price(candle.high) + "   L " + formats.price(candle.low), tip.x + 8, tip.y + 45,
                tip.width - 16, size: 10, ink: .muted, mono: true)
        }
        list.commands.append(.unclip)
    }
}
