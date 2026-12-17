import Foundation

/// Message's finite opacity/y entrance, keyed by logical message identity.
/// Supply all conversation IDs, not only currently virtualized drawing rows.
/// Repeated stream chunks, removals and later remounts never replay an entrance.
public struct UIChatMessageMotion: Sendable {
    public static let duration = 0.4
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    private var seen = Set<String>(), starts: [String: Double] = [:]
    public init() {}
    public var isAnimating: Bool { visible && !reducedMotion && !starts.isEmpty }
    public var nextDeadline: Double? {
        guard isAnimating, let end = starts.values.map({ $0 + Self.duration }).min() else { return nil }
        return min(lastTime + 1.0 / 60, end)
    }
    public mutating func synchronize(ids: [String], at time: Double, visible: Bool, reducedMotion: Bool) {
        guard time.isFinite, time >= lastTime else { return }
        lastTime = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        let present = Set(ids)
        starts = starts.filter { present.contains($0.key) && time < $0.value + Self.duration }
        for id in present where seen.insert(id).inserted { if visible && !reducedMotion { starts[id] = time } }
        if !visible || reducedMotion { starts = [:] }
    }
    public func pose(id: String, at time: Double) -> (opacity: Double, offsetY: Double) {
        guard visible, !reducedMotion, let start = starts[id] else { return (1, 0) }
        let now = time.isFinite ? max(lastTime, time) : lastTime
        guard now < start + Self.duration else { return (1, 0) }
        let p = min(1, max(0, (now - start) / Self.duration))
        let value = Self.spring.value(p)
        return (min(1, max(0, value)), 10 * (1 - value))
    }
    /// New conversation ownership may explicitly release the remembered IDs.
    /// Ordinary virtual row removal must not call reset.
    public mutating func reset() {
        seen = []
        starts = [:]
    }
    // Pinned helpers.tsx springEasing(.25), sampled into the same 32-point
    // CSS linear() table. The 0.4s deadline settles exactly, without a tail timer.
    private static let spring = UISpringCurve(0.25)
}
