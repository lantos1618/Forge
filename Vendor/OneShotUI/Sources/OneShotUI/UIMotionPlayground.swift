import Foundation

/// Native port of src/examples/playground.tsx at OneShot UI 0.13.0,
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. No timers or clipboard I/O
/// are created here. The host calls advance only for visible presentation and
/// wakes at nextDeadline for a debounced replay or clipboard feedback expiry.
public struct UIMotionPlayground: Sendable {
    public enum TransitionType: String, CaseIterable, Sendable { case spring, ease }
    public struct Preset: Sendable, Equatable {
        public let name: String
        public let bounce, duration: Double
        public init(_ name: String, bounce: Double, duration: Double) {
            self.name = name
            self.bounce = bounce
            self.duration = duration
        }
    }
    public static let presets: [Preset] = [
        .init("Snappy", bounce: 0.1, duration: 0.3), .init("Default", bounce: 0.25, duration: 0.45),
        .init("Bouncy", bounce: 0.55, duration: 0.6), .init("Gentle", bounce: 0, duration: 0.9),
    ]
    public enum CopyFeedback: Sendable, Equatable { case idle, copied, failed }
    public struct Presentation: Sendable, Equatable {
        public var box = 0.0, knob = 0.0, cardScale = 1.0, cardOpacity = 1.0, badgeScale = 1.0
    }
    public private(set) var type: TransitionType
    public private(set) var bounce, duration: Double
    public private(set) var side = false
    private(set) var isVisible = false
    private(set) var hasBeenSeen = false
    public private(set) var replayCount = 0
    public private(set) var presentation = Presentation()
    private(set) var copyFeedback: CopyFeedback = .idle
    private var copyDeadline: Double?
    private var replayDeadline: Double?
    private var lastTime: Double?
    private var reducedMotion = false
    private var boxFlight: Flight?
    private var entryFlight: Flight?

