import Foundation

/// The reference timeline's finite 150ms background/ring transitions.
/// Hosts advance their clock before drawing; initial and hidden poses settle.
public struct UITimelineHighlightMotion: Sendable {
    public static let duration = 0.15
    private struct Flight: Sendable { var value: UIFeedbackValue, until: Double? }
    private var flights: [String: Flight] = [:]
    private var sampled = false
    public private(set) var activeID: String?
    private(set) var lastTime: Double?
    private(set) var visible = false, reducedMotion = false
    public var isAnimating: Bool { visible && !reducedMotion && flights.values.contains { $0.value.isAnimating } }
    public var nextDeadline: Double? { isAnimating ? flights.values.compactMap(\.until).min() : nil }
    public init() {}
    public mutating func advance(activeID: String?, at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard now.isFinite, lastTime.map({ now >= $0 }) ?? true else { return }
        let snap = !sampled || !visible || !self.visible || reducedMotion
        if snap {
            flights = activeID.map { [$0: Flight(value: UIFeedbackValue(1), until: nil)] } ?? [:]
        } else {
            for id in Array(flights.keys) {
                flights[id]!.value.advance(at: now)
                if !flights[id]!.value.isAnimating { flights[id]!.until = nil }
            }
            if activeID != self.activeID {
                if let activeID, flights[activeID] == nil {
                    flights[activeID] = Flight(value: UIFeedbackValue(0), until: nil)
                }
                for id in Array(flights.keys) {
                    let target = id == activeID ? 1.0 : 0.0
                    guard flights[id]!.value.target != target else { continue }
                    // Boolean CSS reversals shorten in proportion to the
                    // remaining distance, starting at the sampled opacity.
                    let duration = Self.duration * abs(target - flights[id]!.value.value)
                    flights[id]!.value.retarget(target, at: now, duration: duration, curve: .standard)
                    flights[id]!.until = flights[id]!.value.isAnimating ? now + duration : nil
                }
            }
            for id in Array(flights.keys) where !flights[id]!.value.isAnimating && flights[id]!.value.value == 0 {
                flights.removeValue(forKey: id)
            }
        }
        self.activeID = activeID
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        sampled = true
    }
    /// Drawing without a matching clock sample retains the immediate API behavior.
    public func progress(for id: String, activeID: String?) -> Double {
        guard sampled, self.activeID == activeID else { return id == activeID ? 1 : 0 }
        return flights[id]?.value.value ?? 0
    }
}
