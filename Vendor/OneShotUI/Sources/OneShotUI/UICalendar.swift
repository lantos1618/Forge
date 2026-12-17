import Foundation

/// A Gregorian civil date, without an instant or a time-zone conversion on save.
/// Arithmetic uses UTC noon; Today is derived separately in the user's zone.
public struct UICivilDate: Sendable, Hashable, Comparable, Codable {
    public let year, month, day: Int
    public static let minimum = UICivilDate(year: 1600, month: 1, day: 1)!
    public static let maximum = UICivilDate(year: 9999, month: 12, day: 31)!
    public static var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 0)!
        return result
    }
    public init?(year: Int, month: Int, day: Int) {
        guard (1600...9999).contains(year), (1...12).contains(month),
            (1...Self.days(year: year, month: month)).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }
    public static func days(year: Int, month: Int) -> Int {
        UICalendarDate.daysInMonth(year: year, month: month)
    }
    public static func today(at date: Date = Date(), in zone: TimeZone = .current) -> Self {
        var calendar = Self.calendar
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.era, .year, .month, .day], from: date)
        guard parts.era == 1 else { return .minimum }
        return Self(year: parts.year ?? 2026, month: parts.month ?? 1, day: parts.day ?? 1)
            ?? (date.timeIntervalSince1970 < 0 ? .minimum : .maximum)
    }
    public var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }
    public var id: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public init?(_ id: String) {
        let values = id.split(separator: "-", omittingEmptySubsequences: false)
        guard values.count == 3, let year = Int(values[0]), let month = Int(values[1]),
            let day = Int(values[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
    }
    public static func < (a: Self, b: Self) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
    public func adding(days: Int) -> Self {
        let delta = min(3_100_000, max(-3_100_000, days))
        guard let next = Self.calendar.date(byAdding: .day, value: delta, to: date) else {
            return days < 0 ? .minimum : .maximum
        }
        if next <= Self.minimum.date { return .minimum }
        if next >= Self.maximum.date { return .maximum }
        return Self.today(at: next, in: Self.calendar.timeZone)
    }
    public func label(locale: Locale = .current) -> String {
        var calendar = Self.calendar
        calendar.locale = locale
        return "\(calendar.monthSymbols[month-1]) \(day), \(year)"
    }
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let date = Self(value) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid civil date"))
        }
        self = date
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(id)
    }
}

public struct UICalendarMonth: Sendable, Equatable {
    public let first: UICivilDate
    public var index: Int { (first.year - 1600) * 12 + first.month - 1 }
    public static let lastIndex = (9999 - 1600) * 12 + 11
    public init(_ date: UICivilDate) {
        first = UICivilDate(year: date.year, month: date.month, day: 1)!
    }
    public init(index: Int) {
        let bounded = min(Self.lastIndex, max(0, index))
        first = UICivilDate(year: 1600 + bounded / 12, month: bounded % 12 + 1, day: 1)!
    }
    public var last: UICivilDate {
        UICivilDate(
            year: first.year, month: first.month,
            day: UICivilDate.days(year: first.year, month: first.month))!
    }
    public func shifted(_ months: Int) -> Self {
        Self(index: index + min(Self.lastIndex, max(-Self.lastIndex, months)))
    }
}

public struct UICalendarState: Sendable {
    public enum Mode: Sendable { case single, range }
    public let mode: Mode
    public let today: UICivilDate
    public private(set) var start, end: UICivilDate?
    public private(set) var month: UICalendarMonth
    public private(set) var focused: UICivilDate
    public private(set) var pickingEnd = false
    public var preview: UICivilDate?
    public init(
        mode: Mode = .single, start: UICivilDate? = nil, end: UICivilDate? = nil,
        today: UICivilDate = .today()
    ) {
        self.mode = mode
        self.today = today
        self.start = start
        self.end = mode == .single ? start : end
        if let a = start, let b = end, mode == .range {
            self.start = min(a, b)
            self.end = max(a, b)
        }
        focused = start ?? today
        month = UICalendarMonth(focused)
    }
    @discardableResult public mutating func select(_ date: UICivilDate) -> Bool {
        focused = date
        month = UICalendarMonth(date)
        preview = nil
        if mode == .single {
            start = date
            end = date
            return true
        }
        if pickingEnd, let start {
            self.start = min(start, date)
            end = max(start, date)
            pickingEnd = false
            return true
        }
        start = date
        end = nil
        pickingEnd = true
        return false
    }
    public mutating func clear() {
        start = nil
        end = nil
        pickingEnd = false
        preview = nil
    }
    public mutating func shiftMonth(_ delta: Int) {
        month = month.shifted(delta)
        focused = UICivilDate(
            year: month.first.year, month: month.first.month, day: min(focused.day, month.last.day))!
        preview = nil
    }
    public mutating func move(days: Int) {
        focused = focused.adding(days: days)
        month = UICalendarMonth(focused)
        preview = nil
    }
    public mutating func preset(_ days: Int?) {
        if let days {
            start = today.adding(days: 1 - min(366, max(1, days)))
            end = today
        } else {
            let month = UICalendarMonth(today)
            start = month.first
            end = month.last
        }
        focused = start!
        month = UICalendarMonth(focused)
        pickingEnd = false
        preview = nil
    }
    public var highlighted: ClosedRange<UICivilDate>? {
        guard let start else { return nil }
        let last = end ?? (pickingEnd ? (preview ?? focused) : start)
        return min(start, last)...max(start, last)
    }
}

