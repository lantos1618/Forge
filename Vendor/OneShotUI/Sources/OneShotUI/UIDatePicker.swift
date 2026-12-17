import Foundation

/// DatePicker's field, Calendar, Today/Clear and180ms pick-close contract.
/// The host schedules nextDeadline and renders the popup after card clips.
public struct UIDatePicker: Sendable {
    public enum Focus: Sendable, Equatable {
        case trigger
        case calendar(UIDateCalendar.Control)
        case today, clear
    }
    public enum Effect: Sendable, Equatable {
        case changed(UICalendarDate?)
        case focus(Focus)
        case openChanged(Bool)
        case capturePointer(Bool)
    }
    public struct Popup: Sendable {
        public let bounds, calendar, today, clear: Rect
        public let opacity, scale, offsetY: Double, needsPageReveal: Bool
    }
    public private(set) var value: UICalendarDate?, calendar: UIDateCalendar
    public let placeholder: String, controlled: Bool
    public private(set) var isOpen = false, isPresented = false
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    public var disabled = false, readOnly = false, required = false, invalid = false
    private var effects: [Effect] = [], closeAt: Double?, presence = UIFeedbackValue(0), travel = UIFeedbackValue(0),
        displayMotion = UIFeedbackValue(1), sideIsTop: Bool?, needsReveal = false, requestedOpen = false
    private var coarse = false, stacked = false, availableWidth = 0.0, displayCache: String
    public init(
        value: UICalendarDate? = nil, controlled: Bool = false, today: UICalendarDate, minimum: UICalendarDate? = nil,
        maximum: UICalendarDate? = nil, isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil,
        numberOfMonths: Int = 1, placeholder: String = "Pick a date"
    ) {
        self.value = value
        self.controlled = controlled
        self.placeholder = placeholder
        displayCache = value.map(Self.display) ?? placeholder
        calendar = UIDateCalendar(
            selected: value, today: today, minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable,
            numberOfMonths: numberOfMonths, autoFocus: true)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public var display: String { displayCache }
    public var serialized: String { disabled ? "" : value?.id ?? "" }
    public var isAnimating: Bool {
        visible && (presence.isAnimating || travel.isAnimating || displayMotion.isAnimating || calendar.isAnimating)
    }
    public var nextDeadline: Double? { [closeAt, calendar.nextDeadline].compactMap { $0 }.min() }
    public var contentSize: (width: Double, height: Double) {
        (calendar.contentSize.width + 24, calendar.contentSize.height + 73)
    }
    public var validationMessage: String? {
        if let value {
            if let min = calendar.minimum, value < min { return UIStrings.Validation.chooseOrLater(Self.long(min)) }
            if let max = calendar.maximum, value > max { return UIStrings.Validation.chooseOrEarlier(Self.long(max)) }
            if calendar.isUnavailable(value) { return UIStrings.Validation.dateUnavailable }
        }
        return required && value == nil ? UIStrings.Validation.fillOutField : nil
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func setToday(_ today: UICalendarDate) { calendar.setToday(today) }
    public mutating func hover(_ day: UICalendarDate?) { calendar.hover(day) }
    @discardableResult public mutating func focus(_ control: UIDateCalendar.Control, at now: Double) -> Bool {
        guard accepts(now), isOpen else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let accepted = calendar.focus(control, at: now)
        consume(at: now)
        return accepted
    }
    public func navigationCandidates<Action: UIControlAction>(_ hits: [ControlRegion<Action>], id: String)
        -> [ControlRegion<Action>]
    { calendar.navigationCandidates(hits, id: id + ".calendar") }
    public mutating func synchronize(value: UICalendarDate?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard self.value != value else { return }
        self.value = value
        refreshDisplay(at: now)
        calendar.synchronize(selected: value, at: now)
        consume(at: now)
    }
    public mutating func prepare(availableWidth: Double, coarse: Bool = false, stacked: Bool = false) {
        guard availableWidth.isFinite, availableWidth >= 0 else { return }
        self.availableWidth = availableWidth
        self.coarse = coarse
        self.stacked = stacked
        calendar.prepare(width: max(0, availableWidth - 24), coarse: coarse, stacked: stacked)
        if (requestedOpen && !disabled && !readOnly) != isOpen {
            changeOpen(requestedOpen, at: lastTime, returnFocus: false, preserveIntent: true)
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        let reduced = reducedMotion && !self.reducedMotion
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        presence.advance(at: now, snap: !visible)
        displayMotion.advance(at: now, snap: !visible)
        if reduced, presence.isAnimating {
            let p = presence.value
            presence.reset(p)
            presence.retarget(
                isOpen ? 1 : 0, at: now, duration: isOpen ? 0.15 : 0.1, curve: isOpen ? .linear : .easeInOut,
                snap: !visible)
        }
        if reducedMotion { travel.reset(1) } else { travel.advance(at: now, snap: !visible) }
        if (requestedOpen && !disabled && !readOnly) != isOpen {
            changeOpen(requestedOpen, at: now, returnFocus: false, preserveIntent: true)
        }
        if reduced, displayMotion.isAnimating {
            let p = displayMotion.value
            displayMotion.reset(p)
            displayMotion.retarget(1, at: now, duration: 0.15, curve: .linear, snap: !visible)
        }
        calendar.advance(at: now, visible: visible && isPresented, reducedMotion: reducedMotion)
        consume(at: now)
        if let closeAt, now >= closeAt {
            self.closeAt = nil
            changeOpen(false, at: now, returnFocus: true)
        }
        if !isOpen, !presence.isAnimating, presence.value == 0 {
            isPresented = false
            sideIsTop = nil
            calendar.advance(at: now, visible: false, reducedMotion: reducedMotion)
        }
    }
    public mutating func setOpen(_ open: Bool, at now: Double, returnFocus: Bool = false) {
        guard accepts(now), !open || (!disabled && !readOnly) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        changeOpen(open, at: now, returnFocus: returnFocus)
    }
    private mutating func changeOpen(_ requested: Bool, at now: Double, returnFocus: Bool, preserveIntent: Bool = false)
    {
        if !preserveIntent { requestedOpen = requested }
        let open = requestedOpen && !disabled && !readOnly
        guard open != isOpen else { return }
        let mount = !isPresented
        isOpen = open
        if open {
            if mount {
                calendar = UIDateCalendar(
                    selected: value, today: calendar.today, minimum: calendar.minimum, maximum: calendar.maximum,
                    isDateUnavailable: calendar.unavailable, numberOfMonths: calendar.numberOfMonths, autoFocus: true)
                calendar.advance(at: now, visible: visible, reducedMotion: reducedMotion)
                calendar.prepare(width: max(0, availableWidth - 24), coarse: coarse, stacked: stacked)
                presence.reset(0)
                travel.reset(reducedMotion ? 1 : 0)
            }
            isPresented = true
            sideIsTop = nil
            needsReveal = false
            if mount { effects.append(.focus(.calendar(.day(calendar.tabDay)))) }
        } else {
            calendar.cancelPointer()
            if returnFocus { effects.append(.focus(.trigger)) }
        }
        presence.retarget(
            open ? 1 : 0, at: now, duration: reducedMotion ? (open ? 0.15 : 0.1) : (open ? 0.3 : 0.12),
            curve: open ? (reducedMotion ? .linear : .spring) : .easeInOut, snap: !visible)
        if reducedMotion {
            travel.reset(1)
        } else {
            travel.retarget(
                open ? 1 : 0, at: now, duration: open ? 0.3 : 0.12, curve: open ? .spring : .easeInOut, snap: !visible)
        }
        effects.append(.openChanged(open))
        if !open, !visible { isPresented = false }
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        closeAt = nil
        setOpen(false, at: now)
        advance(at: now, visible: false, reducedMotion: reducedMotion)
    }
    private mutating func commit(_ value: UICalendarDate?, close: Bool, at now: Double) {
        effects.append(.changed(value))
        if !controlled {
            let changed = self.value != value
            self.value = value
            if changed { refreshDisplay(at: now) }
            calendar.synchronize(selected: value, at: now)
        }
        if close { closeAt = now + 0.18 }
    }
    private mutating func refreshDisplay(at now: Double) {
        displayCache = value.map(Self.display) ?? placeholder
        displayMotion.reset(visible ? 0 : 1)
        displayMotion.retarget(
            1, at: now, duration: reducedMotion ? 0.15 : 0.3, curve: reducedMotion ? .linear : .spring, snap: !visible)
    }
    private mutating func consume(at now: Double) {
        let next = calendar.takeEffects()
        for effect in next {
            switch effect {
            case .selected(let date): commit(date, close: true, at: now)
            case .focus(let control): effects.append(.focus(.calendar(control)))
            case .capturePointer(let capture): effects.append(.capturePointer(capture))
            default: break
            }
        }
    }
    @discardableResult public mutating func activate(
        _ control: UIDateCalendar.Control, shift: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard isOpen, !disabled, !readOnly else { return false }
        let changed = calendar.activate(control, shift: shift, at: now)
        consume(at: now)
        return changed
    }
    @discardableResult public mutating func key(
        _ key: UIDateCalendar.Key, from control: UIDateCalendar.Control? = nil, shift: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard isOpen, !disabled, !readOnly else { return false }
        if key == .escape, calendar.quickPicker == nil {
            setOpen(false, at: now, returnFocus: true)
            return true
        }
        let handled = calendar.key(key, from: control, shift: shift, at: now)
        lastTime = now
        consume(at: now)
        return handled
    }
    public mutating func selectToday(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard isOpen, !disabled, !readOnly, !calendar.isUnavailable(calendar.today) else { return }
        commit(calendar.today, close: true, at: now)
    }
    public mutating func clear(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard isOpen, !disabled, !readOnly, value != nil else { return }
        commit(nil, close: false, at: now)
    }
    public mutating func preparePopup(anchor: Rect, viewport: Rect) -> Popup? {
        guard isPresented,
            [anchor.x, anchor.y, anchor.width, anchor.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite)
        else { return nil }
        if sideIsTop == nil {
            let h = contentSize.height
            let down = viewport.y + viewport.height - 8 - anchor.y - anchor.height
            let up = anchor.y - viewport.y - 8
            sideIsTop = h + 6 > down && h + 8 <= up
            needsReveal = h + 6 > down && h + 8 > up
        }
        return popup(anchor: anchor, viewport: viewport)
    }
    public mutating func acknowledgePageReveal() { needsReveal = false }
    public func popup(anchor: Rect, viewport: Rect) -> Popup? {
        guard isPresented, let top = sideIsTop else { return nil }
        let size = contentSize
        let x = max(viewport.x + 8, min(viewport.x + viewport.width - 8 - size.width, anchor.x))
        let y = top ? anchor.y - 8 - size.height : anchor.y + anchor.height + 6
        let bounds = Rect(x, y, size.width, size.height)
        let cal = Rect(x + 12, y + 12, calendar.contentSize.width, calendar.contentSize.height)
        let buttonY = cal.y + cal.height + 17
        return Popup(
            bounds: bounds, calendar: cal, today: Rect(x + 12, buttonY, 64, 32),
            clear: Rect(x + size.width - 76, buttonY, 64, 32), opacity: min(1, max(0, presence.value)),
            scale: 0.97 + 0.03 * travel.value, offsetY: (top ? 4.0 : -4) * (1 - travel.value),
            needsPageReveal: needsReveal)
    }
    public func drawTrigger<L: ControlDrawing>(
        id: String, in bounds: Rect, label: String? = nil, focused: Bool = false, hovered: Bool = false,
        into list: inout L
    ) {
        UIControls.field(
            in: bounds, state: disabled ? .disabled : (focused ? .focused : (hovered ? .hovered : .normal)),
            invalid: invalid || validationMessage != nil, into: &list)
        let icon = Rect(bounds.x + 12, bounds.y + (bounds.height - 15) / 2, 15, 15)
        list.commands.append(.icon(icon, .calendar, .muted))
        list.text(
            display, bounds.x + 35,
            bounds.y + (bounds.height - 20) / 2 + (reducedMotion ? 0 : 4 * (1 - displayMotion.value)),
            max(0, bounds.width - 47), size: 13,
            ink: (value == nil || disabled ? Ink.muted : .text).opacity(min(1, max(0, displayMotion.value))))
        var hit = ControlRegion<L.Action>(
            bounds, .choose, id,
            accessibility: .init(
                label: (label.map { $0 + ", " } ?? "") + display,
                help: validationMessage ?? (readOnly ? UIStrings.Status.readOnly : nil), role: .popup,
                enabled: !disabled, expanded: isOpen && !readOnly))
        if disabled { hit.accessibility.only = true }
        list.hits.append(hit)
    }
    public func drawPopup<L: ControlDrawing>(
        id: String, anchor: Rect, viewport: Rect, focused: Focus? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let p = popup(anchor: anchor, viewport: viewport) else { return }
        var local = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
        local.commands.append(.backdrop(p.bounds, 8, 1))
        local.commands.append(.rounded(p.bounds, 8, .panel))
        local.commands.append(.roundedStroke(p.bounds.inset(0.5), 8, 1, .line))
        local.commands.append(.clip(p.bounds))
        let dialog = ControlRegion<L.Action>(
            p.bounds, .choose, id + ".dialog",
            accessibility: .init(label: UIStrings.Accessibility.chooseDate, role: .group, only: true))
        local.hits.append(dialog)
        let calendarFocus: UIDateCalendar.Control?
        if case .calendar(let control)? = focused { calendarFocus = control } else { calendarFocus = nil }
        calendar.draw(id: id + ".calendar", in: p.calendar, focused: calendarFocus, hovered: hovered, into: &local)
        local.commands.append(
            .line(
                p.bounds.x + 12, p.calendar.y + p.calendar.height + 8, p.bounds.x + p.bounds.width - 12,
                p.calendar.y + p.calendar.height + 8, 1, .line))
        for (value, label, rect, enabled, focus) in [
            (id + ".today", UIStrings.Action.today, p.today, !calendar.isUnavailable(calendar.today), Focus.today),
            (id + ".clear", UIStrings.Action.clear, p.clear, self.value != nil, Focus.clear),
        ] {
            UIControls.button(
                label, in: rect, variant: .ghost,
                state: !enabled ? .disabled : (focused == focus ? .focused : (hovered == value ? .hovered : .normal)),
                action: .choose, value: value, into: &local)
            if !enabled {
                let hit = ControlRegion<L.Action>(
                    rect, .choose, value, accessibility: .init(label: label, enabled: false, only: true))
                local.hits.append(hit)
            }
        }
        local.commands.append(.unclip)
        for index in local.hits.indices
        where local.hits[index].value != id + ".dialog" && local.hits[index].accessibility.parentID == nil {
            local.hits[index].accessibility.parentID = id + ".dialog"
        }
        UIFeedbackDrawing.append(
            local, dy: p.offsetY, scale: p.scale,
            anchor: .init(p.bounds.x + p.bounds.width / 2, p.bounds.y + p.bounds.height / 2), opacity: p.opacity,
            interactive: isOpen && !disabled && !readOnly, clip: viewport, into: &list)
    }
    private static func long(_ date: UICalendarDate) -> String {
        "\(date.day) " + UIDateCalendar.monthNames[date.month - 1] + " \(date.year)"
    }
    private static func display(_ date: UICalendarDate) -> String {
        String(UIDateCalendar.weekdays[date.weekdayMonday].prefix(3)) + ", \(date.day) "
            + String(UIDateCalendar.monthNames[date.month - 1].prefix(3)) + " \(date.year)"
    }
}
