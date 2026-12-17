import Foundation

/// InlineDatePicker from pinned pickers.tsx1310–1357. Composes genuine native
/// segmented fields and the calendar; the source uses en-GB dd/mm/yyyy and
/// ASCII digits. The host owns native focus/edit transactions and announcements.
public struct UIInlineDatePicker: Sendable {
    public typealias Range = UIDateCalendar.Range
    public enum Mode: String, Sendable, CaseIterable { case date, range }
    public enum Owner: String, Sendable, CaseIterable { case from, to }
    public enum Effect: Sendable, Equatable {
        case changed(Range)
        case calendar(UIDateCalendar.Effect)
        case focusMode(Mode)
        case announce(String)
    }
    public internal(set) var value: Range, mode: Mode, from: UITypedDateField, to: UITypedDateField,
        calendar: UIDateCalendar
    public let defaultValue: Range, controlled: Bool
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    public private(set) var disabled = false, readOnly = false
    public private(set) var toPresented: Bool
    var effects: [Effect] = [], toPresence: UIFeedbackValue, toTravel: UIFeedbackValue, modePosition: UIFeedbackValue
    var preparedWidth = -1.0, coarse = false
    var captionKey = "", captionWidth = 0.0, countWidth = 0.0
    let modeWidth = UIFeedbackText.width("Date range", size: 12) * 2 + 48,
        clearWidth = UIFeedbackText.width(UIStrings.Action.clear, size: 12) + 24
    private var jump: UICalendarDate?

