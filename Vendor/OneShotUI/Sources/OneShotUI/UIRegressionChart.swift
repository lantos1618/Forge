import Foundation

/// Least-squares scatter/interval chart from OneShot UI v0.9.0 charts.tsx:2017–2089,
/// e264afeccfda37d0f828feabb68f981a0dc3839d. Fitting happens only in snapshot();
/// the host owns prediction controls, resampling, animation time and reduced motion.
public enum UIRegressionChart {
    public struct BandSample: Sendable {
        public let x, y, confidence, prediction: Double
    }
    public struct Fit: Sendable {
        public let intercept, slope, rSquared, residualSE, slopeSE, tCritical: Double
        public let n: Int
        public let band: [BandSample]
    }
    public enum Failure: String, Sendable {
        case insufficientPoints, constantX, unrepresentable
        public var message: String {
            switch self {
            case .insufficientPoints: "At least three finite observations are required."
            case .constantX: "A fit requires variation in x."
            case .unrepresentable: "The fitted statistics exceed the supported numeric range."
            }
        }
    }
    public struct Snapshot: Sendable {
        /// Target observations/statistics remain exact during presentation interpolation.
        public let points: [UIChartVertex], fit: Fit?, failure: Failure?, discardedCount: Int
        public let xDomain, yDomain: ClosedRange<Double>
        public let displayedPoints: [UIChartVertex], shape: Fit?
        public var collapsed: Snapshot { UIRegressionChart.collapsed(self) }
    }
    public struct Layout: Sendable {
        public let plot: Rect
        public let footer: [Rect]
    }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }
    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a == b ? a : a * (1 - t) + b * t }
    private static func number(_ value: Double, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
    private static func range(_ supplied: ClosedRange<Double>?, values: [Double], zero: Bool = false) -> ClosedRange<
        Double
    > {
        let lo = supplied?.lowerBound ?? (zero ? min(0, values.min() ?? 0) : values.min() ?? 0)
        let hi = supplied?.upperBound ?? (zero ? max(0, values.max() ?? 1) : values.max() ?? 1)
        guard lo.isFinite, hi.isFinite, lo <= hi else { return 0...1 }
        if lo < hi { return lo...hi }
        let pad = max(1, abs(lo) * 0.1)
        let low = lo - pad
        let high = hi + pad
        return (low.isFinite ? low : lo)...(high.isFinite ? high : hi)
    }
    private static func fit(_ points: [UIChartVertex]) -> (Fit?, Failure?) {
        let n = points.count
        guard n >= 3 else { return (nil, .insufficientPoints) }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        func center(_ values: [Double]) -> Double? {
            let anchor = values[0]
            let offsets = values.map { $0 - anchor }
            if offsets.allSatisfy(\.isFinite), let average = UIStatistics.mean(offsets) {
                let value = anchor + average
                if value.isFinite { return value }
            }
            return UIStatistics.mean(values)
        }
        guard let mx = center(xs), let my = center(ys) else { return (nil, .unrepresentable) }
        let rawX = xs.map { $0 - mx }
        let rawY = ys.map { $0 - my }
        let directX = rawX.allSatisfy(\.isFinite)
        let directY = rawY.allSatisfy(\.isFinite)
        let sx = (directX ? rawX : xs).map { abs($0) }.max() ?? 0
        let sy = (directY ? rawY : ys).map { abs($0) }.max() ?? 0
        guard sx > 0 else { return (nil, .constantX) }
        let scaleY = sy > 0 ? sy : 1
        let dx = directX ? rawX.map { $0 / sx } : xs.map { $0 / sx - mx / sx }
        let dy = directY ? rawY.map { $0 / scaleY } : ys.map { $0 / scaleY - my / scaleY }
        let sxx = dx.reduce(0) { $0 + $1 * $1 }
        let sxy = zip(dx, dy).reduce(0) { $0 + $1.0 * $1.1 }
        guard sxx.isFinite, sxx > 0, sxy.isFinite else { return (nil, .unrepresentable) }
        let normalizedSlope = sxy / sxx
        let slope = normalizedSlope == 0 ? 0 : normalizedSlope * (scaleY / sx)
        let intercept = my - slope * mx
        let sse = zip(dx, dy).reduce(0) { sum, pair in
            let residual = pair.1 - normalizedSlope * pair.0
            return sum + residual * residual
        }
        let sst = dy.reduce(0) { $0 + $1 * $1 }
        let se = sqrt(sse / Double(n - 2)) * scaleY
        let slopeSE = (se / sx) / sqrt(sxx)
        let r2 = sst > 0 ? min(1, max(0, 1 - sse / sst)) : 1
        let t = 1.96 + 2.4 / Double(n - 2)
        guard [slope, intercept, se, slopeSE, r2, t].allSatisfy(\.isFinite) else { return (nil, .unrepresentable) }
        let x0 = floor(xs.min()!)
        let x1 = ceil(xs.max()!)
        var band: [BandSample] = []
        for i in 0...40 {
            let x = mix(x0, x1, Double(i) / 40)
            let difference = x - mx
            let z = difference.isFinite ? difference / sx : x / sx - mx / sx
            let y = normalizedSlope == 0 ? my : my + (normalizedSlope * z) * scaleY
            let h2 = 1 / Double(n) + z * z / sxx
            let confidence = se == 0 ? 0 : (se * sqrt(h2)) * t
            let prediction = se == 0 ? 0 : (se * sqrt(1 + h2)) * t
            guard [x, y, confidence, prediction].allSatisfy(\.isFinite) else { return (nil, .unrepresentable) }
            band.append(BandSample(x: x, y: y, confidence: confidence, prediction: prediction))
        }
        return (
            Fit(
                intercept: intercept, slope: slope, rSquared: r2, residualSE: se, slopeSE: slopeSE, tCritical: t, n: n,
                band: band), nil
        )
    }
    /// Nonfinite pairs are discarded. Fewer than three finite pairs or constant x
    /// leave an inspectable scatter without inventing regression/interval estimates.
    public static func snapshot(
        points input: [UIChartVertex], xDomain: ClosedRange<Double>? = nil, yDomain: ClosedRange<Double>? = nil
    ) -> Snapshot {
        let points = input.filter { $0.x.isFinite && $0.y.isFinite }
        let result = fit(points)
        return Snapshot(
            points: points, fit: result.0, failure: result.1, discardedCount: input.count - points.count,
            xDomain: range(xDomain, values: points.map(\.x)),
            yDomain: range(yDomain, values: points.map(\.y), zero: true), displayedPoints: points, shape: result.0)
    }
    public static func collapsed(_ snapshot: Snapshot) -> Snapshot {
        let shape = snapshot.fit.map { fit in
            Fit(
                intercept: fit.intercept, slope: fit.slope, rSquared: fit.rSquared, residualSE: fit.residualSE,
                slopeSE: fit.slopeSE, tCritical: fit.tCritical, n: fit.n,
                band: fit.band.map { BandSample(x: $0.x, y: $0.y, confidence: 0, prediction: 0) })
        }
        let points = snapshot.points.map { point -> UIChartVertex in
            guard let first = snapshot.fit?.band.first, let last = snapshot.fit?.band.last else { return point }
            let scale = max(1, max(abs(first.x), abs(last.x)))
            let span = last.x / scale - first.x / scale
            let t = span > 0 ? min(1, max(0, (point.x / scale - first.x / scale) / span)) : 0
            return UIChartVertex(point.x, mix(first.y, last.y, t))
        }
        return Snapshot(
            points: snapshot.points, fit: snapshot.fit, failure: snapshot.failure,
            discardedCount: snapshot.discardedCount, xDomain: snapshot.xDomain, yDomain: snapshot.yDomain,
            displayedPoints: points, shape: shape)
    }
    /// Source useTween snaps when point-array shape changes. Otherwise the fit,
    /// scatter and both interval widths morph without repeating statistical work.
    public static func interpolated(from: Snapshot, to: Snapshot, progress value: Double) -> Snapshot {
        let p = unit(value)
        guard from.displayedPoints.count == to.displayedPoints.count, let a = from.shape, let b = to.shape,
            a.band.count == b.band.count, p < 1
        else { return to }
        let shape = Fit(
            intercept: mix(a.intercept, b.intercept, p), slope: mix(a.slope, b.slope, p),
            rSquared: mix(a.rSquared, b.rSquared, p), residualSE: mix(a.residualSE, b.residualSE, p),
            slopeSE: mix(a.slopeSE, b.slopeSE, p), tCritical: mix(a.tCritical, b.tCritical, p), n: b.n,
            band: zip(a.band, b.band).map {
                BandSample(
                    x: mix($0.x, $1.x, p), y: mix($0.y, $1.y, p), confidence: mix($0.confidence, $1.confidence, p),
                    prediction: mix($0.prediction, $1.prediction, p))
            })
        let points = zip(from.displayedPoints, to.displayedPoints).map {
            UIChartVertex(mix($0.x, $1.x, p), mix($0.y, $1.y, p))
        }
        return Snapshot(
            points: to.points, fit: to.fit, failure: to.failure, discardedCount: to.discardedCount, xDomain: to.xDomain,
            yDomain: to.yDomain, displayedPoints: points, shape: shape)
    }
    private static func footer(_ fit: Fit?) -> [String] {
        guard let fit else { return [] }
        return [
            "Slope " + number(fit.slope) + " ± " + number(1.96 * fit.slopeSE), "Intercept " + number(fit.intercept),
            "R² " + number(fit.rSquared), "Residual SE " + number(fit.residualSE), "n " + String(fit.n),
        ]
    }
    public static func layout(_ snapshot: Snapshot, in rect: Rect) -> Layout {
        var cells: [Rect] = []
        var x = 0.0
        var row = 0
        for text in footer(snapshot.fit) {
            let width = min(max(0, rect.width), Double(text.count) * 5.2 + 8)
            if x > 0, x + width > rect.width {
                row += 1
                x = 0
            }
            cells.append(Rect(rect.x + x, Double(row) * 16, width, 16))
            x += width + 8
        }
        let footerHeight = cells.isEmpty ? 18 : Double(row + 1) * 16 + 4
        let footerTop = rect.y + max(0, rect.height - footerHeight)
        let placed = cells.map { Rect($0.x, footerTop + $0.y, $0.width, $0.height).clipped(to: rect) }
        return Layout(
            plot: Rect(
                rect.x + min(40, max(0, rect.width)), rect.y + min(10, max(0, rect.height)), max(0, rect.width - 50),
                max(0, rect.height - footerHeight - 36)), footer: placed)
    }
    private static func fraction(_ value: Double, in domain: ClosedRange<Double>) -> Double {
        let scale = max(1, max(abs(domain.lowerBound), abs(domain.upperBound)))
        let lo = domain.lowerBound / scale
        let hi = domain.upperBound / scale
        return min(1, max(0, (value / scale - lo) / max(Double.leastNormalMagnitude, hi - lo)))
    }
    private static func ticks(_ domain: ClosedRange<Double>) -> [Double] {
        let largest = max(abs(domain.lowerBound), abs(domain.upperBound))
        let scale = largest > 1e100 ? largest : 1
        return UIPlotDomain([domain.lowerBound / scale, domain.upperBound / scale]).ticks.map { $0 * scale }.filter {
            $0.isFinite && domain.contains($0)
        }
    }
    public static func index(x: Double, y: Double, snapshot: Snapshot, in rect: Rect) -> Int? {
        let plot = layout(snapshot, in: rect).plot
        guard x.isFinite, y.isFinite, plot.width > 0, plot.height > 0, plot.contains(x, y),
            let band = snapshot.fit?.band, let first = band.first, let last = band.last
        else { return nil }
        let domain = snapshot.xDomain
        let xValue = mix(domain.lowerBound, domain.upperBound, (x - plot.x) / plot.width)
        let scale = max(1, max(abs(first.x), abs(last.x)))
        let span = last.x / scale - first.x / scale
        let f = span > 0 ? (xValue / scale - first.x / scale) / span : 0
        return min(40, max(0, Int((min(1, max(0, f)) * 40).rounded())))
    }
    public static func summary(_ snapshot: Snapshot, selectedIndex: Int? = nil, prediction: Bool = true) -> String {
        guard let fit = snapshot.fit else {
            return "Regression chart. " + (snapshot.failure?.message ?? "No data.")
                + " \(snapshot.points.count) finite observations."
        }
        if let i = selectedIndex, fit.band.indices.contains(i) {
            let row = fit.band[i]
            return "x " + number(row.x) + ", fitted y " + number(row.y) + ", 95% mean confidence ± "
                + number(row.confidence) + (prediction ? ", 95% prediction ± " + number(row.prediction) : "") + "."
        }
        return "Regression chart. \(fit.n) observations. y = " + number(fit.intercept) + " + " + number(fit.slope)
            + "x. R² " + number(fit.rSquared) + ". Residual SE " + number(fit.residualSE) + "."
    }
    public static func draw<L: ControlDrawing>(
        _ snapshot: Snapshot, id: String, in rect: Rect, prediction: Bool = true, selectedIndex: Int? = nil,
        focused: Bool = false, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(snapshot, in: rect)
        let plot = geometry.plot
        let selected = selectedIndex.flatMap { snapshot.fit?.band.indices.contains($0) == true ? $0 : nil }
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(snapshot, selectedIndex: selected, prediction: prediction),
                help: "Arrow keys inspect 41 fit positions; Home and End jump to the ends. Escape clears selection.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        guard plot.width > 0, plot.height > 0 else {
            list.commands.append(.unclip)
            return
        }
        func x(_ value: Double) -> Double { plot.x + fraction(value, in: snapshot.xDomain) * plot.width }
        func y(_ value: Double) -> Double { plot.y + (1 - fraction(value, in: snapshot.yDomain)) * plot.height }
        for tick in ticks(snapshot.yDomain) {
            list.drawLeadingGridLine(at: y(tick), label: number(tick, digits: 0), plot: plot, bounds: rect)
        }
        for tick in ticks(snapshot.xDomain) {
            let width = min(38, rect.width)
            let left = min(rect.x + rect.width - width, max(rect.x, x(tick) - width / 2))
            list.commands.append(
                .centerText(Rect(left, plot.y + plot.height + 7, width, 14), number(tick, digits: 0), 9, .muted, false))
        }
        list.commands.append(.clip(plot))
        if let fit = snapshot.shape {
            func band(_ prediction: Bool) {
                for (a, b) in zip(fit.band, fit.band.dropFirst()) {
                    let aw = prediction ? a.prediction : a.confidence
                    let bw = prediction ? b.prediction : b.confidence
                    let ax = x(a.x)
                    let bx = x(b.x)
                    let aTop = y(a.y + aw)
                    let aBottom = y(a.y - aw)
                    let bTop = y(b.y + bw)
                    let bBottom = y(b.y - bw)
                    let ink = Ink.accent.opacity(prediction ? 0.07 : 0.16)
                    list.commands.append(.triangle(ax, aTop, ax, aBottom, bx, bBottom, ink))
                    list.commands.append(.triangle(ax, aTop, bx, bBottom, bx, bTop, ink))
                }
            }
            if prediction { band(true) }
            band(false)
        }
        for point in snapshot.displayedPoints
        where snapshot.xDomain.contains(point.x) && snapshot.yDomain.contains(point.y) {
            list.commands.append(.ellipse(Rect(x(point.x) - 3, y(point.y) - 3, 6, 6), .muted.opacity(0.55)))
        }
        if let fit = snapshot.shape {
            for (a, b) in zip(fit.band, fit.band.dropFirst()) {
                list.commands.append(.line(x(a.x), y(a.y), x(b.x), y(b.y), 2.2, .accent))
            }
            if let selected, fit.band.indices.contains(selected) {
                let row = fit.band[selected]
                let px = x(row.x)
                let py = y(row.y)
                for start in stride(from: plot.y, to: plot.y + plot.height, by: 7) {
                    list.commands.append(.line(px, start, px, min(start + 4, plot.y + plot.height), 1, .muted))
                }
                list.commands.append(.ellipse(Rect(px - 4, py - 4, 8, 8), .accent))
            }
        }
        list.commands.append(.unclip)
        if snapshot.fit != nil {
            // Category bands are centred on each actual fit x, including explicit-domain margins.
            for i in 0...40 {
                let rows = snapshot.fit!.band
                let left = i == 0 ? plot.x : (x(rows[i - 1].x) + x(rows[i].x)) / 2
                let right = i == 40 ? plot.x + plot.width : (x(rows[i].x) + x(rows[i + 1].x)) / 2
                list.hits.append(
                    ControlRegion(
                        Rect(left, plot.y, max(0, right - left), plot.height).clipped(to: rect), .choose, id + ".\(i)",
                        accessibility: .init(
                            label: summary(snapshot, selectedIndex: i, prediction: prediction), hidden: true)))
            }
        }
        if let selected, let fit = snapshot.shape, fit.band.indices.contains(selected) {
            let row = fit.band[selected]
            let width = min(196, rect.width)
            let height = min(prediction ? 80 : 64, rect.height)
            let px = x(row.x)
            let left = px + 12 + width <= rect.x + rect.width ? px + 12 : px - 12 - width
            let top = min(rect.y + rect.height - height, max(rect.y, y(row.y + row.prediction) - 10))
            let tip = Rect(min(rect.x + rect.width - width, max(rect.x, left)), top, width, height)
            list.commands.append(.rounded(tip, 6, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
            let lines =
                ["x = " + number(row.x, digits: 0), "Fitted y " + number(row.y), "95% CI ± " + number(row.confidence)]
                + (prediction ? ["Prediction ± " + number(row.prediction)] : [])
            for (i, line) in lines.enumerated() where Double(i) * 17 + 21 <= height {
                list.text(
                    line, tip.x + 8, tip.y + 5 + Double(i) * 17, max(0, width - 16), size: 10,
                    ink: i == 0 ? .text : .muted)
            }
        }
        if let shape = snapshot.shape {
            for (text, cell) in zip(footer(shape), geometry.footer) where cell.width > 0 && cell.height >= 16 {
                list.text(text, cell.x, cell.y, cell.width, size: 10, ink: .muted)
            }
        } else {
            let text = snapshot.failure?.message ?? "No data."
            list.text(text, rect.x, rect.y + rect.height - 17, rect.width, size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
