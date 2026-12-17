import Foundation

/// A nonmodal, region-local tour. Targets and time come from the host; effects
/// request changes and focus without touching native focus, windows or storage.
public struct UIOnboardingTour: Sendable {
    public struct Step: Sendable, Hashable {
        public var target, title: String, body: String?
        public init(target: String, title: String, body: String? = nil) {
            self.target = target
            self.title = title
            self.body = body
        }
    }
    public enum Control: String, Sendable { case next, skip }
    public enum Effect: Sendable, Equatable {
        case stepChanged(Int)
        case focusNext
    }
    public private(set) var steps: [Step], step: Int
    private(set) var controlled: Bool
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    var metricRevision = 0, layoutRevision = 0
    public var open: Bool { steps.indices.contains(step) }
    public var ready: Bool { open && geometry != nil }
    public var isAnimating: Bool {
        visible
            && (spotlightMotion.isAnimating || tooltipMotion.isAnimating || spotlightAlpha.isAnimating
                || tooltipAlpha.isAnimating || contentAlpha.isAnimating)
    }
    public var nextDeadline: Double? {
        guard visible else { return nil }
        return [
            spotlightMotion.deadline, tooltipMotion.deadline, spotlightAlpha.deadline, tooltipAlpha.deadline,
            contentAlpha.deadline,
        ].compactMap { $0 }.filter { $0 > lastTime }.min()
    }
    var geometry: Geometry?, retained: Geometry?, displayedStep: Step?, displayedIndex = 0, displayedCount = 0
    var metrics: Metrics?, metricKey: MetricKey?, spotlightMotion = BoxMotion(), tooltipMotion = BoxMotion()
    var spotlightAlpha = UIFeedbackValue(0), tooltipAlpha = UIFeedbackValue(0), contentAlpha = UIFeedbackValue(1),
        exiting = false,
        tooltipPresent = false
    var effects: [Effect] = []
    public init(steps: [Step], step: Int? = nil, defaultStep: Int = -1) {
        self.steps = steps
        self.step = step ?? defaultStep
        controlled = step != nil
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    /// Controlled input is accepted verbatim. Only navigation normalizes invalid
    /// indices to -1, matching the source's `go` rather than clamping to an end.
    public mutating func synchronize(step: Int, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        accept(step, at: now)
    }
    public mutating func synchronizeSteps(_ steps: [Step], at now: Double) {
        guard accepts(now), steps != self.steps else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let wasOpen = open
        self.steps = steps
        metricKey = nil
        if wasOpen && !open { close(at: now) }
    }
    public mutating func go(_ index: Int, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let next = steps.indices.contains(index) ? index : -1
        if !controlled { accept(next, at: now) }
        effects.append(.stepChanged(next))
    }
    @discardableResult public mutating func activate(_ control: Control, at now: Double) -> Bool {
        guard accepts(now), open else { return false }
        switch control {
        case .next: go(step + 1, at: now)
        case .skip:
            guard step < steps.count - 1 else { return false }
            go(-1, at: now)
        }
        return true
    }
    /// Escape precedes the editable-field guard. Arrow keys bubble in the web
    /// source; a true result means navigation occurred, not preventDefault.
    @discardableResult public mutating func key(_ key: String, editable: Bool = false, at now: Double) -> Bool {
        guard accepts(now), open else { return false }
        if key == .escape {
            go(-1, at: now)
            return true
        }
        guard !editable else { return false }
        if key == .arrowRight {
            go(step + 1, at: now)
            return true
        }
        if key == .arrowLeft, step > 0 {
            go(step - 1, at: now)
            return true
        }
        return false
    }
    private mutating func accept(_ next: Int, at now: Double) {
        guard next != step else { return }
        let wasOpen = open
        step = next
        metricKey = nil
        if wasOpen && !open {
            close(at: now)
        } else if open {
            contentAlpha = UIFeedbackValue(0)
            contentAlpha.retarget(
                1, at: now, duration: reducedMotion ? 0.15 : 0.2, curve: reducedMotion ? .linear : .cssEaseOut,
                snap: !visible)
        }
    }
    private mutating func close(at now: Double) {
        geometry = nil
        exiting = retained != nil
        tooltipPresent = false
        spotlightAlpha.retarget(0, at: now, duration: reducedMotion ? 0.1 : 0.2, curve: .easeIn, snap: !visible)
        // The tooltip has no --ui-do override: theme's default is 150ms.
        tooltipAlpha.retarget(0, at: now, duration: reducedMotion ? 0.1 : 0.15, curve: .easeIn, snap: !visible)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        let changedReduction = self.reducedMotion != reducedMotion
        self.reducedMotion = reducedMotion
        spotlightMotion.advance(at: now, snap: !visible || reducedMotion)
        tooltipMotion.advance(at: now, snap: !visible || reducedMotion)
        spotlightAlpha.advance(at: now, snap: !visible)
        tooltipAlpha.advance(at: now, snap: !visible)
        contentAlpha.advance(at: now, snap: !visible)
        if changedReduction, reducedMotion {
            if spotlightAlpha.isAnimating {
                spotlightAlpha.retime(at: now, duration: exiting ? 0.1 : 0.15, curve: exiting ? .easeIn : .linear)
            }
            if tooltipAlpha.isAnimating {
                tooltipAlpha.retime(at: now, duration: exiting ? 0.1 : 0.15, curve: exiting ? .easeIn : .linear)
            }
            if contentAlpha.isAnimating { contentAlpha.retime(at: now, duration: 0.15, curve: .linear) }
        }
        if exiting, !spotlightAlpha.isAnimating, !tooltipAlpha.isAnimating {
            retained = nil
            displayedStep = nil
            exiting = false
        }
    }
}

extension UIOnboardingTour {
    struct BoxMotion: Sendable {
        var value = Rect(0, 0, 0, 0), target = Rect(0, 0, 0, 0), from = Rect(0, 0, 0, 0), began: Double?, duration = 0.0
        var isAnimating: Bool { began != nil }
        var deadline: Double? { began.map { $0 + duration } }
        mutating func retarget(_ target: Rect, at now: Double, duration: Double, snap: Bool) {
            advance(at: now, snap: snap)
            guard self.target != target || snap else { return }
            from = value
            self.target = target
            self.duration = duration
            began = now
            if snap {
                value = target
                began = nil
            }
        }
        mutating func advance(at now: Double, snap: Bool = false) {
            guard let began else { return }
            if snap || now - began >= duration {
                value = target
                self.began = nil
                return
            }
            value = Rect.mix(from, target, UIFeedbackCurve.spring.value((now - began) / duration))
        }
    }
}
