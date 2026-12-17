import Foundation

/// Finite host-clock motion. The active pill retargets from its sampled pose;
/// panel entry follows the direction of section travel along the nav axis.
public struct UISettingsPageMotion: Sendable {
    public private(set) var indicator: Rect?
    private(set) var panelOpacity = 1.0, panelX = 0.0, panelY = 0.0, savedOpacity = 0.0, savedY = 0.0
    private var from: Rect?, target: Rect?, indicatorAt: Double?, panelAt: Double?, section: String?, flashAt: Double?,
        horizontal = false, lastTime = 0.0
    public init() {}
    public var isAnimating: Bool {
        indicatorAt != nil || panelAt != nil
            || (flashAt.map { lastTime < $0 + 0.2 || (lastTime >= $0 + 1.5 && lastTime < $0 + 1.8) } ?? false)
    }
    public var nextDeadline: Double? {
        [
            indicatorAt.map { $0 + 0.3 }, panelAt.map { $0 + 0.3 },
            flashAt.flatMap {
                lastTime < $0 + 0.2 ? $0 + 0.2 : lastTime < $0 + 1.5 ? $0 + 1.5 : lastTime < $0 + 1.8 ? $0 + 1.8 : nil
            },
        ].compactMap { $0 }.min()
    }
    public mutating func advance(
        layout: UISettingsPage.Layout, section: String?, direction: Int, flashAt: Double?, at time: Double,
        available: Bool = true, reducedMotion: Bool = false
    ) {
        guard time.isFinite, time >= lastTime else { return }
        lastTime = time
        if let at = indicatorAt, let from, let target {
            let t = min(1, max(0, (time - at) / 0.3))
            indicator = Rect.mix(from, target, Self.spring(t))
            if t >= 1 {
                indicator = target
                indicatorAt = nil
            }
        }
        if section != self.section {
            if self.section != nil && available && !reducedMotion { panelAt = time }
            self.section = section
            horizontal = layout.horizontal
        }
        if let at = panelAt {
            let t = min(1, max(0, (time - at) / 0.3))
            let f = Self.spring(t)
            panelOpacity = min(1, max(0, t / 0.65))
            panelX = horizontal ? 16 * Double(direction) * (1 - f) : 0
            panelY = horizontal ? 0 : 12 * Double(direction) * (1 - f)
            if t >= 1 {
                panelAt = nil
                panelOpacity = 1
                panelX = 0
                panelY = 0
            }
        }
        self.flashAt = flashAt
        if let at = flashAt {
            let dt = time - at
            savedOpacity = dt < 0 ? 0 : dt < 0.2 ? dt / 0.2 : dt < 1.5 ? 1 : dt < 1.8 ? 1 - (dt - 1.5) / 0.3 : 0
            savedY = dt < 0.2 ? -4 * (1 - savedOpacity) : 0
        } else {
            savedOpacity = 0
            savedY = 0
        }
        if !available || reducedMotion {
            indicator = target
            indicatorAt = nil
            panelAt = nil
            panelOpacity = 1
            panelX = 0
            panelY = 0
            savedY = 0
            if !available {
                savedOpacity = 0
            } else {
                savedOpacity = flashAt.map { time >= $0 && time < $0 + 1.5 ? 1 : 0 } ?? 0
            }
        }
    }
    public mutating func retargetIndicator(_ rect: Rect?, at time: Double, animated: Bool) {
        guard rect != target else { return }
        from = indicator ?? rect
        target = rect
        if animated, indicator != nil {
            indicatorAt = time
        } else {
            indicator = rect
            indicatorAt = nil
        }
    }
    private static func spring(_ t: Double) -> Double {
        if t >= 1 { return 1 }
        let z = 0.65
        let w = 11.0
        let k = sqrt(1 - z * z)
        return 1 - exp(-z * w * t) * (cos(w * k * t) + z / k * sin(w * k * t))
    }
}
