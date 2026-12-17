import Foundation

/// Native ImageCompare from OneShot UI 0.13.0, src/lib/media.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Hosts own image loading,
/// visibility, pointer capture and animation scheduling.
public struct UIImageCompare: Sendable {
    public struct Image: Sendable {
        public let path: String?
        public let description: String
        public let aspectRatio: Double

        public init(path: String?, description: String, aspectRatio: Double = 4.0 / 3) {
            self.path = path
            self.description = description
            self.aspectRatio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 4.0 / 3
        }
    }

    public enum Key: Sendable { case left, right, home, end }
    public enum PointerKind: Sendable { case mouse, touch }

    public struct Layout: Sendable {
        public let frame, beforeImage, afterImage, beforeClip, handle, handleHit: Rect
        public let dividerX: Double
        public let slider: UISliderLayout
    }

    public let before, after: Image
    public let aspectRatio: Double
    public private(set) var position: Double
    private(set) var isDragging = false
    private(set) var hasEntered = false
    private(set) var hasInteracted = false
    private(set) var introElapsed = 0.0
    private var lastTime: Double?
    private var wasVisible = false
    private var touchOrigin: UIChartVertex?

    public init(before: Image, after: Image, position: Double = 50, aspectRatio: Double = 4.0 / 3) {
        self.before = before
        self.after = after
        self.position = UISliderValue(position, range: 0...100, step: 5, snapsToStep: false).value
        self.aspectRatio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 4.0 / 3
    }

    public var isAnimating: Bool { hasEntered && !hasInteracted && introElapsed < 1.4 }

    public var displayedPosition: Double {
        guard isAnimating else { return position }
        let progress = introElapsed / 1.4
        let displacement = sin(progress * 2 * Double.pi) * 22 * (1 - progress)
        return min(100, max(0, position + displacement))
    }

    public var sliderValue: UISliderValue {
        UISliderValue(displayedPosition, range: 0...100, step: 5, snapsToStep: false)
    }