public struct UICalendarLayout: Sendable {
    public let header, weekdays, grid, help, footer: Rect
    public init(in rect: Rect) {
        header = Rect(rect.x, rect.y, rect.width, 36)
        weekdays = Rect(rect.x, rect.y + 42, rect.width, 22)
        grid = Rect(rect.x, rect.y + 68, rect.width, 216)
        help = Rect(rect.x, rect.y + 290, rect.width, 20)
        footer = Rect(rect.x, rect.y + 316, rect.width, 32)
    }
    public func cell(row: Int, column: Int, offset: Double = 0) -> Rect {
        let width = grid.width / 7
        return Rect(
            grid.x + Double(column) * width + 2 + offset, grid.y + Double(row) * 36 + 2, width - 4,
            32)
    }
}

public enum UICalendarPreset: String, CaseIterable, Sendable {
    case last7Days = "calendar.preset.7"
    case last14Days = "calendar.preset.14"
    case last30Days = "calendar.preset.30"
    case thisMonth = "calendar.preset.month"

    public var title: String {
        switch self {
        case .last7Days: "Last 7 days"
        case .last14Days: "Last 14 days"
        case .last30Days: "Last 30 days"
        case .thisMonth: "This month"
        }
    }

    public func apply(to state: inout UICalendarState) {
        switch self {
        case .last7Days: state.preset(7)
        case .last14Days: state.preset(14)
        case .last30Days: state.preset(30)
        case .thisMonth: state.preset(nil)
        }
    }
}

public enum UICalendarControl: Equatable, Sendable {
    case previous, next, today, clear, day
    case preset(UICalendarPreset)

    public var id: String {
        switch self {
        case .previous: "calendar.previous"
        case .next: "calendar.next"
        case .today: "calendar.today"
        case .clear: "calendar.clear"
        case .day: "calendar.day"
        case .preset(let preset): preset.rawValue
        }
    }

    public init?(id: String) {
        if let preset = UICalendarPreset(rawValue: id) {
            self = .preset(preset)
            return
        }
        guard
            let control = [Self.previous, .next, .today, .clear, .day].first(where: { $0.id == id })
        else { return nil }
        self = control
    }
}

