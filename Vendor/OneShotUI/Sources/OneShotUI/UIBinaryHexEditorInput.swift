import Foundation

extension UIBinaryHexEditor {
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), !isComposing else { return false }
        let mod = modifiers.contains(.command) || modifiers.contains(.control)
        let shift = modifiers.contains(.shift)
        let alt = modifiers.contains(.option)
        if isEditing {
            if focused == prefix + ".search", key == .enter {
                jumpMatch(backward: shift, at: now)
                return true
            }
            if focused == prefix + ".goto", key == .enter { return commitGoTo(at: now) }
            if focused == prefix + ".search" || focused == prefix + ".goto", key == .escape {
                effects.append(.focus(id: prefix + ".grid", selectAll: false))
                return true
            }
            return false
        }
        if scrollbarKey(key, focused: focused, at: now, modifiers: modifiers) { return true }
        guard focused == prefix + ".grid", visible else { return false }
        if mod, !alt {
            switch key.lowercased() {
            case "g":
                effects.append(.focus(id: prefix + ".goto", selectAll: true))
                return true
            case "f":
                effects.append(.focus(id: prefix + ".search", selectAll: true))
                return true
            case "z":
                if shift { redo(at: now) } else { undo(at: now) }
                return true
            case "y":
                redo(at: now)
                return true
            case "a":
                lastTime = now
                anchor = 0
                selectionTo(buffer.count > 0 ? .init(0, buffer.count) : nil)
                return true
            case "c":
                copy(at: now)
                return true
            default: break
            }
        }
        var next: Int?
        switch key {
        case .arrowLeft: next = cursor - 1
        case .arrowRight: next = cursor + 1
        case .arrowUp: next = cursor >= bytesPerRow ? cursor - bytesPerRow : cursor
        case .arrowDown: next = cursor + bytesPerRow < buffer.count ? cursor + bytesPerRow : cursor
        case .pageUp:
            next =
                cursor - max(1, Int(floor((layout?.viewHeight ?? gridHeight) / Double(coarse ? 28 : 20))) - 1)
                * bytesPerRow
        case .pageDown:
            next =
                cursor + max(1, Int(floor((layout?.viewHeight ?? gridHeight) / Double(coarse ? 28 : 20))) - 1)
                * bytesPerRow
        case .home: next = mod ? 0 : cursor - cursor % bytesPerRow
        case .end:
            next = mod ? buffer.count - 1 : min(buffer.count - 1, cursor - cursor % bytesPerRow + bytesPerRow - 1)
        case .backspace: next = cursor - (nibble == 1 ? 0 : 1)
        case .tab:
            guard showText, !alt, !mod else { return false }
            if !shift, pane == .hex {
                lastTime = now
                pane = .text
                nibble = 0
                reveal(cursor)
                return true
            }
            if shift, pane == .text {
                lastTime = now
                pane = .hex
                reveal(cursor)
                return true
            }
            return false
        case .escape:
            guard selection != nil else { return false }
            lastTime = now
            selectionTo(nil)
            return true
        default: break
        }
        if let next {
            goTo(next, extend: shift && key != .backspace, at: now)
            announceCursor()
            return true
        }
        guard !mod, !alt, key.utf8.count == 1, buffer.count > 0, let code = key.utf8.first else { return false }
        if readOnly {
            if code >= 32 && code <= 126 { effects.append(.announcement(UIStrings.Status.readOnly)) }
            return false
        }
        if pane == .hex {
            guard let digit = UIBinaryAlgorithms.hexDigit(code), let previous = byte(at: cursor) else { return false }
            let value = nibble == 0 ? UInt8(digit << 4) | (previous & 15) : (previous & 240) | UInt8(digit)
            _ = overwrite([(cursor, value)], at: now)
            selectionTo(nil)
            if nibble == 0 {
                nibble = 1
            } else {
                nibble = 0
                if cursor < buffer.count - 1 {
                    anchor = cursor + 1
                    cursorTo(cursor + 1)
                    reveal(cursor)
                }
            }
        } else {
            guard code >= 32, code <= 126 else { return false }
            _ = overwrite([(cursor, code)], at: now)
            selectionTo(nil)
            if cursor < buffer.count - 1 {
                anchor = cursor + 1
                cursorTo(cursor + 1)
                reveal(cursor)
            }
        }
        refreshLabels()
        refreshInspector()
        return true
    }
    mutating func announceCursor() {
        guard let value = byte(at: cursor) else { return }
        effects.append(
            .announcement(
                "Offset 0x" + UIBinaryAlgorithms.hex(cursor) + ": " + UIBinaryAlgorithms.hexBytes[Int(value)]
                    + (UIBinaryAlgorithms.section(at: cursor, in: sections).map { ", " + $0.name } ?? "")))
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), visible else { return false }
        if let menu, menu.items.contains(where: { $0.id == value }) {
            return activateMenu(generation: menu.generation, itemID: value, at: now)
        }
        switch value {
        case prefix + ".search": effects.append(.focus(id: value, selectAll: false))
        case prefix + ".goto": effects.append(.focus(id: value, selectAll: false))
        case prefix + ".grid": effects.append(.focus(id: value, selectAll: false))
        case prefix + ".mode.hex": setQuery(query, mode: .hex, at: now)
        case prefix + ".mode.text": setQuery(query, mode: .text, at: now)
        case prefix + ".previous": jumpMatch(backward: true, at: now)
        case prefix + ".next": jumpMatch(at: now)
        case prefix + ".undo": undo(at: now)
        case prefix + ".redo": redo(at: now)
        case prefix + ".offsets":
            let next: Offsets = offsets == .offset ? .virtualAddress : .offset
            if controlledOffsets == nil {
                offsets = next
                rowCache = [:]
            }
            effects.append(.offsetsChange(next))
        case prefix + ".text":
            textOverride = !showText
            rowCache = [:]
        case prefix + ".inspector": inspectorOpen.toggle()
        case prefix + ".le":
            littleEndian = true
            refreshInspector()
        case prefix + ".be":
            littleEndian = false
            refreshInspector()
        default: return false
        }
        lastTime = now
        return true
    }
    public mutating func openContextMenu(x: Double, y: Double, at now: Double) -> Bool {
        guard accepts(now), visible, x.isFinite, y.isFinite, menuSequence < UInt64.max, let layout else { return false }
        lastTime = now
        let cell = cell(atX: x, y: y)
        let at = cell?.offset
        if let cell, !(selection?.contains(cell.offset) ?? false) {
            anchor = cell.offset
            selectionTo(nil)
            cursorTo(cell.offset)
            pane = cell.pane
            nibble = 0
        }
        var commands: [(String, Command, Bool, Bool)] = [
            ("Copy as hex", .copy(.hex), true, false), ("Copy as C array", .copy(.c), true, false),
            ("Copy as Base64", .copy(.base64), true, false), ("Copy as text", .copy(.text), true, false),
            (UIStrings.Action.selectAll, .selectAll, true, false),
        ]
        if let at, at != cursor { commands.append(("Select from cursor to here", .selectFromCursor(at), true, false)) }
        if let section = UIBinaryAlgorithms.section(at: at ?? cursor, in: sections),
            let index = sections.firstIndex(of: section)
        {
            commands.append(("Select " + section.name, .selectSection(index), true, false))
        }
        let decoded = UIBinaryAlgorithms.decode(
            UIBinaryBuffer(getBytes(in: .init(cursor, min(buffer.count, cursor + 4)))), at: 0,
            littleEndian: littleEndian)
        if let target = decoded.u32,
            UIBinaryAlgorithms.parseOffset(UIBinaryAlgorithms.hex(Int(target)), size: buffer.count, sections: sections)
                != nil
        {
            commands.append(
                ("Go to u32 at cursor (0x" + UIBinaryAlgorithms.hex(Int(target)) + ")", .goToU32, true, false))
        }
        if !readOnly {
            commands += [(UIStrings.Action.undo, .undo, canUndo, false), ("Redo", .redo, canRedo, false)]
            if !patch.isEmpty { commands.append(("Revert all edits", .revert, true, true)) }
        }
        menuSequence += 1
        let items = commands.enumerated().map {
            MenuItem(
                id: prefix + ".menu.\($0.offset)", title: $0.element.0, command: $0.element.1, enabled: $0.element.2,
                destructive: $0.element.3)
        }
        let anchor = Rect(
            min(layout.grid.x + layout.grid.width, max(layout.grid.x, x)),
            min(layout.grid.y + layout.grid.height, max(layout.grid.y, y)), 1, 1)
        let request = Menu(generation: menuSequence, anchor: anchor, items: items)
        menu = request
        effects.append(.contextMenu(request))
        return true
    }
    @discardableResult public mutating func activateMenu(generation: UInt64, itemID: String, at now: Double) -> Bool {
        guard accepts(now), let menu, menu.generation == generation,
            let item = menu.items.first(where: { $0.id == itemID && $0.enabled })
        else { return false }
        self.menu = nil
        lastTime = now
        switch item.command {
        case .copy(let format): copy(format, at: now)
        case .selectAll:
            anchor = 0
            selectionTo(buffer.count > 0 ? .init(0, buffer.count) : nil)
        case .selectFromCursor(let offset):
            selectionTo(.init(min(cursor, offset), max(cursor, offset) + 1))
            cursorTo(offset)
        case .selectSection(let index):
            guard sections.indices.contains(index) else { return false }
            select(sections[index].range, at: now)
        case .goToU32:
            if let value = UIBinaryAlgorithms.decode(
                UIBinaryBuffer(getBytes(in: .init(cursor, min(buffer.count, cursor + 4)))), at: 0,
                littleEndian: littleEndian
            ).u32,
                let offset = UIBinaryAlgorithms.parseOffset(
                    UIBinaryAlgorithms.hex(Int(value)), size: buffer.count, sections: sections)
            {
                goTo(offset, at: now)
            }
        case .undo: undo(at: now)
        case .redo: redo(at: now)
        case .revert: revert(at: now)
        case .find: effects.append(.focus(id: prefix + ".search", selectAll: true))
        case .goTo: effects.append(.focus(id: prefix + ".goto", selectAll: true))
        }
        return true
    }
    @discardableResult public mutating func pointerDown(
        x: Double, y: Double, shift: Bool = false, touch: Bool = false, button: Int = 0, at now: Double
    ) -> Bool {
        guard accepts(now), visible, x.isFinite, y.isFinite else { return false }
        if beginScrollbar(x: x, y: y, button: button, at: now) { return true }
        guard let cell = cell(atX: x, y: y) else { return false }
        if button == 2 { return openContextMenu(x: x, y: y, at: now) }
        guard button == 0 else { return false }
        lastTime = now
        pane = cell.pane
        goTo(cell.offset, extend: shift, at: now)
        effects.append(.focus(id: prefix + ".grid", selectAll: false))
        if !touch {
            dragAnchor = anchor
            effects.append(.capturePointer(true))
        }
        return !touch
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at now: Double) -> Bool {
        if dragScrollbar(x: x, y: y, at: now) { return true }
        guard accepts(now), visible, x.isFinite, y.isFinite, let anchor = dragAnchor, let layout else { return false }
        lastTime = now
        if y < layout.rows.y {
            logicalTop = max(0, logicalTop - layout.rowHeight)
        } else if y > layout.rows.y + layout.rows.height - 4 {
            logicalTop = min(layout.maximumTop, logicalTop + layout.rowHeight)
        }
        if let cell = cell(atX: x, y: min(layout.rows.y + layout.rows.height - 1, max(layout.rows.y, y))) {
            selectionTo(.init(min(anchor, cell.offset), max(anchor, cell.offset) + 1))
            cursorTo(cell.offset)
        }
        return true
    }
    public mutating func pointerUp(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if dragAnchor != nil || scrollbarDrag != nil {
            dragAnchor = nil
            scrollbarDrag = nil
            effects.append(.capturePointer(false))
        }
    }
    public mutating func cancelPointer(at now: Double) { pointerUp(at: now) }
    public func cell(atX x: Double, y: Double) -> (offset: Int, pane: Pane)? {
        guard x.isFinite, y.isFinite, let g = layout, g.rows.contains(x, y), !rejectsScrollbarCell(atX: x, y: y),
            x >= g.grid.x + g.gutter
        else { return nil }
        let row = Int(floor((y - g.rows.y + logicalTop) / g.rowHeight))
        guard row >= 0, row <= max(0, buffer.count - 1) / bytesPerRow else { return nil }
        let local = x - g.grid.x + horizontal - g.gutter
        for c in 0..<bytesPerRow {
            let left = Double(c * 3 + c / 8) * g.ch
            if local >= left, local < left + 3 * g.ch {
                let o = row * bytesPerRow + c
                return o < buffer.count ? (o, .hex) : nil
            }
        }
        let textLeft = Double(bytesPerRow * 3 + (bytesPerRow - 1) / 8 + 2) * g.ch
        if g.showText, local >= textLeft, local < textLeft + Double(bytesPerRow) * g.ch {
            let o = row * bytesPerRow + Int((local - textLeft) / g.ch)
            return o < buffer.count ? (o, .text) : nil
        }
        return nil
    }
}

public struct UIBinaryScrollResult: Sendable, Equatable {
    public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
    public init(
        consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
        remainderHorizontal: Double = 0
    ) {
        self.consumedVertical = consumedVertical
        self.consumedHorizontal = consumedHorizontal
        self.remainderVertical = remainderVertical
        self.remainderHorizontal = remainderHorizontal
    }
}