    public init(
        value: Range, defaultValue: Range = .init(), defaultMode: Mode = .date, today: UICalendarDate,
        minimum: UICalendarDate? = nil, maximum: UICalendarDate? = nil,
        isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil
    ) {
        self.init(
            initial: value, defaultValue: defaultValue, controlled: true, defaultMode: defaultMode, today: today,
            minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable)
    }
    public init(
        defaultValue: Range = .init(), defaultMode: Mode = .date, today: UICalendarDate, minimum: UICalendarDate? = nil,
        maximum: UICalendarDate? = nil, isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil
    ) {
        self.init(
            initial: defaultValue, defaultValue: defaultValue, controlled: false, defaultMode: defaultMode,
            today: today, minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable)
    }
    private init(
        initial: Range, defaultValue: Range, controlled: Bool, defaultMode: Mode, today: UICalendarDate,
        minimum: UICalendarDate?, maximum: UICalendarDate?, isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)?
    ) {
        value = initial
        self.defaultValue = defaultValue
        self.controlled = controlled
        mode = defaultMode
        let ordered = Self.ordered(initial)
        from = .init(
            value: ordered.start, seed: today, minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable)
        to = .init(
            value: ordered.end == ordered.start ? nil : ordered.end, seed: today, minimum: minimum, maximum: maximum,
            isDateUnavailable: isDateUnavailable)
        calendar = .init(
            selected: defaultMode == .date ? ordered.start : nil,
            range: defaultMode == .range ? Self.calendarRange(initial) : nil, month: ordered.start, today: today,
            minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable)
        toPresented = defaultMode == .range
        let t = defaultMode == .range ? 1.0 : 0.0
        toPresence = .init(t)
        toTravel = .init(t)
        modePosition = .init(t)
    }
    private static func ordered(_ value: Range) -> Range {
        if let a = value.start, let b = value.end { return a <= b ? .init(a, b) : .init(b, a) }
        let single = value.start ?? value.end
        return .init(single, single)
    }
    private static func calendarRange(_ value: Range) -> Range {
        let ordered = ordered(value)
        return .init(ordered.start, value.start != nil && value.start == value.end ? nil : ordered.end)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var orderedValue: Range { Self.ordered(value) }
    public var dayCount: Int {
        guard let a = orderedValue.start, let b = orderedValue.end else { return 0 }
        return a.distance(to: b) + 1
    }
    public var countCaption: String { dayCount == 0 ? "" : dayCount == 1 ? "Single day" : "\(dayCount) days" }
    public var selectionCaption: String {
        guard let a = orderedValue.start, let b = orderedValue.end else { return "No date selected" }
        func month(_ d: UICalendarDate) -> String { String(UIDateCalendar.monthNames[d.month - 1].prefix(3)) }
        if a == b { return "\(a.day) \(month(a)) \(a.year)" }
        if a.year == b.year, a.month == b.month { return "\(a.day)–\(b.day) \(month(b)) \(b.year)" }
        if a.year == b.year { return "\(a.day) \(month(a)) – \(b.day) \(month(b)) \(b.year)" }
        return "\(a.day) \(month(a)) \(a.year) – \(b.day) \(month(b)) \(b.year)"
    }
    public var isAnimating: Bool {
        visible
            && (from.segments.isAnimating || to.segments.isAnimating || calendar.isAnimating || toPresence.isAnimating
                || toTravel.isAnimating || modePosition.isAnimating)
    }
    public var nextDeadline: Double? { calendar.nextDeadline }
    public var toOpacity: Double { min(1, max(0, toPresence.value)) }
    public var toOffsetX: Double { reducedMotion ? 0 : -8 * (1 - toTravel.value) }
    public func model(_ owner: Owner) -> UIDateSegments { owner == .from ? from.segments : to.segments }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func configure(disabled: Bool = false, readOnly: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.disabled = disabled
        self.readOnly = readOnly
        from.configure(disabled: disabled, readOnly: readOnly, at: now)
        to.configure(disabled: disabled, readOnly: readOnly, at: now)
        if disabled || readOnly {
            calendar.cancelPointer()
            consumeCalendar(at: now)
        }
    }
    public mutating func constrain(
        minimum: UICalendarDate?, maximum: UICalendarDate?,
        isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        from.minimum = minimum
        from.maximum = maximum
        from.isDateUnavailable = isDateUnavailable
        to.minimum = minimum
        to.maximum = maximum
        to.isDateUnavailable = isDateUnavailable
        calendar.configure(minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable, at: now)
    }
    public mutating func setToday(_ today: UICalendarDate) { calendar.setToday(today) }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        let reduced = reducedMotion && !self.reducedMotion
        self.reducedMotion = reducedMotion
        from.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        to.advance(at: now, visible: visible && toPresented, reducedMotion: reducedMotion)
        calendar.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        consumeCalendar(at: now)
        if reduced, toPresence.isAnimating {
            let p = toPresence.value
            toPresence.reset(p)
            toPresence.retarget(
                mode == .range ? 1 : 0, at: now, duration: mode == .range ? 0.15 : 0.1, curve: .linear, snap: !visible)
        }
        toPresence.advance(at: now, snap: !visible)
        toTravel.advance(at: now, snap: !visible || reducedMotion)
        modePosition.advance(at: now, snap: !visible || reducedMotion)
        if mode == .date, !toPresence.isAnimating { toPresented = false }
    }
    public mutating func synchronize(value: Range, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard self.value != value else { return }
        let prior = selectionCaption
        self.value = value
        synchronizeChildren(at: now)
        if selectionCaption != prior {
            effects.append(.announce(selectionCaption + (countCaption.isEmpty ? "" : ", " + countCaption)))
        }
    }
    private mutating func synchronizeChildren(at now: Double) {
        let ordered = orderedValue
        from.synchronize(ordered.start, at: now)
        to.synchronize(ordered.start == ordered.end ? nil : ordered.end, at: now)
        if mode == .date {
            calendar.synchronize(selected: ordered.start, at: now)
        } else {
            calendar.synchronize(range: Self.calendarRange(value), at: now)
        }
    }
    private mutating func commit(_ proposed: Range, at now: Double) {
        // useControllable emits even when the owner keeps the same value.
        effects.append(.changed(proposed))
        if !controlled {
            let prior = selectionCaption
            value = proposed
            synchronizeChildren(at: now)
            if selectionCaption != prior {
                effects.append(.announce(selectionCaption + (countCaption.isEmpty ? "" : ", " + countCaption)))
            }
        }
    }
    private mutating func rebuildCalendar(month: UICalendarDate, at now: Double) {
        calendar.cancelPointer()
        for effect in calendar.takeEffects() { effects.append(.calendar(effect)) }
        calendar = .init(
            selected: mode == .date ? orderedValue.start : nil, range: mode == .range ? Self.calendarRange(value) : nil,
            month: month, today: calendar.today, minimum: calendar.minimum, maximum: calendar.maximum,
            isDateUnavailable: calendar.unavailable)
        calendar.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if preparedWidth >= 0 { calendar.prepare(width: preparedWidth, coarse: coarse, fillWidth: true) }
    }
    public mutating func setMode(_ mode: Mode, at now: Double) {
        guard accepts(now), !disabled, !readOnly, self.mode != mode else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        // Presence unmounts the To editor between modes. Clear its semantic
        // focus before the native hide callback, which arrives after mode flips.
        _ = to.edit(at: now) { $0.focus(nil, at: now) }
        self.mode = mode
        calendar.setSelection(
            selected: mode == .date ? orderedValue.start : nil, range: mode == .range ? Self.calendarRange(value) : nil,
            at: now)
        if mode == .date, let lo = orderedValue.start { commit(.init(lo, lo), at: now) }
        if mode == .range {
            to.synchronize(orderedValue.start == orderedValue.end ? nil : orderedValue.end, at: now, force: true)
        }
        toPresented = true
        toPresence.retarget(
            mode == .range ? 1 : 0, at: now,
            duration: reducedMotion ? (mode == .range ? 0.15 : 0.1) : (mode == .range ? 0.35 : 0.12),
            curve: reducedMotion ? .linear : (mode == .range ? .soft : .easeInOut), snap: !visible)
        toTravel.retarget(
            mode == .range ? 1 : 0, at: now, duration: mode == .range ? 0.35 : 0.12,
            curve: mode == .range ? .soft : .easeInOut, snap: !visible || reducedMotion)
        modePosition.retarget(
            mode == .range ? 1 : 0, at: now, duration: 0.35, curve: .spring, snap: !visible || reducedMotion)
        if !visible, mode == .date { toPresented = false }
    }
    @discardableResult public mutating func modeKey(
        _ key: UICompositeKey, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), !disabled, !readOnly, !modifiers.reservesNavigation else { return false }
        let next: Mode
        switch key {
        case .left, .right, .up, .down: next = mode == .date ? .range : .date
        case .home: next = .date
        case .end: next = .range
        case .enter, .space: next = mode
        default: return false
        }
        setMode(next, at: now)
        effects.append(.focusMode(next))
        return true
    }
    /// Return genuine segment edits for one native transaction. Null/incomplete
    /// drafts do not clear the outer selection, exactly like commitFrom/To.
    public mutating func edit(_ owner: Owner, at now: Double, _ action: (inout UIDateSegments) -> UIDateSegments.Event)
        -> [UIDateSegments.Effect]
    {
        guard accepts(now), owner == .from || mode == .range else { return [] }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let edits = owner == .from ? from.edit(at: now, action) : to.edit(at: now, action)
        var native: [UIDateSegments.Effect] = []
        for effect in edits {
            switch effect {
            case .segment(let segment): native.append(segment)
            case .change(let date):
                guard let date, !disabled, !readOnly else { continue }
                let lo = orderedValue.start
                let hi = orderedValue.end
                let proposed: Range
                if owner == .from {
                    proposed = .init(date, mode == .date || hi == nil || hi! < date ? date : hi)
                } else {
                    let start = lo ?? date
                    proposed = date < start ? .init(date, start) : .init(start, date)
                }
                commit(proposed, at: now)
                if jump != date {
                    jump = date
                    rebuildCalendar(month: date.startOfMonth, at: now)
                }
            }
        }
        return native
    }
    private mutating func consumeCalendar(at now: Double) {
        for effect in calendar.takeEffects() {
            switch effect {
            case .selected(let date): if !disabled && !readOnly { commit(.init(date, date), at: now) }
            case .rangeChanged(let range):
                if !disabled && !readOnly {
                    commit(range.end != nil ? range : .init(range.start, range.start), at: now)
                }
            default: effects.append(.calendar(effect))
            }
        }
    }
    /// Routes all calendar mouse/touch holds, drag, hover, keyboard and focus
    /// through the existing engine, then consumes its controlled proposals.
    public mutating func editCalendar(at now: Double, _ action: (inout UIDateCalendar) -> Void) {
        guard accepts(now), !disabled, !readOnly else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        action(&calendar)
        consumeCalendar(at: now)
    }
    @discardableResult public mutating func activate(
        _ control: UIDateCalendar.Control, shift: Bool = false, at now: Double
    ) -> Bool {
        var handled = false
        editCalendar(at: now) { handled = $0.activate(control, shift: shift, at: now) }
        return handled
    }
    @discardableResult public mutating func key(
        _ key: UIDateCalendar.Key, from control: UIDateCalendar.Control? = nil, shift: Bool = false, at now: Double
    ) -> Bool {
        var handled = false
        editCalendar(at: now) { handled = $0.key(key, from: control, shift: shift, at: now) }
        return handled
    }
    public mutating func clear(at now: Double) {
        guard accepts(now), !disabled, !readOnly, orderedValue.start != nil else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        commit(.init(), at: now)
    }
}
