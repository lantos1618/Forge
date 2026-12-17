import Foundation

/// A damped native spring, sampled in seconds. Retargeting preserves both the
/// current position and velocity, including when a person reverses mid-flight.
public struct ControlSpring: Sendable {
    public struct Style: Sendable {
        public let response: Double
        public let damping: Double
        public init(response: Double, damping: Double) {
            self.response = response.isFinite ? min(2, max(0.1, response)) : 0.4
            self.damping = damping.isFinite ? min(0.99, max(0.35, damping)) : 0.78
        }
        public static let selection = Style(response: 0.4, damping: 0.76)
        public static let press = Style(response: 0.24, damping: 0.72)
        public static let gentle = Style(response: 0.45, damping: 0.9)
    }
    public private(set) var value: Double
    public private(set) var velocity = 0.0
    public private(set) var target: Double
    private var time: Double
    private let style: Style
    public var isAnimating: Bool { abs(value - target) > 0.0001 || abs(velocity) > 0.001 }

    public init(_ value: Double, velocity: Double = 0, time: Double = 0, style: Style = .selection) {
        self.value = value.isFinite ? value : 0
        target = self.value
        self.velocity = velocity.isFinite ? velocity : 0
        self.time = time.isFinite ? time : 0
        self.style = style
    }
    public mutating func retarget(_ target: Double, at time: Double, reducedMotion: Bool = false) {
        guard target.isFinite, time.isFinite else { return }
        advance(to: time)
        self.target = target
        if reducedMotion {
            value = target
            velocity = 0
        }
    }
    public mutating func advance(to time: Double) {
        guard time.isFinite, time >= self.time else { return }
        let elapsed = time - self.time
        self.time = time
        guard elapsed > 0, isAnimating else { return }
        let frequency = 2 * Double.pi / style.response
        let decay = style.damping * frequency
        let oscillation = frequency * sqrt(1 - style.damping * style.damping)
        let displacement = value - target
        let coefficient = (velocity + decay * displacement) / oscillation
        let envelope = exp(-decay * elapsed)
        let sine = sin(oscillation * elapsed)
        let cosine = cos(oscillation * elapsed)
        value = target + envelope * (displacement * cosine + coefficient * sine)
        velocity = envelope * (velocity * cosine - (decay * coefficient + oscillation * displacement) * sine)
        if !isAnimating {
            value = target
            velocity = 0
        }
    }
}

/// A surface owns its presentation values. The first frame is already settled;
/// subsequent state changes animate. Idle and offscreen controls consume no ticks.
public struct ControlMotion: Sendable {
    private var springs: [String: ControlSpring] = [:]
    private var visited = Set<String>()
    private var time = 0.0
    private var reducedMotion = false
    public var isAnimating: Bool { springs.values.contains(where: \.isAnimating) }
    public init() {}
    public mutating func beginFrame(at time: Double, reducedMotion: Bool = false) {
        if time.isFinite { self.time = time }
        self.reducedMotion = reducedMotion
        visited.removeAll(keepingCapacity: true)
    }
    public mutating func value(
        _ target: Double, for key: String, style: ControlSpring.Style = .selection,
        initial: Double? = nil, snap: Bool = false
    ) -> Double {
        visited.insert(key)
        var spring = springs[key] ?? ControlSpring(initial ?? target, time: time, style: style)
        spring.retarget(target, at: time, reducedMotion: reducedMotion || snap)
        springs[key] = spring
        return spring.value
    }
    public mutating func endFrame() { springs = springs.filter { visited.contains($0.key) } }
    public mutating func reset() {
        springs.removeAll()
        visited.removeAll()
    }
}
