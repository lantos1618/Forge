import Foundation

/// Timings translated from oneshot-ui: 400 ms stars, 50 ms stagger, 600 ms digit rolls.
public enum UIReactionMotion {
    public static func easeOut(_ value: Double) -> Double { UIFeedbackCurve.cssEaseOut.value(value) }
    public static func ratingScale(_ index: Int, at time: Double, began: Double?, reduceMotion: Bool = false) -> Double
    {
        guard !reduceMotion, let began, time.isFinite, began.isFinite, time >= began else { return 1 }
        let progress = (time - began - Double(max(0, index - 1)) * 0.05) / 0.4
        if progress < 0 { return 0.6 }
        if progress >= 1 { return 1 }
        return progress < 0.5 ? 0.6 + 0.6 * easeOut(progress * 2) : 1.2 - 0.2 * easeOut((progress - 0.5) * 2)
    }
    public static func heart(at time: Double, began: Double?, reduceMotion: Bool = false) -> (
        scale: Double, angle: Double
    ) {
        guard !reduceMotion, let began, time.isFinite, began.isFinite, time >= began, time - began < 0.5 else {
            return (1, 0)
        }
        let p = (time - began) / 0.5
        let pulse = p < 0.5 ? easeOut(p * 2) : 1 - easeOut((p - 0.5) * 2)
        return (1 + 0.45 * pulse, -12 * Double.pi / 180 * pulse)
    }
}

public enum UIRating {
    public static func draw<List: ControlDrawing>(
        _ value: Int, id: String, in rect: Rect, focusedValue: String? = nil,
        fill: [Int: Double] = [:], hoveredValue: String? = nil, chosenAt: Double? = nil, at time: Double = 0,
        reduceMotion: Bool = false, enabled: Bool = true, readOnly: Bool = false, into list: inout List
    ) {
        guard rect.width >= 140, rect.height >= 32 else { return }
        let selected = min(5, max(0, value))
        let side = min(44, min(rect.height, (rect.width - 16) / 5))
        let hover = hoveredValue.flatMap { $0.hasPrefix(id + ".") ? Int($0.dropFirst(id.count + 1)) : nil }
        let shown = enabled && !readOnly ? (hover ?? selected) : selected
        for index in 1...5 {
            let box = Rect(rect.x + Double(index - 1) * (side + 4), rect.y, side, side)
            let key = id + ".\(index)"
            let scale =
                index <= selected
                ? UIReactionMotion.ratingScale(index, at: time, began: chosenAt, reduceMotion: reduceMotion) : 1
            let glyph = min(22, side * 0.7) * scale
            let ink: Ink = index <= shown && enabled ? Ink.hex(0xF59E0B) : .muted.opacity(enabled ? 0.38 : 0.25)
            list.commands.append(
                .icon(Rect(box.x + (side - glyph) / 2, box.y + (side - glyph) / 2, glyph, glyph), .star, ink))
            if focusedValue == key { list.commands.append(.roundedStroke(box.inset(1), 6, 2, .accent)) }
            if enabled, !readOnly {
                list.hits.append(
                    ControlRegion(
                        box, .choose, key,
                        accessibility: .init(label: "\(index) of 5 stars", role: .radio, checked: index == selected)))
            }
        }
    }
}

