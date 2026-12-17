import Foundation

/// Identity/keyboard/presentation controller shared by native tab renderers.
/// Labels remain in the existing UITab records owned by the renderer or app.
public struct UITabNavigation: Sendable {
    public enum Orientation: Sendable { case horizontal, vertical }
    public enum Activation: Sendable { case automatic, manual }
    public enum Key: Sendable { case left, right, up, down, home, end, enter, space }
    public private(set) var ids: [String], disabled: Set<String>, selectedID: String?, focusedID: String?
    public private(set) var orientation: Orientation, activation: Activation
    private(set) var visible = false, reducedMotion = false, lastTime = 0.0, layoutRevision = 0
    private(set) var maximumScroll = 0.0, viewportLength = 0.0
    private var switched = false, scrollEndsAt: Double?
    private var rects: [Rect] = [], indicatorFrom: Rect?, indicatorTarget: Rect?, indicatorAt: Double?,
        panelAt: Double?, panelReduced = false, panelFromOpacity = 0.0
    private var scroll = UIFeedbackValue(0), leftFade = UIFeedbackValue(0), rightFade = UIFeedbackValue(0)
    public init(
        ids: [String], selectedID: String? = nil, disabled: Set<String> = [], orientation: Orientation = .horizontal,
        activation: Activation = .automatic
    ) {
        var seen = Set<String>()
        self.ids = ids.filter { seen.insert($0).inserted }
        self.disabled = disabled.intersection(self.ids)
        self.selectedID = selectedID
        self.orientation = orientation
        self.activation = activation
    }
    public var enabledIDs: [String] { ids.filter { !disabled.contains($0) } }
    /// Source manual activation keeps the selected (or first enabled) tab as the
    /// external Tab stop even while arrows temporarily focus another trigger.
    public var tabStopID: String? {
        selectedID.flatMap { ids.contains($0) && !disabled.contains($0) ? $0 : nil }
            ?? ids.first { !disabled.contains($0) }
    }
    public var scrollOffset: Double { scroll.value }
    public var scrollTarget: Double { scroll.target }
    public var leadingFade: Double { orientation == .horizontal ? leftFade.value : 0 }
    public var trailingFade: Double { orientation == .horizontal ? rightFade.value : 0 }
    public var isAnimating: Bool {
        visible
            && (panelAt != nil || leftFade.isAnimating || rightFade.isAnimating
                || (!reducedMotion && (indicatorAt != nil || scroll.isAnimating)))
    }
    public var nextDeadline: Double? { nil }
    public var panelOpacity: Double {
        guard let at = panelAt else { return 1 }
        let p = min(1, max(0, (lastTime - at) / (panelReduced ? 0.15 : 0.2)))
        return panelFromOpacity + (1 - panelFromOpacity) * (panelReduced ? p : Self.easeOut(p))
    }
    public var panelY: Double { reducedMotion ? 0 : -4 * (1 - panelOpacity) }
    public var indicatorRect: Rect? {
        guard let to = indicatorTarget else { return nil }
        guard let at = indicatorAt, let from = indicatorFrom else { return to }
        return Rect.mix(from, to, Self.indicatorEase((lastTime - at) / 0.45))
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    private func frame(_ id: String?) -> Rect? {
        guard let id, let i = ids.firstIndex(of: id), rects.indices.contains(i) else { return nil }
        return rects[i]
    }
    private func start(_ r: Rect) -> Double { orientation == .horizontal ? r.x : r.y }
    private func length(_ r: Rect) -> Double { orientation == .horizontal ? r.width : r.height }
    public mutating func configure(
        ids: [String], disabled: Set<String>, orientation: Orientation? = nil, activation: Activation? = nil,
        at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        var seen = Set<String>()
        let ids = ids.filter { seen.insert($0).inserted }
        let axis = orientation ?? self.orientation
        if ids != self.ids || axis != self.orientation {
            self.ids = ids
            self.orientation = axis
            rects = []
            indicatorFrom = nil
            indicatorTarget = nil
            indicatorAt = nil
            scroll.reset(0)
            scrollEndsAt = nil
            maximumScroll = 0
            viewportLength = 0
        }
        self.disabled = disabled.intersection(self.ids)
        if let activation { self.activation = activation }
        if let focusedID, !self.ids.contains(focusedID) { self.focusedID = nil }
    }
    /// Geometry is local, unscrolled tab bounds. Page scrolling never invalidates
    /// this cache. The existing UITabStripLayout supplies these native rectangles.
    public mutating func prepare(frames: [Rect], viewportLength: Double, at now: Double) {
        guard accepts(now), frames.count == ids.count, viewportLength.isFinite, viewportLength >= 0,
            frames.allSatisfy({
                [$0.x, $0.y, $0.width, $0.height].allSatisfy(\.isFinite) && $0.width >= 0 && $0.height >= 0
            })
        else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard frames != rects || viewportLength != self.viewportLength else { return }
        rects = frames
        self.viewportLength = viewportLength
        maximumScroll = max(0, (frames.map { start($0) + length($0) }.max() ?? 0) - viewportLength)
        scroll.reset(min(maximumScroll, max(0, scroll.value)))
        scrollEndsAt = nil
        indicatorTarget = frame(selectedID)
        indicatorFrom = indicatorTarget
        indicatorAt = nil
        layoutRevision += 1
        revealSelected(at: now)
        refreshEdges(at: now)
    }
    public mutating func focus(_ id: String?) {
        if id == nil || (ids.contains(id!) && !disabled.contains(id!)) { focusedID = id }
    }
    /// User interaction cannot activate disabled or unknown values.
    @discardableResult public mutating func select(_ id: String, at now: Double) -> Bool {
        guard ids.contains(id), !disabled.contains(id), accepts(now) else { return false }
        focusedID = id
        switched = true
        return setValue(id, at: now)
    }
    /// Controlled value updates may name an absent/disabled trigger, matching
    /// Tabs.Root; keyboard fallback still picks the first enabled trigger.
    @discardableResult public mutating func setValue(_ id: String?, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard selectedID != id else { return false }
        let previous = indicatorRect
        selectedID = id
        indicatorTarget = frame(id)
        indicatorFrom = previous
        indicatorAt = visible && !reducedMotion && previous != nil && indicatorTarget != nil ? now : nil
        panelFromOpacity = 0
        panelReduced = reducedMotion
        panelAt = visible && switched && id.flatMap({ ids.contains($0) ? $0 : nil }) != nil ? now : nil
        revealSelected(at: now)
        return true
    }
    @discardableResult public mutating func key(
        _ key: Key, at now: Double, alt: Bool = false, control: Bool = false, meta: Bool = false
    ) -> Bool {
        guard accepts(now), !alt, !control, !meta, !enabledIDs.isEmpty else { return false }
        if key == .enter || key == .space {
            guard let id = focusedID ?? tabStopID else { return false }
            _ = select(id, at: now)
            return true
        }
        let direction: Int
        switch (orientation, key) {
        case (_, .home), (_, .end): direction = 0
        case (.horizontal, .left), (.vertical, .up): direction = -1
        case (.horizontal, .right), (.vertical, .down): direction = 1
        default: return false
        }
        var next: String?
        if key == .home {
            next = enabledIDs.first
        } else if key == .end {
            next = enabledIDs.last
        } else {
            let n = ids.count
            let current = (focusedID ?? tabStopID).flatMap { ids.firstIndex(of: $0) } ?? (direction > 0 ? -1 : n)
            for step in 1...n {
                let i = ((current + direction * step) % n + n) % n
                if !disabled.contains(ids[i]) {
                    next = ids[i]
                    break
                }
            }
        }
        guard let next else { return false }
        focusedID = next
        if activation == .automatic { _ = select(next, at: now) } else { revealFocused(at: now) }
        return true
    }
    /// Only horizontal delta belongs to the authored overflowing list. Returning
    /// false at an edge lets the host leave ordinary outer-page scrolling alone.
    @discardableResult public mutating func scroll(by delta: Double, at now: Double) -> Bool {
        guard orientation == .horizontal, delta.isFinite, accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let before = scroll.value
        let next = min(maximumScroll, max(0, before + delta))
        scroll.reset(next)
        scrollEndsAt = nil
        refreshEdges(at: now)
        return next != before
    }
    public mutating func revealSelected(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard let r = frame(selectedID) else { return }
        reveal(r, pad: orientation == .horizontal ? 24 : 0, at: now)
    }
    public mutating func revealFocused(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard let r = frame(focusedID) else { return }
        reveal(r, pad: 0, at: now)
    }
    private mutating func reveal(_ r: Rect, pad: Double, at now: Double) {
        guard viewportLength > 0 else { return }
        let from = start(r)
        let to = from + length(r)
        let offset = scroll.value
        let requested =
            from - pad < offset ? from - pad : (to + pad > offset + viewportLength ? to + pad - viewportLength : offset)
        let target = min(maximumScroll, max(0, requested))
        if target != scroll.target { scrollEndsAt = visible && !reducedMotion ? now + 0.28 : nil }
        scroll.retarget(target, at: now, duration: 0.28, curve: .easeOut, snap: !visible || reducedMotion)
        refreshEdges(at: now)
    }
    private mutating func refreshEdges(at now: Double) {
        let snap = !visible
        leftFade.retarget(
            orientation == .horizontal && scroll.value > 2 ? 1 : 0, at: now, duration: 0.2, curve: .standard, snap: snap
        )
        rightFade.retarget(
            orientation == .horizontal && scroll.value < maximumScroll - 2 ? 1 : 0, at: now, duration: 0.2,
            curve: .standard, snap: snap)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        let priorOpacity = panelOpacity
        if reducedMotion && !self.reducedMotion && panelAt != nil {
            panelFromOpacity = priorOpacity
            panelAt = now
            panelReduced = true
        }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        let edgeAt = scrollEndsAt.map { now >= $0 ? $0 : now } ?? now
        scroll.advance(at: now, snap: snap)
        if snap || scrollEndsAt.map({ now >= $0 }) == true { scrollEndsAt = nil }
        refreshEdges(at: edgeAt)
        leftFade.advance(at: now, snap: !visible)
        rightFade.advance(at: now, snap: !visible)
        if snap {
            indicatorAt = nil
            indicatorFrom = indicatorTarget
        }
        if !visible { panelAt = nil }
        if let at = indicatorAt, now - at >= 0.45 {
            indicatorAt = nil
            indicatorFrom = indicatorTarget
        }
        if let at = panelAt, now - at >= (panelReduced ? 0.15 : 0.2) { panelAt = nil }
        refreshEdges(at: now)
    }
    private static func easeOut(_ input: Double) -> Double { UIFeedbackCurve.cssEaseOut.value(input) }
    private static func indicatorEase(_ input: Double) -> Double { indicatorCurve.value(input) }
    private static let indicatorCurve = UISpringCurve(0.2)
}
