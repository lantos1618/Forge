import Foundation

/// Hilbert map of immutable source bytes. Sparse HexEditor edits deliberately do
/// not change these source metrics. Preparation owns all byte scans and geometry.
public struct UIByteMap: Sendable {
    public enum Mode: String, Sendable, CaseIterable {
        case entropy, sections, `class`, strings
        public var label: String {
            switch self {
            case .entropy: return "Entropy"
            case .sections: return "Sections"
            case .class: return "Bytes"
            case .strings: return "Strings"
            }
        }
    }
    public enum Effect: Sendable, Equatable {
        case select(Int)
        case hover(Int?)
        case modeChange(Mode)
        case announcement(String)
    }
    public struct Layout: Sendable { public let bounds, canvas, readout, legend, tools: Rect, cell, pad: Double }
    public let buffer: UIBinaryBuffer, sections: [UIBinarySection], order: Int, side: Int
    public private(set) var mode: Mode, zoom: UIByteRange?, cursor: Int?, selection: UIByteRange?
    private(set) var lastTime = 0.0, visible = false, layout: Layout?
    public private(set) var bytesPerCell = 1, used = 0
    private(set) var metrics: [Float] = [], metricRevision: UInt64 = 0, geometryRevision: UInt64 = 0,
        palette: UIBinaryPalette
    public var isAnimating: Bool { false }
    public var nextDeadline: Double? { nil }
    public var viewRange: UIByteRange { zoom ?? .init(0, buffer.count) }
    public var activeOffset: Int? { active.map { viewRange.start + $0 * bytesPerCell } }
    public var shownOffset: Int? {
        (hover ?? active ?? cursor.flatMap { cellOf($0) }).map { viewRange.start + $0 * bytesPerCell }
    }
    let sourceFingerprint: UInt64
    var dimLayer: UIDrawingLayer?, dimCommands: [DrawCommand] = [], dimKey = "", readoutKey = ""
    var ownMode: Mode, controlledMode: Mode?, hover: Int?, active: Int?, effects: [Effect] = [], metricKey = "",
        geometryKey = "", baseCommands: [DrawCommand] = [], baseLayer: UIDrawingLayer?,
        readoutText = "Hover or tap a cell", bitsText = "", size: Double, explicitBytesPerCell: Int?,
        entropyWindow: Int?, prefix = "map", modeControls: Bool, legendOn: Bool, zoomable: Bool
    public init(
        buffer: UIBinaryBuffer, sections: [UIBinarySection] = [], order: Int = 7, bytesPerCell: Int? = nil,
        mode: Mode? = nil, defaultMode: Mode = .entropy, entropyWindow: Int? = nil, cursor: Int? = nil,
        selection: UIByteRange? = nil, size: Double = 320, modes: Bool = true, legend: Bool = true,
        zoomable: Bool = true, palette: UIBinaryPalette = .init()
    ) {
        self.buffer = buffer
        self.sections = sections
        self.order = min(9, max(1, order))
        side = 1 << min(9, max(1, order))
        explicitBytesPerCell = bytesPerCell
        controlledMode = mode
        ownMode = defaultMode
        self.mode = mode ?? defaultMode
        self.entropyWindow = entropyWindow
        self.cursor = cursor
        self.selection = selection
        self.size = size.isFinite ? max(0, min(4096, size)) : 320
        modeControls = modes
        legendOn = legend
        self.zoomable = zoomable
        self.palette = palette
        sourceFingerprint = Self.fingerprint(sections: sections, entropyWindow: entropyWindow)
    }
    // Configuration identity is captured once; counters restart in new models.
    private static func fingerprint(sections: [UIBinarySection], entropyWindow: Int?) -> UInt64 {
        var f = UIContentFingerprint("binary.map.source.configuration")
        f.append(entropyWindow.map(String.init) ?? "default")
        f.append(UInt64(sections.count))
        for section in sections {
            f.append(section.name)
            f.append(String(section.offset))
            f.append(String(section.size))
            f.append(section.virtualAddress.map(String.init) ?? "none")
            if let color = section.color {
                f.append("color")
                f.append(color.r.bitPattern)
                f.append(color.g.bitPattern)
                f.append(color.b.bitPattern)
                f.append(color.a.bitPattern)
                f.append(color.role?.rawValue ?? "literal")
            } else {
                f.append("default-color")
            }
        }
        return f.value
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public func measuredHeight(width: Double) -> Double {
        (modeControls ? 38 : 0) + min(max(0, width), size) + 8 + 36 + (legendOn || zoomable ? 50 : 0)
    }
    public mutating func synchronize(cursor: Int?, selection: UIByteRange?, mode: Mode? = nil, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        self.cursor = cursor
        self.selection = selection
        if let mode {
            controlledMode = mode
            self.mode = mode
        }
        refreshReadout()
    }
    public mutating func setPalette(_ value: UIBinaryPalette, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        palette = value
    }
    public mutating func setMode(_ value: Mode, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if controlledMode == nil {
            ownMode = value
            mode = value
        }
        effects.append(.modeChange(value))
    }
    public mutating func zoom(around offset: Int, factor: Double, at time: Double) {
        guard accepts(time), zoomable, factor.isFinite, factor > 0, factor != 1 else { return }
        lastTime = time
        let n = buffer.count
        let cells = side * side
        let len = viewRange.count
        let next = min(n, max(min(n, cells), Int(min(Double(n), max(0, (Double(len) / factor).rounded())))))
        if next >= n {
            zoom = nil
        } else {
            let start = min(
                n - next,
                max(
                    0,
                    Int(
                        min(
                            Double(Int.max / 2), max(Double(Int.min / 2), (Double(offset) - Double(next) / 2).rounded())
                        ))))
            zoom = .init(start, start + next)
        }
        active = nil
        hover = nil
    }
    public mutating func resetZoom(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        zoom = nil
        active = nil
        hover = nil
    }
    func cellOf(_ offset: Int) -> Int? {
        let r = viewRange
        guard r.contains(offset) else { return nil }
        return (offset - r.start) / bytesPerCell
    }
    public func cell(atX x: Double, y: Double) -> Int? {
        guard x.isFinite, y.isFinite, let g = layout, g.cell > 0 else { return nil }
        let fx = floor((x - g.canvas.x - g.pad) / g.cell)
        let fy = floor((y - g.canvas.y - g.pad) / g.cell)
        guard fx >= 0, fy >= 0, fx < Double(side), fy < Double(side) else { return nil }
        let d = UIBinaryAlgorithms.hilbertDistance(order: order, x: Int(fx), y: Int(fy))
        return d < used ? d : nil
    }
    public mutating func pointerMove(x: Double, y: Double, at time: Double) {
        guard accepts(time), x.isFinite, y.isFinite else { return }
        lastTime = time
        hover = cell(atX: x, y: y)
        effects.append(.hover(hover.map { viewRange.start + $0 * bytesPerCell }))
        refreshReadout()
    }
    public mutating func pointerLeave(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hover = nil
        effects.append(.hover(nil))
        refreshReadout()
    }
    @discardableResult public mutating func selectCell(x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), visible, let d = cell(atX: x, y: y) else { return false }
        lastTime = time
        active = nil
        effects.append(.select(viewRange.start + d * bytesPerCell))
        return true
    }
    @discardableResult public mutating func wheelZoom(deltaY: Double, x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), deltaY.isFinite, deltaY != 0, x.isFinite, y.isFinite, zoomable, visible, let g = layout,
            x >= g.canvas.x, x <= g.canvas.x + g.canvas.width, y >= g.canvas.y, y <= g.canvas.y + g.canvas.height
        else { return false }
        let d = cell(atX: x, y: y)
        let o = d.map { viewRange.start + $0 * bytesPerCell } ?? (viewRange.start + viewRange.count / 2)
        zoom(around: o, factor: min(4, max(0.25, pow(2, min(200, max(-200, -deltaY / 100))))), at: time)
        return true
    }
    @discardableResult public mutating func activate(_ id: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        if let value = Mode.allCases.first(where: { id == prefix + ".mode." + $0.rawValue }) {
            setMode(value, at: time)
            return true
        }
        if id == prefix + ".whole" {
            resetZoom(at: time)
            return true
        }
        if id == prefix + ".in", viewRange.count > side * side {
            zoom(
                around: cursor.flatMap { viewRange.contains($0) ? $0 : nil } ?? (viewRange.start + viewRange.count / 2),
                factor: 4, at: time)
            return true
        }
        if id == prefix + ".out", zoom != nil {
            zoom(around: viewRange.start + viewRange.count / 2, factor: 0.25, at: time)
            return true
        }
        return false
    }
    @discardableResult public mutating func key(_ key: String, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        let cur = active ?? cursor.flatMap { cellOf($0) } ?? -1
        let xy = UIBinaryAlgorithms.hilbertXY(order: order, distance: max(0, cur))
        var d: Int
        switch key {
        case .arrowRight: d = cur + 1
        case .arrowLeft: d = cur - 1
        case .arrowDown:
            d =
                cur < 0
                ? 0 : xy.y < side - 1 ? UIBinaryAlgorithms.hilbertDistance(order: order, x: xy.x, y: xy.y + 1) : cur
        case .arrowUp:
            d = cur < 0 ? 0 : xy.y > 0 ? UIBinaryAlgorithms.hilbertDistance(order: order, x: xy.x, y: xy.y - 1) : cur
        case .home: d = 0
        case .end: d = used - 1
        case .enter:
            guard cur >= 0, cur < used else { return false }
            lastTime = time
            effects.append(.select(viewRange.start + cur * bytesPerCell))
            return true
        case .escape:
            guard active != nil else { return false }
            lastTime = time
            active = nil
            refreshReadout()
            return true
        case "+", "=", "-":
            guard zoomable else { return false }
            zoom(
                around: cur >= 0 ? viewRange.start + cur * bytesPerCell : viewRange.start + viewRange.count / 2,
                factor: key == "-" ? 0.25 : 4, at: time)
            return true
        default: return false
        }
        lastTime = time
        if d >= used, cur >= 0, key != .end { d = cur }
        d = min(max(0, d), max(0, used - 1))
        guard d < used else { return true }
        active = d
        refreshReadout()
        effects.append(.hover(viewRange.start + d * bytesPerCell))
        effects.append(.announcement(readoutText + ", " + bitsText))
        return true
    }
    public mutating func blur(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        active = nil
        effects.append(.hover(nil))
        refreshReadout()
    }
    public mutating func prepare(
        id: String, in bounds: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, pixelScale: Double = 1
    ) {
        guard accepts(time), UIBinaryGeometry.valid(bounds), UIBinaryGeometry.valid(viewport), pixelScale.isFinite,
            pixelScale > 0, pixelScale <= 16
        else { return }
        lastTime = time
        prefix = id
        let w = min(size, bounds.width)
        let canvas = Rect(bounds.x, bounds.y + (modeControls ? 38 : 0), w, w)
        let device = max(1, (w * pixelScale).rounded())
        let whole = max(1, floor(device / Double(side)))
        let snap = device - whole * Double(side) <= device * 0.06
        let draw = snap ? whole * Double(side) : device
        let pad = snap ? floor((device - draw) / 2) / pixelScale : 0
        let cell = draw / Double(side) / pixelScale
        layout = .init(
            bounds: bounds, canvas: canvas, readout: Rect(bounds.x, canvas.y + w + 8, w, 36),
            legend: Rect(bounds.x, canvas.y + w + 52, w, 16), tools: Rect(bounds.x, canvas.y + w + 72, w, 24),
            cell: cell, pad: pad)
        let clip = canvas.clipped(to: viewport)
        visible = available && clip.width > 0 && clip.height > 0
        guard visible else {
            hover = nil
            active = nil
            return
        }
        prepareMetrics()
        prepareGeometry(width: w, cell: cell, pad: pad, scale: pixelScale)
        prepareSelection()
        refreshReadout()
    }
    mutating func prepareMetrics(shouldContinue: (() -> Bool)? = nil) {
        let r = viewRange
        let len = r.count
        let cells = side * side
        let bpc = max(
            1,
            zoom == nil
                ? explicitBytesPerCell.map { max(1, $0) } ?? (len == 0 ? 1 : (len - 1) / cells + 1)
                : (len == 0 ? 1 : (len - 1) / cells + 1))
        let used = min(cells, len == 0 ? 0 : (len - 1) / bpc + 1)
        let win = max(1, entropyWindow ?? max(256, bpc))
        let key = "\(buffer.identity).\(r.start).\(r.end).\(bpc).\(mode).\(win)"
        guard metricKey != key else { return }
        metricKey = key
        bytesPerCell = bpc
        self.used = used
        metricRevision &+= 1
        metrics = []
        if mode == .entropy {
            metrics = UIBinaryAlgorithms.entropyWindows(
                buffer, windowSize: win, step: bpc, centered: true, range: r, shouldContinue: shouldContinue)
            return
        }
        if mode == .sections {
            metrics = (0..<used).map { d in
                UIBinaryAlgorithms.section(at: r.start + d * bpc, in: sections).flatMap { sections.firstIndex(of: $0) }
                    .map(Float.init) ?? -1
            }
            return
        }
        let source = buffer
        source.withBytes { bytes in
            if mode == .class {
                metrics = [Float](repeating: 0, count: used * 4)
                let stride = max(1, bpc / 64)
                for d in 0..<used {
                    if d % 32 == 0, shouldContinue?() == false { return }
                    let a = d * bpc
                    let z = a + min(bpc, len - a)
                    var n = 0
                    var o = a
                    while o < z {
                        let kind = UIBinaryAlgorithms.classify(bytes[r.start + o])
                        let c = kind == .null ? 0 : kind == .ascii ? 1 : kind == .control ? 2 : 3
                        metrics[d * 4 + c] += 1
                        n += 1
                        o += stride
                    }
                    for c in 0..<4 { metrics[d * 4 + c] /= Float(max(1, n)) }
                }
            } else {
                metrics = [Float](repeating: 0, count: used)
                var run: Int?
                func add(_ a: Int, _ z: Int) {
                    var o = a
                    while o < z {
                        let d = o / bpc
                        let e = min(z, (d + 1) * bpc)
                        metrics[d] += Float(e - o)
                        o = e
                    }
                }
                for o in 0...len {
                    if o % 16384 == 0, shouldContinue?() == false { return }
                    if o < len, UIBinaryAlgorithms.printable(bytes[r.start + o]) || bytes[r.start + o] == 9 {
                        if run == nil { run = o }
                        continue
                    }
                    if let run, o - run >= 4 { add(run, o) }
                    run = nil
                }
                for d in 0..<used { metrics[d] /= Float(max(1, min(bpc, len - d * bpc))) }
            }
        }
    }
    mutating func prepareGeometry(width: Double, cell: Double, pad: Double, scale: Double) {
        let key = "\(metricRevision).\(palette.fingerprint).\(width).\(cell).\(pad).\(scale)"
        guard key != geometryKey else { return }
        geometryKey = key
        geometryRevision &+= 1
        var groups: [UInt32: (Ink, [UIBatchMark])] = [:]
        for d in 0..<(side * side) {
            let color: Ink
            if d >= used {
                color = palette.pixel(UIBinaryPalette.mix(palette.card, palette.muted, 0.35))
            } else {
                switch mode {
                case .entropy: color = palette.mapEntropyColor(Double(metrics[d]))
                case .class: color = palette.classColor(weights: Array(metrics[(d * 4)..<(d * 4 + 4)]))
                case .strings:
                    color = palette.pixel(
                        UIBinaryPalette.mix(palette.muted, palette.c2, min(1, Double(metrics[d]) * 1.2)))
                case .sections:
                    color = palette.pixel(
                        metrics[d] >= 0 ? palette.sectionColor(Int(metrics[d]), sections: sections) : palette.muted)
                }
            }
            let packed =
                (UInt32((color.r * 255).rounded()) << 16) | (UInt32((color.g * 255).rounded()) << 8)
                | UInt32((color.b * 255).rounded())
            let xy = UIBinaryAlgorithms.hilbertXY(order: order, distance: d)
            let mark = UIBatchMark(pad + (Double(xy.x) + 0.5) * cell, pad + (Double(xy.y) + 0.5) * cell, cell)
            if groups[packed] == nil { groups[packed] = (color, []) }
            groups[packed]!.1.append(mark)
        }
        baseCommands = groups.keys.sorted().map { key in
            let group = groups[key]!
            return .marks(group.1, .square, group.0)
        }
        baseLayer =
            baseCommands.count < 99_000
            ? .init(
                id: "binary.map." + buffer.identity + ".source.\(sourceFingerprint)." + prefix
                    + ".\(order).\(mode.rawValue).\(viewRange.start).\(viewRange.end).\(bytesPerCell).\(palette.fingerprint).\(width).\(scale)",
                revision: geometryRevision, width: width, height: width, in: Rect(0, 0, width, width),
                commands: baseCommands) : nil
    }
    mutating func prepareSelection() {
        let key = "\(geometryRevision).\(selection?.start ?? -1).\(selection?.end ?? -1)"
        guard dimKey != key, let g = layout else { return }
        dimKey = key
        dimCommands = []
        dimLayer = nil
        guard let selection, selection.end > viewRange.start, selection.start < viewRange.end else { return }
        var marks: [UIBatchMark] = []
        for d in 0..<(side * side) {
            if d < used {
                let offset = viewRange.start + d * bytesPerCell
                if offset < selection.end, offset + min(bytesPerCell, viewRange.end - offset) > selection.start {
                    continue
                }
            }
            let xy = UIBinaryAlgorithms.hilbertXY(order: order, distance: d)
            marks.append(.init(g.pad + (Double(xy.x) + 0.5) * g.cell, g.pad + (Double(xy.y) + 0.5) * g.cell, g.cell))
        }
        dimCommands = [.marks(marks, .square, palette.card.opacity(0.62))]
        dimLayer = .init(
            id: (baseLayer?.id ?? "binary.dim." + buffer.identity) + ".selection.\(selection.start).\(selection.end)",
            revision: 1, width: g.canvas.width, height: g.canvas.height,
            in: Rect(0, 0, g.canvas.width, g.canvas.height), commands: dimCommands)
    }
    public func bits(atCell d: Int) -> Double {
        guard d >= 0, d < used else { return 0 }
        if mode == .entropy { return Double(metrics[d]) }
        let mid = Double(viewRange.start + d * bytesPerCell) + Double(bytesPerCell) / 2
        let win = Double(max(1, entropyWindow ?? max(256, bytesPerCell)))
        return UIBinaryAlgorithms.entropy(
            buffer, start: max(0, Int(floor(mid - win / 2))), end: min(buffer.count, Int(floor(mid + win / 2))))
    }
    mutating func refreshReadout() {
        let key = "\(metricRevision).\(shownOffset ?? -1)"
        guard key != readoutKey else { return }
        readoutKey = key
        guard let offset = shownOffset, let d = cellOf(offset) else {
            readoutText = "Hover or tap a cell"
            bitsText = ""
            return
        }
        let section = UIBinaryAlgorithms.section(at: offset, in: sections)
        readoutText = "0x" + UIBinaryAlgorithms.hex(offset)
        if let s = section, let address = s.virtualAddress {
            let v = address.addingReportingOverflow(UInt64(max(0, offset - s.offset)))
            if !v.overflow { readoutText += " → 0x" + String(v.partialValue, radix: 16).uppercased() }
        }
        if let section { readoutText += " · " + section.name }
        bitsText = String(format: "%.2f bits", bits(atCell: d))
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public func draw<L: ControlDrawing>(id: String, focused: String? = nil, hovered: String? = nil, into list: inout L)
    {
        guard let g = layout else { return }
        if modeControls {
            let w = min(g.bounds.width, 296) / 4
            for (i, m) in Mode.allCases.enumerated() {
                let rect = Rect(g.bounds.x + Double(i) * w, g.bounds.y, w, 30)
                UIControls.button(
                    "", in: rect, variant: m == mode ? .secondary : .ghost, state: .normal, action: .choose,
                    value: id + ".mode." + m.rawValue, accessibilityLabel: m.label, into: &list)
                list.commands.append(
                    .centerText(
                        Rect(rect.x + 4, rect.y, max(0, rect.width - 8), rect.height), m.label, 12, .text, false))
            }
        }
        list.commands.append(.rounded(g.canvas, 6, palette.card))
        list.commands.append(.clipRounded(g.canvas, 6))
        if let layer = baseLayer {
            list.commands.append(
                .layer(
                    .init(
                        id: layer.id, revision: layer.revision, width: layer.width, height: layer.height, in: g.canvas,
                        commands: layer.commands)))
        } else {
            var base = DrawingList<L.Action>(width: g.canvas.width, height: g.canvas.height)
            base.commands = baseCommands
            UIFeedbackDrawing.append(
                base, dx: g.canvas.x, dy: g.canvas.y, interactive: false, clip: g.canvas, into: &list)
        }
        if let dim = dimLayer {
            list.commands.append(
                .layer(
                    .init(
                        id: dim.id, revision: dim.revision, width: dim.width, height: dim.height, in: g.canvas,
                        commands: dim.commands)))
        }
        func ring(_ d: Int?, _ ink: Ink) {
            guard let d, d >= 0, d < used else { return }
            let xy = UIBinaryAlgorithms.hilbertXY(order: order, distance: d)
            let r = max(g.cell, 6)
            let x = g.canvas.x + g.pad + (Double(xy.x) + 0.5) * g.cell - r / 2
            let y = g.canvas.y + g.pad + (Double(xy.y) + 0.5) * g.cell - r / 2
            list.commands.append(.roundedStroke(Rect(x - 1, y - 1, r + 2, r + 2), 0, 2, palette.card))
            list.commands.append(.roundedStroke(Rect(x - 0.6, y - 0.6, r + 1.2, r + 1.2), 0, 1.25, ink))
        }
        ring(cursor.flatMap { cellOf($0) }, palette.accent)
        ring(hover ?? active, palette.text)
        list.commands.append(.unclip)
        if focused == id + ".surface" { list.commands.append(.roundedStroke(g.canvas.inset(-2), 8, 2, .accent)) }
        var hit = ControlRegion<L.Action>(
            g.canvas, .choose, id + ".surface",
            accessibility: .init(
                label: "Byte map, \(side) by \(side) Hilbert cells, \(bytesPerCell) bytes per cell", role: .group))
        hit.keyboardID = hit.value
        list.hits.append(hit)
        list.text(readoutText, g.readout.x, g.readout.y, g.readout.width, size: 11, ink: .muted, mono: true)
        if !bitsText.isEmpty {
            list.text(bitsText, g.readout.x, g.readout.y + 17, g.readout.width, size: 11, mono: true)
        }
        if legendOn {
            if mode == .entropy {
                list.text("0", g.legend.x, g.legend.y, 14, size: 11, ink: .muted)
                list.commands.append(
                    .linearGradient(
                        Rect(g.legend.x + 18, g.legend.y + 4, max(0, g.legend.width - 62), 8), .init(0, 0), .init(1, 0),
                        palette.gradient))
                list.text("8 bits", g.legend.x + max(0, g.legend.width - 38), g.legend.y, 38, size: 11, ink: .muted)
            } else {
                let labels =
                    mode == .sections
                    ? sections.map(\.name)
                    : mode == .class ? ["Zero", "Printable", "Control", "High (≥ 80)"] : ["In a string", "Other"]
                list.text(
                    labels.joined(separator: " · "), g.legend.x, g.legend.y, g.legend.width, size: 10, ink: .muted)
            }
        }
        if zoomable {
            if zoom != nil {
                UIControls.button(
                    "Whole file", in: Rect(g.tools.x, g.tools.y, 78, 24), variant: .ghost, state: .normal,
                    action: .choose, value: id + ".whole", into: &list)
            }
            list.text(
                "\(bytesPerCell) \(bytesPerCell==1 ? "byte":"bytes")", g.tools.x + 82, g.tools.y + 4,
                max(0, g.tools.width - 142), size: 10, ink: .muted)
            UIControls.button(
                "+", in: Rect(g.tools.x + g.tools.width - 52, g.tools.y, 24, 24), variant: .ghost,
                state: viewRange.count <= side * side ? .disabled : .normal, action: .choose, value: id + ".in",
                into: &list)
            UIControls.button(
                "−", in: Rect(g.tools.x + g.tools.width - 26, g.tools.y, 24, 24), variant: .ghost,
                state: zoom == nil ? .disabled : .normal, action: .choose, value: id + ".out", into: &list)
        }
    }
}
