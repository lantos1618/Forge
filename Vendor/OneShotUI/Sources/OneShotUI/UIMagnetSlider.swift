import Foundation

/// Host-clocked magnet Slider. Drag timestamps use monotonic seconds. Value is
/// always the committed stepped value; shownValue is its finite settling pose.
/// Host owns pointer capture, optional touch haptics and accessibility posting.
public struct UIMagnetSlider: Sendable {
    public enum Key: Sendable { case left, right, up, down, pageUp, pageDown, home, end }
    public let bounds: UISliderValue
    public private(set) var value: Double
    private(set) var shownValue: Double
    public private(set) var marks: [UIMagnet.Mark]
    private(set) var isDragging = false
    private(set) var thumbScale = 1.0
    public private(set) var lastSnap: UIMagnet.Hit?
    public private(set) var snapRevision: UInt64 = 0
    public private(set) var hapticRevision: UInt64 = 0
    public private(set) var announcement = ""
    public private(set) var announcementRevision: UInt64 = 0
    private(set) var previousFormattedValue: String
    private(set) var numberChangedAt: Double?
    private(set) var bubbleLabel: String?
    public struct BubblePose: Sendable {
        public let opacity, scale, offset: Double
    }
    public struct BubbleLayout: Sendable {
        public let rect: Rect
        public let lines: [String]
        public let pose: BubblePose
    }
    private var bubbleFrom = BubblePose(opacity: 0, scale: 0.9, offset: 4)
    private var bubbleTo = BubblePose(opacity: 0, scale: 0.9, offset: 4)
    private var bubbleUntil: Double?
    private var bubbleSpring = ControlSpring(1)
    private var focused = false, pointerFocus = false
    private var magnetState = UIMagnet.State()
    private var lastZone: UIMagnet.Zone?
    private var spring: ControlSpring
    private var grow = ControlSpring(1, style: .press)
    private var settleUntil, scaleUntil: Double?
    private var say: (text: String, at: Double)?
    private var lastTime: Double?
    private var visible = false
    private let describe: @Sendable (Double) -> String