    /// The damped reveal runs once, pauses offscreen and stops on interaction.
    /// Returning to view never consumes a hidden interval.
    public mutating func advance(at time: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return }
        let difference = lastTime.map { time - $0 } ?? 0
        let delta = visible && wasVisible && difference.isFinite ? difference : 0
        lastTime = time
        wasVisible = visible
        guard visible, !hasInteracted else { return }
        if !hasEntered {
            hasEntered = true
            introElapsed = 0
        } else {
            introElapsed = min(1.4, introElapsed + delta)
        }
        if reducedMotion { introElapsed = 1.4 }
    }

    private mutating func stopIntro() {
        position = displayedPosition
        hasInteracted = true
    }

    @discardableResult public mutating func setPosition(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        let old = displayedPosition
        let wasAnimating = isAnimating
        hasInteracted = true
        position = sliderValue.setting(value).value
        return position != old || wasAnimating
    }

    @discardableResult public mutating func key(_ key: Key) -> Bool {
        let value: Double
        switch key {
        case .left: value = sliderValue.adjusting(by: -1).value
        case .right: value = sliderValue.adjusting(by: 1).value
        case .home: value = 0
        case .end: value = 100
        }
        return setPosition(value)
    }

    private static func cover(_ frame: Rect, aspectRatio: Double) -> Rect {
        let width = max(frame.width, frame.height * aspectRatio)
        let height = width / aspectRatio
        guard width.isFinite, height.isFinite, height > 0 else { return frame }
        return Rect(frame.x + (frame.width - width) / 2, frame.y + (frame.height - height) / 2, width, height)
    }

    public func layout(in rect: Rect) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            let empty = Rect(0, 0, 0, 0)
            return Layout(
                frame: empty, beforeImage: empty, afterImage: empty, beforeClip: empty,
                handle: empty, handleHit: empty, dividerX: 0,
                slider: UISliderLayout(track: empty, hitRect: empty, thumbDiameter: 34))
        }
        let frame = rect.fitting(aspectRatio: aspectRatio)
        let dividerX = frame.x + frame.width * sliderValue.fraction
        let handle = Rect(dividerX - 17, frame.y + frame.height / 2 - 17, 34, 34)
        let track = Rect(frame.x, frame.y + frame.height / 2, frame.width, 1)
        return Layout(
            frame: frame, beforeImage: Self.cover(frame, aspectRatio: before.aspectRatio),
            afterImage: Self.cover(frame, aspectRatio: after.aspectRatio),
            beforeClip: Rect(frame.x, frame.y, max(0, dividerX - frame.x), frame.height),
            handle: handle, handleHit: handle.clipped(to: frame), dividerX: dividerX,
            slider: UISliderLayout(track: track, hitRect: frame, thumbDiameter: 34))
    }

    private mutating func moveDivider(x: Double, in rect: Rect) -> Bool {
        let geometry = layout(in: rect)
        guard geometry.frame.width > 0 else { return false }
        return setPosition(geometry.slider.fraction(at: x) * 100)
    }

    /// Mouse presses anywhere jump immediately. Touches on the picture wait for
    /// sideways intent, while touching the handle captures immediately.
    @discardableResult public mutating func beginPointer(
        x: Double, y: Double, in rect: Rect,
        kind: PointerKind = .mouse
    ) -> Bool {
        let geometry = layout(in: rect)
        guard x.isFinite, y.isFinite, geometry.frame.width > 0, geometry.frame.contains(x, y) else { return false }
        stopIntro()
        touchOrigin = nil
        if kind == .mouse || geometry.handleHit.contains(x, y) {
            isDragging = true
            _ = moveDivider(x: x, in: rect)
            return true
        }
        touchOrigin = UIChartVertex(x, y)
        return false
    }

    @discardableResult public mutating func movePointer(x: Double, y: Double, in rect: Rect) -> Bool {
        guard x.isFinite, y.isFinite else { return false }
        if isDragging {
            _ = moveDivider(x: x, in: rect)
            return true
        }
        guard let origin = touchOrigin else { return false }
        let dx = abs(x - origin.x)
        let dy = abs(y - origin.y)
        if dy > 6, dy >= dx {
            touchOrigin = nil
            return false
        }
        guard dx > 6, dx > dy else { return false }
        touchOrigin = nil
        isDragging = true
        _ = moveDivider(x: x, in: rect)
        return true
    }

    @discardableResult public mutating func endPointer(x: Double, y: Double, in rect: Rect) -> Bool {
        let captured = isDragging
        let hadTouch = touchOrigin != nil
        if hadTouch, x.isFinite, y.isFinite {
            _ = moveDivider(x: x, in: rect)
        }
        touchOrigin = nil
        isDragging = false
        return captured || hadTouch
    }

    public mutating func cancelPointer() {
        touchOrigin = nil
        isDragging = false
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, sliderAction: L.Action = .choose,
        focused: Bool = false, into list: inout L
    ) {
        let geometry = layout(in: rect)
        let frame = geometry.frame
        guard frame.width > 0, frame.height > 0 else { return }
        list.commands.append(.clipRounded(frame, 8))
        list.fill(frame, .raised)
        if let path = after.path, !path.isEmpty { list.commands.append(.image(geometry.afterImage, path)) }
        list.commands.append(.clip(geometry.beforeClip))
        if let path = before.path, !path.isEmpty { list.commands.append(.image(geometry.beforeImage, path)) }
        list.commands.append(.unclip)
        let labelWidth = min(58, max(0, (frame.width - 24) / 2))
        for (label, left) in [("Before", true), ("After", false)] {
            let x = left ? frame.x + 10 : frame.x + frame.width - labelWidth - 10
            let badge = Rect(x, frame.y + 10, labelWidth, 22)
            list.commands.append(.rounded(badge, 11, Ink(0, 0, 0, 0.45)))
            list.commands.append(.centerText(badge, label, 11, Ink(1, 1, 1), false))
        }
        list.fill(Rect(geometry.dividerX - 1, frame.y, 2, frame.height), Ink(1, 1, 1))
        list.commands.append(.ellipse(geometry.handle.inset(-2), Ink(0, 0, 0, 0.18)))
        list.commands.append(.ellipse(geometry.handle, Ink(1, 1, 1)))
        let centerX = geometry.dividerX
        let centerY = geometry.handle.y + 17
        list.commands.append(
            .rotatedIcon(Rect(centerX - 12, centerY - 6, 10, 12), .chevronRight, Ink(0.067, 0.067, 0.067), Double.pi))
        list.commands.append(.icon(Rect(centerX + 2, centerY - 6, 10, 12), .chevronRight, Ink(0.067, 0.067, 0.067)))
        if focused {
            list.commands.append(.arc(geometry.handle.inset(-3), 0, 2 * Double.pi, 2, .accent))
        }
        list.commands.append(.unclip)
        list.hits.append(
            ControlRegion(
                frame, .choose, id + ".before",
                accessibility: .init(label: "Before image, " + before.description, role: .staticText)))
        list.hits.append(
            ControlRegion(
                frame, .choose, id + ".after",
                accessibility: .init(label: "After image, " + after.description, role: .staticText)))
        let slider = ControlRegion<L.Action>(
            geometry.handleHit, sliderAction, String(sliderValue.value),
            accessibility: .init(
                label: "Comparison position", help: "Left and Right move by 5%. Home shows After. End shows Before."),
            keyboardID: "slider:" + id,
            slider: sliderValue)
        list.hits.append(slider)
    }
}
