import Foundation

/// Value/interaction engine shared by native date, time and zoned date-time fields.
/// It emits semantic native edits; it never simulates a caret or changes OS focus.
public struct UIDateSegments: Sendable {
    public enum Segment: String, CaseIterable, Codable, Sendable {
        case year, month, day, hour, minute, second, dayPeriod
    }
    public enum Granularity: String, Codable, Sendable { case day, hour, minute, second }
    public struct Values: Sendable, Equatable, Codable {
        public var year, month, day, hour, minute, second, dayPeriod: Int?
        public init(
            year: Int? = nil, month: Int? = nil, day: Int? = nil, hour: Int? = nil, minute: Int? = nil,
            second: Int? = nil, dayPeriod: Int? = nil
        ) {
            self.year = year
            self.month = month
            self.day = day
            self.hour = hour
            self.minute = minute
            self.second = second
            self.dayPeriod = dayPeriod
        }
        public subscript(_ t: Segment) -> Int? {
            get {
                switch t {
                case .year: return year
                case .month: return month
                case .day: return day
                case .hour: return hour
                case .minute: return minute
                case .second: return second
                case .dayPeriod: return dayPeriod
                }
            }
            set {
                switch t {
                case .year: year = newValue
                case .month: month = newValue
                case .day: day = newValue
                case .hour: hour = newValue
                case .minute: minute = newValue
                case .second: second = newValue
                case .dayPeriod: dayPeriod = newValue
                }
            }
        }
    }
    public struct Wall: Sendable, Equatable, Codable {
        public var year, month, day, hour, minute, second: Int
        public init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) {
            self.year = year
            self.month = month
            self.day = day
            self.hour = hour
            self.minute = minute
            self.second = second
        }
        public var date: UICalendarDate? { UICalendarDate(year: year, month: month, day: day) }
    }
    public struct Configuration: Sendable, Equatable, Codable {
        public var showDate: Bool, granularity: Granularity?, hourCycle: Int, presentation: UIDateSegmentsPresentation
        public init(
            showDate: Bool, granularity: Granularity? = nil, hourCycle: Int = 24,
            presentation: UIDateSegmentsPresentation = .source
        ) {
            self.showDate = showDate
            self.granularity = granularity
            self.hourCycle = hourCycle == 12 ? 12 : 24
            self.presentation = presentation
        }
        private enum CodingKeys: String, CodingKey { case showDate, granularity, hourCycle, presentation }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                showDate: try c.decode(Bool.self, forKey: .showDate),
                granularity: try c.decodeIfPresent(Granularity.self, forKey: .granularity),
                hourCycle: try c.decodeIfPresent(Int.self, forKey: .hourCycle) ?? 24,
                presentation: try c.decodeIfPresent(UIDateSegmentsPresentation.self, forKey: .presentation) ?? .source)
        }
    }
    public enum Key: Sendable { case left, right, up, down, pageUp, pageDown, home, end, backspace, delete }
    public enum Effect: Sendable {
        case focus(Segment, selectAll: Bool)
        case edit(Segment, UIFormattedEdit)
        case change(Values, wall: Wall?)
    }
    public struct Event: Sendable {
        public var handled: Bool, effects: [Effect]
        public init(handled: Bool = false, effects: [Effect] = []) {
            self.handled = handled
            self.effects = effects
        }
    }
    public private(set) var configuration: Configuration, values: Values, seed: Wall
    public private(set) var disabled = false, readOnly = false, required = false, invalid = false
    public private(set) var focused: Segment?
    private(set) var lastTime = 0.0, visible = true, reducedMotion = false
    var scrollOffset = 0.0
    private var buffer: (segment: Segment, text: String)?, shakeAt: Double?
    var layoutRevision = 0
    var prepared: Prepared?
    public init(configuration: Configuration, values: Values = .init(), seed: Wall) {
        self.configuration = configuration
        self.values = values
        self.seed = seed
    }
    public var shown: [Segment] {
        var s: [Segment] = configuration.showDate ? configuration.presentation.dateOrder : []
        if let g = configuration.granularity, g != .day {
            s.append(.hour)
            if g != .hour { s.append(.minute) }
            if g == .second { s.append(.second) }
            if configuration.hourCycle == 12 { s.append(.dayPeriod) }
        }
        return s
    }
    public var locked: Bool { disabled || readOnly }
    public var isAnimating: Bool { shakeAt != nil }
    public var nextDeadline: Double? { nil }
    public var shakeOffset: Double {
        guard let start = shakeAt else { return 0 }
        let t = min(1, max(0, (lastTime - start) / 0.35))
        let p = UIFeedbackCurve.cssEaseOut.value(t) * 5
        let i = min(4, Int(p))
        let a = [0.0, -6, 6, -3, 3, 0]
        return a[i] + (a[i + 1] - a[i]) * (p - Double(i))
    }
    public var wall: Wall? { Self.wall(from: values, configuration: configuration) }
    public var validationMessage: String? {
        if wall != nil || !shown.contains(where: { values[$0] != nil }) { return nil }
        if shown.contains(where: { values[$0] == nil }) || (configuration.showDate && (values.year ?? 0) < 1000) {
            return configuration.showDate ? UIStrings.Validation.enterCompleteDate : "Enter a complete time"
        }
        return UIStrings.Validation.enterValidDate
    }
    public func range(for t: Segment) -> ClosedRange<Int> {
        Self.range(t, values: values, configuration: configuration)
    }
    static func range(_ t: Segment, values v: Values, configuration c: Configuration) -> ClosedRange<Int> {
        switch t {
        case .year: return 1...9999
        case .month: return 1...12
        case .day:
            let dim = UICalendarDate.daysInMonth(year: v.year ?? 2024, month: v.month ?? 1)
            return 1...(v.month == nil ? 31 : max(1, dim))
        case .hour: return c.hourCycle == 12 ? 1...12 : 0...23
        case .dayPeriod: return 0...1
        case .minute, .second: return 0...59
        }
    }
    public func placeholder(_ t: Segment) -> String {
        switch t {
        case .year: return "yyyy"
        case .month: return "mm"
        case .day: return "dd"
        case .hour: return "––"
        case .minute: return "––"
        case .second: return "––"
        case .dayPeriod: return "––"
        }
    }
    public func label(for t: Segment) -> String {
        switch t {
        case .year: return "Year"
        case .month: return "Month"
        case .day: return "Day"
        case .hour: return "Hour"
        case .minute: return "Minute"
        case .second: return "Second"
        case .dayPeriod: return "Am/pm"
        }
    }
    public func displayText(_ t: Segment) -> String {
        if t == .dayPeriod {
            if let b = buffer, b.segment == t { return b.text }
            return values[t].map { configuration.presentation.dayPeriods[$0 == 0 ? 0 : 1] } ?? ""
        }
        if let b = buffer, b.segment == t,
            values[t] == ((Int(b.text) ?? 0) >= range(for: t).lowerBound ? Int(b.text) : nil)
        {
            return configuration.presentation.display(b.text)
        }
        guard let v = values[t] else { return "" }
        return configuration.presentation.display(String(format: t == .year ? "%04d" : "%02d", v))
    }
    public static func values(from w: Wall, hourCycle: Int) -> Values {
        .init(
            year: w.year, month: w.month, day: w.day,
            hour: hourCycle == 12 ? (w.hour % 12 == 0 ? 12 : w.hour % 12) : w.hour, minute: w.minute, second: w.second,
            dayPeriod: w.hour >= 12 ? 1 : 0)
    }
    public static func wall(from v: Values, configuration c: Configuration) -> Wall? {
        let probe = Self(configuration: c, values: v, seed: .init(year: 2000, month: 1, day: 1))
        guard !probe.shown.contains(where: { v[$0] == nil }) else { return nil }
        if c.showDate && (v.year ?? 0) < 1000 { return nil }
        for t in probe.shown where !range(t, values: v, configuration: c).contains(v[t]!) { return nil }
        let hasTime = c.granularity != nil && c.granularity != .day
        let h = hasTime ? (v.hour ?? 0) : 0
        let w = Wall(
            year: c.showDate ? v.year! : 2000, month: c.showDate ? v.month! : 1, day: c.showDate ? v.day! : 1,
            hour: hasTime && c.hourCycle == 12 ? h % 12 + (v.dayPeriod ?? 0) * 12 : h,
            minute: hasTime && c.granularity != .hour ? (v.minute ?? 0) : 0,
            second: c.granularity == .second ? (v.second ?? 0) : 0)
        return w.date == nil ? nil : w
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if let t = shakeAt, !visible || reducedMotion || now - t >= 0.35 { shakeAt = nil }
    }
    public mutating func configure(
        disabled: Bool = false, readOnly: Bool = false, required: Bool = false, invalid: Bool = false, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.disabled = disabled
        self.readOnly = readOnly
        self.required = required
        self.invalid = invalid
        if disabled {
            focused = nil
            buffer = nil
        }
    }
    /// Replace the injected today-midnight seed without touching an active draft.
    public mutating func setSeed(_ wall: Wall, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        seed = wall
    }
    public mutating func synchronize(_ v: Values, at now: Double, clearBuffer: Bool = true) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        values = v
        if clearBuffer { buffer = nil }
        refreshMetricsIfNeeded()
    }
    public mutating func setConfiguration(_ c: Configuration, values: Values, at now: Double) {
        guard accepts(now) else { return }
        configuration = c
        prepared = nil
        synchronize(values, at: now)
    }
    public mutating func reset(to v: Values, at now: Double) -> Event {
        guard accepts(now) else { return .init() }
        buffer = nil
        shakeAt = nil
        return setValues(v, at: now)
    }
    public mutating func setValues(_ v: Values, at now: Double, emitChange: Bool = true) -> Event {
        guard accepts(now) else { return .init() }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        values = v
        refreshMetricsIfNeeded()
        var effects = edits()
        if emitChange { effects.append(.change(v, wall: wall)) }
        return .init(handled: true, effects: effects)
    }
    private func edits() -> [Effect] {
        shown.map {
            let s = displayText($0)
            return .edit($0, .init(s, selection: NSRange(location: 0, length: s.utf16.count)))
        }
    }
    private mutating func go(_ index: Int) -> Event {
        let s = shown
        guard !s.isEmpty, !disabled else { return .init(handled: true) }
        focused = s[min(s.count - 1, max(0, index))]
        refreshMetricsIfNeeded()
        revealFocused()
        return .init(handled: true, effects: [.focus(focused!, selectAll: true)])
    }
    public mutating func focus(_ t: Segment?, at now: Double) -> Event {
        guard accepts(now), !disabled, t == nil || shown.contains(t!) else { return .init() }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if focused != t { buffer = nil }
        focused = t
        refreshMetricsIfNeeded()
        revealFocused()
        return .init(handled: true, effects: t.map { [.focus($0, selectAll: true)] } ?? [])
    }
    public mutating func focusFirstEmpty(at now: Double) -> Event {
        guard accepts(now) else { return .init() }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        return go(shown.firstIndex(where: { values[$0] == nil }) ?? 0)
    }
    public mutating func input(_ text: String, in t: Segment, isComposing: Bool = false, at now: Double) -> Event {
        guard accepts(now), !disabled, !isComposing, let i = shown.firstIndex(of: t), let c = text.last else {
            return .init()
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard !locked else { return .init(handled: true) }
        if t == .dayPeriod {
            let candidate = (buffer?.segment == t ? buffer!.text : "") + text
            var matches = configuration.presentation.dayPeriodMatches(candidate, allowPrefix: true)
            var draft = candidate
            // A complete committed symbol may replace an outstanding prefix.
            if matches.isEmpty, candidate != text {
                matches = configuration.presentation.dayPeriodMatches(text, allowPrefix: true)
                draft = text
            }
            guard !matches.isEmpty else {
                buffer = nil
                refreshMetricsIfNeeded()
                return .init(handled: true, effects: edits())
            }
            if matches.count > 1 {
                buffer = (t, draft)
                refreshMetricsIfNeeded()
                return .init(handled: true, effects: edits())
            }
            buffer = nil
            var next = values
            next.dayPeriod = matches[0]
            var result = setValues(next, at: now)
            result.effects += go(i + 1).effects
            return result
        }
        var next = values
        var nav: Event?
        var wrote = false
        func period(_ c: Character) -> Int? { c.lowercased() == "a" ? 0 : (c.lowercased() == "p" ? 1 : nil) }
        if let digit = UIEditingText.digit(c), let n = digit.wholeNumberValue {
            let r = range(for: t)
            let maxDigits = t == .year ? 4 : String(r.upperBound).count
            let live =
                buffer?.segment == t
                && values[t] == ((Int(buffer!.text) ?? 0) >= r.lowerBound ? Int(buffer!.text) : nil)
            var s = (live ? buffer!.text : "") + String(n)
            if (Int(s) ?? Int.max) > r.upperBound || s.count > maxDigits { s = String(n) }
            let v = Int(s)!
            next[t] = v >= r.lowerBound ? v : nil
            wrote = true
            if s.count >= maxDigits || v * 10 > r.upperBound {
                buffer = nil
                if next[t] != nil { nav = go(i + 1) }
            } else {
                buffer = (t, s)
            }
        } else if "/.-:, ".contains(c)
            || (configuration.showDate && configuration.presentation.dateOrder.contains(t)
                && configuration.presentation.dateParts.contains {
                    if case .literal(let literal) = $0 { return literal.contains(c) }
                    return false
                })
        {
            if values[t] != nil {
                buffer = nil
                nav = go(i + 1)
            }
        } else if let p = shown.firstIndex(of: .dayPeriod), let n = period(c) {
            buffer = nil
            next.dayPeriod = n
            wrote = true
            nav = go(p + 1)
        }
        var result = wrote ? setValues(next, at: now) : Event(handled: true, effects: edits())
        if let nav { result.effects += nav.effects }
        return result
    }
    public mutating func key(
        _ key: Key, in t: Segment, at now: Double, modifiers: UICompositeModifiers = [], isComposing: Bool = false
    ) -> Event {
        guard accepts(now), !disabled, !modifiers.reservesNavigation, !isComposing, let i = shown.firstIndex(of: t)
        else { return .init() }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if key == .left || key == .right {
            buffer = nil
            return go(i + (key == .right ? 1 : -1))
        }
        guard !locked else { return .init(handled: true) }
        var v = values
        let r = range(for: t)
        if key == .delete {
            buffer = nil
            v[t] = nil
        } else if key == .backspace {
            if t == .dayPeriod {
                let hadDraft = buffer?.segment == t
                buffer = nil
                if v[t] == nil && !hadDraft { return go(i - 1) }
                v[t] = nil
            } else {
                let s = buffer?.segment == t ? buffer!.text : (v[t].map(String.init) ?? "")
                if s.isEmpty {
                    buffer = nil
                    return go(i - 1)
                }
                let cut = String(s.dropLast())
                buffer = cut.isEmpty ? nil : (t, cut)
                v[t] = (Int(cut) ?? 0) >= r.lowerBound ? Int(cut) : nil
            }
        } else {
            if (key == .home || key == .end) && t == .year { return .init(handled: true) }
            var n: Int
            if key == .home || key == .end {
                n = key == .home ? r.lowerBound : r.upperBound
            } else if let cur = v[t] {
                let big: Int
                switch t {
                case .year: big = 10
                case .month: big = 3
                case .day: big = 7
                case .hour: big = configuration.hourCycle == 12 ? 3 : 6
                case .minute, .second: big = 15
                case .dayPeriod: big = 1
                }
                let delta = (key == .up ? 1 : key == .down ? -1 : key == .pageUp ? big : -big)
                let size = r.upperBound - r.lowerBound + 1
                if t == .year {
                    n = min(r.upperBound, max(r.lowerBound, cur + delta))
                } else {
                    n = r.lowerBound + ((cur - r.lowerBound + delta) % size + size) % size
                }
            } else {
                n = min(
                    r.upperBound,
                    max(r.lowerBound, Self.values(from: seed, hourCycle: configuration.hourCycle)[t] ?? r.lowerBound))
            }
            v[t] = n
            if t == .month || t == .year, let day = v.day, let month = v.month {
                v.day = min(day, max(1, UICalendarDate.daysInMonth(year: v.year ?? 2024, month: month)))
            }
            buffer = nil
        }
        return setValues(v, at: now)
    }
    public mutating func paste(_ text: String, at now: Double, parser: ((String) -> Values?)? = nil) -> Event {
        guard accepts(now), !disabled else { return .init() }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard !locked else { return .init(handled: true) }
        guard let parsed = parser?(text) ?? (parser == nil ? Self.parse(text, configuration: configuration) : nil)
        else {
            if visible && !reducedMotion { shakeAt = now }
            return .init(handled: true)
        }
        var v = values
        for t in Segment.allCases { if let n = parsed[t] { v[t] = n } }
        buffer = nil
        return setValues(v, at: now)
    }
    /// Native undo/committed IME text is a complete segment, not an insertion.
    /// Rebuild the same decimal buffer without auto-advancing to another editor.
    public mutating func reconcile(_ text: String, in segment: Segment, isComposing: Bool = false, at now: Double)
        -> Event
    {
        guard accepts(now), !disabled, !isComposing, shown.contains(segment) else { return .init() }
        guard !locked else { return setValues(values, at: now, emitChange: false) }
        if segment == .dayPeriod {
            let matches = configuration.presentation.dayPeriodMatches(text, allowPrefix: true)
            guard text.isEmpty || !matches.isEmpty else {
                buffer = nil
                return setValues(values, at: now, emitChange: false)
            }
            _ = focus(segment, at: now)
            if matches.count > 1 {
                buffer = (segment, text)
                return setValues(values, at: now, emitChange: false)
            }
            buffer = nil
            var restored = values
            restored.dayPeriod = text.isEmpty ? nil : matches[0]
            return setValues(restored, at: now)
        }
        let normalized = UIDateSegmentsPresentation.normalized(text)
        guard normalized.allSatisfy({ UIEditingText.digit($0) != nil }), normalized.count <= (segment == .year ? 4 : 2)
        else { return setValues(values, at: now, emitChange: false) }
        var restored = values
        restored[segment] = nil
        synchronize(restored, at: now)
        _ = focus(segment, at: now)
        for character in normalized { _ = input(String(character), in: segment, at: now) }
        if focused != segment { _ = focus(segment, at: now) }
        return setValues(values, at: now)
    }
}