    public init(type: TransitionType = .spring, bounce: Double = 0.25, duration: Double = 0.45) {
        self.type = type
        self.bounce = Self.bounceValue(bounce)
        self.duration = Self.durationValue(duration)
    }
    private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    private static func bounceValue(_ value: Double) -> Double {
        rounded(UISliderValue(value, range: 0...0.8, step: 0.05).value)
    }
    private static func durationValue(_ value: Double) -> Double {
        rounded(UISliderValue(value, range: 0.1...1.5, step: 0.05).value)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    public var bounceControl: UISliderValue { UISliderValue(bounce, range: 0...0.8, step: 0.05) }
    public var durationControl: UISliderValue { UISliderValue(duration, range: 0.1...1.5, step: 0.05) }
    public func isSelected(_ preset: Preset) -> Bool {
        duration == preset.duration && (type == .ease || bounce == preset.bounce)
    }
    public var snippet: String {
        "var motion = UIMotionPlayground(\n    type: .\(type.rawValue),\n    bounce: \(Self.number(bounce)),\n    duration: \(Self.number(duration))\n)\nmotion.replay(at: clock)"
    }
    private static func number(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    private mutating func scheduleReplay(at time: Double, delay: Double) {
        replayDeadline = time + delay
        copyFeedback = .idle
        copyDeadline = nil
        lastTime = time
    }
    @discardableResult public mutating func setType(_ type: TransitionType, at time: Double) -> Bool {
        guard accepts(time), type != self.type else { return false }
        self.type = type
        scheduleReplay(at: time, delay: 0)
        return true
    }
    @discardableResult public mutating func setBounce(_ value: Double, at time: Double) -> Bool {
        guard type == .spring, value.isFinite, accepts(time) else { return false }
        let next = Self.bounceValue(value)
        guard next != bounce else { return false }
        bounce = next
        scheduleReplay(at: time, delay: 0.12)
        return true
    }
    @discardableResult public mutating func setDuration(_ value: Double, at time: Double) -> Bool {
        guard value.isFinite, accepts(time) else { return false }
        let next = Self.durationValue(value)
        guard next != duration else { return false }
        duration = next
        scheduleReplay(at: time, delay: 0.12)
        return true
    }
    @discardableResult public mutating func selectPreset(_ index: Int, at time: Double) -> Bool {
        guard Self.presets.indices.contains(index), accepts(time) else { return false }
        let preset = Self.presets[index]
        bounce = preset.bounce
        duration = preset.duration
        // Presets retain Ease mode, matching the source chips.
        scheduleReplay(at: time, delay: 0)
        return true
    }
    /// Replay switches direction and restarts the card/badge entrance. Ongoing
    /// box/knob travel is sampled first, so rapid replay has no position jump.
    @discardableResult public mutating func replay(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard accepts(time) else { return false }
        sample(at: time)
        let velocity = boxFlight?.sample(at: time).velocity ?? 0
        self.reducedMotion = reducedMotion
        lastTime = time
        replayDeadline = nil
        side.toggle()
        replayCount &+= 1
        let target = side ? 1.0 : 0.0
        if reducedMotion {
            boxFlight = nil
            entryFlight = nil
            presentation = Presentation(box: target, knob: target, cardScale: 1, cardOpacity: 1, badgeScale: 1)
        } else {
            boxFlight = Flight(
                from: presentation.box, to: target, velocity: velocity, at: time, type: type, bounce: bounce,
                duration: duration)
            entryFlight = Flight(from: 0, to: 1, velocity: 0, at: time, type: type, bounce: bounce, duration: duration)
            presentation.cardScale = 0.8
            presentation.cardOpacity = 0
            presentation.badgeScale = 0
        }
        return true
    }
    private mutating func sample(at time: Double) {
        if let boxFlight {
            let value = boxFlight.sample(at: time).value
            presentation.box = value
            presentation.knob = value
            if time >= boxFlight.end { self.boxFlight = nil }
        }
        if let entryFlight {
            let value = entryFlight.sample(at: time).value
            presentation.cardScale = max(0, 0.8 + value * 0.2)
            presentation.cardOpacity = min(1, max(0, value))
            presentation.badgeScale = max(0, value)
            if time >= entryFlight.end { self.entryFlight = nil }
        }
    }
    /// Pass visible=true only when at least 40% of the stage is shown. The
    /// initial entrance waits 300ms once, just like useViewport(seen).
    @discardableResult public mutating func advance(at time: Double, visible: Bool, reducedMotion: Bool = false) -> Bool
    {
        guard accepts(time) else { return false }
        let old = presentation
        let oldCount = replayCount
        let oldFeedback = copyFeedback
        lastTime = time
        isVisible = visible
        self.reducedMotion = reducedMotion
        if visible, !hasBeenSeen {
            hasBeenSeen = true
            // The source's first-seen replaySoon(300) clears any prior timer,
            // including a parameter change while the stage was offscreen.
            replayDeadline = time + 0.3
        }
        if let deadline = replayDeadline, time >= deadline { _ = replay(at: time, reducedMotion: reducedMotion) }
        if reducedMotion {
            boxFlight = nil
            entryFlight = nil
            let target = side ? 1.0 : 0.0
            presentation = Presentation(box: target, knob: target, cardScale: 1, cardOpacity: 1, badgeScale: 1)
        } else {
            sample(at: time)
        }
        if let deadline = copyDeadline, time >= deadline {
            copyFeedback = .idle
            copyDeadline = nil
        }
        return old != presentation || oldCount != replayCount || oldFeedback != copyFeedback
    }
    public var isAnimating: Bool { isVisible && !reducedMotion && (boxFlight != nil || entryFlight != nil) }
    public var nextDeadline: Double? {
        [replayDeadline, copyDeadline].compactMap { $0 }.min()
    }
    @discardableResult public mutating func copy(at time: Double, using write: (String) -> Bool) -> Bool {
        guard accepts(time) else { return false }
        let success = write(snippet)
        lastTime = time
        copyFeedback = success ? .copied : .failed
        copyDeadline = time + 1.5
        return success
    }

    /// Use helpers.tsx springEasing here. ControlSpring clamps away the larger bounce presets.
    private struct Flight: Sendable {
        let from, to, velocity, start, duration, frequency, damping: Double
        let type: TransitionType
        var end: Double { start + duration }
        init(
            from: Double, to: Double, velocity: Double, at time: Double, type: TransitionType, bounce: Double,
            duration: Double
        ) {
            self.from = from
            self.to = to
            self.velocity = velocity
            start = time
            self.type = type
            self.duration = duration
            damping = 1 - bounce
            frequency = UISpringCurve.frequency(damping: damping) / duration
        }
        func sample(at time: Double) -> (value: Double, velocity: Double) {
            let elapsed = max(0, time - start)
            guard elapsed < duration else { return (to, 0) }
            if type == .ease {
                let progress = Self.ease(elapsed / duration)
                return (from + (to - from) * progress, 0)
            }
            let displacement = from - to
            let decay = damping * frequency
            let envelope = exp(-decay * elapsed)
            if damping >= 1 {
                let coefficient = velocity + frequency * displacement
                return (
                    to + envelope * (displacement + coefficient * elapsed),
                    envelope * (velocity - frequency * coefficient * elapsed)
                )
            }
            let oscillation = frequency * sqrt(1 - damping * damping)
            let coefficient = (velocity + decay * displacement) / oscillation
            let sine = sin(oscillation * elapsed)
            let cosine = cos(oscillation * elapsed)
            return (
                to + envelope * (displacement * cosine + coefficient * sine),
                envelope * (velocity * cosine - (decay * coefficient + oscillation * displacement) * sine)
            )
        }
        static func ease(_ fraction: Double) -> Double { UIFeedbackCurve.easeOut.value(fraction) }
    }

    public struct Layout: Sendable {
        public let bounds, controls, segments, bounceLabel, durationLabel, code, copy, stage, track, previewRow,
            previewSwitch, replay: Rect
        public let bounceSlider, durationSlider: UISliderLayout
        public let presets: [Rect]
    }
    private static let presetWidths = presets.map { max(58, UIBadge.width($0.name, size: .medium)) }
    public func layout(in rect: Rect) -> Layout {
        guard rect.isFinite, rect.width > 0 else {
            let zero = Rect(0, 0, 0, 0)
            let slider = UISliderLayout(track: Rect(0, 0, 0, 0), hitRect: Rect(0, 0, 0, 0))
            return Layout(
                bounds: zero, controls: zero, segments: zero, bounceLabel: zero, durationLabel: zero,
                code: zero, copy: zero, stage: zero, track: zero, previewRow: zero, previewSwitch: zero, replay: zero,
                bounceSlider: slider, durationSlider: slider, presets: [])
        }
        let frame = rect
        let horizontal = frame.width >= 720
        let controlWidth = horizontal ? min(340, max(0, (frame.width - 16) * 0.45)) : frame.width
        let segments = Rect(frame.x, frame.y, min(200, controlWidth), 36)
        let bounceLabel = Rect(frame.x, frame.y + 48, controlWidth, 18)
        let bounceSlider = UISliderLayout(in: Rect(frame.x, frame.y + 68, controlWidth, 32))
        let durationLabel = Rect(frame.x, frame.y + 112, controlWidth, 18)
        let durationSlider = UISliderLayout(in: Rect(frame.x, frame.y + 132, controlWidth, 32))
        var presetFrames: [Rect] = []
        var x = frame.x
        var y = frame.y + 176
        for width in Self.presetWidths {
            let width = min(controlWidth, width)
            if x > frame.x, x + width > frame.x + controlWidth {
                x = frame.x
                y += 36
            }
            presetFrames.append(Rect(x, y, width, 30))
            x += width + 6
        }
        let code = Rect(frame.x, y + 42, controlWidth, 142)
        let copy = Rect(code.x + max(0, code.width - 112), code.y + 4, min(108, code.width), 28)
        let controlHeight = code.y + code.height - frame.y
        let controls = Rect(frame.x, frame.y, controlWidth, controlHeight)
        let stage =
            horizontal
            ? Rect(frame.x + controlWidth + 16, frame.y, max(0, frame.width - controlWidth - 16), controlHeight)
            : Rect(frame.x, frame.y + controlHeight + 16, frame.width, 244)
        let padding = stage.width < 640 ? 16.0 : 24.0
        let inside = max(0, stage.width - padding * 2)
        let blockTop = stage.y + max(padding, (stage.height - 200) / 2)
        let track = Rect(stage.x + padding, blockTop, inside, 64)
        let row = Rect(track.x, track.y + 84, inside, 64)
        let compact = inside < 240
        let cardWidth = compact ? 70.0 : 92.0
        let gap = compact ? 8.0 : 20.0
        let toggle = Rect(row.x + 16 + cardWidth + gap, row.y + 21, 38, 22)
        let replay = Rect(stage.x + (stage.width - 88) / 2, row.y + 84, 88, 32)
        let height = horizontal ? controlHeight : controlHeight + 16 + stage.height
        return Layout(
            bounds: Rect(frame.x, frame.y, frame.width, height), controls: controls, segments: segments,
            bounceLabel: bounceLabel, durationLabel: durationLabel, code: code, copy: copy, stage: stage, track: track,
            previewRow: row, previewSwitch: toggle, replay: replay, bounceSlider: bounceSlider,
            durationSlider: durationSlider, presets: presetFrames)
    }
    public func height(width: Double) -> Double { layout(in: Rect(0, 0, width, 0)).bounds.height }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil,
        sliderAction: L.Action = .choose, into list: inout L
    ) {
        guard rect.isFinite, rect.width >= 180, rect.height > 0
        else { return }
        let geometry = layout(in: rect)
        var buffer = DrawingList<L.Action>(width: rect.width, height: rect.height)
        let firstMode = buffer.hits.count
        UIControls.segments(
            ["Spring", "Ease"], selected: type == .spring ? 0 : 1, in: geometry.segments,
            values: [id + ".type.spring", id + ".type.ease"],
            focused: focused == id + ".type.spring" ? 0 : (focused == id + ".type.ease" ? 1 : nil), into: &buffer)
        for index in firstMode..<buffer.hits.count {
            let spring = buffer.hits[index].value == id + ".type.spring"
            buffer.hits[index].accessibility.role = .radio
            buffer.hits[index].accessibility.checked = spring == (type == .spring)
            buffer.hits[index].accessibility.label = spring ? "Spring" : "Ease"
            buffer.hits[index].accessibility.help =
                "Arrow keys switch motion type. Home selects Spring; End selects Ease."
        }
        for (label, value, labelFrame, slider, part, enabled) in [
            ("Bounce", bounceControl, geometry.bounceLabel, geometry.bounceSlider, "bounce", type == .spring),
            ("Duration", durationControl, geometry.durationLabel, geometry.durationSlider, "duration", true),
        ] {
            let ink: Ink = enabled ? .text : .muted
            buffer.text(label, labelFrame.x, labelFrame.y, max(0, labelFrame.width - 70), size: 12, ink: ink)
            buffer.commands.append(
                .rightText(labelFrame, Self.number(value.value) + (part == "duration" ? "s" : ""), 12, ink, true))
            buffer.commands.append(.rounded(slider.track, 3, .line))
            if value.fraction > 0 {
                buffer.commands.append(
                    .rounded(
                        Rect(slider.track.x, slider.track.y, slider.track.width * value.fraction, slider.track.height),
                        3, enabled ? .accent : .muted))
            }
            let thumb = Rect(slider.x(for: value.fraction) - 9, slider.track.y - 6, 18, 18)
            if focused == "slider:" + id + "." + part { buffer.commands.append(.ellipse(thumb.inset(-4), .selected)) }
            buffer.commands.append(.ellipse(thumb, enabled ? .text : .muted))
            if enabled {
                let hit = ControlRegion<L.Action>(
                    slider.hitRect, sliderAction, String(value.value), accessibility: .init(label: label),
                    keyboardID: "slider:" + id + "." + part, slider: value)
                buffer.hits.append(hit)
            }
        }
        for (index, frame) in geometry.presets.enumerated() {
            let preset = Self.presets[index]
            let selected = isSelected(preset)
            let value = id + ".preset.\(index)"
            if selected {
                buffer.commands.append(.rounded(frame, 15, .selected))
                buffer.commands.append(.roundedStroke(frame.inset(0.5), 15, 1, .accent.opacity(0.4)))
            } else {
                buffer.commands.append(.roundedStroke(frame.inset(0.5), 15, 1, .line))
            }
            buffer.commands.append(.centerText(frame, preset.name, 11, selected ? .accent : .muted, false))
            UIControls.focus(frame, state: focused == value ? .focused : .normal, into: &buffer)
            buffer.hits.append(
                ControlRegion(frame, .choose, value, accessibility: .init(label: preset.name, checked: selected)))
        }
        buffer.commands.append(.rounded(geometry.code, 8, .background))
        buffer.commands.append(.roundedStroke(geometry.code.inset(0.5), 8, 1, .line))
        buffer.text(
            "usage.swift", geometry.code.x + 12, geometry.code.y + 10, max(0, geometry.code.width - 132), size: 11,
            ink: .muted, mono: true)
        let copyLabel =
            copyFeedback == .copied
            ? UIStrings.Status.copied : (copyFeedback == .failed ? UIStrings.Status.copyFailed : UIStrings.Action.copy)
        UIControls.button(
            copyLabel, in: geometry.copy, variant: .ghost, state: focused == id + ".copy" ? .focused : .normal,
            action: .choose, value: id + ".copy", accessibilityLabel: copyLabel + " motion code", into: &buffer)
        let codeText = Rect(
            geometry.code.x + 12, geometry.code.y + 34, max(0, geometry.code.width - 24), geometry.code.height - 40)
        buffer.commands.append(.clip(codeText))
        for (index, line) in snippet.components(separatedBy: "\n").enumerated() {
            buffer.text(
                line, codeText.x, codeText.y + Double(index) * 17, codeText.width, size: 11, ink: .text, mono: true)
        }
        buffer.commands.append(.unclip)
        buffer.hits.append(
            ControlRegion(codeText, .choose, id + ".code", accessibility: .init(label: snippet, role: .staticText)))
        buffer.commands.append(.rounded(geometry.stage, 12, .background))
        buffer.commands.append(.roundedStroke(geometry.stage.inset(0.5), 12, 1, .line))
        buffer.commands.append(.clipRounded(geometry.stage, 12))
        var dotY = geometry.stage.y + 9
        while dotY < geometry.stage.y + geometry.stage.height {
            var dotX = geometry.stage.x + 9
            while dotX < geometry.stage.x + geometry.stage.width {
                buffer.commands.append(.ellipse(Rect(dotX, dotY, 1.5, 1.5), .line))
                dotX += 18
            }
            dotY += 18
        }
        for row in [geometry.track, geometry.previewRow] {
            buffer.commands.append(.rounded(row, 8, .panel))
            buffer.commands.append(.roundedStroke(row.inset(0.5), 8, 1, .line))
        }
        let travel = max(0, geometry.track.width - 72)
        buffer.commands.append(
            .rounded(Rect(geometry.track.x + 16 + travel * presentation.box, geometry.track.y + 12, 40, 40), 8, .accent)
        )
        let compact = geometry.previewRow.width < 240
        let cardWidth = compact ? 70.0 : 92.0
        let centerX = geometry.previewRow.x + 16 + cardWidth / 2
        let centerY = geometry.previewRow.y + 32
        let scale = presentation.cardScale
        let card = Rect(centerX - cardWidth * scale / 2, centerY - 23 * scale, cardWidth * scale, 46 * scale)
        buffer.commands.append(.rounded(card, 6, .panel.opacity(presentation.cardOpacity)))
        buffer.commands.append(.roundedStroke(card.inset(0.5), 6, 1, .line.opacity(presentation.cardOpacity)))
        buffer.text(
            "Card", card.x + 10 * scale, card.y + 6 * scale, max(0, card.width - 20 * scale), size: 13 * scale,
            ink: .text.opacity(presentation.cardOpacity))
        buffer.text(
            "Scale in", card.x + 10 * scale, card.y + 24 * scale, max(0, card.width - 20 * scale), size: 11 * scale,
            ink: .muted.opacity(presentation.cardOpacity))
        let toggle = geometry.previewSwitch
        buffer.commands.append(.rounded(toggle, 11, side ? .text : .line))
        let knob = Rect(toggle.x + 3 + 16 * presentation.knob, toggle.y + 3, 16, 16)
        buffer.commands.append(.ellipse(knob, .panel))
        UIControls.focus(toggle, state: focused == id + ".switch" ? .focused : .normal, into: &buffer)
        buffer.hits.append(
            ControlRegion(
                toggle, .choose, id + ".switch",
                accessibility: .init(label: "Preview switch", role: .checkbox, checked: side)))
        let badgeWidth = compact ? 34.0 : 42.0
        let gap = compact ? 8.0 : 20.0
        let badgeScale = presentation.badgeScale
        let badge = Rect(
            toggle.x + toggle.width + gap + badgeWidth * (1 - badgeScale) / 2, toggle.y + 11 - 10 * badgeScale,
            badgeWidth * badgeScale, 20 * badgeScale)
        if badgeScale > 0 {
            buffer.commands.append(.rounded(badge, 10 * badgeScale, .selected))
            buffer.commands.append(.centerText(badge, "New", 10 * badgeScale, .accent, false))
        }
        UIControls.button(
            "Replay", in: geometry.replay, state: focused == id + ".replay" ? .focused : .normal,
            action: .choose, value: id + ".replay", into: &buffer)
        buffer.commands.append(.unclip)
        buffer.hits.append(
            ControlRegion(
                geometry.track, .choose, id + ".status",
                accessibility: .init(
                    label: type.rawValue.capitalized + ". Bounce " + Self.number(bounce) + ". Duration "
                        + Self.number(duration) + " seconds. Preview " + (side ? "on" : "off") + ".", role: .staticText)
            ))
        list.commands.append(.clip(rect))
        list.commands += buffer.commands
        list.commands.append(.unclip)
        list.hits += buffer.hits.filter {
            $0.rect.width > 0 && $0.rect.height > 0 && $0.rect.x >= rect.x && $0.rect.y >= rect.y
                && $0.rect.x + $0.rect.width <= rect.x + rect.width + 0.001
                && $0.rect.y + $0.rect.height <= rect.y + rect.height + 0.001
        }
    }
}