    public init(
        value: Double, range: ClosedRange<Double> = 0...100, step: Double = 1, marks: [UIMagnet.Mark],
        describe: @escaping @Sendable (Double) -> String = { $0.formatted(.number) }
    ) {
        bounds = UISliderValue(value, range: range, step: step)
        self.value = bounds.value
        shownValue = bounds.value
        self.marks = marks
        spring = ControlSpring(bounds.value, style: .init(response: 0.22, damping: 0.9))
        self.describe = describe
        previousFormattedValue = describe(bounds.value)
    }
    // minGap can legitimately clamp a range thumb between step-grid points.
    // AX reports that committed value; input events are quantized in commit.
    public var configuration: UISliderValue {
        UISliderValue(value, range: bounds.minimum...bounds.maximum, step: bounds.step, snapsToStep: false)
    }
    fileprivate mutating func restoreFittedValue(_ value: Double) {
        self.value = min(bounds.maximum, max(bounds.minimum, value))
        shownValue = self.value
        spring = ControlSpring(self.value, style: .init(response: 0.22, damping: 0.9))
        previousFormattedValue = describe(self.value)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    private var options: UIMagnet.Options { .init(range: bounds.minimum...bounds.maximum, step: bounds.step) }
    public var stops: [Double] { UIMagnet.stops(marks, options: options) }
    public var currentLabel: String? { UIMagnet.at(value, marks: marks, options: options).label }
    public var formattedValue: String { describe(value) }
    public var nextDeadline: Double? {
        [say?.at, settleUntil, scaleUntil, bubbleUntil, numberChangedAt.map { $0 + 0.4 }].compactMap { $0 }.min()
    }
    public var isAnimating: Bool {
        visible && (spring.isAnimating || grow.isAnimating || bubbleUntil != nil || numberChangedAt != nil)
    }
    public mutating func replaceMarks(_ marks: [UIMagnet.Mark]) { self.marks = marks }
    public func valueText(_ formatted: String) -> String { currentLabel.map { formatted + ", " + $0 } ?? formatted }
    public func numberProgress(at time: Double, reducedMotion: Bool = false) -> Double {
        guard !reducedMotion, time.isFinite, let start = numberChangedAt else { return 1 }
        return min(1, max(0, (time - start) / 0.4))
    }
    public func bubblePose(at time: Double, reducedMotion: Bool = false) -> BubblePose {
        guard !reducedMotion, let until = bubbleUntil, time.isFinite, time < until else { return bubbleTo }
        var sampled = bubbleSpring
        sampled.advance(to: time)
        let progress = min(1, max(0, sampled.value))
        return BubblePose(
            opacity: bubbleFrom.opacity + (bubbleTo.opacity - bubbleFrom.opacity) * progress,
            scale: bubbleFrom.scale + (bubbleTo.scale - bubbleFrom.scale) * progress,
            offset: bubbleFrom.offset + (bubbleTo.offset - bubbleFrom.offset) * progress)
    }
    private mutating func updateBubble(at time: Double, reducedMotion: Bool) {
        let label = (isDragging || (focused && !pointerFocus)) ? currentLabel : nil
        let showing = label.map { !$0.isEmpty } ?? false
        if let label, showing { bubbleLabel = label }
        guard showing != (bubbleTo.opacity > 0) else { return }
        let previous = bubblePose(at: time, reducedMotion: reducedMotion)
        bubbleFrom = previous
        // A newly mounted bubble starts from the source's enter pose. A reversed
        // exit starts from its sampled outgoing pose to avoid a discontinuity.
        if showing, previous.opacity == 0 { bubbleFrom = BubblePose(opacity: 0, scale: 0.9, offset: 4) }
        bubbleTo =
            showing ? BubblePose(opacity: 1, scale: 1, offset: 0) : BubblePose(opacity: 0, scale: 0.95, offset: 2)
        let duration = showing ? 0.25 : 0.1
        bubbleSpring = ControlSpring(0, time: time, style: .init(response: duration, damping: 0.9))
        bubbleSpring.retarget(1, at: time, reducedMotion: reducedMotion)
        bubbleUntil = reducedMotion ? nil : time + duration
        if reducedMotion, !showing { bubbleLabel = nil }
    }
    private mutating func sample(at time: Double, reducedMotion: Bool = false) {
        spring.advance(to: time)
        grow.advance(to: time)
        if reducedMotion || (settleUntil.map { time >= $0 } ?? false) {
            spring.retarget(value, at: time, reducedMotion: true)
            settleUntil = nil
        }
        if reducedMotion || (scaleUntil.map { time >= $0 } ?? false) {
            grow.retarget(isDragging ? 1.15 : 1, at: time, reducedMotion: true)
            scaleUntil = nil
        }
        shownValue = spring.value
        thumbScale = grow.value
        if reducedMotion || (numberChangedAt.map { time >= $0 + 0.4 } ?? false) {
            numberChangedAt = nil
            previousFormattedValue = describe(value)
        }
        if reducedMotion || (bubbleUntil.map { time >= $0 } ?? false) {
            bubbleUntil = nil
            if bubbleTo.opacity == 0 { bubbleLabel = nil }
        }
    }
    private mutating func commit(
        _ next: Double, kick: Bool, at time: Double, reducedMotion: Bool,
        allowed: ClosedRange<Double>? = nil
    ) {
        sample(at: time, reducedMotion: reducedMotion)
        let quantized = bounds.setting(next).value
        let next = allowed.map { min($0.upperBound, max($0.lowerBound, quantized)) } ?? quantized
        if next != value {
            previousFormattedValue = describe(value)
            numberChangedAt = reducedMotion ? nil : time
        }
        value = next
        if kick, !reducedMotion { settleUntil = time + 0.24 }
        let settling = settleUntil.map { time < $0 } ?? false
        spring.retarget(value, at: time, reducedMotion: reducedMotion || !settling)
        shownValue = spring.value
        lastTime = time
        updateBubble(at: time, reducedMotion: reducedMotion)
    }
    /// Native AX/direct value setting and ordinary arrows deliberately bypass
    /// capture. A key jump may request a short settle by passing settle=true.
    @discardableResult public mutating func setValue(
        _ value: Double, at time: Double, settle: Bool = false,
        reducedMotion: Bool = false, allowed: ClosedRange<Double>? = nil
    ) -> Bool {
        guard accepts(time), value.isFinite else { return false }
        let old = self.value
        if bounds.setting(value).value != old { say = nil }
        commit(value, kick: settle, at: time, reducedMotion: reducedMotion, allowed: allowed)
        return old != self.value
    }
    @discardableResult public mutating func beginDrag(
        rawValue: Double, pixels: Double, at time: Double,
        coarse: Bool = false, touch: Bool = false, option: Bool = false, additionalTouches: Int = 0,
        reducedMotion: Bool = false, allowed: ClosedRange<Double>? = nil
    ) -> Bool {
        guard accepts(time), rawValue.isFinite, pixels.isFinite, pixels > 0 else { return false }
        magnetState = UIMagnet.State()
        lastZone = nil
        isDragging = true
        pointerFocus = true
        grow.retarget(1.15, at: time, reducedMotion: reducedMotion)
        scaleUntil = reducedMotion ? nil : time + 0.3
        _ = drag(
            rawValue: rawValue, pixels: pixels, at: time, coarse: coarse, touch: touch, option: option,
            additionalTouches: additionalTouches, reducedMotion: reducedMotion, allowed: allowed)
        return true
    }
    @discardableResult public mutating func drag(
        rawValue: Double, pixels: Double, at time: Double,
        coarse: Bool = false, touch: Bool = false, option: Bool = false, additionalTouches: Int = 0,
        reducedMotion: Bool = false, allowed: ClosedRange<Double>? = nil
    ) -> Bool {
        guard isDragging, accepts(time), rawValue.isFinite, pixels.isFinite, pixels > 0 else { return false }
        let result = UIMagnet.resolve(
            rawValue, marks: marks, state: magnetState,
            options: .init(
                range: bounds.minimum...bounds.maximum, step: bounds.step, pixels: pixels,
                radius: (coarse || touch) ? 12 : 8, release: (coarse || touch) ? 26 : 18), at: time,
            bypass: option || additionalTouches > 0)
        magnetState = result.state
        if result.captured, let hit = result.snapped {
            lastSnap = hit
            snapRevision &+= 1
            if touch { hapticRevision &+= 1 }
            say = ("Snapped to " + (hit.label ?? describe(hit.value)), time + 0.35)
        } else if result.released {
            lastSnap = nil
            snapRevision &+= 1
            // A released mark must not be announced as the current location.
            say = nil
        }
        if result.zone != lastZone {
            lastZone = result.zone
            if let zone = result.zone, zone.pull == .inside, let label = zone.label, result.snapped == nil {
                say = ("In " + label, time + 0.35)
            } else if result.snapped == nil {
                say = nil
            }
        }
        let old = value
        commit(
            result.value, kick: result.captured || result.released, at: time, reducedMotion: reducedMotion,
            allowed: allowed)
        return old != value || result.captured || result.released
    }
    public mutating func endDrag(at time: Double, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        sample(at: time, reducedMotion: reducedMotion)
        isDragging = false
        magnetState = UIMagnet.State()
        lastZone = nil
        lastTime = time
        grow.retarget(1, at: time, reducedMotion: reducedMotion)
        scaleUntil = reducedMotion ? nil : time + 0.3
        thumbScale = grow.value
        updateBubble(at: time, reducedMotion: reducedMotion)
    }
    /// Interruption dismisses pending feedback and capture, preserving value.
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        isDragging = false
        magnetState = UIMagnet.State()
        lastZone = nil
        say = nil
        settleUntil = nil
        scaleUntil = nil
        spring.retarget(value, at: time, reducedMotion: true)
        grow.retarget(1, at: time, reducedMotion: true)
        shownValue = value
        thumbScale = 1
        lastTime = time
        numberChangedAt = nil
        previousFormattedValue = describe(value)
        bubbleUntil = nil
        bubbleLabel = nil
        bubbleFrom = BubblePose(opacity: 0, scale: 0.9, offset: 4)
        bubbleTo = bubbleFrom
    }
    @discardableResult public mutating func key(
        _ key: Key, at time: Double, command: Bool = false, control: Bool = false, option: Bool = false,
        reducedMotion: Bool = false, allowed: ClosedRange<Double>? = nil
    ) -> Bool {
        guard accepts(time) else { return false }
        pointerFocus = false
        let positive = key == .right || key == .up || key == .pageUp
        let jump =
            key == .pageUp || key == .pageDown
            || ((command || control) && !option && [.left, .right, .up, .down].contains(key))
        if jump, let next = UIMagnet.next(value, direction: positive ? 1 : -1, marks: marks, options: options) {
            return setValue(next, at: time, settle: true, reducedMotion: reducedMotion, allowed: allowed)
        }
        let amount =
            (key == .pageUp || key == .pageDown)
            ? max(bounds.step, (bounds.maximum - bounds.minimum) / 10) : bounds.step
        let next =
            key == .home ? bounds.minimum : (key == .end ? bounds.maximum : value + (positive ? amount : -amount))
        return setValue(next, at: time, reducedMotion: reducedMotion, allowed: allowed)
    }
    @discardableResult public mutating func advance(
        at time: Double, visible: Bool, focused: Bool = false, reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        let old = shownValue
        let oldScale = thumbScale
        let oldAnnouncement = announcementRevision
        let oldBubble = bubblePose(at: lastTime ?? time)
        let oldLabel = bubbleLabel
        let wasAnimating = isAnimating
        self.visible = visible
        if !focused { pointerFocus = false }
        self.focused = focused
        if !visible {
            cancel(at: time)
        } else {
            sample(at: time, reducedMotion: reducedMotion)
            updateBubble(at: time, reducedMotion: reducedMotion)
            if let say, time >= say.at {
                announcement = say.text
                announcementRevision &+= 1
                self.say = nil
            }
            lastTime = time
        }
        let newBubble = bubblePose(at: time, reducedMotion: reducedMotion)
        return old != shownValue || oldScale != thumbScale || oldAnnouncement != announcementRevision
            || oldLabel != bubbleLabel || oldBubble.opacity != newBubble.opacity || wasAnimating || isAnimating
    }
    public func drawReadout<L: ControlDrawing>(
        in rect: Rect, at time: Double, reducedMotion: Bool = false, fontSize: Double = 13, into list: inout L
    ) {
        guard [rect.x, rect.y, rect.width, rect.height, fontSize].allSatisfy(\.isFinite), rect.width > 0,
            rect.height > 0, fontSize > 0
        else { return }
        let text = formattedValue
        let width = min(rect.width, Double(text.count) * fontSize * 8.5 / 13)
        UIRollingNumber.drawFormatted(
            text, from: previousFormattedValue, progress: numberProgress(at: time, reducedMotion: reducedMotion),
            fontSize: fontSize,
            in: Rect(rect.x + rect.width - width, rect.y, width, rect.height), into: &list)
    }
    public func drawTrack<L: ControlDrawing>(
        id: String, label: String, in layout: UISliderLayout, focused: Bool = false,
        sliderAction: L.Action = .choose, at time: Double = 0, reducedMotion: Bool = false,
        formatted: String? = nil, into list: inout L
    ) {
        let track = layout.track
        guard track.isFiniteAndNonEmpty,
            layout.hitRect.height > 0
        else { return }
        list.commands.append(.rounded(track, track.height / 2, .line))
        let fraction = min(
            1,
            max(
                0,
                (shownValue - bounds.minimum)
                    / (bounds.maximum - bounds.minimum == 0 ? 1 : bounds.maximum - bounds.minimum)))
        let x = layout.x(for: fraction)
        list.commands.append(
            .rounded(Rect(track.x, track.y, track.width * fraction, track.height), track.height / 2, .text))
        Self.drawMarks(marks, values: [value], bounds: bounds, in: layout, into: &list)
        let side = layout.thumbDiameter * thumbScale
        let thumb = Rect(x - side / 2, track.y + track.height / 2 - side / 2, side, side)
        if focused { list.commands.append(.ellipse(thumb.inset(-4), .accent.opacity(0.35))) }
        list.commands.append(.ellipse(thumb, .text))
        drawBubble(at: x, layout: layout, time: time, reducedMotion: reducedMotion, into: &list)
        let hit = ControlRegion<L.Action>(
            layout.hitRect, sliderAction, String(value),
            accessibility: .init(
                label: label,
                help: valueText(formatted ?? describe(value))
                    + ". Page Up and Page Down jump to marks. Hold Option while dragging to bypass snapping."),
            keyboardID: "slider:" + id, slider: configuration)
        list.hits.append(hit)
    }
    fileprivate static func drawMarks<L: ControlDrawing>(
        _ marks: [UIMagnet.Mark], values: [Double], bounds: UISliderValue,
        in layout: UISliderLayout, into list: inout L
    ) {
        func fraction(_ value: Double) -> Double { bounds.setting(value).fraction }
        for zone in UIMagnet.zones(marks) {
            let x = layout.x(for: fraction(zone.lower))
            let end = layout.x(for: fraction(zone.upper))
            list.commands.append(
                .rounded(
                    Rect(x, layout.track.y + (layout.track.height - 12) / 2, end - x, 12), 6, .accent.opacity(0.22)))
        }
        for mark in marks {
            let value: Double
            switch mark {
            case .point(let v, _, _, _): value = v
            case .zone(let a, let b, _, .center, _): value = (a + b) / 2
            default: continue
            }
            let active = values.contains { abs($0 - value) <= 1e-9 * max(1, bounds.maximum - bounds.minimum) }
            let x = layout.x(for: fraction(value))
            let width = active ? 3.0 : 2.0
            let height = active ? 14.0 : 12.0
            list.commands.append(
                .rounded(
                    Rect(x - width / 2, layout.track.y + (layout.track.height - height) / 2, width, height), 1,
                    active ? .accent : .muted.opacity(0.7)))
        }
    }
    public func bubbleLayout(at x: Double, in layout: UISliderLayout, time: Double, reducedMotion: Bool = false)
        -> BubbleLayout?
    {
        guard let label = bubbleLabel, !label.isEmpty,
            [x, layout.hitRect.x, layout.hitRect.y, layout.hitRect.width].allSatisfy(\.isFinite),
            layout.hitRect.width > 0
        else { return nil }
        let pose = bubblePose(at: time, reducedMotion: reducedMotion)
        guard pose.opacity > 0.0001 else { return nil }
        let width = min(layout.hitRect.width, max(40, UIBadge.width(label, size: .small) + 4))
        let lines = TextTypography.chunks(label, width: max(1, width - 16), size: 11, mono: false).map(\.text)
        let height = (Double(max(1, lines.count)) * 16 + 8) * pose.scale
        let scaledWidth = min(layout.hitRect.width, width * pose.scale)
        let left = min(
            layout.hitRect.x + layout.hitRect.width - scaledWidth, max(layout.hitRect.x, x - scaledWidth / 2))
        return BubbleLayout(
            rect: Rect(left, layout.hitRect.y - height + pose.offset, scaledWidth, height), lines: lines, pose: pose)
    }
    fileprivate func drawBubble<L: ControlDrawing>(
        at x: Double, layout: UISliderLayout, time: Double, reducedMotion: Bool, into list: inout L
    ) {
        guard let bubble = bubbleLayout(at: x, in: layout, time: time, reducedMotion: reducedMotion) else { return }
        let rect = bubble.rect
        let p = bubble.pose
        list.commands.append(.rounded(rect, 6 * p.scale, .text.opacity(p.opacity)))
        for (index, line) in bubble.lines.enumerated() {
            list.text(
                line, rect.x + 8 * p.scale, rect.y + (4 + Double(index) * 16) * p.scale,
                max(0, rect.width - 16 * p.scale), size: 11 * p.scale, ink: .onPrimary.opacity(p.opacity))
        }
    }
}

