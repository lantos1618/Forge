import CoreText
import Foundation

/// BinaryView is the source composition: one shared cursor/selection, original
/// entropy/regions, and an effective sparse HexEditor. No model I/O or timers.
public struct UIBinaryView: Sendable {
    public enum Presentation: String, Sendable { case auto, columns, tabs }
    public enum Tab: String, Sendable, CaseIterable {
        case map, entropy, hex
        public var label: String { rawValue.capitalized }
    }
    public typealias Effect = UIBinaryHexEditor.Effect
    public struct Layout: Sendable {
        public let bounds, map, sections, entropy, hex, summary, tabs: Rect
        public let tabbed: Bool
    }
    public let buffer: UIBinaryBuffer, sections: [UIBinarySection], entropy: [Float],
        regions: [UIBinaryAlgorithms.EntropyRegion], highlights: [UIBinaryHighlight], presentation: Presentation
    public private(set) var hex: UIBinaryHexEditor, map: UIByteMap, strip: UIEntropyMap, cursor: Int,
        selection: UIByteRange?, tab: Tab = .map
    private(set) var lastTime = 0.0, visible = false, layout: Layout?, palette: UIBinaryPalette
    public var fields: [UIBinaryHexEditor.FieldDescriptor] {
        layout.map { !$0.tabbed || tab == .hex } == true ? hex.fields : []
    }
    public var nextDeadline: Double? { hex.nextDeadline }
    public var isAnimating: Bool {
        visible && tabBegan != nil && !reducedMotion || hex.isAnimating || map.isAnimating || strip.isAnimating
    }
    public var generation: UInt64 { hex.generation }
    public var isCapturing: Bool { hex.isCapturing || strip.isCapturing }
    private static let tabWidths: [Double] = Tab.allCases.map {
        CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun($0.label, .text)], size: 13, mono: false)), nil, nil, nil)
    }
    var focusedID: String?, reducedMotion = false, tabBegan: Double?, tabLayer: UIDrawingLayer?, tabLayerKey = "",
        contentEpoch = UUID().uuidString
    var pristineMap: UIByteMap?
    var controlledCursor: Int?, selectionControlled: Bool, effects: [Effect] = [], hexHeight: Double, prefix = "binary",
        summaryText: String, sectionLabels: [String], disposed = false
    public init(
        buffer: UIBinaryBuffer, sections: [UIBinarySection] = [], cursor: Int? = nil, defaultCursor: Int = 0,
        selection: UIByteRange? = nil, selectionControlled: Bool = false, readOnly: Bool = false,
        layout: Presentation = .auto, windowSize: Int = 512, threshold: Double = 7.2, mapOrder: Int = 7,
        hexHeight: Double = 360, preparedEntropy: [Float]? = nil, palette: UIBinaryPalette = .init()
    ) {
        self.buffer = buffer
        self.sections = sections
        self.controlledCursor = cursor
        self.cursor = min(max(0, cursor ?? defaultCursor), max(0, buffer.count - 1))
        self.selection = selection?.clipped(to: buffer.count)
        self.selectionControlled = selectionControlled
        presentation = layout
        self.hexHeight = hexHeight.isFinite ? min(4096, max(20, hexHeight)) : 360
        self.palette = palette
        entropy = preparedEntropy ?? UIBinaryAlgorithms.entropyWindows(buffer, windowSize: windowSize)
        regions = UIBinaryAlgorithms.regions(
            entropy, windowSize: windowSize, threshold: threshold, length: buffer.count)
        highlights = Array(regions.prefix(2000)).map { .init($0.range, color: .danger, label: "High entropy") }
        hex = .init(
            buffer: buffer, sections: sections, cursor: self.cursor, selection: self.selection,
            selectionControlled: true, readOnly: readOnly, height: self.hexHeight, inspector: .auto)
        map = .init(
            buffer: buffer, sections: sections, order: mapOrder, cursor: self.cursor, selection: self.selection,
            palette: palette)
        strip = .init(
            entropy: entropy, length: buffer.count, windowSize: windowSize, threshold: threshold, sections: sections,
            size: 340, palette: palette)
        summaryText =
            UIBinaryAlgorithms.byteCount(buffer.count)
            + " · \(sections.count) \(sections.count==1 ? "section":"sections")"
        sectionLabels = sections.map { UIBinaryAlgorithms.byteCount($0.size) }
    }
    /// Worker preparation: the expensive original-byte map metrics are retained
    /// across installation; subsequent width/palette changes only project cells.
    public mutating func prepareSourceMetrics(shouldContinue: (() -> Bool)? = nil) -> Bool {
        map.prepareMetrics(shouldContinue: shouldContinue)
        pristineMap = map
        return shouldContinue?() ?? true
    }
    public mutating func adoptHostGeneration(_ generation: UInt64, at time: Double) {
        guard accepts(time), generation > 0 else { return }
        lastTime = time
        hex.lastTime = time
        hex.generation = generation
        hex.copySequence = generation &* 1_000_000
        hex.menuSequence = generation &* 1_000_000
        hex.pendingCopy = nil
        hex.menu = nil
    }
    @discardableResult public mutating func overwrite(_ values: [(offset: Int, value: UInt8)], at time: Double) -> Bool
    {
        guard accepts(time) else { return false }
        lastTime = time
        let value = hex.overwrite(values, at: time)
        collect(at: time)
        return value
    }
    public mutating func goTo(_ offset: Int, select: Int? = nil, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hex.goTo(offset, select: select, at: time)
        collect(at: time)
    }
    public mutating func setQuery(
        _ text: String, mode: UIBinaryHexEditor.SearchMode? = nil, isComposing: Bool = false, at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        hex.setQuery(text, mode: mode, isComposing: isComposing, at: time)
        collect(at: time)
    }
    func accepts(_ t: Double) -> Bool {
        !disposed && t.isFinite && t >= lastTime && t >= max(hex.lastTime, max(map.lastTime, strip.lastTime))
    }
    func tabbed(_ width: Double) -> Bool { presentation == .tabs || (presentation == .auto && width < 900) }
    public func measuredHeight(width: Double, viewportWidth: Double, coarse: Bool = false) -> Double {
        let tabs = tabbed(width)
        if tabs {
            switch tab {
            case .map:
                return 44 + map.measuredHeight(width: min(width, 360)) + 12 + 30 + 12 + Double(sections.count) * 38
            case .entropy:
                var strip = strip
                strip.setSize(340, at: lastTime)
                return 44 + strip.measuredHeight(width: width, coarse: coarse) + 42
            case .hex:
                var hex = hex
                hex.inspector = .auto
                return 44 + hex.measuredHeight(width: width, viewportWidth: viewportWidth, coarse: coarse)
            }
        }
        let columns = columnWidths(width)
        let mapHeight = map.measuredHeight(width: columns.0)
        let top = max(mapHeight, Double(sections.count) * 38 + 50)
        var hex = hex
        hex.inspector = .bottom
        var strip = strip
        strip.setSize(hexHeight + 300, at: lastTime)
        return max(
            top + 16
                + hex.measuredHeight(width: columns.0 + 20 + columns.1, viewportWidth: viewportWidth, coarse: coarse),
            strip.measuredHeight(width: columns.2, coarse: coarse))
    }
    func columnWidths(_ width: Double) -> (Double, Double, Double) {
        let available = max(0, width - 40)
        let right = min(240, max(200, available * 0.22))
        let left = min(300, max(240, available * 0.3))
        return (left, max(0, available - left - right), right)
    }
    mutating func resetPanels(at time: Double) {
        let oldGeneration = hex.generation
        cancel(at: time)
        hex.unmount(at: time)
        hex = .init(
            buffer: buffer, sections: sections, cursor: cursor, selection: selection, selectionControlled: true,
            readOnly: hex.readOnly, height: hexHeight, inspector: .auto)
        hex.adoptGeneration(oldGeneration &+ 1, at: time)
        map =
            pristineMap
            ?? .init(
                buffer: buffer, sections: sections, order: map.order, cursor: cursor, selection: selection,
                palette: palette)
        map.resetZoom(at: time)
        map.setPalette(palette, at: time)
        strip = .init(
            entropy: entropy, length: buffer.count, windowSize: strip.windowSize, step: strip.step,
            threshold: strip.threshold, sections: sections, size: 340, palette: palette)
        synchronizeChildren(at: time)
    }
    mutating func changeTab(_ next: Tab, at time: Double) {
        guard next != tab else { return }
        resetPanels(at: time)
        tab = next
        tabBegan = time
        tabLayer = nil
        tabLayerKey = ""
    }
    public mutating func synchronize(cursor: Int?, selection: UIByteRange?, selectionControlled: Bool, at time: Double)
    {
        guard accepts(time) else { return }
        lastTime = time
        controlledCursor = cursor
        self.cursor = min(max(0, cursor ?? self.cursor), max(0, buffer.count - 1))
        self.selectionControlled = selectionControlled
        if selectionControlled { self.selection = selection?.clipped(to: buffer.count) }
        synchronizeChildren(at: time)
    }
    mutating func synchronizeChildren(at time: Double) {
        hex.synchronize(cursor: cursor, selection: selection, selectionControlled: true, at: time)
        map.synchronize(cursor: cursor, selection: selection, at: time)
        strip.synchronize(cursor: cursor, selection: selection, at: time)
    }
    public mutating func setPalette(_ palette: UIBinaryPalette, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        self.palette = palette
        map.setPalette(palette, at: time)
        strip.setPalette(palette, at: time)
    }
    mutating func jump(_ range: UIByteRange?, to offset: Int, at time: Double) {
        let o = min(max(0, offset), max(0, buffer.count - 1))
        let r = range?.clipped(to: buffer.count)
        if controlledCursor == nil { cursor = o }
        if !selectionControlled { selection = r }
        effects.append(.cursorChange(o))
        effects.append(.selectionChange(r))
        synchronizeChildren(at: time)
    }
    public mutating func select(_ range: UIByteRange?, offset: Int? = nil, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        jump(range, to: offset ?? range?.start ?? cursor, at: time)
    }
    public mutating func prepare(
        id: String, in bounds: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), UIBinaryGeometry.valid(bounds), UIBinaryGeometry.valid(viewport),
            bounds.width <= 1_000_000, bounds.height <= 1_000_000
        else { return }
        lastTime = time
        prefix = id
        self.reducedMotion = reducedMotion
        visible = available && bounds.clipped(to: viewport).height > 0 && bounds.clipped(to: viewport).width > 0
        let tabs = tabbed(bounds.width)
        if let previous = layout, previous.tabbed != tabs { resetPanels(at: time) }
        var m = Rect(0, 0, 0, 0)
        var s = m
        var e = m
        var h = m
        var summary = m
        if tabs {
            let y = bounds.y + 44
            switch tab {
            case .map:
                let width = min(bounds.width, 360)
                let height = map.measuredHeight(width: width)
                m = Rect(bounds.x + (bounds.width - width) / 2, y, width, height)
                summary = Rect(bounds.x, y + height + 12, bounds.width, 30)
                s = Rect(bounds.x, summary.y + 42, bounds.width, Double(sections.count) * 38)
            case .entropy:
                e = Rect(bounds.x, y, bounds.width, max(0, bounds.height - 86))
                summary = Rect(bounds.x, bounds.y + bounds.height - 30, bounds.width, 30)
            case .hex: h = Rect(bounds.x, y, bounds.width, max(0, bounds.height - 44))
            }
        } else {
            let c = columnWidths(bounds.width)
            let top = max(map.measuredHeight(width: c.0), Double(sections.count) * 38 + 50)
            m = Rect(bounds.x, bounds.y, c.0, map.measuredHeight(width: c.0))
            s = Rect(bounds.x + c.0 + 20, bounds.y + 24, c.1, Double(sections.count) * 38)
            summary = Rect(s.x, s.y + s.height + 8, c.1, 20)
            e = Rect(bounds.x + bounds.width - c.2, bounds.y, c.2, bounds.height)
            h = Rect(bounds.x, bounds.y + top + 16, c.0 + 20 + c.1, max(0, bounds.height - top - 16))
        }
        layout = .init(
            bounds: bounds, map: m, sections: s, entropy: e, hex: h, summary: summary,
            tabs: Rect(bounds.x, bounds.y, min(bounds.width, Self.tabWidths.reduce(0, +) + 40), 32), tabbed: tabs)
        synchronizeChildren(at: time)
        if !tabs || tab == .map {
            map.prepare(
                id: id + ".map", in: m, viewport: viewport, at: time, available: visible, reducedMotion: reducedMotion)
            if map.mode == .entropy, map.zoom == nil, map.metricRevision > 0 { pristineMap = map }
        } else {
            map.prepare(
                id: id + ".map", in: m, viewport: viewport, at: time, available: false, reducedMotion: reducedMotion)
        }
        strip.setSize(tabs ? 340 : hexHeight + 300, at: time)
        strip.prepare(
            id: id + ".entropy", in: e, viewport: viewport, at: time, available: visible && (!tabs || tab == .entropy),
            reducedMotion: reducedMotion, coarse: coarse)
        if !tabs || tab == .hex {
            hex.inspector = tabs ? .auto : .bottom
            hex.prepare(
                id: id + ".hex", in: h, viewport: viewport, at: time, available: visible, reducedMotion: reducedMotion,
                coarse: coarse)
        } else {
            hex.advance(at: time, visible: false, reducedMotion: reducedMotion)
        }
        collect(at: time)
        if let began = tabBegan, !visible || reducedMotion || time - began >= 0.2 {
            tabBegan = nil
            tabLayer = nil
        }
        if tabBegan != nil { prepareTabLayer(id: id, in: bounds) }
    }
    mutating func collect(at time: Double) {
        for effect in hex.takeEffects() {
            switch effect {
            case .change: contentEpoch = UUID().uuidString
            case .cursorChange(let o): if controlledCursor == nil { cursor = o }
            case .selectionChange(let r): if !selectionControlled { selection = r }
            default: break
            }
            effects.append(effect)
        }
        for effect in map.takeEffects() {
            switch effect {
            case .select(let offset): jump(nil, to: offset, at: time)
            case .announcement(let text): effects.append(.announcement(text))
            case .hover, .modeChange: break
            }
        }
        for effect in strip.takeEffects() {
            switch effect {
            case .select(let r): jump(r, to: r.start, at: time)
            case .capturePointer(let value): effects.append(.capturePointer(value))
            case .announcement(let text): effects.append(.announcement(text))
            case .hover: break
            }
        }
        synchronizeChildren(at: time)
    }
    @discardableResult public mutating func activate(_ id: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        if let tab = Tab.allCases.first(where: { id == prefix + ".tab." + $0.rawValue }) {
            changeTab(tab, at: time)
            return true
        }
        if id == prefix + ".map.surface" || id == prefix + ".entropy.surface" {
            effects.append(.focus(id: id, selectAll: false))
            return true
        }
        if id == prefix + ".showHex" {
            changeTab(.hex, at: time)
            effects.append(.focus(id: prefix + ".hex.grid", selectAll: false))
            return true
        }
        if id.hasPrefix(prefix + ".section."), let i = Int(id.dropFirst((prefix + ".section.").count)),
            sections.indices.contains(i)
        {
            let section = sections[i]
            jump(section.range, to: section.offset, at: time)
            return true
        }
        let result =
            id.hasPrefix(prefix + ".map.")
            ? map.activate(id, at: time)
            : id.hasPrefix(prefix + ".entropy.") ? strip.activate(id, at: time) : hex.activate(id, at: time)
        collect(at: time)
        return result
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false, caretAtStart: Bool = true, caretAtEnd: Bool = true
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        if let focused, focused.hasPrefix(prefix + ".tab."), !isEditing, !isComposing, !modifiers.reservesNavigation {
            let current = Tab.allCases.firstIndex(of: tab) ?? 0
            let next: Int
            switch key {
            case .arrowLeft: next = (current + 2) % 3
            case .arrowRight: next = (current + 1) % 3
            case .home: next = 0
            case .end: next = 2
            case .enter, .space: return activate(focused, at: time)
            default: return false
            }
            changeTab(Tab.allCases[next], at: time)
            effects.append(.focus(id: prefix + ".tab." + Tab.allCases[next].rawValue, selectAll: false))
            return true
        }
        let result: Bool
        if focused == prefix + ".map.surface", !isEditing, !isComposing {
            result = map.key(key, at: time)
        } else if focused == prefix + ".entropy.surface", !isEditing, !isComposing {
            result = strip.key(key, shift: modifiers.contains(.shift), at: time)
        } else {
            result = hex.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing, isComposing: isComposing)
        }
        collect(at: time)
        return result
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        focusedID = id
        hex.focus(id, at: time)
        if id != prefix + ".map.surface" { map.blur(at: time) }
        if id != prefix + ".entropy.surface" { strip.blur(at: time) }
    }
    public mutating func updateField(
        _ id: String, text: String, isComposing: Bool = false, generation: UInt64? = nil, at time: Double
    ) {
        guard accepts(time), generation == nil || generation == hex.generation else { return }
        lastTime = time
        if id == prefix + ".hex.search" {
            hex.setQuery(text, isComposing: isComposing, at: time)
        } else if id == prefix + ".hex.goto" {
            hex.setGoToText(text, at: time)
        }
        collect(at: time)
    }
    @discardableResult public mutating func commitField(_ id: String, backward: Bool = false, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let result: Bool
        if id == prefix + ".hex.search" {
            hex.jumpMatch(backward: backward, at: time)
            result = true
        } else if id == prefix + ".hex.goto" {
            result = hex.commitGoTo(at: time)
        } else {
            result = false
        }
        collect(at: time)
        return result
    }
    public mutating func cancelField(_ id: String, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if id == prefix + ".hex.search" || id == prefix + ".hex.goto" {
            effects.append(.focus(id: prefix + ".hex.grid", selectAll: false))
        }
    }
    public mutating func acknowledgeCopy(_ generation: UInt64, success: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hex.acknowledgeCopy(generation, success: success, at: time)
        collect(at: time)
    }
    @discardableResult public mutating func contextMenu(x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        lastTime = time
        let value = hex.openContextMenu(x: x, y: y, at: time)
        collect(at: time)
        return value
    }
    @discardableResult public mutating func activateMenu(generation: UInt64, itemID: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let value = hex.activateMenu(generation: generation, itemID: itemID, at: time)
        collect(at: time)
        return value
    }
    @discardableResult public mutating func pointerDown(
        _ id: String, x: Double, y: Double, at time: Double, shift: Bool = false, touch: Bool = false, button: Int = 0
    ) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        lastTime = time
        let value: Bool
        if id == prefix + ".map.surface", button == 0 {
            value = map.selectCell(x: x, y: y, at: time)
            if value { effects.append(.focus(id: id, selectAll: false)) }
        } else if id == prefix + ".entropy.surface", button == 0 {
            value = strip.pointerDown(x: x, y: y, touch: touch, at: time)
            if value { effects.append(.focus(id: id, selectAll: false)) }
        } else {
            value = hex.pointerDown(x: x, y: y, shift: shift, touch: touch, button: button, at: time)
        }
        collect(at: time)
        return value
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        lastTime = time
        let a = hex.pointerMove(x: x, y: y, at: time)
        let b = strip.pointerMove(x: x, y: y, at: time)
        if let g = map.layout, x >= g.canvas.x, x <= g.canvas.x + g.canvas.width, y >= g.canvas.y,
            y <= g.canvas.y + g.canvas.height
        {
            map.pointerMove(x: x, y: y, at: time)
        }
        collect(at: time)
        return a || b
    }
    public mutating func hover(x: Double?, y: Double?, at time: Double) {
        guard accepts(time), x == nil || x!.isFinite, y == nil || y!.isFinite else { return }
        lastTime = time
        if let x, let y, let g = layout {
            if x >= g.map.x, x <= g.map.x + g.map.width, y >= g.map.y, y <= g.map.y + g.map.height {
                map.pointerMove(x: x, y: y, at: time)
            } else {
                map.pointerLeave(at: time)
            }
            if x >= g.entropy.x, x <= g.entropy.x + g.entropy.width, y >= g.entropy.y,
                y <= g.entropy.y + g.entropy.height
            {
                _ = strip.pointerMove(x: x, y: y, at: time)
            } else {
                strip.pointerLeave(at: time)
            }
        } else {
            map.pointerLeave(at: time)
            strip.pointerLeave(at: time)
        }
        collect(at: time)
    }
    public mutating func pointerUp(x: Double, y: Double, at time: Double, cancelled: Bool = false) {
        guard accepts(time), x.isFinite, y.isFinite else { return }
        lastTime = time
        hex.pointerUp(at: time)
        strip.pointerUp(x: x, y: y, at: time, cancelled: cancelled)
        collect(at: time)
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hex.cancelPointer(at: time)
        strip.cancel(at: time)
        collect(at: time)
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double, x: Double, y: Double, at time: Double
    ) -> UIBinaryScrollResult {
        guard accepts(time), dy.isFinite, dx.isFinite, x.isFinite, y.isFinite else { return .init() }
        lastTime = time
        if let g = hex.layout, layout.map { !$0.tabbed } == true || tab == .hex, x >= g.grid.x,
            x <= g.grid.x + g.grid.width, y >= g.grid.y, y <= g.grid.y + g.grid.height
        {
            return hex.scroll(by: dy, horizontal: dx, at: time)
        }
        if let g = strip.layout, x >= g.list.x, x <= g.list.x + g.list.width, y >= g.list.y,
            y <= g.list.y + g.list.height
        {
            let used = strip.scrollRegions(by: dy, at: time)
            return .init(consumedVertical: used, remainderVertical: dy - used, remainderHorizontal: dx)
        }
        return .init(remainderVertical: dy, remainderHorizontal: dx)
    }
    @discardableResult public mutating func wheelZoom(
        deltaY: Double, x: Double, y: Double, modifiers: UICompositeModifiers, at time: Double
    ) -> Bool {
        guard accepts(time), deltaY.isFinite, deltaY != 0, modifiers.contains(.command) || modifiers.contains(.control)
        else { return false }
        let value = map.wheelZoom(deltaY: deltaY, x: x, y: y, at: time)
        if value { lastTime = time }
        return value
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        cancel(at: time)
        hex.unmount(at: time)
        lastTime = time
        disposed = true
        visible = false
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        guard let g = layout, g.bounds == bounds, !disposed else { return }
        if g.tabbed {
            list.commands.append(.line(g.bounds.x, g.tabs.y + 31, g.bounds.x + g.bounds.width, g.tabs.y + 31, 1, .line))
            var x = g.tabs.x
            for (i, t) in Tab.allCases.enumerated() {
                let w = Self.tabWidths[i]
                let r = Rect(x, g.tabs.y, w, 32)
                let value = id + ".tab." + t.rawValue
                list.text(t.label, r.x, r.y + 7, r.width, size: 13, ink: t == tab ? .text : .muted)
                if t == tab { list.commands.append(.line(r.x, r.y + 31, r.x + r.width, r.y + 31, 2, .text)) }
                if focused == value { list.commands.append(.roundedStroke(r.inset(-2), 4, 1.5, .accent)) }
                let h = ControlRegion<L.Action>(
                    r, .choose, value,
                    accessibility: .init(
                        label: t.label, role: .tab, pressed: t == tab, controlsID: id + ".panel." + t.rawValue),
                    keyboardID: id + ".tabs")
                list.hits.append(h)
                x += w + 20
            }
        }

        if let layer = tabLayer, let began = tabBegan, g.tabbed, nativeInputs.isEmpty {
            let progress = Self.easeOut(min(1, max(0, (lastTime - began) / 0.2)))
            list.commands.append(
                .layer(
                    .init(
                        id: layer.id, revision: layer.revision, width: layer.width, height: layer.height,
                        in: Rect(bounds.x, bounds.y - 4 * (1 - progress), bounds.width, bounds.height),
                        opacity: progress, commands: layer.commands)))
            var semantic = DrawingList<L.Action>(width: bounds.width, height: bounds.height)
            drawPanels(
                id: id, in: bounds, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &semantic)
            list.hits.append(contentsOf: semantic.hits)
        } else {
            drawPanels(id: id, in: bounds, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list)
        }
    }
    static func easeOut(_ x: Double) -> Double { UIFeedbackCurve.cssEaseOut.value(x) }
    mutating func prepareTabLayer(id: String, in bounds: Rect) {
        let key =
            "\(focusedID ?? "").\(bounds.width).\(bounds.height).\(tab).\(contentEpoch).\(hex.cursor).\(hex.selection?.start ?? -1).\(hex.selection?.end ?? -1).\(hex.revision).\(hex.query).\(hex.searchMode).\(hex.badQuery).\(hex.matchIndex).\(hex.matches.count).\(hex.goToText).\(hex.goToBad).\(hex.pane).\(hex.nibble).\(hex.focused).\(hex.logicalTop).\(hex.horizontal).\(hex.offsets).\(hex.inspectorOpen).\(hex.littleEndian).\(hex.copyNote ?? "").\(map.geometryRevision).\(map.mode).\(map.zoom?.start ?? -1).\(map.zoom?.end ?? -1).\(map.shownOffset ?? -1).\(strip.shownOffset ?? -1).\(strip.preview?.start ?? -1).\(strip.preview?.end ?? -1).\(strip.regionScroll).\(palette.fingerprint)"
        guard key != tabLayerKey else { return }
        tabLayerKey = key
        var source = DrawingList<ControlAction>(width: bounds.width, height: bounds.height)
        drawPanels(id: id, in: bounds, focused: focusedID, into: &source)
        var local = DrawingList<ControlAction>(width: bounds.width, height: bounds.height)
        UIFeedbackDrawing.append(
            source, dx: -bounds.x, dy: -bounds.y, interactive: false, clip: Rect(0, 0, bounds.width, bounds.height),
            into: &local)
        var fingerprint = UIContentFingerprint("binary.tab.panel")
        fingerprint.append(key)
        tabLayer = .init(
            id: "binary.tab." + buffer.identity + "." + tab.rawValue, revision: fingerprint.value, width: bounds.width,
            height: bounds.height, in: bounds, commands: local.commands)
    }
    private func drawPanels<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        guard let g = layout else { return }
        if !g.tabbed || tab == .map {
            map.draw(id: id + ".map", focused: focused, hovered: hovered, into: &list)
            if !g.tabbed {
                list.text("SECTIONS", g.sections.x, g.sections.y - 24, g.sections.width, size: 11, ink: .muted)
            }
            let largest = max(1, sections.map(\.size).max() ?? 1)
            for (i, s) in sections.enumerated() {
                let r = Rect(g.sections.x, g.sections.y + Double(i) * 38, g.sections.width, 38)
                let color = palette.sectionColor(i, sections: sections)
                let current = s.range.contains(cursor)
                let value = id + ".section.\(i)"
                if current { list.commands.append(.rounded(r, 4, .accent.opacity(0.08))) }
                list.commands.append(.ellipse(Rect(r.x + 8, r.y + 11, 6, 6), color))
                list.text(s.name, r.x + 22, r.y + 4, max(0, r.width - 96), size: 12, mono: true)
                list.commands.append(
                    .rightText(Rect(r.x + 22, r.y + 4, max(0, r.width - 30), 20), sectionLabels[i], 11, .muted, false))
                list.commands.append(
                    .rounded(
                        Rect(r.x + 22, r.y + 25, max(0, r.width - 30) * Double(max(0, s.size)) / Double(largest), 3),
                        1.5, color.opacity(0.45)))
                let h = ControlRegion<L.Action>(
                    r, .choose, value, accessibility: .init(label: s.name + ", " + sectionLabels[i], role: .button),
                    keyboardID: value)
                list.hits.append(h)
            }
            list.text(
                summaryText, g.summary.x, g.summary.y + 6, max(0, g.summary.width - (g.tabbed ? 110 : 0)), size: 12,
                ink: .muted)
        }
        if !g.tabbed || tab == .entropy {
            strip.draw(id: id + ".entropy", focused: focused, hovered: hovered, into: &list)
        }
        if g.tabbed, tab != .hex {
            UIControls.button(
                "Show in hex", in: Rect(g.summary.x + max(0, g.summary.width - 108), g.summary.y, 108, 30),
                variant: .secondary, state: .normal, action: .choose, value: id + ".showHex", into: &list)
        }
        if !g.tabbed || tab == .hex {
            hex.draw(
                id: id + ".hex", in: g.hex, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                highlights: highlights, into: &list)
        }
    }
}
