import Foundation

/// Scheduler from scheduler.tsx1...511/629...663, OneShot UI v0.13 commit
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Dates are local civil days;
/// start/duration are floating wall-clock hours, never epoch-second durations.
public struct UICalendarScheduler: Sendable {
    public enum View: String, CaseIterable, Sendable, Codable, Hashable {
        case day
        case threeDay = "3day"
        case week, month, year
        public var label: String {
            switch self {
            case .day: return "Day"
            case .threeDay: return "3 days"
            case .week: return "Week"
            case .month: return "Month"
            case .year: return "Year"
            }
        }
        public var span: Int { self == .week ? 7 : self == .threeDay ? 3 : 1 }
        public var isGrid: Bool { self == .day || self == .threeDay || self == .week }
    }
    public struct Event: Sendable, Equatable, Codable, Identifiable {
        public var id: String, date: UICalendarDate, start, duration: Double, title: String, color: Ink,
            attendees: [String]
        public init(
            id: String, date: UICalendarDate, start: Double, duration: Double, title: String, color: Ink = .accent,
            attendees: [String] = []
        ) {
            self.id = id
            self.date = date
            self.start = start
            self.duration = duration
            self.title = title
            self.color = color
            self.attendees = attendees
        }
    }
    public enum Control: Sendable, Hashable {
        case calendar, previous, next, today
        case view(View)
        case day(UICalendarDate)
        case month(UICalendarDate)
        case event(String)
        case closeDetails
    }
    public enum Key: Sendable { case left, right, up, down, home, end, enter, space, escape }
    public enum Pointer: Sendable { case mouse, pen, touch }
    public enum Target: Sendable, Equatable {
        case grid(UICalendarDate)
        case event(String)
        case resize(String)
        case chip(String)
    }
    public enum Effect: Sendable, Equatable {
        case change([Event])
        case focus(Control)
        case capturePointer(Bool)
        case editorBegan(id: String, text: String)
        case editorEnded(id: String)
        case announcement(String)
        case toast(title: String, description: String)
        case haptic, requestClock
    }
    public struct Editor: Sendable, Equatable {
        public let id: String
        public internal(set) var text: String
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
        public init(
            consumedVertical: Double, consumedHorizontal: Double, remainderVertical: Double, remainderHorizontal: Double
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public static let snap = 0.25, holdDuration = 0.38, moveSlop = 8.0, dragThreshold = 4.0
    static let touchHint =
        "Press and hold empty time to add an event. Tap an event for details, then drag it or its handle."
    public internal(set) var events: [Event], view: View, current, today: UICalendarDate, picked: String?,
        editor: Editor?
    public let controlled: Bool, startHour, endHour, hourHeight: Double
    var lastTime = 0.0, visible = false, reducedMotion = false
    public internal(set) var narrow = false
    var coarse = false
    public internal(set) var width = 0.0
    var viewportWidth = 0.0, viewportHeight = 0.0, vertical = 0.0, horizontal = 0.0, revision = 0, metricRevision = 0
    var nowDay: UICalendarDate?, nowHour: Double?, prepared: Layout?
    public internal(set) var editorFieldRect: Rect?
    public var newEvent: (@Sendable (Event) -> Event)?
    var chosen = false, effects: [Effect] = [], sequence: UInt64 = 0, byDay: [UICalendarDate: [Event]] = [:]
    var newDraftIDs = Set<String>()
    var clockDeadline: Double?
    var eventMotionAt: Double?, eventRectsBefore: [String: Rect] = [:]
    var touchHintWidth = -1.0, touchHintLines: [String] = []
    struct Gesture: Sendable {
        var target: Target
        var original, draft: Event?
        var sx, sy, x, y: Double
        var deadline: Double?
        var armed: Bool, moved = false, started = false
        let pointer: Pointer
        var anchor = 0.0
        var cell: UICalendarDate?
    }
    var gesture: Gesture?, transitionAt: Double?, transitionDirection = 0, transitionZoom = 0,
        oldCommands: [DrawCommand] = [], bodyCommands: [DrawCommand] = [], preparedCommands: [DrawCommand] = [],
        preparedHits: [ControlRegion<ControlAction>] = []
    var lastPeriod = "", lastPreparedRevision = -1, lastBounds = Rect(0, 0, 0, 0), lastViewport = Rect(0, 0, 0, 0),
        id = "scheduler", titleText = "",
        eventText: [String: (title: [String], time: String, start: String, people: String)] = [:]
    public init(
        events: [Event]? = nil, defaultEvents: [Event] = [], defaultView: View = .week, today: UICalendarDate,
        startHour: Double = 8, endHour: Double = 19, hourHeight: Double = 44,
        newEvent: (@Sendable (Event) -> Event)? = nil
    ) {
        self.events = Self.validated(events ?? defaultEvents)
        controlled = events != nil
        view = defaultView
        current = today
        self.today = today
        let start = startHour.isFinite ? min(23.75, max(0, startHour)) : 8
        let end = endHour.isFinite ? min(24, max(start + 0.25, endHour)) : 19
        self.startHour = start
        self.endHour = max(start + 0.25, end)
        self.hourHeight = hourHeight.isFinite && hourHeight > 0 ? min(1e12, hourHeight) : 44
        self.newEvent = newEvent
        reindex()
    }
    static func validated(_ input: [Event]) -> [Event] {
        var ids = Set<String>()
        return input.filter { event in
            !event.id.isEmpty && ids.insert(event.id).inserted && event.start.isFinite && event.duration.isFinite
                && event.duration > 0 && (event.start + event.duration).isFinite
                && [event.color.r, event.color.g, event.color.b, event.color.a].allSatisfy(\.isFinite)
        }
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    mutating func reindex() {
        byDay = Dictionary(grouping: events, by: \.date)
        for day in byDay.keys {
            byDay[day] = byDay[day]!.enumerated().sorted {
                $0.element.start == $1.element.start ? $0.offset < $1.offset : $0.element.start < $1.element.start
            }.map(\.element)
        }
    }
    public func events(on day: UICalendarDate) -> [Event] { byDay[day] ?? [] }
    public static func localDay(of instant: Date, timeZone: TimeZone) -> UICalendarDate? {
        guard instant.timeIntervalSince1970.isFinite else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: instant)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return UICalendarDate(year: y, month: m, day: d)
    }
    public mutating func setNow(_ instant: Date, timeZone: TimeZone, at now: Double) {
        guard accepts(now), let day = Self.localDay(of: instant, timeZone: timeZone) else { return }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        let parts = c.dateComponents([.hour, .minute], from: instant)
        nowDay = day
        nowHour = Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
        lastTime = now
        clockDeadline = visible && (now + 60).isFinite && now + 60 > now ? now + 60 : nil
        revision += 1
    }
    public mutating func setToday(_ day: UICalendarDate, at now: Double) {
        guard accepts(now) else { return }
        today = day
        lastTime = now
        revision += 1
    }
    public mutating func synchronize(events: [Event], at now: Double) {
        guard accepts(now) else { return }
        self.events = Self.validated(events)
        lastTime = now
        revision += 1
        reindex()
        if let picked, !self.events.contains(where: { $0.id == picked }) { self.picked = nil }
        if let editor, !self.events.contains(where: { $0.id == editor.id }) {
            self.editor = nil
            newDraftIDs.remove(editor.id)
            effects.append(.editorEnded(id: editor.id))
        }
    }
    mutating func publish(_ next: [Event]) {
        let next = Self.validated(next)
        if visible && !reducedMotion && lastTime + 0.4 > lastTime {
            eventRectsBefore = Dictionary(
                (prepared?.eventFrames ?? []).map { ($0.event.id, $0.rect) }, uniquingKeysWith: { first, _ in first })
            eventMotionAt = lastTime
        }
        if !controlled {
            events = next
            reindex()
        }
        revision += 1
        effects.append(.change(next))
    }
    public var gridDays: [UICalendarDate] {
        let first = view == .week ? current.addingDays(-current.weekdayMonday) ?? .minimum : current
        return (0..<view.span).compactMap { first.addingDays($0) }
    }
    public var availableViews: [View] {
        narrow ? [.day, .threeDay, .week, .month, .year] : [.day, .week, .month, .year]
    }
    public var isDragging: Bool { gesture?.armed == true }
    public var hasPendingHold: Bool { gesture?.deadline != nil }
    public var isAnimating: Bool {
        visible && (transitionAt != nil || eventMotionAt != nil || (!reducedMotion && hasPendingHold))
    }
    public var nextDeadline: Double? {
        [
            gesture?.deadline, clockDeadline, eventMotionAt.map { $0 + 0.4 },
            transitionAt.map { $0 + 0.12 > lastTime ? $0 + 0.12 : $0 + 0.44 },
        ].compactMap { $0 }.min()
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        let returning = visible && !self.visible
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible {
            cancelPointer(at: now)
            transitionAt = nil
            oldCommands = []
            clockDeadline = nil
            eventMotionAt = nil
            eventRectsBefore = [:]
        }
        if returning {
            clockDeadline = nil
            effects.append(.requestClock)
        }
        if reducedMotion || transitionAt.map({ now - $0 >= 0.44 }) == true {
            transitionAt = nil
            oldCommands = []
        }
        if reducedMotion || eventMotionAt.map({ now - $0 >= 0.4 }) == true {
            eventMotionAt = nil
            eventRectsBefore = [:]
        }
        if let deadline = clockDeadline, now >= deadline {
            clockDeadline = nil
            effects.append(.requestClock)
        }
        if let g = gesture, let deadline = g.deadline, now >= deadline, visible {
            armGesture(at: now)
            effects.append(.haptic)
        }
    }
    mutating func transition(direction: Int = 0, zoom: Int = 0, at now: Double) {
        oldCommands = bodyCommands
        transitionAt = visible && !reducedMotion && now + 0.44 > now ? now : nil
        transitionDirection = direction
        transitionZoom = zoom
        revision += 1
        vertical = hourHeight * 0.5
        horizontal = 0
        lastPeriod = ""
    }
    public mutating func go(_ next: View, date: UICalendarDate? = nil, userChosen: Bool = true, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        cancelPointer(at: now)
        if userChosen { chosen = true }
        let order: [View] = [.year, .month, .week, .threeDay, .day]
        let delta = (order.firstIndex(of: next) ?? 0) - (order.firstIndex(of: view) ?? 0)
        if next == view, date == nil || date == current {
            picked = nil
            revision += 1
            return
        }
        transition(zoom: delta == 0 ? 0 : delta > 0 ? 1 : -1, at: now)
        view = next
        if let date { current = date }
        picked = nil
    }
    public mutating func shift(_ direction: Int, at now: Double) {
        guard accepts(now), direction == -1 || direction == 1 else { return }
        let next: UICalendarDate?
        switch view {
        case .month: next = current.startOfMonth.addingMonths(direction)
        case .year: next = UICalendarDate(year: current.year + direction, month: 1, day: 1)
        default: next = current.addingDays(view.span * direction)
        }
        guard let next else { return }
        lastTime = now
        cancelPointer(at: now)
        transition(direction: direction, at: now)
        current = next
        picked = nil
    }
    @discardableResult public mutating func activate(_ control: Control, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        lastTime = now
        switch control {
        case .calendar: break
        case .previous: shift(-1, at: now)
        case .next: shift(1, at: now)
        case .today:
            go(view, date: today, userChosen: false, at: now)
            transitionAt = nil
            oldCommands = []
        case .view(let v): go(v, at: now)
        case .day(let d): if view != .day || current != d { go(.day, date: d, userChosen: false, at: now) }
        case .month(let m): go(.month, date: m.startOfMonth, userChosen: false, at: now)
        case .event(let id):
            guard let event = events.first(where: { $0.id == id }) else { return false }
            if view == .month {
                go(.day, date: event.date, userChosen: false, at: now)
            } else {
                picked = picked == id ? nil : id
                revision += 1
            }
        case .closeDetails:
            picked = nil
            revision += 1
        }
        return true
    }
    public func value(for control: Control, id: String = "scheduler") -> String {
        switch control {
        case .calendar: return id + ".calendar"
        case .previous: return id + ".previous"
        case .next: return id + ".next"
        case .today: return id + ".today"
        case .view(let v): return id + ".view." + v.rawValue
        case .day(let d): return id + ".day." + d.id
        case .month(let d): return id + ".month." + d.id
        case .event(let event): return id + ".event." + event
        case .closeDetails: return id + ".close"
        }
    }
    public func id(for control: Control, id: String = "scheduler") -> String { value(for: control, id: id) }
    public func control(for value: String, id: String = "scheduler") -> Control? {
        if value == id + ".calendar" { return .calendar }
        if value == id + ".previous" { return .previous }
        if value == id + ".next" { return .next }
        if value == id + ".today" { return .today }
        if value == id + ".close" { return .closeDetails }
        if value.hasPrefix(id + ".view."), let v = View(rawValue: String(value.dropFirst((id + ".view.").count))) {
            return .view(v)
        }
        for (prefix, isMonth) in [(id + ".day.", false), (id + ".month.", true)] {
            if value.hasPrefix(prefix), let d = UICalendarDate(iso8601: String(value.dropFirst(prefix.count))) {
                return isMonth ? .month(d) : .day(d)
            }
        }
        let p = id + ".event."
        if value.hasPrefix(p), events.contains(where: { $0.id == String(value.dropFirst(p.count)) }) {
            return .event(String(value.dropFirst(p.count)))
        }
        return nil
    }
    /// Native editor lifecycle is only the source's newly-created title input.
    /// The host owns actual input, marked text and successful focus transfer.
    @discardableResult public mutating func begin(eventID: String, at now: Double) -> Bool {
        guard accepts(now), newDraftIDs.contains(eventID), editor == nil || editor?.id == eventID else { return false }
        lastTime = now
        if editor?.id == eventID { return true }
        editor = Editor(id: eventID, text: "")
        effects.append(.editorBegan(id: eventID, text: ""))
        revision += 1
        return true
    }
    @discardableResult public mutating func editTitle(_ text: String, at now: Double) -> Bool {
        guard accepts(now), editor != nil else { return false }
        lastTime = now
        editor?.text = text
        return true
    }
    public mutating func commit(at now: Double) {
        guard accepts(now), let editor, let event = events.first(where: { $0.id == editor.id }) else { return }
        lastTime = now
        self.editor = nil
        effects.append(.editorEnded(id: editor.id))
        let trimmed = editor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "New event" : trimmed
        newDraftIDs.remove(editor.id)
        publish(
            events.map { item in
                var item = item
                if item.id == editor.id { item.title = title }
                return item
            })
        effects.append(
            .toast(
                title: "Event created",
                description: title + " · " + Self.dayText(event.date) + " · " + Self.clock(event.start)))
    }
    public mutating func cancel(at now: Double) {
        guard accepts(now), let editor else { return }
        lastTime = now
        self.editor = nil
        newDraftIDs.remove(editor.id)
        effects.append(.editorEnded(id: editor.id))
        publish(events.filter { $0.id != editor.id })
    }
    public mutating func delete(at now: Double) { cancel(at: now) }
    @discardableResult public mutating func key(
        _ key: Key, focused: Control?, shift: Bool = false, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now), !modifiers.reservesNavigation, !isComposing else { return false }
        if isEditing {
            if key == .escape {
                cancel(at: now)
                return true
            }
            if key == .enter {
                commit(at: now)
                return true
            }
            return false
        }
        if key == .escape {
            picked = nil
            revision += 1
            lastTime = now
            return true
        }
        if case .view(let current) = focused {
            let views = availableViews
            let i = views.firstIndex(of: current) ?? 0
            let direction = key == .left || key == .up ? -1 : key == .right || key == .down ? 1 : 0
            if key == .home || key == .end {
                let next = key == .home ? views[0] : views[views.count - 1]
                go(next, at: now)
                effects.append(.focus(.view(next)))
                return true
            }
            if direction != 0 {
                let next = views[(i + direction + views.count) % views.count]
                go(next, at: now)
                effects.append(.focus(.view(next)))
                return true
            }
        }
        if case .event(let id) = focused, let index = events.firstIndex(where: { $0.id == id }) {
            if key == .enter || key == .space { return activate(.event(id), at: now) }
            if view == .month { return false }
            var next = events[index]
            let d = key == .left ? -1 : key == .right ? 1 : 0
            let h = key == .up ? -Self.snap : key == .down ? Self.snap : 0
            guard d != 0 || h != 0 else { return false }
            if d != 0 {
                guard let date = next.date.addingDays(d) else { return true }
                next.date = date
            } else if shift {
                next.duration = max(Self.snap, min(endHour - next.start, next.duration + h))
            } else {
                next.start = max(startHour, min(endHour - next.duration, next.start + h))
            }
            guard next != events[index] else { return true }
            lastTime = now
            var list = events
            list[index] = next
            publish(list)
            if d != 0, !gridDays.contains(next.date) {
                transition(direction: d, at: now)
                current = view == .day ? next.date : current.addingDays(view.span * d) ?? current
            }
            effects.append(.focus(.event(id)))
            effects.append(
                .announcement(
                    next.title + ": " + Self.dayText(next.date, long: true) + ", " + Self.clock(next.start) + " to "
                        + Self.clock(next.start + next.duration)))
            return true
        }
        if let focused, key == .enter || key == .space { return activate(focused, at: now) }
        if key == .left || key == .right {
            self.shift(key == .left ? -1 : 1, at: now)
            effects.append(.focus(.calendar))
            return true
        }
        return false
    }
    public static func clock(_ hour: Double) -> String {
        guard hour.isFinite, abs(hour) < 1e12 else { return "" }
        let minutes = Int((hour * 60).rounded())
        let h = ((minutes / 60) % 24 + 24) % 24
        let m = ((minutes % 60) + 60) % 60
        return String(format: "%02d:%02d", h, m)
    }
    static let
        months = [
            "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
            "November", "December",
        ], weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    public static func dayText(_ d: UICalendarDate, long: Bool = false) -> String {
        (long
            ? ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][d.weekdayMonday]
            : weekdays[d.weekdayMonday]) + " \(d.day) "
            + (long ? months[d.month - 1] : String(months[d.month - 1].prefix(3)))
    }
}
