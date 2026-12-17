import Foundation

/// Controlled Gregorian Calendar from pickers.tsx495–747. Date arithmetic is
/// civil, never a Foundation instant; the host injects today and owns effects.
public struct UIDateCalendar: Sendable {
    public struct Range: Sendable, Equatable {
        public let start, end: UICalendarDate?
        public init(_ start: UICalendarDate? = nil, _ end: UICalendarDate? = nil) {
            self.start = start
            self.end = end
        }
    }
    public enum Control: Sendable, Hashable {
        case previous, next
        case caption(Int)
        case day(UICalendarDate)
        case quick(UIMonthYearPicker.Control)
    }
    public enum Key: Sendable, Equatable {
        case left, right, up, down, home, end, pageUp, pageDown, enter, space, escape, tab, backtab
    }
    public enum Effect: Sendable, Equatable {
        case selected(UICalendarDate)
        case rangeChanged(Range)
        case monthChanged(UICalendarDate)
        case focus(Control)
        case capturePointer(Bool)
    }
    public private(set) var selected: UICalendarDate?, range: Range?, month, today, dayFocus: UICalendarDate
    public private(set) var minimum, maximum: UICalendarDate?, numberOfMonths: Int, quick: UIMonthYearPicker?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, revision = 0
    var layoutRevision = 0
    public private(set) var announcement = "", keyboardMode = false, wantsFocus: Bool
    public private(set) var controlFocus: Control?
    var unavailable: (@Sendable (UICalendarDate) -> Bool)?
    var effects: [Effect] = [], hoveredDay: UICalendarDate?, anchor: UICalendarDate?, quickPanel = 0, direction = 0
    var slide = UIFeedbackValue(1), outgoing: Layout?, outgoingAt: Double?, popAt: Double?, prepared: Layout?,
        preparedWidth = -1.0, preparedCoarse = false, preparedStacked = false, preparedFillWidth = false,
        preparedRevision = -1
    private struct Drag: Sendable { var end: Int, anchor: UICalendarDate?, moved = false }
    private struct Hold: Sendable { let day: UICalendarDate, x, y, deadline: Double }
    private var drag: Drag?, hold: Hold?, justDragged = false
    public init(
        selected: UICalendarDate? = nil, range: Range? = nil, month: UICalendarDate? = nil, today: UICalendarDate,
        minimum: UICalendarDate? = nil, maximum: UICalendarDate? = nil,
        isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil, numberOfMonths: Int = 1, autoFocus: Bool = false
    ) {
        self.selected = selected
        self.range = range
        self.today = today
        self.minimum = minimum
        self.maximum = maximum
        unavailable = isDateUnavailable
        self.numberOfMonths = min(3, max(1, numberOfMonths))
        wantsFocus = autoFocus
        let seed = selected ?? range?.start ?? month ?? today
        if let minimum, seed < minimum {
            dayFocus = minimum
        } else if let maximum, seed > maximum {
            dayFocus = maximum
        } else {
            dayFocus = seed
        }
        self.month = (month ?? selected ?? range?.start ?? today).startOfMonth
        self.month = Self.firstMonth(self.month, count: self.numberOfMonths)
        announcement = Self.caption(self.month)
    }
    private static func firstMonth(_ value: UICalendarDate, count: Int) -> UICalendarDate {
        min(value.startOfMonth, UICalendarDate.maximum.startOfMonth.addingMonths(1 - count)!)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var isRange: Bool { range != nil }
    public var isDragging: Bool { drag != nil }
    public var hasPendingHold: Bool { hold != nil }
    public var nextDeadline: Double? { hold?.deadline }
    public var isAnimating: Bool { visible && (slide.isAnimating || outgoingAt != nil || popAt != nil) }
    public var canPrevious: Bool { month > UICalendarDate.minimum.startOfMonth && (minimum.map { $0 < month } ?? true) }
    public var canNext: Bool {
        guard let end = month.addingMonths(numberOfMonths) else { return false }
        return maximum.map { $0 >= end } ?? true
    }
    public var tabDay: UICalendarDate { isShown(dayFocus) ? dayFocus : month }
    public var contentSize: (width: Double, height: Double) {
        (prepared?.bounds.width ?? 0, prepared?.bounds.height ?? 0)
    }
    public var monthOpacity: Double { min(1, max(0, slide.value)) }
    public var monthOffset: Double { reducedMotion ? 0 : Double(direction) * 40 * (1 - slide.value) }
    public var quickPicker: UIMonthYearPicker? { quick }
    public var focused: Control { quick.map { .quick($0.focus) } ?? .day(tabDay) }
    public func isShown(_ date: UICalendarDate) -> Bool {
        date >= month && month.distance(to: date) >= 0 && (month.addingMonths(numberOfMonths).map { date < $0 } ?? true)
    }
    public func isUnavailable(_ date: UICalendarDate) -> Bool {
        (minimum.map { date < $0 } ?? false) || (maximum.map { date > $0 } ?? false) || (unavailable?(date) ?? false)
    }
    public func clamped(_ date: UICalendarDate) -> UICalendarDate {
        if let minimum, date < minimum { return minimum }
        if let maximum, date > maximum { return maximum }
        return date
    }
    private func rendered(_ date: UICalendarDate) -> Bool {
        if isShown(date) { return true }
        let start = month.ordinal - month.weekdayMonday
        return numberOfMonths == 1 && date.ordinal >= start && date.ordinal < start + 42
    }
    public var previewEnd: UICalendarDate? {
        range?.end
            ?? range?.start.flatMap { start in
                let probe = hoveredDay ?? (keyboardMode ? dayFocus : nil)
                return probe.flatMap { $0 > start ? $0 : nil }
            }
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    private mutating func requestFocus(_ control: Control) {
        controlFocus = control
        if effects.last != .focus(control) { effects.append(.focus(control)) }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        let becameReduced = reducedMotion && !self.reducedMotion
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        slide.advance(at: now, snap: !visible)
        if becameReduced, slide.isAnimating {
            let value = slide.value
            slide.reset(value)
            slide.retarget(1, at: now, duration: 0.15, curve: .linear, snap: !visible)
        }
        if !visible {
            outgoing = nil
            outgoingAt = nil
            popAt = nil
            cancelPointer()
        }
        if let at = outgoingAt, now - at >= (reducedMotion ? 0.1 : 0.2) {
            outgoing = nil
            outgoingAt = nil
        }
        if let at = popAt, reducedMotion || now - at >= 0.3 { popAt = nil }
        if let pending = hold, now >= pending.deadline, visible {
            hold = nil
            beginDrag(pending.day)
        }
    }
    public mutating func blur() {
        wantsFocus = false
        keyboardMode = false
        hoveredDay = nil
        revision += 1
        cancelPointer()
    }
    public mutating func setToday(_ date: UICalendarDate) {
        guard today != date else { return }
        today = date
        revision += 1
    }
    public mutating func constrain(
        minimum: UICalendarDate?, maximum: UICalendarDate?,
        isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil
    ) {
        self.minimum = minimum
        self.maximum = maximum
        unavailable = isDateUnavailable
        revision += 1
    }
    public mutating func configure(
        minimum: UICalendarDate?, maximum: UICalendarDate?,
        isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil, numberOfMonths: Int? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        constrain(minimum: minimum, maximum: maximum, isDateUnavailable: isDateUnavailable)
        if let numberOfMonths {
            self.numberOfMonths = min(3, max(1, numberOfMonths))
            month = Self.firstMonth(month, count: self.numberOfMonths)
        }
        if quick != nil {
            quick!.constrain(
                minimum: UIYearMonth(year: (minimum ?? .minimum).year, month: (minimum ?? .minimum).month),
                maximum: UIYearMonth(year: (maximum ?? .maximum).year, month: (maximum ?? .maximum).month))
        }
    }
    /// Switch the rendered single/range selection without remounting the grid.
    /// Inline compositions preserve the browsed month, quick view and day focus.
    public mutating func setSelection(selected: UICalendarDate? = nil, range: Range? = nil, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard self.selected != selected || self.range != range else { return }
        self.selected = selected
        self.range = range
        revision += 1
    }
    public mutating func synchronize(selected: UICalendarDate?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard self.selected != selected else { return }
        self.selected = selected
        revision += 1
        if let selected {
            showMonth(of: selected, at: now)
            popAt = visible && !reducedMotion ? now : nil
        }
    }
    public mutating func synchronize(range: Range, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard self.range != range else { return }
        self.range = range
        revision += 1
    }
    public mutating func show(month: UICalendarDate, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let next = Self.firstMonth(month, count: numberOfMonths)
        guard next != self.month else { return }
        outgoing = prepared
        outgoingAt = visible ? now : nil
        direction = next > self.month ? 1 : -1
        self.month = next
        revision += 1
        slide.reset(visible ? 0 : 1)
        slide.retarget(
            1, at: now, duration: reducedMotion ? 0.15 : 0.3, curve: reducedMotion ? .linear : .soft, snap: !visible)
        announcement = (0..<numberOfMonths).compactMap { next.addingMonths($0).map(Self.caption) }.joined(
            separator: ", ")
        effects.append(.monthChanged(next))
        if wantsFocus, quick == nil { requestFocus(.day(tabDay)) }
    }
    private mutating func showMonth(of date: UICalendarDate, at now: Double) {
        guard !isShown(date) else { return }
        show(
            month: date < month ? date.startOfMonth : (date.startOfMonth.addingMonths(1 - numberOfMonths) ?? .minimum),
            at: now)
    }
    @discardableResult public mutating func focus(_ control: Control, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch control {
        case .day(let date):
            dayFocus = date
            showMonth(of: date, at: now)
        case .caption(let panel): guard (0..<numberOfMonths).contains(panel) else { return false }
        case .previous: guard canPrevious else { return false }
        case .next: guard canNext else { return false }
        case .quick(let control): guard quick?.focus(control) == true else { return false }
        }
        requestFocus(control)
        return true
    }
    @discardableResult public mutating func activate(_ control: Control, shift: Bool = false, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch control {
        case .previous:
            guard quick == nil, canPrevious, let previous = month.addingMonths(-1) else { return false }
            controlFocus = control
            show(month: previous, at: now)
            return true
        case .next:
            guard quick == nil, canNext, let next = month.addingMonths(1) else { return false }
            controlFocus = control
            show(month: next, at: now)
            return true
        case .caption(let panel):
            guard (0..<numberOfMonths).contains(panel), let shown = month.addingMonths(panel) else { return false }
            quickPanel = panel
            var picker = UIMonthYearPicker(
                month: UIYearMonth(year: shown.year, month: shown.month),
                minimum: UIYearMonth(year: (minimum ?? .minimum).year, month: (minimum ?? .minimum).month),
                maximum: UIYearMonth(year: (maximum ?? .maximum).year, month: (maximum ?? .maximum).month),
                today: UIYearMonth(year: today.year, month: today.month)!)
            _ = picker.open()
            quick = picker
            requestFocus(.quick(picker.focus))
            return true
        case .quick(let control):
            guard quick != nil else { return false }
            let result = quick!.activate(control)
            return handleQuick(result, at: now)
        case .day(let date):
            guard quick == nil, rendered(date) else { return false }
            if justDragged {
                justDragged = false
                return true
            }
            let from = tabDay
            dayFocus = date
            controlFocus = .day(date)
            showMonth(of: date, at: now)
            requestFocus(.day(date))
            revision += 1
            guard !isUnavailable(date) else { return true }
            guard let range else {
                effects.append(.selected(date))
                return true
            }
            if shift, range.start != nil {
                extend(to: date, from: from)
                return true
            }
            anchor = nil
            effects.append(
                .rangeChanged(
                    range.start == nil || range.end != nil || date < range.start!
                        ? Range(date) : Range(range.start, date)))
            return true
        }
    }
    private mutating func handleQuick(_ result: UIMonthYearPicker.Result, at now: Double) -> Bool {
        switch result {
        case .ignored: return false
        case .closed:
            quick = nil
            wantsFocus = true
            requestFocus(.day(tabDay))
            return true
        case .changed:
            if let quick { requestFocus(.quick(quick.focus)) }
            return true
        case .selected(.month(let ym)):
            guard let chosen = UICalendarDate(year: ym.year, month: ym.month, day: 1) else { return false }
            let day = min(dayFocus.day, UICalendarDate.daysInMonth(year: chosen.year, month: chosen.month))
            dayFocus = clamped(UICalendarDate(year: chosen.year, month: chosen.month, day: day)!)
            show(month: chosen.addingMonths(-quickPanel) ?? .minimum, at: now)
            quick = nil
            wantsFocus = true
            requestFocus(.day(tabDay))
            return true
        case .selected(.year): return false
        }
    }
    @discardableResult public mutating func key(
        _ key: Key, from control: Control? = nil, shift: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if key == .tab || key == .backtab { return false }
        if quick != nil {
            let mapped: UIMonthYearPicker.Key
            switch key {
            case .left: mapped = .left
            case .right: mapped = .right
            case .up: mapped = .up
            case .down: mapped = .down
            case .home: mapped = .home
            case .end: mapped = .end
            case .pageUp: mapped = .pageUp
            case .pageDown: mapped = .pageDown
            case .enter: mapped = .enter
            case .space: mapped = .space
            case .escape: mapped = .escape
            default: return false
            }
            let result = quick!.key(mapped)
            return handleQuick(result, at: now)
        }
        let source = control ?? controlFocus ?? .day(tabDay)
        if key == .enter || key == .space { return activate(source, shift: shift, at: now) }
        guard case .day(let sourceDay) = source else { return false }
        let from = sourceDay
        let next: UICalendarDate?
        switch key {
        case .left: next = from.addingDays(-1)
        case .right: next = from.addingDays(1)
        case .up: next = from.addingDays(-7)
        case .down: next = from.addingDays(7)
        case .home: next = from.addingDays(-from.weekdayMonday)
        case .end: next = from.addingDays(6 - from.weekdayMonday)
        case .pageUp: next = from.addingMonths(shift ? -12 : -1)
        case .pageDown: next = from.addingMonths(shift ? 12 : 1)
        default: return false
        }
        let target = clamped(
            next ?? (key == .left || key == .up || key == .home || key == .pageUp ? .minimum : .maximum))
        wantsFocus = true
        keyboardMode = true
        hoveredDay = nil
        dayFocus = target
        controlFocus = .day(target)
        showMonth(of: target, at: now)
        requestFocus(.day(target))
        revision += 1
        if shift, key != .pageUp, key != .pageDown { extend(to: target, from: from) }
        return true
    }
    private mutating func extend(to date: UICalendarDate, from: UICalendarDate) {
        guard let range, !isUnavailable(date) else { return }
        if anchor == nil || (anchor != range.start && anchor != range.end) {
            anchor =
                range.start != nil && range.end != nil
                ? (from == range.start ? range.end : range.start) : (range.start ?? from)
        }
        guard let anchor else { return }
        effects.append(.rangeChanged(date < anchor ? Range(date, anchor) : Range(anchor, date)))
    }
    public mutating func hover(_ day: UICalendarDate?) {
        let next = day.flatMap { isUnavailable($0) ? nil : $0 }
        guard next != hoveredDay else { return }
        hoveredDay = next
        revision += 1
    }
    @discardableResult public mutating func pointerDown(
        on day: UICalendarDate, x: Double, y: Double, touch: Bool = false, shift: Bool = false, button: Int = 0,
        at now: Double
    ) -> Bool {
        guard accepts(now), x.isFinite, y.isFinite, isRange, !shift, button == 0, !isUnavailable(day), quick == nil,
            rendered(day)
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !touch || isRangeEnd(day) {
            beginDrag(day)
            return true
        }
        hold = Hold(day: day, x: x, y: y, deadline: now + 0.42)
        return false
    }
    private func isRangeEnd(_ day: UICalendarDate) -> Bool {
        range?.start != nil && range?.end != nil && (range?.start == day || range?.end == day)
    }
    private mutating func beginDrag(_ day: UICalendarDate) {
        drag = isRangeEnd(day) ? Drag(end: range?.start == day ? 0 : 1, anchor: nil) : Drag(end: 1, anchor: day)
        effects.append(.capturePointer(true))
    }
    public mutating func pointerMove(over day: UICalendarDate?, x: Double, y: Double, at now: Double) {
        guard accepts(now), x.isFinite, y.isFinite else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let preview = previewEnd
        keyboardMode = false
        if preview != previewEnd { revision += 1 }
        if let hold, hypot(x - hold.x, y - hold.y) > 8 { self.hold = nil }
        guard var drag, let day, !isUnavailable(day), let range else { return }
        if let anchor = drag.anchor {
            guard drag.moved || day != anchor else { return }
            drag.moved = true
            effects.append(.rangeChanged(day < anchor ? Range(day, anchor) : Range(anchor, day)))
        } else {
            drag.moved = true
            let a = drag.end == 0 ? day : range.start
            let b = drag.end == 1 ? day : range.end
            if let a, let b, a > b {
                drag.end = drag.end == 0 ? 1 : 0
                effects.append(.rangeChanged(Range(b, a)))
            } else {
                effects.append(.rangeChanged(Range(a, b)))
            }
        }
        self.drag = drag
    }
    public mutating func pointerUp(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        hold = nil
        if let drag {
            justDragged = drag.moved
            effects.append(.capturePointer(false))
        }
        drag = nil
    }
    public mutating func cancelPointer() {
        hold = nil
        if drag != nil { effects.append(.capturePointer(false)) }
        drag = nil
        justDragged = false
    }
    public func id(for control: Control, id: String = "calendar") -> String {
        switch control {
        case .previous: return id + ".previous"
        case .next: return id + ".next"
        case .caption(let panel): return id + ".caption.\(panel)"
        case .day(let day): return id + ".day." + day.id
        case .quick(let control): return quick?.id(for: control, prefix: id + ".quick") ?? id + ".quick"
        }
    }
    public func control(for value: String, id: String = "calendar") -> Control? {
        if let quick { return quick.control(for: value, prefix: id + ".quick").map(Control.quick) }
        if value == id + ".previous" { return .previous }
        if value == id + ".next" { return .next }
        if value == id + ".days" { return .day(tabDay) }
        if value.hasPrefix(id + ".caption."), let panel = Int(value.dropFirst((id + ".caption.").count)),
            (0..<numberOfMonths).contains(panel)
        {
            return .caption(panel)
        }
        if value.hasPrefix(id + ".day."),
            let day = UICalendarDate(iso8601: String(value.dropFirst((id + ".day.").count))), rendered(day)
        {
            return .day(day)
        }
        return nil
    }
    public func navigationStops(id: String = "calendar") -> [String: String] {
        if let quick { return [id + ".quick.tiles": quick.id(for: .tile(quick.focusedTile), prefix: id + ".quick")] }
        return [id + ".days": self.id(for: .day(tabDay), id: id)]
    }
    /// Keep the roving stop at its actual panel position in DOM/source order;
    /// collapsing a composite at its first cell would precede later captions.
    public func navigationCandidates<Action: UIControlAction>(_ hits: [ControlRegion<Action>], id: String = "calendar")
        -> [ControlRegion<Action>]
    {
        let prefix = quick == nil ? id + ".day." : id + ".quick.tile."
        let target =
            quick.map { $0.id(for: .tile($0.focusedTile), prefix: id + ".quick") } ?? self.id(for: .day(tabDay), id: id)
        return hits.compactMap { hit in
            guard hit.value.hasPrefix(prefix) else { return hit }
            guard hit.value == target else { return nil }
            // Keyboard-only copy: page clipping and aria-disabled metadata may
            // remove pointer input, but the remembered tile still accepts Tab.
            // The host reveals rect(for:) on entry; activation still checks off.
            var stop = hit
            stop.accessibility.only = false
            stop.accessibility.enabled = true
            stop.accessibility.hidden = false
            return stop
        }
    }
    static let
        monthNames = [
            "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
            "November", "December",
        ], weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    public static func caption(_ month: UICalendarDate) -> String { monthNames[month.month - 1] + " \(month.year)" }
    public static func dayLabel(_ date: UICalendarDate) -> String {
        weekdays[date.weekdayMonday] + ", \(date.day) " + monthNames[date.month - 1] + " \(date.year)"
    }
}
