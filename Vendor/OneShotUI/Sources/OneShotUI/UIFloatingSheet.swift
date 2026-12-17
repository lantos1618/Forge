import Foundation

public enum UIFloatingSheetDetent: Int, CaseIterable, Sendable {
    case minimized
    case compact
    case expanded
}

/// Non-modal bottom surface. Geometry is independent of the native rendering host.
public struct UIFloatingSheetLayout: Sendable, Equatable {
    public let safe: Rect
    public let bottomGap: Double
    public let bottomSafeArea: Double
    public var bottomEdge: Double { safe.y + safe.height + bottomSafeArea - bottomGap }
    public let minimizedHeight: Double
    public let compactHeight: Double
    public let expandedHeight: Double
    public init(
        safe: Rect, textScale: Double = 1, minimizedHeight: Double = 92, bottomGap: Double = 12,
        bottomSafeArea: Double = 0
    ) {
        self.safe = safe
        self.bottomSafeArea = bottomSafeArea.isFinite ? max(0, bottomSafeArea) : 0
        self.bottomGap = min(max(0, bottomGap), max(0, safe.height))
        let available = max(0, safe.height + self.bottomSafeArea - self.bottomGap - 8)
        self.minimizedHeight = min(available, max(44, minimizedHeight))
        compactHeight = max(self.minimizedHeight, min(available, safe.height * 0.5))
        expandedHeight = available
    }
    public func height(for detent: UIFloatingSheetDetent) -> Double {
        switch detent {
        case .minimized: minimizedHeight
        case .compact: compactHeight
        case .expanded: expandedHeight
        }
    }
    public func top(for detent: UIFloatingSheetDetent) -> Double { bottomEdge - height(for: detent) }
    public func constrainedTop(_ value: Double) -> Double {
        guard value.isFinite else { return top(for: .compact) }
        return min(top(for: .minimized), max(top(for: .expanded), value))
    }
    public func destination(top: Double, velocity: Double) -> UIFloatingSheetDetent {
        let speed = velocity.isFinite ? min(2500, max(-2500, velocity)) : 0
        let projected = constrainedTop(constrainedTop(top) + speed * 0.18)
        return UIFloatingSheetDetent.allCases.min {
            abs(self.top(for: $0) - projected) < abs(self.top(for: $1) - projected)
        } ?? .compact
    }
    /// Tray-attached map controls disappear on the approach to the middle stop.
    public func accessoryOpacity(at top: Double) -> Double {
        let distance = top - self.top(for: .compact)
        return min(1, max(0, distance / min(100, max(1, compactHeight - minimizedHeight))))
    }
    /// Compress the header in the minimized pill without scaling the editor text.
    public func contentOffset(at top: Double) -> Double {
        let height = bottomEdge - constrainedTop(top)
        return -20 * min(1, max(0, (112 - height) / max(1, 112 - minimizedHeight)))
    }
}

/// Direct manipulation and analytic settling share one clock and one position.
/// No view layout, workspace projection, or rendering is performed by this model.
public struct UIFloatingSheetMotion: Sendable {
    public private(set) var position: Double
    public private(set) var detent: UIFloatingSheetDetent
    public private(set) var isDragging = false
    public var isAnimating: Bool { spring?.isAnimating == true }
    private var spring: ControlSpring?
    private var dragOrigin: Double = 0
    public init(layout: UIFloatingSheetLayout, detent: UIFloatingSheetDetent = .compact) {
        self.detent = detent
        position = layout.top(for: detent)
    }
    public mutating func begin(at time: Double) {
        advance(to: time)
        spring = nil
        isDragging = true
        dragOrigin = position
    }
    public mutating func drag(translation: Double, layout: UIFloatingSheetLayout) {
        guard isDragging, translation.isFinite else { return }
        position = layout.constrainedTop(dragOrigin + translation)
    }
    public mutating func end(
        velocity: Double, at time: Double, layout: UIFloatingSheetLayout, reducedMotion: Bool = false
    ) {
        guard isDragging else { return }
        isDragging = false
        settle(
            to: layout.destination(top: position, velocity: velocity), velocity: velocity, at: time, layout: layout,
            reducedMotion: reducedMotion)
    }
    public mutating func settle(
        to detent: UIFloatingSheetDetent, velocity: Double = 0, at time: Double,
        layout: UIFloatingSheetLayout, reducedMotion: Bool = false
    ) {
        advance(to: time)
        isDragging = false
        self.detent = detent
        let target = layout.top(for: detent)
        guard !reducedMotion else {
            position = target
            spring = nil
            return
        }
        var motion = ControlSpring(
            position, velocity: velocity, time: time, style: .init(response: 0.34, damping: 0.92))
        motion.retarget(target, at: time)
        spring = motion
    }
    public mutating func advance(to time: Double) {
        guard var motion = spring else { return }
        motion.advance(to: time)
        position = motion.value
        spring = motion.isAnimating ? motion : nil
    }
}