public struct UILikeState: Sendable {
    private let baseline: Int
    private let initiallyLiked: Bool
    public private(set) var liked: Bool
    public private(set) var previousCount: Int
    private(set) var changedAt: Double?
    public var count: Int { baseline + (liked ? 1 : 0) - (initiallyLiked ? 1 : 0) }
    public init(count: Int, liked: Bool = false) {
        baseline = max(liked ? 1 : 0, min(999_999_998, count))
        initiallyLiked = liked
        self.liked = liked
        previousCount = baseline
    }
    public mutating func toggle(at time: Double? = nil) {
        previousCount = count
        liked.toggle()
        changedAt = time.flatMap { $0.isFinite ? $0 : nil }
    }
}
public enum UILikeButton {
    public static func draw<List: ControlDrawing>(
        _ state: UILikeState, id: String, in rect: Rect, at time: Double = 0, reduceMotion: Bool = false,
        focused: Bool = false, into list: inout List
    ) {
        let first = list.hits.count
        UIControls.button(
            "", in: rect, state: focused ? .focused : .normal, action: .toggle, value: id,
            accessibilityLabel: (state.liked ? "Unlike" : "Like") + ", \(state.count) likes", into: &list)
        if list.hits.count > first { list.hits[first].accessibility.checked = state.liked }
        let pose = UIReactionMotion.heart(
            at: time, began: state.liked ? state.changedAt : nil, reduceMotion: reduceMotion)
        let side = 18 * pose.scale
        list.commands.append(
            .rotatedIcon(
                Rect(rect.x + 20 - side / 2, rect.y + (rect.height - side) / 2, side, side),
                state.liked ? .heartFilled : .heart, state.liked ? .danger : .text, pose.angle))
        let p = reduceMotion ? 1 : state.changedAt.map { min(1, max(0, (time - $0) / 0.6)) } ?? 1
        UIRollingNumber.draw(
            state.count, from: state.previousCount, progress: p,
            in: Rect(rect.x + 40, rect.y + (rect.height - 20) / 2, rect.width - 48, 20), into: &list)
    }
}
public enum UIRollingNumber {
    public static func draw<List: ControlDrawing>(
        _ value: Int, from previous: Int, progress: Double, in rect: Rect, into list: inout List
    ) {
        drawFormatted(String(value), from: String(previous), progress: progress, in: rect, into: &list)
    }
    public static func drawFormatted<List: ControlDrawing>(
        _ text: String, from previous: String, progress: Double, fontSize: Double = 13, in rect: Rect,
        into list: inout List
    ) {
        drawFormatted(
            text, from: previous, interpolation: UIReactionMotion.easeOut(progress), fontSize: fontSize, in: rect,
            into: &list)
    }
    /// Render a host-prepared easing sample without applying another curve.
    /// The progress overload retains its existing reaction easing for callers.
    public static func drawFormatted<List: ControlDrawing>(
        _ text: String, from previous: String, interpolation: Double, fontSize: Double = 13, in rect: Rect,
        into list: inout List
    ) {
        let target = Array(text)
        let old = Array(previous)
        let width = fontSize * 8.5 / 13
        let p = min(1, max(0, interpolation.isFinite ? interpolation : 1))
        list.commands.append(.clip(rect))
        for (index, char) in target.enumerated() {
            let column = target.count - index
            let oldIndex = old.count - column
            let x = rect.x + Double(index) * width
            guard char.isASCII, let to = char.wholeNumberValue else {
                list.commands.append(
                    .centerText(Rect(x, rect.y, width, rect.height), String(char), fontSize, .text, true))
                continue
            }
            let from = oldIndex >= 0 ? old[oldIndex].wholeNumberValue ?? to : to
            let position = Double(from) + Double(to - from) * p
            for digit in 0...9 where abs(Double(digit) - position) < 1.1 {
                list.commands.append(
                    .centerText(
                        Rect(x, rect.y + (Double(digit) - position) * rect.height, width, rect.height), String(digit),
                        fontSize, .text, true))
            }
        }
        list.commands.append(.unclip)
    }
}

/// The reference's 120-piece, 1.8-second burst, sampled at 60 Hz independently of display refresh.
public enum UIConfetti {
    public static let duration = 1.8
    public static func draw<List: ControlDrawing>(
        x: Double, y: Double, began: Double?, at time: Double, seed: UInt64 = 1, viewport: Rect,
        reduceMotion: Bool = false, count: Int = 120, into list: inout List
    ) {
        guard !reduceMotion, let began, time.isFinite, began.isFinite, time >= began, time - began < duration else {
            return
        }
        let age = time - began
        let frames = Int(age * 60)
        let alpha = 1 - age / duration
        var random = seed
        func next() -> Double {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(random >> 11) / Double(UInt64.max >> 11)
        }
        let colors: [Ink] = [.accent, .syntaxString, .syntaxNumber, .danger, .warning]
        list.commands.append(.clip(viewport))
        for _ in 0..<max(0, count) {
            let angle = next() * Double.pi * 2
            let speed = 4 + next() * 9
            var px = x
            var py = y
            var vx = cos(angle) * speed
            var vy = sin(angle) * speed - 6
            var rotation = next() * Double.pi
            let spin = (next() - 0.5) * 0.4
            let width = 5 + next() * 5
            let color = colors[min(4, Int(next() * 5))]
            for _ in 0..<frames {
                vy += 0.32
                vx *= 0.985
                px += vx
                py += vy
                rotation += spin
            }
            list.commands.append(
                .rotatedIcon(
                    Rect(px - width / 2, py - width / 2, width, width), .confetti, color.opacity(alpha), rotation))
        }
        list.commands.append(.unclip)
    }
}
