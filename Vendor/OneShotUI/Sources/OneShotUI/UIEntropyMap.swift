import Foundation

/// Shared immutable512-byte entropy windows, pixel-folded means/maxima and exact
/// region selection. Geometry is prepared once per bounds; drawing is read-only.
public struct UIEntropyMap: Sendable {
    public enum Orientation: String, Sendable { case vertical, horizontal }
    public enum Effect: Sendable, Equatable {
        case select(UIByteRange)
        case hover(Int?)
        case capturePointer(Bool)
        case announcement(String)
    }
    public struct Bucket: Sendable, Equatable { public let range: UIByteRange, mean, maximum: Double }
    public struct Layout: Sendable { public let bounds, plot, ruler, bands, readout, list: Rect }
    public let entropy: [Float], length: Int, windowSize: Int, step: Int, threshold: Double,
        sections: [UIBinarySection], regions: [UIBinaryAlgorithms.EntropyRegion], orientation: Orientation
    private(set) var lastTime = 0.0, visible = false
    public private(set) var cursor: Int?, selection: UIByteRange?, preview: UIByteRange?, buckets: [Bucket] = []
    private(set) var layout: Layout?, geometryRevision: UInt64 = 0, palette: UIBinaryPalette
    public private(set) var active: Int?
    public var isCapturing: Bool { dragFrom != nil && !touch }
    public var isAnimating: Bool { false }
    public var nextDeadline: Double? { nil }
    public var shownOffset: Int? {
        hover ?? active.flatMap { buckets.indices.contains($0) ? buckets[$0].range.start : nil }
    }
    var rowHeight = 32.0, regionLabels: [(String, String, String, String)] = []
    var hover: Int?, anchor: Int?, dragFrom: Int?, dragMoved = false, touch = false, effects: [Effect] = [], key = "",
        commands: [DrawCommand] = [], readout = "Hover or tap the strip", size: Double, listOn: Bool,
        prefix = "entropy", regionScroll = 0.0
    public init(
        buffer: UIBinaryBuffer, windowSize: Int = 512, step: Int? = nil, threshold: Double = 7.2,
        sections: [UIBinarySection] = [], orientation: Orientation = .vertical, size: Double? = nil, list: Bool = true,
        palette: UIBinaryPalette = .init()
    ) {
        self.init(
            entropy: UIBinaryAlgorithms.entropyWindows(buffer, windowSize: windowSize, step: step),
            length: buffer.count, windowSize: windowSize, step: step, threshold: threshold, sections: sections,
            orientation: orientation, size: size, list: list, palette: palette)
    }
    public init(
        entropy: [Float], length: Int, windowSize: Int = 512, step: Int? = nil, threshold: Double = 7.2,
        sections: [UIBinarySection] = [], orientation: Orientation = .vertical, size: Double? = nil, list: Bool = true,
        palette: UIBinaryPalette = .init()
    ) {
        self.entropy = entropy.map { $0.isFinite ? min(8, max(0, $0)) : 0 }
        self.length = max(0, length)
        self.windowSize = max(1, windowSize)
        self.step = max(1, step ?? windowSize)
        self.threshold = threshold.isFinite ? threshold : 7.2
        self.sections = sections
        self.orientation = orientation
        self.size = size.flatMap { $0.isFinite ? min(4096, max(0, $0)) : nil } ?? (orientation == .vertical ? 420 : 96)
        listOn = list
        self.palette = palette
        regions = UIBinaryAlgorithms.regions(
            self.entropy, windowSize: self.windowSize, step: self.step, threshold: self.threshold, length: self.length)
        regionLabels = regions.map { r in
            (
                UIBinaryAlgorithms.hex(r.range.start) + "–" + UIBinaryAlgorithms.hex(r.range.end),
                UIBinaryAlgorithms.byteCount(r.size),
                UIBinaryAlgorithms.section(at: r.range.start, in: sections)?.name ?? "no section",
                String(format: "%.2f", r.mean)
            )
        }
    }
    func accepts(_ t: Double) -> Bool { t.isFinite && t >= lastTime }
    public func measuredHeight(width: Double, coarse: Bool = false) -> Double {
        28 + size + (orientation == .vertical ? 18 : 56)
            + (listOn ? 32 + min(200, Double(max(1, regions.count)) * (coarse ? 44 : 32)) : 0)
    }
    public mutating func setSize(_ size: Double, at time: Double) {
        guard accepts(time), size.isFinite, size >= 0, size <= 4096 else { return }
        lastTime = time
        self.size = size
    }
    public mutating func synchronize(cursor: Int?, selection: UIByteRange?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        self.cursor = cursor
        self.selection = selection
    }
    public mutating func setPalette(_ value: UIBinaryPalette, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        palette = value
    }
    public func windowRange(at offset: Int) -> UIByteRange {
        let offset = min(max(0, offset), max(0, length - 1))
        let start = (offset / step) * step
        let end = start.addingReportingOverflow(windowSize)
        return .init(start, min(length, end.overflow ? length : end.partialValue))
    }
    public func bits(at offset: Int) -> Double {
        entropy.isEmpty ? 0 : Double(entropy[min(entropy.count - 1, max(0, offset) / step)])
    }
    public func offset(atX x: Double, y: Double) -> Int? {
        guard x.isFinite, y.isFinite, let g = layout, g.plot.width > 0, g.plot.height > 0 else { return nil }
        let fraction = orientation == .vertical ? (y - g.plot.y) / g.plot.height : (x - g.plot.x) / g.plot.width
        return Int(min(Double(max(0, length - 1)), max(0, floor(fraction * Double(length)))))
    }
    mutating func choose(_ range: UIByteRange) { effects.append(.select(range.clipped(to: length))) }
    mutating func pick(_ o: Int) { choose(regions.first { $0.range.contains(o) }?.range ?? windowRange(at: o)) }
    public mutating func prepare(
        id: String, in bounds: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), UIBinaryGeometry.valid(bounds), UIBinaryGeometry.valid(viewport), bounds.width <= 1_000_000
        else { return }
        lastTime = time
        prefix = id
        rowHeight = coarse ? 44 : 32
        let vertical = orientation == .vertical
        let rulerWidth = Double(max(6, UIBinaryAlgorithms.hex(length).count) + 1) * 6.1
        let plot =
            vertical
            ? Rect(bounds.x + rulerWidth + 8, bounds.y + 46, max(0, bounds.width - rulerWidth - 112), size)
            : Rect(bounds.x, bounds.y + 28, bounds.width, size)
        let bands =
            vertical
            ? Rect(plot.x + plot.width + 8, plot.y, 96, size) : Rect(plot.x, plot.y + plot.height + 24, plot.width, 32)
        let listY = vertical ? plot.y + size + 8 : bands.y + bands.height + 8
        let listRect = Rect(bounds.x, listY + 24, bounds.width, min(200, Double(max(1, regions.count)) * rowHeight))
        layout = .init(
            bounds: bounds, plot: plot,
            ruler: vertical
                ? Rect(bounds.x, plot.y, rulerWidth, size) : Rect(plot.x, plot.y + plot.height + 4, plot.width, 16),
            bands: bands, readout: Rect(bounds.x, bounds.y, bounds.width, 20), list: listRect)
        let clip = plot.clipped(to: viewport)
        visible = available && clip.width > 0 && clip.height > 0
        if !visible {
            cancel(at: time)
            hover = nil
        }
        let signature = "\(plot.x).\(plot.y).\(plot.width).\(plot.height).\(palette.fingerprint)"
        if signature != key {
            key = signature
            prepareBuckets()
            prepareCommands()
            geometryRevision &+= 1
        }
        refreshReadout()
    }
    mutating func prepareBuckets() {
        guard let g = layout else { return }
        let along = orientation == .vertical ? g.plot.height : g.plot.width
        let cols = max(1, min(entropy.count, Int(max(1, min(1_000_000, along.rounded())))))
        let n = entropy.count
        buckets = []
        for j in 0..<cols {
            let first = j * n / cols
            let last = max(first + 1, (j + 1) * n / cols)
            var maximum = 0.0
            var sum = 0.0
            var k = 0
            if first < min(last, n) {
                for i in first..<min(last, n) {
                    maximum = max(maximum, Double(entropy[i]))
                    sum += Double(entropy[i])
                    k += 1
                }
            }
            let a = first.multipliedReportingOverflow(by: step)
            let z = last.multipliedReportingOverflow(by: step)
            buckets.append(
                .init(
                    range: .init(
                        a.overflow ? length : min(length, a.partialValue),
                        z.overflow ? length : min(length, z.partialValue)), mean: k > 0 ? sum / Double(k) : 0,
                    maximum: maximum))
        }
    }
    func along(_ range: UIByteRange, in r: Rect) -> Rect {
        let a = length > 0 ? Double(max(0, range.start)) / Double(length) : 0
        let z = length > 0 ? Double(min(length, range.end)) / Double(length) : 0
        return orientation == .vertical
            ? Rect(r.x, r.y + a * r.height, r.width, max(r.height * 0.0015, (z - a) * r.height))
            : Rect(r.x + a * r.width, r.y, max(r.width * 0.0015, (z - a) * r.width), r.height)
    }
    mutating func prepareCommands() {
        guard let g = layout else { return }
        commands = []
        let vertical = orientation == .vertical
        let p = g.plot
        commands.append(.rounded(p, 4, palette.muted.opacity(0.55)))
        for bits in [2.0, 4, 6] {
            commands.append(
                vertical
                    ? .line(p.x + p.width * bits / 8, p.y, p.x + p.width * bits / 8, p.y + p.height, 1, .line)
                    : .line(
                        p.x, p.y + p.height * (1 - bits / 8), p.x + p.width, p.y + p.height * (1 - bits / 8), 1, .line))
        }
        for bucket in buckets where bucket.maximum > 0 {
            let span = along(bucket.range, in: p)
            let bar =
                vertical
                ? Rect(span.x, span.y, p.width * bucket.mean / 8, max(1, span.height))
                : Rect(span.x, p.y + p.height * (1 - bucket.mean / 8), max(1, span.width), p.height * bucket.mean / 8)
            commands.append(.fill(bar, palette.entropyColor(bucket.mean, quantized: true)))
            if bucket.maximum - bucket.mean > 0.25 {
                commands.append(
                    .fill(
                        vertical
                            ? Rect(p.x + p.width * bucket.maximum / 8 - 1.5, span.y, 1.5, max(1, span.height))
                            : Rect(span.x, p.y + p.height * (1 - bucket.maximum / 8), max(1, span.width), 1.5),
                        palette.entropyColor(bucket.maximum, quantized: true)))
            }
        }
        for region in regions {
            let r = along(region.range, in: p)
            let len = vertical ? r.height : r.width
            if len >= 3 {
                commands.append(.fill(r, palette.bad.opacity(0.1)))
                commands.append(.roundedStroke(r, 0, 1, palette.bad))
            } else {
                commands.append(
                    .fill(
                        vertical
                            ? Rect(p.x + p.width - 4, r.y, 4, max(1, r.height)) : Rect(r.x, p.y, max(1, r.width), 4),
                        palette.bad))
            }
        }
        let thresholdLineLength = vertical ? p.height : p.width
        for i in stride(from: 0.0, to: thresholdLineLength, by: 6) {
            let end = min(thresholdLineLength, i + 3)
            commands.append(
                vertical
                    ? .line(p.x + p.width * threshold / 8, p.y + i, p.x + p.width * threshold / 8, p.y + end, 1, .muted)
                    : .line(
                        p.x + i, p.y + p.height * (1 - threshold / 8), p.x + end, p.y + p.height * (1 - threshold / 8),
                        1, .muted))
        }
        let maxTicks = max(2, Int((vertical ? p.height / 44 : p.width / 72).rounded(.down)))
        for o in UIBinaryAlgorithms.ticks(length: length, maximum: maxTicks) {
            let fraction = length > 0 ? Double(o) / Double(length) : 0
            let rect =
                vertical
                ? Rect(g.ruler.x, g.ruler.y + fraction * g.ruler.height - (o > 0 ? 8 : 0), g.ruler.width - 4, 16)
                : Rect(g.ruler.x + fraction * g.ruler.width - (o > 0 ? 24 : 0), g.ruler.y, 48, 16)
            commands.append(.text(rect, UIBinaryAlgorithms.hex(o), 10, .muted, true))
        }
        for (i, s) in sections.enumerated() {
            let r = along(s.range.clipped(to: length), in: g.bands)
            let color = palette.sectionColor(i, sections: sections)
            let len = vertical ? r.height : r.width
            commands.append(.fill(r, color.opacity(0.12)))
            commands.append(
                vertical
                    ? .line(r.x, r.y, r.x, r.y + r.height, 2, color) : .line(r.x, r.y, r.x + r.width, r.y, 2, color))
            if len >= (vertical ? 14 : 44) {
                commands.append(.text(Rect(r.x + 6, r.y, max(0, r.width - 6), 14), s.name, 11, .text, true))
            }
            if len >= (vertical ? 30 : 44) {
                commands.append(
                    .text(
                        Rect(r.x + 6, r.y + 14, max(0, r.width - 6), 13), UIBinaryAlgorithms.byteCount(s.size), 10,
                        .muted, false))
            }
        }
    }
    mutating func refreshReadout() {
        if let o = shownOffset {
            readout =
                "0x" + UIBinaryAlgorithms.hex(o) + " · "
                + (UIBinaryAlgorithms.section(at: o, in: sections)?.name ?? "no section") + " · "
                + String(format: "%.2f bits", bits(at: o))
        } else {
            readout = "Hover or tap the strip"
        }
    }
    @discardableResult public mutating func pointerDown(x: Double, y: Double, touch: Bool = false, at time: Double)
        -> Bool
    {
        guard accepts(time), visible, let g = layout, x.isFinite, y.isFinite, x >= g.plot.x,
            x <= g.plot.x + g.plot.width, y >= g.plot.y, y <= g.plot.y + g.plot.height, let o = offset(atX: x, y: y)
        else { return false }
        lastTime = time
        dragFrom = o
        dragMoved = false
        self.touch = touch
        hover = o
        if !touch { effects.append(.capturePointer(true)) }
        refreshReadout()
        return true
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite, let o = offset(atX: x, y: y) else { return false }
        lastTime = time
        hover = o
        effects.append(.hover(o))
        if let from = dragFrom, !touch, let g = layout {
            let plotLength = orientation == .vertical ? g.plot.height : g.plot.width
            if dragMoved || Double(abs(o - from)) > Double(length) / max(1, plotLength) * 3 {
                dragMoved = true
                let a = windowRange(at: min(from, o))
                let z = windowRange(at: max(from, o))
                preview = .init(a.start, z.end)
            }
        }
        refreshReadout()
        return true
    }
    public mutating func pointerUp(x: Double, y: Double, at time: Double, cancelled: Bool = false) {
        guard accepts(time), x.isFinite, y.isFinite else { return }
        lastTime = time
        guard dragFrom != nil else { return }
        if !cancelled { if dragMoved, let preview { choose(preview) } else if let o = offset(atX: x, y: y) { pick(o) } }
        cancel(at: time)
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if dragFrom != nil, !touch { effects.append(.capturePointer(false)) }
        dragFrom = nil
        preview = nil
        dragMoved = false
    }
    public mutating func pointerLeave(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hover = nil
        effects.append(.hover(nil))
        refreshReadout()
    }
    public mutating func blur(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        active = nil
        anchor = nil
        preview = nil
        refreshReadout()
    }
    @discardableResult public mutating func key(_ key: String, shift: Bool = false, at time: Double) -> Bool {
        guard accepts(time), visible, !buckets.isEmpty else { return false }
        let cur = active ?? -1
        let big = max(1, Int((Double(buckets.count) / 10).rounded()))
        let next: UIKey = orientation == .vertical ? .arrowDown : .arrowRight
        let prev: UIKey = orientation == .vertical ? .arrowUp : .arrowLeft
        var j: Int
        switch key {
        case next: j = cur + 1
        case prev: j = cur < 0 ? 0 : cur - 1
        case .pageDown: j = cur + big
        case .pageUp: j = cur - big
        case .home: j = 0
        case .end: j = buckets.count - 1
        case .enter:
            guard let active else { return false }
            lastTime = time
            if let preview { choose(preview) } else { pick(buckets[active].range.start) }
            return true
        case .escape:
            guard active != nil || preview != nil else { return false }
            lastTime = time
            active = nil
            preview = nil
            anchor = nil
            return true
        default: return false
        }
        lastTime = time
        j = min(buckets.count - 1, max(0, j))
        if shift {
            if anchor == nil { anchor = active ?? j }
            preview = .init(buckets[min(anchor!, j)].range.start, buckets[max(anchor!, j)].range.end)
        } else {
            anchor = nil
            preview = nil
        }
        active = j
        refreshReadout()
        effects.append(.announcement(readout))
        return true
    }
    @discardableResult public mutating func activate(_ id: String, at time: Double) -> Bool {
        guard accepts(time), id.hasPrefix(prefix + ".region."), let i = Int(id.dropFirst((prefix + ".region.").count)),
            regions.indices.contains(i)
        else { return false }
        lastTime = time
        choose(regions[i].range)
        return true
    }
    @discardableResult public mutating func scrollRegions(by delta: Double, at time: Double) -> Double {
        guard accepts(time), delta.isFinite, let g = layout else { return 0 }
        lastTime = time
        let y = min(max(0, Double(regions.count) * rowHeight - g.list.height), max(0, regionScroll + delta))
        let used = y - regionScroll
        regionScroll = y
        return used
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public func draw<L: ControlDrawing>(id: String, focused: String? = nil, hovered: String? = nil, into list: inout L)
    {
        guard let g = layout else { return }
        list.commands.append(contentsOf: commands)
        list.text(readout, g.readout.x, g.readout.y, g.readout.width, size: 11, ink: .muted, mono: true)
        if orientation == .vertical {
            list.text("Offset", g.ruler.x, g.plot.y - 18, g.ruler.width, size: 10, ink: .muted)
            list.text("0", g.plot.x, g.plot.y - 18, 20, size: 10, ink: .muted)
            list.commands.append(.rightText(Rect(g.plot.x, g.plot.y - 18, g.plot.width, 16), "8", 10, .muted, false))
            list.text("Sections", g.bands.x, g.plot.y - 18, g.bands.width, size: 10, ink: .muted)
        }
        if let selected = preview ?? selection {
            let r = along(selected, in: g.plot)
            list.commands.append(.fill(r, .accent.opacity(0.16)))
            list.commands.append(.roundedStroke(r, 0, 2, .accent))
        }
        func marker(_ offset: Int, _ ink: Ink, _ width: Double) {
            let f = length > 0 ? Double(offset) / Double(length) : 0
            let p = g.plot
            list.commands.append(
                orientation == .vertical
                    ? .line(p.x, p.y + f * p.height, p.x + p.width, p.y + f * p.height, width, ink)
                    : .line(p.x + f * p.width, p.y, p.x + f * p.width, p.y + p.height, width, ink))
        }
        if let cursor { marker(cursor, .accent, 2) }
        if let o = shownOffset { marker(o, .text, 1) }
        if focused == id + ".surface" { list.commands.append(.roundedStroke(g.plot.inset(-2), 6, 2, .accent)) }
        var hit = ControlRegion<L.Action>(
            g.plot, .choose, id + ".surface",
            accessibility: .init(
                label:
                    "Entropy map, \(entropy.count) windows of \(windowSize) bytes; \(regions.count) high entropy regions",
                role: .group))
        hit.keyboardID = hit.value
        list.hits.append(hit)
        if listOn {
            list.text(
                "HIGH ENTROPY  \(regions.count)", g.list.x, g.list.y - 24, max(0, g.list.width - 100), size: 11,
                ink: .muted)
            list.commands.append(
                .rightText(Rect(g.list.x, g.list.y - 24, g.list.width, 20), "Threshold \(threshold)", 11, .muted, false)
            )
            list.commands.append(.clip(g.list))
            if regions.isEmpty {
                list.text(
                    "Nothing above \(threshold) bits", g.list.x, g.list.y + 8, g.list.width, size: 11, ink: .muted)
            }
            let first = max(0, Int(regionScroll / rowHeight) - 1)
            let last = min(regions.count, Int((regionScroll + g.list.height) / rowHeight) + 2)
            if first < last {
                for i in first..<last {
                    let region = regions[i]
                    let r = Rect(g.list.x, g.list.y + Double(i) * rowHeight - regionScroll, g.list.width, rowHeight)
                    let value = id + ".region.\(i)"
                    if selection == region.range { list.commands.append(.rounded(r, 4, .accent.opacity(0.1))) }
                    let labels = regionLabels[i]
                    let rangeWidth = max(0, r.width * 0.40)
                    let sizeWidth = max(0, r.width * 0.20)
                    let sectionWidth = max(0, r.width * 0.25)
                    list.text(
                        labels.0, r.x + 8, r.y + (rowHeight - 17.6) / 2, max(0, rangeWidth - 8), size: 11, mono: true)
                    list.text(
                        labels.1, r.x + rangeWidth, r.y + (rowHeight - 17.6) / 2, sizeWidth, size: 11, ink: .muted)
                    list.text(
                        labels.2, r.x + rangeWidth + sizeWidth, r.y + (rowHeight - 17.6) / 2, sectionWidth, size: 11,
                        ink: .muted)
                    list.text(
                        labels.3, r.x + rangeWidth + sizeWidth + sectionWidth, r.y + (rowHeight - 17.6) / 2,
                        max(0, r.width - rangeWidth - sizeWidth - sectionWidth), size: 11, mono: true)
                    let h = ControlRegion<L.Action>(
                        r.clipped(to: g.list), .choose, value,
                        accessibility: .init(
                            label: "High entropy region at " + UIBinaryAlgorithms.hex(region.range.start), role: .button
                        ), keyboardID: value)
                    list.hits.append(h)
                }
            }
            list.commands.append(.unclip)
        }
    }
}