/// Range-slider companion: both thumbs retain the full source value range,
/// while committed values respect minGap. Dragging adds the other thumb as a
/// labelled Closest allowed magnet; keyboard jumps use authored marks only.
public struct UIMagnetRangeSlider: Sendable {
    public enum Thumb: Int, Sendable { case lower, upper }
    public private(set) var lower, upper: UIMagnetSlider
    public let marks: [UIMagnet.Mark]
    public let minGap: Double
    private(set) var dragging: Thumb?
    private var lastTime: Double?
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    public init(
        lower: Double, upper: Double, range: ClosedRange<Double>, step: Double = 1, minGap: Double = 0,
        marks: [UIMagnet.Mark],
        describe: @escaping @Sendable (Double) -> String = { $0.formatted(.number) }
    ) {
        let a = UISliderValue(min(lower, upper), range: range, step: step)
        let b = a.setting(max(lower, upper))
        self.minGap = min(a.maximum - a.minimum, minGap.isFinite ? max(0, minGap) : 0)
        self.marks = marks
        let high = max(b.value, min(a.maximum, a.value + self.minGap))
        let low = min(a.value, max(a.minimum, high - self.minGap))
        self.lower = UIMagnetSlider(value: low, range: range, step: step, marks: marks, describe: describe)
        self.upper = UIMagnetSlider(value: high, range: range, step: step, marks: marks, describe: describe)
        self.lower.restoreFittedValue(low)
        self.upper.restoreFittedValue(high)
    }
    public var isAnimating: Bool { lower.isAnimating || upper.isAnimating }
    public var nextDeadline: Double? { [lower.nextDeadline, upper.nextDeadline].compactMap { $0 }.min() }
    private func allowed(_ thumb: Thumb) -> ClosedRange<Double> {
        thumb == .lower
            ? lower.bounds.minimum...max(lower.bounds.minimum, upper.value - minGap)
            : min(upper.bounds.maximum, lower.value + minGap)...upper.bounds.maximum
    }
    private mutating func prepare(_ thumb: Thumb, other: Bool) {
        let value = thumb == .lower ? upper.value - minGap : lower.value + minGap
        let additions: [UIMagnet.Mark] =
            other ? [.point(value, label: minGap > 0 ? "Closest allowed" : "Same value")] : []
        if thumb == .lower { lower.replaceMarks(marks + additions) } else { upper.replaceMarks(marks + additions) }
    }
    public func nearest(to raw: Double) -> Thumb {
        let a = abs(raw - lower.value)
        let b = abs(raw - upper.value)
        return a < b ? .lower : (b < a ? .upper : (raw < lower.value ? .lower : .upper))
    }
    @discardableResult public mutating func beginDrag(
        _ thumb: Thumb, rawValue: Double, pixels: Double, at time: Double,
        coarse: Bool = false, touch: Bool = false, option: Bool = false, additionalTouches: Int = 0,
        reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time), rawValue.isFinite, pixels.isFinite, pixels > 0 else { return false }
        prepare(thumb, other: true)
        let allowed = allowed(thumb)
        let began: Bool
        if thumb == .lower {
            began = lower.beginDrag(
                rawValue: rawValue, pixels: pixels, at: time, coarse: coarse, touch: touch, option: option,
                additionalTouches: additionalTouches, reducedMotion: reducedMotion, allowed: allowed)
        } else {
            began = upper.beginDrag(
                rawValue: rawValue, pixels: pixels, at: time, coarse: coarse, touch: touch, option: option,
                additionalTouches: additionalTouches, reducedMotion: reducedMotion, allowed: allowed)
        }
        if began {
            dragging = thumb
            lastTime = time
        }
        return began
    }
    @discardableResult public mutating func drag(
        rawValue: Double, pixels: Double, at time: Double, coarse: Bool = false, touch: Bool = false,
        option: Bool = false, additionalTouches: Int = 0, reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time), let dragging, rawValue.isFinite, pixels.isFinite, pixels > 0 else { return false }
        prepare(dragging, other: true)
        lastTime = time
        let allowed = allowed(dragging)
        return dragging == .lower
            ? lower.drag(
                rawValue: rawValue, pixels: pixels, at: time, coarse: coarse, touch: touch, option: option,
                additionalTouches: additionalTouches, reducedMotion: reducedMotion, allowed: allowed)
            : upper.drag(
                rawValue: rawValue, pixels: pixels, at: time, coarse: coarse, touch: touch, option: option,
                additionalTouches: additionalTouches, reducedMotion: reducedMotion, allowed: allowed)
    }
    public mutating func endDrag(at time: Double, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        if dragging == .lower { lower.endDrag(at: time, reducedMotion: reducedMotion) }
        if dragging == .upper { upper.endDrag(at: time, reducedMotion: reducedMotion) }
        dragging = nil
        prepare(.lower, other: false)
        prepare(.upper, other: false)
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        lower.cancel(at: time)
        upper.cancel(at: time)
        dragging = nil
        prepare(.lower, other: false)
        prepare(.upper, other: false)
    }
    @discardableResult public mutating func setValue(
        _ value: Double, thumb: Thumb, at time: Double, reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time), value.isFinite else { return false }
        lastTime = time
        let allowed = allowed(thumb)
        return thumb == .lower
            ? lower.setValue(value, at: time, reducedMotion: reducedMotion, allowed: allowed)
            : upper.setValue(value, at: time, reducedMotion: reducedMotion, allowed: allowed)
    }
    @discardableResult public mutating func key(
        _ key: UIMagnetSlider.Key, thumb: Thumb, at time: Double, command: Bool = false, control: Bool = false,
        option: Bool = false, reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        prepare(thumb, other: false)
        let allowed = allowed(thumb)
        return thumb == .lower
            ? lower.key(
                key, at: time, command: command, control: control, option: option, reducedMotion: reducedMotion,
                allowed: allowed)
            : upper.key(
                key, at: time, command: command, control: control, option: option, reducedMotion: reducedMotion,
                allowed: allowed)
    }
    @discardableResult public mutating func advance(
        at time: Double, visible: Bool, focused: Thumb? = nil, reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let a = lower.advance(at: time, visible: visible, focused: focused == .lower, reducedMotion: reducedMotion)
        let b = upper.advance(at: time, visible: visible, focused: focused == .upper, reducedMotion: reducedMotion)
        if !visible {
            dragging = nil
            prepare(.lower, other: false)
            prepare(.upper, other: false)
        }
        return a || b
    }
    public func drawTrack<L: ControlDrawing>(
        id: String, label: String, in layout: UISliderLayout, focused: String? = nil,
        sliderAction: L.Action = .choose, at time: Double = 0, reducedMotion: Bool = false, into list: inout L
    ) {
        let track = layout.track
        guard
            [
                track.x, track.y, track.width, track.height, layout.hitRect.x, layout.hitRect.y, layout.hitRect.width,
                layout.hitRect.height,
            ].allSatisfy(\.isFinite),
            track.width > 0, track.height > 0, layout.hitRect.width > 0, layout.hitRect.height > 0
        else { return }
        list.commands.append(.rounded(track, track.height / 2, .line))
        func fraction(_ model: UIMagnetSlider) -> Double {
            let span = model.bounds.maximum - model.bounds.minimum
            return (model.shownValue - model.bounds.minimum) / (span == 0 ? 1 : span)
        }
        let low = layout.x(for: fraction(lower))
        let high = layout.x(for: fraction(upper))
        list.commands.append(
            .rounded(Rect(min(low, high), track.y, abs(high - low), track.height), track.height / 2, .text))
        UIMagnetSlider.drawMarks(
            marks, values: [lower.value, upper.value], bounds: lower.bounds, in: layout, into: &list)
        for (thumb, model, x) in [(Thumb.lower, lower, low), (Thumb.upper, upper, high)] {
            let part = thumb == .lower ? "lower" : "upper"
            let key = "slider:" + id + "." + part
            let size = layout.thumbDiameter * model.thumbScale
            let rect = Rect(x - size / 2, track.y + track.height / 2 - size / 2, size, size)
            if focused == key { list.commands.append(.ellipse(rect.inset(-4), .accent.opacity(0.35))) }
            list.commands.append(.ellipse(rect, .text))
            list.commands.append(.ellipse(rect.inset(2), .panel))
            model.drawBubble(at: x, layout: layout, time: time, reducedMotion: reducedMotion, into: &list)
            let left = max(layout.hitRect.x, min(x - 16, layout.hitRect.x + layout.hitRect.width - 32))
            let hit = ControlRegion<L.Action>(
                Rect(left, layout.hitRect.y, min(32, layout.hitRect.width), layout.hitRect.height), sliderAction,
                String(model.value),
                accessibility: .init(
                    label: (thumb == .lower ? "Minimum " : "Maximum ") + label.lowercased(),
                    help: model.valueText(model.formattedValue) + ". Page Up and Page Down jump to marks. Minimum gap "
                        + minGap.formatted(.number) + "."),
                keyboardID: key,
                slider: model.configuration)
            list.hits.append(hit)
        }
    }
    public func drawReadout<L: ControlDrawing>(
        in rect: Rect, at time: Double, reducedMotion: Bool = false, fontSize: Double = 13, into list: inout L
    ) {
        guard rect.width > 0, rect.height > 0, fontSize > 0 else { return }
        let unit = fontSize * 8.5 / 13
        let highWidth = Double(upper.formattedValue.count) * unit
        let separator = 4 * unit
        let right = rect.x + rect.width
        list.commands.append(.clip(rect))
        upper.drawReadout(
            in: Rect(max(rect.x, right - highWidth), rect.y, min(rect.width, highWidth), rect.height), at: time,
            reducedMotion: reducedMotion, fontSize: fontSize, into: &list)
        list.commands.append(
            .centerText(
                Rect(right - highWidth - separator, rect.y, separator, rect.height), " to ", fontSize, .text, true))
        lower.drawReadout(
            in: Rect(rect.x, rect.y, max(0, rect.width - highWidth - separator), rect.height), at: time,
            reducedMotion: reducedMotion, fontSize: fontSize, into: &list)
        list.commands.append(.unclip)
    }
}

