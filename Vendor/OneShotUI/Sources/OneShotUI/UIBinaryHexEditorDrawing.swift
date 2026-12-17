import CoreText
import Foundation

extension UIBinaryHexEditor {
    private static let ch: Double = {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([StyledTextRun("0", .text)], size: 12, mono: true))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }()
    public func measuredHeight(width: Double, viewportWidth: Double, coarse: Bool = false) -> Double {
        let side = inspector == .side || (inspector == .auto && width >= 760)
        let shown = inspector != .none && (side || inspector == .bottom || inspectorOpen)
        let columns = width >= 1024 ? 3 : width >= 640 ? 2 : 1
        let toolbar = toolbarOn ? (width >= 650 ? (coarse ? 36.0 : 30.0) : (coarse ? 80.0 : 68.0)) + 8 : 0
        return toolbar + max(gridHeight, side && shown ? 382 : 0) + 8 + (width < 760 ? 48 : 24)
            + (shown && !side ? 12 + 32 + Double((15 + columns - 1) / columns) * 22 : 0)
    }
    public mutating func prepare(
        id: String, in bounds: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), UIBinaryGeometry.valid(bounds), UIBinaryGeometry.valid(viewport), bounds.width <= 1_000_000,
            bounds.height <= 1_000_000
        else { return }
        prefix = id
        self.coarse = coarse
        readableViewport = viewport
        let rowHeight = coarse ? 28.0 : 20.0
        let toolbarHeight = toolbarOn ? (bounds.width >= 650 ? (coarse ? 36.0 : 30.0) : (coarse ? 80.0 : 68.0)) : 0
        let gridY = bounds.y + toolbarHeight + (toolbarOn ? 8 : 0)
        let side = inspector == .side || (inspector == .auto && bounds.width >= 760)
        let shown = inspector != .none && (side || inspector == .bottom || inspectorOpen)
        let gridWidth = max(0, bounds.width - (side && shown ? 252 : 0))
        let grid = Rect(bounds.x, gridY, gridWidth, gridHeight)
        let rows = Rect(grid.x, grid.y + rowHeight, grid.width, max(rowHeight, grid.height - rowHeight))
        let totalRows = max(1, (buffer.count + bytesPerRow - 1) / bytesPerRow)
        let total = Double(totalRows) * rowHeight
        let extent = min(total, Self.maximumPhysicalScroll)
        let view = rows.height
        let ratio = total > extent ? (total - view) / max(1, extent - view) : 1
        let maximum = max(0, total - view)
        let gutter = 13 * Self.ch
        let text = textOverride ?? (bounds.width >= 480)
        let contentWidth =
            gutter + Double(bytesPerRow * 3 + (bytesPerRow - 1) / 8) * Self.ch
            + (text ? Double(bytesPerRow + 2) * Self.ch + 12 : 0)
        let status = Rect(
            bounds.x, grid.y + max(grid.height, side && shown ? 382 : 0) + 8, bounds.width, bounds.width < 760 ? 48 : 24
        )
        let inspectorRect =
            side
            ? Rect(grid.x + grid.width + 12, grid.y, 240, max(grid.height, 382))
            : Rect(
                bounds.x, status.y + status.height + 12, bounds.width,
                max(0, bounds.y + bounds.height - status.y - status.height - 12))
        let line = coarse ? 36.0 : 30.0
        let searchWidth = max(0, bounds.width - (bounds.width >= 650 ? 350 : 156))
        let search = Rect(bounds.x, bounds.y, searchWidth, line)
        let goTo = Rect(
            bounds.width >= 650 ? bounds.x + bounds.width - 184 : bounds.x,
            bounds.width >= 650 ? bounds.y : bounds.y + line + 8, min(124, bounds.width), line)
        layout = .init(
            bounds: bounds, toolbar: Rect(bounds.x, bounds.y, bounds.width, toolbarHeight), grid: grid, rows: rows,
            inspector: inspectorRect, status: status, search: search, goTo: goTo, contentWidth: contentWidth,
            gutter: gutter, ch: Self.ch, rowHeight: rowHeight, viewHeight: view, maximumTop: maximum,
            physicalExtent: extent, scrollRatio: ratio, inspectorSide: side, inspectorShown: shown, showText: text)
        logicalTop = min(maximum, max(0, logicalTop))
        horizontal = min(max(0, contentWidth - gridWidth), max(0, horizontal))
        let readable = grid.clipped(to: viewport)
        advance(at: now, visible: available && readable.width > 0 && readable.height > 0, reducedMotion: reducedMotion)
        if let drag = scrollbarDrag,
            scrollbars.first(where: { $0.axis == drag.axis }).map({
                let r = $0.track.clipped(to: viewport)
                return r.width > 0 && r.height > 0
            }) != true
        {
            cancelPointer(at: now)
        }
        if rowCacheSignature != "\(bytesPerRow).\(offsets).\(buffer.identity)" {
            rowCacheSignature = "\(bytesPerRow).\(offsets).\(buffer.identity)"
            rowCache = [:]
        }
        if preparedRows.isEmpty { reveal(cursor) }
        let first = max(0, Int(floor(logicalTop / rowHeight)) - 6)
        let last = min(totalRows - 1, Int(floor((logicalTop + view) / rowHeight)) + 6)
        preparedRows = []
        if first <= last {
            for row in first...last {
                if let cached = rowCache[row], cached.version == (rowVersions[row] ?? 0) {
                    preparedRows.append(cached)
                    continue
                }
                let start = row * bytesPerRow
                let end = min(buffer.count, start + bytesPerRow)
                let section = UIBinaryAlgorithms.section(at: start, in: sections)
                let address: UInt64? =
                    offsets == .virtualAddress
                    ? section?.virtualAddress.flatMap {
                        let delta = UInt64(max(0, start - (section?.offset ?? 0)))
                        let v = $0.addingReportingOverflow(delta)
                        return v.overflow ? nil : v.partialValue
                    } : nil
                let label =
                    address.map {
                        let s = String($0, radix: 16).uppercased()
                        return String(repeating: "0", count: max(0, 8 - s.count)) + s
                    } ?? UIBinaryAlgorithms.hex(start, width: 8)
                let cells = (start..<end).map { o -> Cell in
                    let b = byte(at: o)!
                    return .init(
                        offset: o, byte: b, hex: UIBinaryAlgorithms.hexBytes[Int(b)],
                        text: UIBinaryAlgorithms.printable(b) ? String(UnicodeScalar(b)) : ".",
                        kind: UIBinaryAlgorithms.classify(b), edited: patch[o] != nil)
                }
                let value = Row(index: row, label: label, cells: cells, version: rowVersions[row] ?? 0)
                preparedRows.append(value)
                rowCache[row] = value
            }
        }
        let retained = Set(preparedRows.map(\.index))
        rowCache = rowCache.filter { retained.contains($0.key) }
        fields =
            toolbarOn
            ? [
                .init(
                    id: id + ".search", label: "Search bytes", value: query,
                    placeholder: searchMode == .hex ? "7F 45 4C 46 or 48 ?? 89" : "Text to find", frame: search,
                    invalid: badQuery, generation: generation),
                .init(
                    id: id + ".goto", label: "Go to offset", value: goToText, placeholder: "Go to (hex)", frame: goTo,
                    invalid: goToBad, generation: generation),
            ] : []
        refreshInspector()
        refreshLabels()
    }
    mutating func reveal(_ offset: Int) {
        guard let g = layout else { return }
        let top = Double(max(0, offset) / bytesPerRow) * g.rowHeight
        if !(top >= logicalTop && top + g.rowHeight <= logicalTop + g.viewHeight) {
            let far = top < logicalTop - g.viewHeight || top > logicalTop + 2 * g.viewHeight
            logicalTop = min(
                g.maximumTop,
                max(0, far ? top - g.viewHeight / 3 : top < logicalTop ? top : top + g.rowHeight - g.viewHeight))
        }
        let c = max(0, offset) % bytesPerRow
        let left =
            pane == .hex
            ? g.gutter + Double(c * 3 + c / 8) * g.ch
            : g.gutter + Double(bytesPerRow * 3 + (bytesPerRow - 1) / 8 + 2 + c) * g.ch
        let right = left + (pane == .hex ? 3 : 1) * g.ch
        if left - horizontal < g.gutter {
            horizontal = max(0, left - g.gutter - 8)
        } else if right - horizontal > g.grid.width {
            horizontal = min(max(0, g.contentWidth - g.grid.width), right - g.grid.width + 8)
        }
    }
    @discardableResult public mutating func scroll(by dy: Double, horizontal dx: Double = 0, at now: Double)
        -> UIBinaryScrollResult
    {
        guard accepts(now), dy.isFinite, dx.isFinite, let g = layout, visible else {
            return .init(remainderVertical: dy.isFinite ? dy : 0, remainderHorizontal: dx.isFinite ? dx : 0)
        }
        lastTime = now
        menu = nil
        let y = min(g.maximumTop, max(0, logicalTop + dy))
        let x = min(max(0, g.contentWidth - g.grid.width), max(0, horizontal + dx))
        let cy = y - logicalTop
        let cx = x - horizontal
        logicalTop = y
        horizontal = x
        return .init(
            consumedVertical: cy, consumedHorizontal: cx, remainderVertical: dy - cy, remainderHorizontal: dx - cx)
    }
    public mutating func scrollPhysical(to value: Double, at now: Double) {
        guard accepts(now), value.isFinite, let g = layout else { return }
        lastTime = now
        let maximum = max(0, g.physicalExtent - g.viewHeight)
        let clamped = min(maximum, max(0, value))
        logicalTop = clamped >= maximum ? g.maximumTop : clamped <= 0 ? 0 : min(g.maximumTop, clamped * g.scrollRatio)
    }
    func hasMatch(at offset: Int) -> Bool {
        guard !matches.isEmpty, matchLength > 0 else { return false }
        var lo = 0
        var hi = matches.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if matches[mid] <= offset { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 && offset - matches[lo - 1] < matchLength
    }
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        highlights: [UIBinaryHighlight] = [], into list: inout L
    ) {
        guard let g = layout, g.bounds == bounds, !disposed else { return }
        func button(_ label: String, _ value: String, _ rect: Rect, _ enabled: Bool = true) {
            UIControls.button(
                label, in: rect, variant: .ghost,
                state: !enabled ? .disabled : focused == value ? .focused : hovered == value ? .hovered : .normal,
                action: .choose, value: value, into: &list)
        }
        if toolbarOn {
            for field in fields {
                list.commands.append(.rounded(field.frame, 6, .panel))
                list.commands.append(.roundedStroke(field.frame.inset(0.5), 6, 1, field.invalid ? .danger : .line))
                if !nativeInputs.contains(field.id) {
                    list.text(
                        field.value.isEmpty ? field.placeholder : field.value, field.contentFrame.x,
                        field.contentFrame.y, field.contentFrame.width, size: field.fontSize,
                        ink: field.value.isEmpty ? .muted : .text, mono: true)
                }
                let hit = ControlRegion<L.Action>(
                    field.frame, .choose, field.id, accessibility: .init(label: field.label, role: .group),
                    keyboardID: field.id)
                list.hits.append(hit)
            }
            let h = g.search.height
            let x = g.search.x + g.search.width + 4
            button("Hex", id + ".mode.hex", Rect(x, g.search.y, 36, h))
            button("Text", id + ".mode.text", Rect(x + 36, g.search.y, 38, h))
            button("↑", id + ".previous", Rect(x + 76, g.search.y, 26, h), !matches.isEmpty)
            button("↓", id + ".next", Rect(x + 104, g.search.y, 26, h), !matches.isEmpty)
            button("↶", id + ".undo", Rect(g.goTo.x + g.goTo.width + 4, g.goTo.y, 26, h), canUndo)
            button("↷", id + ".redo", Rect(g.goTo.x + g.goTo.width + 32, g.goTo.y, 26, h), canRedo)
            if !matchLabel.isEmpty {
                list.text(
                    matchLabel, g.goTo.x + g.goTo.width + 62, g.goTo.y + 7,
                    max(0, g.bounds.x + g.bounds.width - g.goTo.x - g.goTo.width - 62), size: 11,
                    ink: badQuery ? .danger : .muted)
            }
        }
        list.commands.append(.rounded(g.grid, 6, .panel))
        list.commands.append(.clipRounded(g.grid, 6))
        list.commands.append(.clip(g.rows))
        let currentMatch = matches.indices.contains(matchIndex) ? matches[matchIndex] : nil
        for row in preparedRows {
            let y = g.rows.y + Double(row.index) * g.rowHeight - logicalTop
            guard y + g.rowHeight > g.rows.y, y < g.rows.y + g.rows.height else { continue }
            for (column, cell) in row.cells.enumerated() {
                let hexColumn: Int = column * 3 + column / 8
                let textColumn: Int = bytesPerRow * 3 + (bytesPerRow - 1) / 8 + 2 + column
                let hex = Rect(g.grid.x + g.gutter + Double(hexColumn) * g.ch - horizontal, y, 3 * g.ch, g.rowHeight)
                let text = Rect(g.grid.x + g.gutter + Double(textColumn) * g.ch - horizontal, y, g.ch, g.rowHeight)
                let match = hasMatch(at: cell.offset)
                let selected = selection?.contains(cell.offset) == true
                let highlight = highlights.first { $0.range.contains(cell.offset) }
                let section = UIBinaryAlgorithms.section(at: cell.offset, in: sections)
                var background: Ink? =
                    selected
                    ? .accent.opacity(0.22)
                    : match
                        ? (currentMatch.map { cell.offset >= $0 && cell.offset < $0 + matchLength } == true
                            ? .warning.opacity(0.38) : .warning.opacity(0.16)) : highlight?.color.opacity(0.22)
                if background == nil, coloring == .section, let section, let index = sections.firstIndex(of: section) {
                    background = UIBinaryAlgorithms.sectionColor(index, sections: sections).opacity(0.16)
                }
                if let background {
                    list.commands.append(.rounded(hex, 3, background))
                    if g.showText { list.commands.append(.fill(text, background)) }
                }
                let ink: Ink =
                    coloring == .class
                    ? cell.kind == .null
                        ? .muted : cell.kind == .ascii ? .success : cell.kind == .control ? .accent : .syntaxString
                    : cell.kind == .null ? .muted : .text
                list.commands.append(.centerText(hex, cell.hex, 12, ink, true))
                if g.showText {
                    list.commands.append(
                        .centerText(
                            text, cell.text, 12,
                            cell.edited && UIBinaryAlgorithms.printable(cell.byte)
                                ? .accent : UIBinaryAlgorithms.printable(cell.byte) ? .text : .muted, true))
                }
                if cell.edited {
                    list.commands.append(
                        .line(
                            hex.x + g.ch / 2, hex.y + g.rowHeight - 3, hex.x + hex.width - g.ch / 2,
                            hex.y + g.rowHeight - 3, 2, .accent))
                }
                if cell.offset == cursor {
                    let active = pane == .hex ? hex : text
                    let other = pane == .hex ? text : hex
                    list.commands.append(
                        .roundedStroke(active.inset(0.75), 3, self.focused ? 1.5 : 1, self.focused ? .accent : .muted))
                    if g.showText {
                        let bottom = other.y + other.height - 1
                        list.commands.append(.line(other.x, bottom, other.x + other.width, bottom, 2, .muted))
                    }
                    if pane == .hex, nibble == 1 {
                        let x = hex.x + hex.width / 2
                        let y = hex.y + hex.height - 2
                        list.commands.append(.line(x, y, x + g.ch, y, 2, .accent))
                    }
                }
            }
            // Sticky gutter masks horizontally scrolled byte glyphs.
            list.commands.append(.fill(Rect(g.grid.x, y, g.gutter, g.rowHeight), .panel))
            list.text(
                row.label, g.grid.x + 12, y + (g.rowHeight - 19.2) / 2, max(0, g.gutter - 20), size: 12, ink: .muted,
                mono: true)
        }
        list.commands.append(.unclip)
        list.commands.append(.fill(Rect(g.grid.x, g.grid.y, g.grid.width, g.rowHeight), .panel))
        for c in 0..<bytesPerRow {
            let rect = Rect(
                g.grid.x + g.gutter + Double(c * 3 + c / 8) * g.ch - horizontal, g.grid.y, 3 * g.ch, g.rowHeight)
            list.commands.append(.centerText(rect, UIBinaryAlgorithms.hexBytes[c], 11, .muted, true))
        }
        list.commands.append(.fill(Rect(g.grid.x, g.grid.y, g.gutter, g.rowHeight), .panel))
        list.text(
            offsets == .virtualAddress ? "Address" : "Offset", g.grid.x + 12, g.grid.y + 2, g.gutter - 12, size: 11,
            ink: .muted)
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.grid.inset(0.5), 6, 1, focused == id + ".grid" ? .accent : .line))
        var surface = ControlRegion<L.Action>(
            g.grid, .choose, id + ".grid",
            accessibility: .init(label: "Hex editor, \(buffer.count) bytes", role: .group))
        surface.keyboardID = surface.value
        surface.accessibility.help =
            "Arrows move; Shift selects; type to overwrite. Tab switches hex and text. Ctrl G goes to an offset; Ctrl F searches."
        list.hits.append(surface)
        if sections.contains(where: { $0.virtualAddress != nil }) {
            list.hits.append(
                .init(
                    Rect(g.grid.x, g.grid.y, g.gutter, g.rowHeight), .choose, id + ".offsets",
                    accessibility: .init(
                        label: offsets == .offset ? "Show addresses" : "Show file offsets", role: .button)))
        }
        drawScrollbars(id: id, focused: focused, hovered: hovered, into: &list)
        list.text(
            copyNote.map { statusText + " · " + $0 } ?? statusText, g.status.x, g.status.y, g.status.width, size: 11,
            ink: .muted, mono: true)
        if g.bounds.width < 480 { button("Text column", id + ".text", Rect(g.status.x, g.status.y + 22, 96, 24)) }
        if inspector == .auto, !g.inspectorSide {
            button("Data inspector", id + ".inspector", Rect(g.status.x + 104, g.status.y + 22, 116, 24))
        }
        if g.inspectorShown {
            list.text(
                "Data inspector 0x" + UIBinaryAlgorithms.hex(cursor), g.inspector.x, g.inspector.y,
                max(0, g.inspector.width - 76), size: 12)
            button("LE", id + ".le", Rect(g.inspector.x + max(0, g.inspector.width - 72), g.inspector.y, 34, 24))
            button("BE", id + ".be", Rect(g.inspector.x + max(0, g.inspector.width - 36), g.inspector.y, 34, 24))
            let columns = g.inspectorSide ? 1 : g.inspector.width >= 1024 ? 3 : g.inspector.width >= 640 ? 2 : 1
            let rows = (inspectorRows.count + columns - 1) / columns
            let w = g.inspector.width / Double(columns)
            for (i, row) in inspectorRows.enumerated() {
                let column = i / rows
                let index = i % rows
                let x = g.inspector.x + Double(column) * w
                let y = g.inspector.y + 30 + Double(index) * 22
                list.text(row.0, x, y, min(58, w), size: 11, ink: .muted)
                list.text(row.1, x + 60, y, max(0, w - 64), size: 11, mono: true)
            }
        }
    }
}

enum UIBinaryGeometry {
    static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite) && r.width >= 0
            && r.height >= 0
    }
}
