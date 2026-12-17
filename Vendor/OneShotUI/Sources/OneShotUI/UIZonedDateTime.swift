import Foundation

/// DateTimeField/DateTimePicker from pinned pickers.tsx1031–1237. Segments,
/// calendar and static chooser are shared SDK components, not duplicate editors.
public struct UIZonedDateTime: Sendable {
    public typealias Granularity = UIDateSegments.Granularity
    public enum Dismissal: Sendable { case outside, escape, done, ownerUnavailable }
    public enum Effect: Sendable {
        case changed(iso: String?, date: Date?, timeZone: String)
        case timeZoneChanged(String)
        case segment(UIDateSegments.Effect)
        case timeSegment(UIDateSegments.Effect)
        case calendar(UIDateCalendar.Effect)
        case focusTrigger, restoreTriggerIfPopupFocused
        case zone(UITimeZonePicker.Effect)
    }
    public struct Layout: Sendable { public let bounds, field, calendarButton, zone: Rect }
    public struct Popup: Sendable {
        public let bounds, calendar, timeField, done: Rect
        public let opacity, scale, offsetY: Double
        public let above: Bool, requiredPageReveal: Double
        /// Transform real native time-segment editor rectangles once, using
        /// this same frame sample. Glyphs remain in the genuine host editor.
        public func presentation(_ rect: Rect) -> Rect {
            Rect(
                bounds.x + (rect.x - bounds.x) * scale, bounds.y + (rect.y - bounds.y) * scale + offsetY,
                rect.width * scale, rect.height * scale)
        }
    }
    public private(set) var value: String?, timeZone: String
    private(set) var controlled: Bool, timeZoneControlled: Bool
    public private(set) var segments: UIDateSegments, timeSegments: UIDateSegments, calendar: UIDateCalendar,
        zonePicker: UITimeZonePicker
    public private(set) var granularity: Granularity, hourCycle: Int, numberOfMonths: Int
    public private(set) var minimum, maximum: String?, disabled = false, readOnly = false, required = false,
        invalid = false
    public private(set) var open = false, mounted = false
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    private(set) var referenceInstant: Date
    public let hasPicker, hasTimeZonePicker, submitTimeZone, showTimeZone: Bool
    public private(set) var contentHeight = 36.0, zoneLabel = ""
    private let defaultValue: String?, defaultTimeZone: String
    private var unavailable: (@Sendable (UICalendarDate) -> Bool)?
    private var effects: [Effect] = [], presence = UIFeedbackValue(0), travel = UIFeedbackValue(0)
    private var preparedWidth = -1.0, preparedWide = false, preparedCoarse = false,
        popupSize = (width: 0.0, height: 0.0), above: Bool?
    private struct EchoKey: Equatable, Sendable {
        let value: String?, zone: String, granularity: Granularity, hourCycle: Int
    }
    private var pendingEcho: EchoKey?
    private struct DerivedKey: Equatable, Sendable {
        let value, minimum, maximum: String?, zone: String, granularity: Granularity, hourCycle: Int,
            referenceHour: Double, configurationRevision: Int
    }
    private var derivedKey: DerivedKey?, configurationRevision = 0, cachedInstant: Date?, cachedParts: UIZonedParts?,
        cachedMinimum: Date?, cachedMaximum: Date?, cachedRangeMessage: String?
    private(set) var derivationRevision = 0
    public init(
        value: String? = nil, controlled: Bool = false, timeZone: String = "UTC", timeZoneControlled: Bool = false,
        granularity: Granularity = .minute, hourCycle: Int = 24, picker: Bool = true, timeZonePicker: Bool = true,
        numberOfMonths: Int = 1, minimum: String? = nil, maximum: String? = nil,
        isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil, submitTimeZone: Bool = false,
        showTimeZone: Bool = true, today: UICalendarDate, referenceInstant: Date,
        presentation: UIDateSegmentsPresentation = .source
    ) {
        let initialValue = value.flatMap { $0.isEmpty ? nil : $0 }
        let timeZone = UIZonedClock.effectiveTimeZone(timeZone)
        self.value = initialValue
        defaultValue = initialValue
        self.controlled = controlled
        self.timeZone = timeZone
        defaultTimeZone = timeZone
        self.timeZoneControlled = timeZoneControlled
        self.granularity = granularity
        self.hourCycle = hourCycle == 12 ? 12 : 24
        self.numberOfMonths = min(3, max(1, numberOfMonths))
        hasPicker = picker
        hasTimeZonePicker = picker && timeZonePicker
        self.submitTimeZone = submitTimeZone
        self.showTimeZone = showTimeZone
        self.minimum = minimum
        self.maximum = maximum
        unavailable = isDateUnavailable
        self.referenceInstant =
            referenceInstant.timeIntervalSince1970.isFinite ? referenceInstant : Date(timeIntervalSince1970: 0)
        let seed = UIDateSegments.Wall(year: today.year, month: today.month, day: today.day)
        let wall = UIZonedClock.instant(value, timeZone: timeZone).flatMap {
            UIZonedClock.zonedParts(at: $0, timeZone: timeZone)
        }?.segmentWall
        let vals = wall.map { UIDateSegments.values(from: $0, hourCycle: hourCycle) } ?? .init()
        segments = UIDateSegments(
            configuration: .init(
                showDate: true, granularity: granularity, hourCycle: hourCycle, presentation: presentation),
            values: vals, seed: seed)
        timeSegments = UIDateSegments(
            configuration: .init(
                showDate: false, granularity: granularity, hourCycle: hourCycle, presentation: presentation),
            values: vals, seed: seed)
        let lo = UIZonedClock.instant(minimum, timeZone: timeZone).flatMap {
            UIZonedClock.zonedParts(at: $0, timeZone: timeZone)?.date
        }
        let hi = UIZonedClock.instant(maximum, timeZone: timeZone).flatMap {
            UIZonedClock.zonedParts(at: $0, timeZone: timeZone)?.date
        }
        calendar = UIDateCalendar(
            selected: wall?.date, today: today, minimum: lo, maximum: hi, isDateUnavailable: isDateUnavailable,
            numberOfMonths: numberOfMonths, autoFocus: true)
        zonePicker = UITimeZonePicker(value: timeZone, controlled: true, at: self.referenceInstant)
        refreshDerived()
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var locked: Bool { disabled || readOnly }
    public var instant: Date? { cachedInstant }
    public var wall: UIZonedParts? { segments.wall.flatMap { UIZonedParts($0) } }
    public var serializedValue: String? { disabled ? nil : value ?? "" }
    public var serializedTimeZone: String? { disabled || !submitTimeZone ? nil : timeZone }
    public var valid: Bool { !invalid && (!required || value != nil) && validationMessage == nil }
    public var isAnimating: Bool {
        visible
            && (presence.isAnimating || travel.isAnimating || segments.isAnimating || timeSegments.isAnimating
                || calendar.isAnimating || zonePicker.isAnimating)
    }
    public var nextDeadline: Double? { open && !locked ? calendar.nextDeadline : nil }
    public var popupOpacity: Double { min(1, max(0, presence.value)) }
    public var popupScale: Double { reducedMotion ? 1 : 0.97 + 0.03 * travel.value }
    public var validationMessage: String? { cachedRangeMessage ?? segments.validationMessage }
    private mutating func refreshDerived() {
        let hour = floor(referenceInstant.timeIntervalSince1970 / 3600)
        let key = DerivedKey(
            value: value, minimum: minimum, maximum: maximum, zone: timeZone, granularity: granularity,
            hourCycle: hourCycle, referenceHour: hour, configurationRevision: configurationRevision)
        guard key != derivedKey else { return }
        derivedKey = key
        derivationRevision += 1
        cachedInstant = UIZonedClock.instant(value, timeZone: timeZone)
        cachedParts = cachedInstant.flatMap { UIZonedClock.zonedParts(at: $0, timeZone: timeZone) }
        cachedMinimum = UIZonedClock.instant(minimum, timeZone: timeZone)
        cachedMaximum = UIZonedClock.instant(maximum, timeZone: timeZone)
        cachedRangeMessage = nil
        if let at = cachedInstant {
            if let lo = cachedMinimum, at < lo {
                cachedRangeMessage = UIStrings.Validation.chooseOrLater(formatBound(lo))
            } else if let hi = cachedMaximum, at > hi {
                cachedRangeMessage = UIStrings.Validation.chooseOrEarlier(formatBound(hi))
            } else if let day = cachedParts?.date, unavailable?(day) == true {
                cachedRangeMessage = UIStrings.Validation.dateUnavailable
            }
        }
        let labelAt = cachedInstant ?? Date(timeIntervalSince1970: hour * 3600)
        zoneLabel = granularity == .day || !showTimeZone ? "" : UIZonedClock.shortZoneName(timeZone, at: labelAt)
    }
    private func formatBound(_ date: Date) -> String {
        guard let p = UIZonedClock.zonedParts(at: date, timeZone: timeZone) else { return "date" }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var text = "\(p.day) \(months[p.month-1]) \(p.year)"
        if granularity != .day {
            text += String(
                format: hourCycle == 12 ? ", %d:%02d %@" : ", %02d:%02d%@",
                hourCycle == 12 ? (p.hour % 12 == 0 ? 12 : p.hour % 12) : p.hour, p.minute,
                hourCycle == 12 ? segments.configuration.presentation.dayPeriods[p.hour >= 12 ? 1 : 0] : "")
        }
        return segments.configuration.presentation.display(text)
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    private mutating func reflect(_ iso: String?, at now: Double, clearBuffer: Bool = true) {
        refreshDerived()
        let parts =
            iso == value
            ? cachedParts
            : UIZonedClock.instant(iso, timeZone: timeZone).flatMap {
                UIZonedClock.zonedParts(at: $0, timeZone: timeZone)
            }
        let vals = parts.map { UIDateSegments.values(from: $0.segmentWall, hourCycle: hourCycle) } ?? .init()
        segments.synchronize(vals, at: now, clearBuffer: clearBuffer)
        timeSegments.synchronize(vals, at: now, clearBuffer: clearBuffer)
        calendar.synchronize(selected: parts?.date, at: now)
        _ = calendar.takeEffects()
        refreshCalendarBounds()
    }
    private mutating func refreshCalendarBounds() {
        refreshDerived()
        calendar.constrain(
            minimum: cachedMinimum.flatMap { UIZonedClock.zonedParts(at: $0, timeZone: timeZone)?.date },
            maximum: cachedMaximum.flatMap { UIZonedClock.zonedParts(at: $0, timeZone: timeZone)?.date },
            isDateUnavailable: unavailable)
    }
    public mutating func synchronize(value: String?, timeZone: String? = nil, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        let normalized = value.flatMap { $0.isEmpty ? nil : $0 }
        let zone = timeZone.map(UIZonedClock.effectiveTimeZone) ?? self.timeZone
        let changed = self.value != normalized || self.timeZone != zone
        let echo = pendingEcho == EchoKey(value: normalized, zone: zone, granularity: granularity, hourCycle: hourCycle)
        self.value = normalized
        if timeZone != nil {
            self.timeZone = zone
            zonePicker.synchronize(zone, at: now)
        }
        if changed {
            pendingEcho = nil
            if echo { refreshCalendarBounds() } else { reflect(normalized, at: now) }
        }
    }
    public mutating func synchronize(date: Date?, timeZone: String? = nil, at now: Double) {
        let zone = timeZone ?? self.timeZone
        synchronize(value: date.flatMap { UIZonedClock.toZonedISO($0, timeZone: zone) }, timeZone: timeZone, at: now)
    }
    public mutating func configure(
        disabled: Bool = false, readOnly: Bool = false, required: Bool = false, invalid: Bool = false,
        minimum: String? = nil, maximum: String? = nil, isDateUnavailable: (@Sendable (UICalendarDate) -> Bool)? = nil,
        at now: Double
    ) {
        guard accepts(now) else { return }
        lastTime = now
        self.disabled = disabled
        self.readOnly = readOnly
        self.required = required
        self.invalid = invalid
        self.minimum = minimum
        self.maximum = maximum
        unavailable = isDateUnavailable
        configurationRevision += 1
        segments.configure(disabled: disabled, readOnly: readOnly, required: required, invalid: invalid, at: now)
        timeSegments.configure(disabled: disabled, readOnly: readOnly, at: now)
        zonePicker.configure(disabled: disabled, readOnly: readOnly, at: now)
        refreshCalendarBounds()
        if locked { dismiss(.ownerUnavailable, at: now) }
    }
    public mutating func setToday(_ today: UICalendarDate, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        calendar.setToday(today)
        let seed = UIDateSegments.Wall(year: today.year, month: today.month, day: today.day)
        segments.setSeed(seed, at: now)
        timeSegments.setSeed(seed, at: now)
    }
    public mutating func setBounds(minimumInstant: Date?, maximumInstant: Date?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        minimum = minimumInstant.flatMap { UIZonedClock.toZonedISO($0, timeZone: "UTC") }
        maximum = maximumInstant.flatMap { UIZonedClock.toZonedISO($0, timeZone: "UTC") }
        refreshCalendarBounds()
    }
    public mutating func setClock(granularity: Granularity, hourCycle: Int, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        let normalizedCycle = hourCycle == 12 ? 12 : 24
        guard granularity != self.granularity || normalizedCycle != self.hourCycle else { return }
        self.granularity = granularity
        self.hourCycle = normalizedCycle
        pendingEcho = nil
        refreshDerived()
        let vals =
            instant.flatMap { UIZonedClock.zonedParts(at: $0, timeZone: timeZone) }.map {
                UIDateSegments.values(from: $0.segmentWall, hourCycle: self.hourCycle)
            } ?? .init()
        let presentation = segments.configuration.presentation
        segments.setConfiguration(
            .init(showDate: true, granularity: granularity, hourCycle: self.hourCycle, presentation: presentation),
            values: vals, at: now)
        timeSegments.setConfiguration(
            .init(showDate: false, granularity: granularity, hourCycle: self.hourCycle, presentation: presentation),
            values: vals, at: now)
    }
    /// These closures accept the shared native adapter's semantic operation.
    /// Forward only returned .edit/.focus effects to the genuine segment editor.
    @discardableResult public mutating func editField(
        at now: Double, _ action: (inout UIDateSegments) -> UIDateSegments.Event
    ) -> Bool {
        guard accepts(now) else { return false }
        lastTime = now
        let event = action(&segments)
        consume(event, timeRow: false, at: now)
        return event.handled
    }
    @discardableResult public mutating func editTime(
        at now: Double, _ action: (inout UIDateSegments) -> UIDateSegments.Event
    ) -> Bool {
        guard accepts(now), granularity != .day else { return false }
        var candidate = timeSegments
        let event = action(&candidate)
        guard open || (candidate.values == timeSegments.values && candidate.focused == nil) else { return false }
        lastTime = now
        timeSegments = candidate
        consume(event, timeRow: true, at: now)
        return event.handled
    }
    private mutating func consume(_ event: UIDateSegments.Event, timeRow: Bool, at now: Double) {
        for effect in event.effects {
            if case .change(var values, _) = effect {
                if timeRow, UIDateSegments.wall(from: values, configuration: timeSegments.configuration) != nil,
                    values.year == nil || values.month == nil || values.day == nil,
                    let today = UIZonedClock.zonedParts(at: referenceInstant, timeZone: timeZone)
                {
                    values.year = today.year
                    values.month = today.month
                    values.day = today.day
                }
                let proposed = UIDateSegments.wall(from: values, configuration: segments.configuration).flatMap {
                    UIZonedParts($0)
                }
                if let proposed {
                    commit(
                        UIZonedClock.toZonedISO(
                            UIZonedClock.zonedDate(proposed, timeZone: timeZone), timeZone: timeZone), at: now)
                } else {
                    segments.synchronize(values, at: now, clearBuffer: false)
                    timeSegments.synchronize(values, at: now, clearBuffer: false)
                    if value != nil {
                        if !controlled {
                            value = nil
                            refreshDerived()
                        } else {
                            pendingEcho = EchoKey(
                                value: nil, zone: timeZone, granularity: granularity, hourCycle: hourCycle)
                        }
                        effects.append(.changed(iso: nil, date: nil, timeZone: timeZone))
                    }
                    calendar.synchronize(selected: nil, at: now)
                }
            }
        }
        // Emit final normalized native contents, including DST-gap readback,
        // rather than replaying the pre-conversion edit from the shared event.
        for effect in event.effects {
            switch effect {
            case .change: break
            case .edit(let segment, _):
                let text = (timeRow ? timeSegments : segments).displayText(segment)
                let normalized = UIDateSegments.Effect.edit(
                    segment, .init(text, selection: NSRange(location: 0, length: text.utf16.count)))
                effects.append(timeRow ? .timeSegment(normalized) : .segment(normalized))
            case .focus: effects.append(timeRow ? .timeSegment(effect) : .segment(effect))
            }
        }
    }
    private mutating func commit(_ iso: String?, at now: Double, callbackTimeZone: String? = nil) {
        let changed = iso != value
        if !controlled {
            value = iso
        } else if changed {
            pendingEcho = EchoKey(value: iso, zone: timeZone, granularity: granularity, hourCycle: hourCycle)
        }
        reflect(iso, at: now, clearBuffer: false)
        if changed {
            effects.append(
                .changed(
                    iso: iso, date: UIZonedClock.instant(iso, timeZone: timeZone),
                    timeZone: callbackTimeZone ?? timeZone))
        }
    }
    /// Offset ISO is an instant; ordinary local text uses the shared date parser.
    @discardableResult public mutating func paste(_ text: String, at now: Double) -> Bool {
        let zone = timeZone
        let config = segments.configuration
        let cycle = hourCycle
        return editField(at: now) { segments in
            segments.paste(
                text, at: now,
                parser: { text in
                    if let parsed = UIZonedClock.parseISO(text), let at = parsed.instant,
                        let parts = UIZonedClock.zonedParts(at: at, timeZone: zone)
                    {
                        return UIDateSegments.values(from: parts.segmentWall, hourCycle: cycle)
                    }
                    return UIDateSegments.parse(text, configuration: config)
                })
        }
    }
    public mutating func changeZone(_ zone: String, at now: Double) {
        guard accepts(now), !locked, !zone.isEmpty else { return }
        lastTime = now
        let oldWall = wall
        let previousZone = timeZone
        let effectiveZone = UIZonedClock.effectiveTimeZone(zone)
        let zoneChanged = !timeZoneControlled && effectiveZone != timeZone
        if !timeZoneControlled {
            timeZone = effectiveZone
            zonePicker.synchronize(effectiveZone, at: now)
        }
        effects.append(.timeZoneChanged(zone))
        if let oldWall {
            let proposed = UIZonedClock.toZonedISO(UIZonedClock.zonedDate(oldWall, timeZone: zone), timeZone: zone)
            if controlled {
                // Source changeZone calls fc.set, not seg.onVals. A rejected
                // controlled proposal cannot rewrite the old-zone draft.
                if proposed != value {
                    effects.append(
                        .changed(
                            iso: proposed, date: UIZonedClock.instant(proposed, timeZone: zone), timeZone: previousZone)
                    )
                }
                if zoneChanged { reflect(value, at: now) }
            } else if proposed != value || zoneChanged {
                commit(proposed, at: now, callbackTimeZone: previousZone)
            }
        } else if zoneChanged {
            reflect(value, at: now)
        }
        refreshCalendarBounds()
    }
    public mutating func pickDay(_ day: UICalendarDate, at now: Double) {
        guard accepts(now), !locked, !calendar.isUnavailable(day) else { return }
        lastTime = now
        var values = segments.values
        values.year = day.year
        values.month = day.month
        values.day = day.day
        for segment in segments.shown where values[segment] == nil {
            switch segment {
            case .hour: values[segment] = hourCycle == 12 ? 12 : 0
            case .minute, .second, .dayPeriod: values[segment] = 0
            default: break
            }
        }
        let event = segments.setValues(values, at: now)
        consume(event, timeRow: false, at: now)
    }
    @discardableResult public mutating func calendarAction(at now: Double, _ action: (inout UIDateCalendar) -> Bool)
        -> Bool
    {
        guard accepts(now), open, !locked else { return false }
        lastTime = now
        let handled = action(&calendar)
        for effect in calendar.takeEffects() {
            if case .selected(let day) = effect { pickDay(day, at: now) } else { effects.append(.calendar(effect)) }
        }
        return handled
    }
    public mutating func zoneAction(at now: Double, _ action: (inout UITimeZonePicker) -> Void) {
        guard accepts(now), hasTimeZonePicker, !locked else { return }
        lastTime = now
        action(&zonePicker)
        for effect in zonePicker.takeEffects() {
            if case .changed(let zone) = effect { changeZone(zone, at: now) } else { effects.append(.zone(effect)) }
        }
    }
    public mutating func setOpen(_ next: Bool, at now: Double) {
        guard accepts(now), hasPicker, !next || !locked, next != open else { return }
        lastTime = now
        open = next
        if next {
            mounted = true
            above = nil
            calendar.show(month: wall?.date ?? calendar.today, at: now)
            _ = calendar.focus(.day(wall?.date ?? calendar.today), at: now)
            for effect in calendar.takeEffects() { effects.append(.calendar(effect)) }
        }
        presence.retarget(
            next ? 1 : 0, at: now, duration: reducedMotion ? (next ? 0.15 : 0.1) : (next ? 0.3 : 0.12),
            curve: next ? (reducedMotion ? .linear : .spring) : .easeInOut, snap: !visible)
        travel.retarget(
            next ? 1 : 0, at: now, duration: next ? 0.3 : 0.12, curve: next ? .spring : .easeInOut,
            snap: !visible || reducedMotion)
        if !next {
            calendar.blur()
            effects.append(.restoreTriggerIfPopupFocused)
        }
    }
    public mutating func dismiss(_ reason: Dismissal, at now: Double) {
        guard accepts(now) else { return }
        let wasOpen = open
        setOpen(false, at: now)
        if reason == .escape, wasOpen { effects.append(.focusTrigger) }
        if reason == .ownerUnavailable {
            zonePicker.blur(at: now)
            advance(at: now, visible: false, reducedMotion: reducedMotion)
        }
    }
    public mutating func reset(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        dismiss(.ownerUnavailable, at: now)
        pendingEcho = nil
        if !controlled { value = defaultValue }
        if !timeZoneControlled { timeZone = defaultTimeZone }
        reflect(defaultValue, at: now)
        zonePicker.synchronize(timeZone, at: now)
    }
    public mutating func advance(at now: Double, referenceInstant: Date? = nil, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        if let referenceInstant, referenceInstant.timeIntervalSince1970.isFinite {
            self.referenceInstant = referenceInstant
        }
        let changedReduce = reducedMotion && !self.reducedMotion
        self.visible = visible
        self.reducedMotion = reducedMotion
        presence.advance(at: now, snap: !visible)
        if changedReduce, presence.isAnimating {
            let current = presence.value
            presence.reset(current)
            presence.retarget(
                open ? 1 : 0, at: now, duration: open ? 0.15 : 0.1, curve: open ? .linear : .easeInOut, snap: !visible)
        }
        if reducedMotion { travel.reset(1) } else { travel.advance(at: now, snap: !visible) }
        segments.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        timeSegments.advance(at: now, visible: visible && mounted, reducedMotion: reducedMotion)
        calendar.advance(at: now, visible: visible && mounted, reducedMotion: reducedMotion)
        zonePicker.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !open, !presence.isAnimating, presence.value == 0 {
            mounted = false
            above = nil
        }
    }
    public mutating func prepare(
        width: Double, viewportWidth: Double, viewportHeight: Double, coarse: Bool = false, at now: Double,
        referenceInstant: Date? = nil, visible: Bool = true, reducedMotion: Bool = false
    ) {
        guard accepts(now), [width, viewportWidth, viewportHeight].allSatisfy(\.isFinite), width >= 0,
            viewportWidth >= 0, viewportHeight >= 0
        else { return }
        advance(at: now, referenceInstant: referenceInstant, visible: visible, reducedMotion: reducedMotion)
        preparedWidth = width
        preparedWide = hasTimeZonePicker && viewportWidth >= 640
        preparedCoarse = coarse
        let fieldWidth = max(0, width - (preparedWide ? 258 : 0))
        let zoneWidth = preparedWide ? min(250, width) : width
        let fieldHeight = coarse ? 40.0 : 36.0
        contentHeight = hasTimeZonePicker && !preparedWide ? fieldHeight + 8 + 36 : fieldHeight
        let showError =
            invalid
            || (segments.focused == nil
                && (validationMessage != nil && validationMessage != UIStrings.Validation.enterCompleteDate))
        segments.configure(disabled: disabled, readOnly: readOnly, required: required, invalid: showError, at: now)
        refreshDerived()
        let at = instant ?? self.referenceInstant
        segments.prepare(
            width: fieldWidth, coarse: coarse, icon: hasPicker ? nil : .calendar,
            suffix: zoneLabel.isEmpty ? nil : zoneLabel, trailingWidth: hasPicker ? (coarse ? 40 : 36) : 0)
        zonePicker.prepare(
            width: zoneWidth, viewportHeight: viewportHeight, at: now, instant: at, coarse: coarse, visible: visible,
            reducedMotion: reducedMotion)
        let available = max(0, viewportWidth - 40)
        let desired = Double(numberOfMonths) * (coarse ? 280 : 252) + Double(numberOfMonths - 1) * 20
        calendar.prepare(width: min(available, desired), coarse: coarse, stacked: viewportWidth < 640)
        let calendarSize = calendar.contentSize
        let panelWidth = calendarSize.width + 24
        timeSegments.configure(disabled: disabled, readOnly: readOnly, at: now)
        timeSegments.prepare(
            width: max(0, panelWidth - 24 - 56 - 8), coarse: coarse, icon: .clock, suffix: nil, trailingWidth: 0)
        popupSize = (panelWidth, calendarSize.height + 24 + 17 + (granularity == .day ? 32 : timeSegments.height))
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard bounds.width == preparedWidth else { return nil }
        let height = segments.height
        let fieldWidth = max(0, bounds.width - (preparedWide ? 258 : 0))
        let field = Rect(bounds.x, bounds.y, fieldWidth, height)
        let buttonSize = preparedCoarse ? 32.0 : 28.0
        return Layout(
            bounds: Rect(bounds.x, bounds.y, bounds.width, contentHeight), field: field,
            calendarButton: Rect(
                field.x + field.width - 8 - buttonSize, field.y + (height - buttonSize) / 2, buttonSize, buttonSize),
            zone: Rect(
                preparedWide ? field.x + field.width + 8 : bounds.x, preparedWide ? bounds.y : bounds.y + height + 8,
                preparedWide ? min(250, bounds.width) : bounds.width, 36))
    }
    @discardableResult public mutating func preparePopup(in bounds: Rect, viewport: Rect) -> Popup? {
        guard mounted, let layout = layout(in: bounds) else { return nil }
        if above == nil {
            let down = viewport.y + viewport.height - 8 - layout.field.y - layout.field.height
            let up = layout.field.y - viewport.y - 8
            let need = popupSize.height + 6
            above = need > down && popupSize.height + 8 <= up
        }
        return popup(in: bounds, viewport: viewport)
    }
    public func popup(in bounds: Rect, viewport: Rect) -> Popup? {
        guard mounted, let above, let layout = layout(in: bounds) else { return nil }
        let x = max(viewport.x + 8, min(viewport.x + viewport.width - 8 - popupSize.width, layout.field.x))
        let y = above ? layout.field.y - 8 - popupSize.height : layout.field.y + layout.field.height + 6
        let rect = Rect(x, y, popupSize.width, popupSize.height)
        let cal = Rect(x + 12, y + 12, calendar.contentSize.width, calendar.contentSize.height)
        let rowY = cal.y + cal.height + 17
        return Popup(
            bounds: rect, calendar: cal,
            timeField: Rect(x + 12, rowY, max(0, rect.width - 24 - 56 - 8), timeSegments.height),
            done: Rect(x + rect.width - 12 - 56, rowY + max(0, (timeSegments.height - 32) / 2), 56, 32),
            opacity: popupOpacity, scale: popupScale,
            offsetY: reducedMotion ? 0 : (above ? 4 : -4) * (1 - travel.value), above: above,
            requiredPageReveal: max(0, rect.y + rect.height - (viewport.y + viewport.height - 8)))
    }
}
