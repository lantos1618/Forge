import Foundation

extension UIInlineDatePicker {
    public struct Layout: Sendable {
        public let bounds, mode, from, calendar, footer, caption, count, clear: Rect
        public let to, arrow: Rect?
    }
    public struct NativeField: Sendable {
        public let owner: Owner, id, label: String, bounds: Rect, opacity, offsetX: Double
    }
    public var contentSize: (width: Double, height: Double) {
        let g = geometry()
        return (max(0, preparedWidth), g?.bounds.height ?? 0)
    }
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        preparedWidth = width
        self.coarse = coarse
        let key = selectionCaption + "|" + countCaption
        if captionKey != key {
            captionKey = key
            captionWidth = UIFeedbackText.width(selectionCaption, size: 13)
            countWidth = UIFeedbackText.width(countCaption, size: 12)
        }
        calendar.prepare(width: width, coarse: coarse, fillWidth: true)
        let wrap = width < 308
        let fromWidth = toPresented && !wrap ? max(0, (width - 8) / 2) : width
        from.prepare(width: fromWidth, coarse: coarse)
        to.prepare(width: max(0, (wrap ? width : fromWidth) - 22), coarse: coarse)
    }
    private func geometry() -> Layout? {
        guard preparedWidth >= 0 else { return nil }
        let width = preparedWidth
        let modeHeight = coarse ? 36.0 : 28
        let fieldHeight = coarse ? 40.0 : 36
        let wrap = width < 308
        let fromWidth = toPresented && !wrap ? max(0, (width - 8) / 2) : width
        let fromRect = Rect(0, modeHeight + 12, fromWidth, fieldHeight)
        let wrapperX = wrap ? 0 : fromWidth + 8
        let wrapperY = fromRect.y + (wrap ? fieldHeight + 8 : 0)
        let wrapperWidth = wrap ? width : fromWidth
        let toRect = toPresented ? Rect(wrapperX + 22, wrapperY, max(0, wrapperWidth - 22), fieldHeight) : nil
        let arrow = toPresented ? Rect(wrapperX, wrapperY + (fieldHeight - 14) / 2, 14, 14) : nil
        let fieldBottom = toPresented ? max(fromRect.y + fieldHeight, wrapperY + fieldHeight) : fromRect.y + fieldHeight
        let calendarRect = Rect(0, fieldBottom + 12, calendar.contentSize.width, calendar.contentSize.height)
        let footerY = calendarRect.y + calendarRect.height + 12
        let buttonHeight = coarse ? 36.0 : 28
        let tailWidth = clearWidth + (countCaption.isEmpty ? 0 : countWidth + 8)
        let footerWrap = captionWidth + 10 + tailWidth > width
        let tailY = footerY + (footerWrap ? 24 : 0)
        let tailX = max(0, width - tailWidth)
        let footerHeight = (footerWrap ? 24 : 0) + buttonHeight
        return .init(
            bounds: Rect(0, 0, width, footerY + footerHeight), mode: Rect(0, 0, min(width, modeWidth), modeHeight),
            from: fromRect, calendar: calendarRect, footer: Rect(0, footerY, width, footerHeight),
            caption: Rect(0, footerY, max(0, footerWrap ? width : width - tailWidth - 10), 20),
            count: Rect(tailX, tailY + (buttonHeight - 20) / 2, countWidth, 20),
            clear: Rect(max(0, width - clearWidth), tailY, min(width, clearWidth), buttonHeight), to: toRect,
            arrow: arrow)
    }
    public func layout(in rect: Rect) -> Layout? {
        guard rect.width == preparedWidth, let g = geometry() else { return nil }
        func r(_ a: Rect) -> Rect { Rect(rect.x + a.x, rect.y + a.y, a.width, a.height) }
        return .init(
            bounds: r(g.bounds), mode: r(g.mode), from: r(g.from), calendar: r(g.calendar), footer: r(g.footer),
            caption: r(g.caption), count: r(g.count), clear: r(g.clear), to: g.to.map(r), arrow: g.arrow.map(r))
    }
    /// Native adapters consume the existing UIDateSegments model/descriptors;
    /// only the mounted interactive To field is a real Tab stop during Presence.
    public func nativeFields(id: String, in rect: Rect) -> [NativeField] {
        guard let g = layout(in: rect) else { return [] }
        var fields = [
            NativeField(
                owner: .from, id: id + ".from", label: mode == .date ? "Date" : "From date", bounds: g.from, opacity: 1,
                offsetX: 0)
        ]
        if mode == .range, let to = g.to {
            fields.append(
                .init(owner: .to, id: id + ".to", label: "To date", bounds: to, opacity: toOpacity, offsetX: toOffsetX))
        }
        return fields
    }
    public func modeID(id: String) -> String { id + ".mode." + mode.rawValue }
    public func navigationCandidates<Action: UIControlAction>(_ hits: [ControlRegion<Action>], id: String)
        -> [ControlRegion<Action>]
    {
        calendar.navigationCandidates(hits, id: id + ".calendar").filter { hit in
            if hit.value.hasSuffix(".padding") && hit.value.hasPrefix(id + ".") { return false }
            if hit.value.hasPrefix(id + ".mode.") { return !disabled && hit.value == modeID(id: id) }
            return true
        }
    }
    @discardableResult public mutating func activate(_ value: String, id: String, shift: Bool = false, at now: Double)
        -> Bool
    {
        guard acceptsAction(now) else { return false }
        if value == id + ".mode.date" {
            setMode(.date, at: now)
            return true
        }
        if value == id + ".mode.range" {
            setMode(.range, at: now)
            return true
        }
        if value == id + ".clear", orderedValue.start != nil {
            clear(at: now)
            return true
        }
        guard let control = calendar.control(for: value, id: id + ".calendar") else { return false }
        return activate(control, shift: shift, at: now)
    }
    private func acceptsAction(_ now: Double) -> Bool { now.isFinite && now >= lastTime && !disabled && !readOnly }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, hovered: String? = nil, nativeEditors: Bool = false,
        into list: inout L
    ) {
        guard let g = layout(in: rect) else { return }
        let group = ControlRegion<L.Action>(
            g.mode, .choose, id + ".mode",
            accessibility: .init(label: "Pick one date or a range", role: .radioGroup, only: true))
        list.hits.append(group)
        let firstMode = list.hits.count
        UIControls.segments(
            ["Date", "Date range"], selected: mode == .date ? 0 : 1, in: g.mode,
            values: [id + ".mode.date", id + ".mode.range"],
            focused: focused == id + ".mode.date" ? 0 : focused == id + ".mode.range" ? 1 : nil,
            position: modePosition.value, into: &list)
        for i in firstMode..<list.hits.count {
            list.hits[i].accessibility.role = .radio
            list.hits[i].accessibility.checked = list.hits[i].value == modeID(id: id)
            list.hits[i].accessibility.parentID = id + ".mode"
            if disabled || readOnly {
                list.hits[i].accessibility.only = true
                list.hits[i].accessibility.enabled = false
            }
        }
        from.segments.draw(
            id: id + ".from", label: mode == .date ? "Date" : "From date", in: g.from, nativeEditors: nativeEditors,
            into: &list)
        if let target = g.to, let arrow = g.arrow {
            var local = DrawingList<L.Action>(width: rect.width, height: g.bounds.height)
            local.commands.append(.icon(arrow, .chevronRight, .muted))
            to.segments.draw(
                id: id + ".to", label: "To date", in: target, nativeEditors: nativeEditors && mode == .range,
                into: &local)
            UIFeedbackDrawing.append(
                local, dx: toOffsetX, opacity: toOpacity, interactive: mode == .range && !disabled, clip: g.bounds,
                into: &list)
        }
        let firstCalendar = list.hits.count
        calendar.draw(
            id: id + ".calendar", in: g.calendar,
            focused: focused.flatMap { calendar.control(for: $0, id: id + ".calendar") }, hovered: hovered, into: &list)
        if disabled || readOnly {
            for i in firstCalendar..<list.hits.count {
                list.hits[i].accessibility.only = true
                list.hits[i].accessibility.enabled = false
            }
        }
        let footer = ControlRegion<L.Action>(
            g.footer, .choose, id + ".selection",
            accessibility: .init(
                label: selectionCaption + (countCaption.isEmpty ? "" : ", " + countCaption), role: .group, only: true))
        list.hits.append(footer)
        list.commands.append(
            .styledText(g.caption, [StyledTextRun(selectionCaption, .text, style: TextStyle(bold: true))], 13, false))
        if !countCaption.isEmpty { list.text(countCaption, g.count.x, g.count.y, g.count.width, size: 12, ink: .muted) }
        let enabled = orderedValue.start != nil && !disabled && !readOnly
        UIControls.button(
            UIStrings.Action.clear, in: g.clear, variant: .ghost,
            state: !enabled
                ? .disabled : focused == id + ".clear" ? .focused : hovered == id + ".clear" ? .hovered : .normal,
            action: .choose, value: id + ".clear", into: &list)
        if !enabled {
            let hit = ControlRegion<L.Action>(
                g.clear, .choose, id + ".clear",
                accessibility: .init(label: UIStrings.Action.clear, enabled: false, only: true))
            list.hits.append(hit)
        }
    }
}