public enum UICalendar {
    public static let motionStyle = ControlSpring.Style(response: 0.3, damping: 0.9)
    public static func draw<List: ControlDrawing>(
        _ state: UICalendarState, in rect: Rect, focus: String = UICalendarControl.day.id,
        monthPosition: Double? = nil, hovered: String? = nil,
        locale: Locale = .current, firstWeekday: Int = Calendar.current.firstWeekday,
        dayAction: List.Action, controlAction: List.Action, into list: inout List
    ) {
        let layout = UICalendarLayout(in: rect)
        let firstWeekday = min(7, max(1, firstWeekday))
        var calendar = UICivilDate.calendar
        calendar.locale = locale
        UIControls.button(
            "", in: Rect(rect.x, rect.y, 36, 36), variant: .ghost,
            state: state.month.index == 0
                ? .disabled
                : (focus == UICalendarControl.previous.id
                    ? .focused : (hovered == UICalendarControl.previous.id ? .hovered : .normal)),
            icon: .chevronRight, iconRotation: Double.pi, action: controlAction,
            value: UICalendarControl.previous.id, accessibilityLabel: "Previous month", into: &list)
        UIControls.button(
            "", in: Rect(rect.x + rect.width - 36, rect.y, 36, 36), variant: .ghost,
            state: state.month.index == UICalendarMonth.lastIndex
                ? .disabled
                : (focus == UICalendarControl.next.id
                    ? .focused : (hovered == UICalendarControl.next.id ? .hovered : .normal)),
            icon: .chevronRight, action: controlAction, value: UICalendarControl.next.id,
            accessibilityLabel: "Next month", into: &list)
        list.commands.append(
            .centerText(
                Rect(rect.x + 40, rect.y, rect.width - 80, 36),
                "\(calendar.monthSymbols[state.month.first.month-1]) \(state.month.first.year)", 14,
                .text, false))
        let position = min(
            Double(UICalendarMonth.lastIndex),
            max(0, monthPosition.flatMap { $0.isFinite ? $0 : nil } ?? Double(state.month.index)))
        let low = Int(floor(position))
        let high = Int(ceil(position))
        list.commands.append(
            .clip(
                Rect(
                    layout.grid.x, layout.weekdays.y, layout.grid.width,
                    layout.grid.y + layout.grid.height - layout.weekdays.y)))
        for index in low...high {
            let month = UICalendarMonth(index: index)
            let prefix =
                (calendar.component(.weekday, from: month.first.date) - firstWeekday + 7) % 7
            let offset = (Double(index) - position) * layout.grid.width
            for column in 0..<7 {
                let weekday = (firstWeekday - 1 + column) % 7
                list.commands.append(
                    .centerText(
                        Rect(
                            rect.x + Double(column) * rect.width / 7 + offset, layout.weekdays.y,
                            rect.width / 7, 22),
                        calendar.veryShortStandaloneWeekdaySymbols[weekday], 11, .muted, false))
            }
            for day in 1...month.last.day {
                let date = UICivilDate(year: month.first.year, month: month.first.month, day: day)!
                let cell = prefix + day - 1
                let box = layout.cell(
                    row: cell / 7, column: cell % 7,
                    offset: (Double(index) - position) * layout.grid.width)
                let endpoint = date == state.start || date == state.end
                if state.highlighted?.contains(date) == true {
                    list.commands.append(
                        .rounded(box, endpoint ? 8 : 3, endpoint ? .accent : .selected))
                }
                if !state.pickingEnd, date == state.preview, !endpoint {
                    list.commands.append(.rounded(box, 8, .raised))
                }
                if date == state.today {
                    list.commands.append(
                        .roundedStroke(box.inset(2), 6, 1, endpoint ? .onPrimary : .line))
                }
                list.commands.append(
                    .centerText(box, String(day), 12, endpoint ? .onPrimary : .text, false))
                if index == state.month.index, focus == UICalendarControl.day.id,
                    date == state.focused
                {
                    list.commands.append(.roundedStroke(box.inset(-1), 9, 2, .accent))
                }
                if index == state.month.index, abs(position - Double(state.month.index)) < 0.005,
                    layout.grid.contains(box)
                {
                    var hit = ControlRegion<List.Action>(
                        box, dayAction, date.id,
                        accessibility: .init(
                            label: date.label(locale: locale)
                                + (endpoint ? ", selected" : "")))
                    hit.keyboardID = UICalendarControl.day.id + ":" + date.id
                    list.hits.append(hit)
                }
            }
        }
        list.commands.append(.unclip)
        let help =
            state.mode == .range
            ? (state.pickingEnd ? "Choose an end date" : "Choose a start date")
            : "Arrow keys move · Enter selects"
        list.commands.append(.centerText(layout.help, help, 11, .muted, false))
        list.hits.append(
            List.statusRegion(
                layout.help, help, accessibilityLabel: "Date selection status"))
        for (control, title, x) in [
            (UICalendarControl.today, UIStrings.Action.today, rect.x),
            (UICalendarControl.clear, UIStrings.Action.clear, rect.x + rect.width - 76),
        ] {
            let key = control.id
            UIControls.button(
                title, in: Rect(x, layout.footer.y, 76, 32), variant: .ghost,
                state: focus == key ? .focused : (hovered == key ? .hovered : .normal),
                action: controlAction, value: key, into: &list)
        }
    }
}

public struct UITimeOfDay: Sendable, Equatable, Codable {
    public let minutes: Int
    public init(minutes: Int) { self.minutes = min(1439, max(0, minutes)) }
    public var label: String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    public static let slots = (0..<96).map { Self(minutes: $0 * 15) }
    public var nearestSlot: Int { min(95, max(0, Int((Double(minutes) / 15).rounded()))) }
    private enum CodingKeys: String, CodingKey { case minutes }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decode(Int.self, forKey: .minutes)
        guard (0..<1440).contains(value) else {
            throw DecodingError.dataCorruptedError(
                forKey: .minutes, in: container, debugDescription: "Time is outside one day")
        }
        minutes = value
    }
}