/// Exact InputsSection.tsx InMagnets fixture, including its Price range.
public struct UIMagnetSliderDemo: Sendable {
    public private(set) var pull: UIMagnet.Pull = .edges
    public var volume = UIMagnetSlider(
        value: 30, range: 0...150, marks: volumeMarks(.edges), describe: { "\(Int($0))%" })
    public var price = UIMagnetRangeSlider(
        lower: 240, upper: 760, range: 0...1000, step: 10, minGap: 50,
        marks: [100, 250, 500, 750, 1000].map { .point(Double($0)) }, describe: { "€\(Int($0))" })
    public init() {}
    public static func volumeMarks(_ pull: UIMagnet.Pull) -> [UIMagnet.Mark] {
        [0, 25, 50, 75].map { .point(Double($0)) } + [
            .point(100, label: "100%, no boost", strength: 1.5),
            .zone(from: 40, to: 60, label: "Recommended 40–60%", pull: pull),
        ]
    }
    @discardableResult public mutating func setPull(_ pull: UIMagnet.Pull) -> Bool {
        guard self.pull != pull else { return false }
        self.pull = pull
        volume.replaceMarks(Self.volumeMarks(pull))
        return true
    }
    public var snapStatus: String {
        volume.lastSnap.map { "On " + ($0.label ?? "\(Int($0.value))%") } ?? "Free"
    }
    public var isAnimating: Bool { volume.isAnimating || price.isAnimating }
    public var nextDeadline: Double? { [volume.nextDeadline, price.nextDeadline].compactMap { $0 }.min() }
    public mutating func advance(at time: Double, visible: Bool, focused: String? = nil, reducedMotion: Bool = false) {
        _ = volume.advance(
            at: time, visible: visible, focused: focused == "slider:magnet.slider.volume", reducedMotion: reducedMotion)
        let thumb: UIMagnetRangeSlider.Thumb? =
            focused == "slider:magnet.slider.price.lower"
            ? .lower : (focused == "slider:magnet.slider.price.upper" ? .upper : nil)
        _ = price.advance(at: time, visible: visible, focused: thumb, reducedMotion: reducedMotion)
    }
    public mutating func cancel(at time: Double) {
        volume.cancel(at: time)
        price.cancel(at: time)
    }
}
