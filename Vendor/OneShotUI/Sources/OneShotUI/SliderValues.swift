import Foundation

/// Values travel with the hit region, independently of pointer coordinates.
/// The same stepped bounds serve mouse, keyboard and native accessibility.
public struct UISliderValue: Codable, Sendable, Equatable {
    public let minimum, maximum, step, value, accessibilityScale: Double
    public let snapsToStep: Bool
    public init(
        _ value: Double, range: ClosedRange<Double> = 0...100, step: Double = 1, accessibilityScale: Double = 1,
        snapsToStep: Bool = true
    ) {
        let valid =
            range.lowerBound.isFinite && range.upperBound.isFinite && (range.upperBound - range.lowerBound).isFinite
        minimum = valid ? range.lowerBound : 0
        maximum = valid ? range.upperBound : 100
        self.step = step.isFinite && step > 0 ? step : 1
        self.accessibilityScale = accessibilityScale.isFinite && accessibilityScale > 0 ? accessibilityScale : 1
        self.snapsToStep = snapsToStep
        self.value =
            snapsToStep
            ? Self.snap(value, minimum: minimum, maximum: maximum, step: self.step)
            : min(maximum, max(minimum, value.isFinite ? value : minimum))
    }
    private static func snap(_ value: Double, minimum: Double, maximum: Double, step: Double) -> Double {
        guard value.isFinite else { return minimum }
        if value >= maximum { return maximum }
        if value <= minimum { return minimum }
        let steps = (value - minimum) / step
        guard steps.isFinite else { return min(maximum, max(minimum, value)) }
        return min(maximum, max(minimum, minimum + steps.rounded() * step))
    }
    public var fraction: Double { maximum > minimum ? (value - minimum) / (maximum - minimum) : 0 }
    public func setting(_ value: Double) -> Self {
        Self(
            value, range: minimum...maximum, step: step, accessibilityScale: accessibilityScale,
            snapsToStep: snapsToStep)
    }
    public func adjusting(by steps: Double) -> Self {
        guard steps.isFinite else { return self }
        let next = value + steps * step
        return setting(next.isFinite ? next : (steps > 0 ? maximum : minimum))
    }
}

public struct UISliderLayout: Sendable {
    public let track, hitRect: Rect
    public let thumbDiameter: Double
    public init(in rect: Rect) {
        thumbDiameter = 18
        hitRect = rect
        track = Rect(rect.x + 9, rect.y + (rect.height - 6) / 2, max(0, rect.width - 18), 6)
    }
    public init(track: Rect, hitRect: Rect, thumbDiameter: Double = 18) {
        self.track = track
        self.hitRect = hitRect
        self.thumbDiameter = thumbDiameter
    }
    public func x(for fraction: Double) -> Double {
        track.x + track.width * min(1, max(0, fraction.isFinite ? fraction : 0))
    }
    public func fraction(at x: Double) -> Double {
        x.isFinite && track.width > 0 ? min(1, max(0, (x - track.x) / track.width)) : 0
    }
}

public struct UISliderDrag: Sendable {
    public private(set) var id: String?
    private var grabOffset = 0.0
    public init() {}
    public mutating func begin(id: String, layout: UISliderLayout, x: Double, value: UISliderValue) {
        self.id = id
        let offset = x - layout.x(for: value.fraction)
        grabOffset = abs(offset) <= layout.thumbDiameter / 2 + 3 ? offset : 0
    }
    public func value(at x: Double, layout: UISliderLayout, configuration: UISliderValue) -> Double {
        configuration.setting(
            configuration.minimum + layout.fraction(at: x - grabOffset)
                * (configuration.maximum - configuration.minimum)
        ).value
    }
    public mutating func end() {
        id = nil
        grabOffset = 0
    }
}

public struct UIRangeSliderValue: Sendable, Equatable {
    public let bounds: UISliderValue
    public let lower, upper: Double
    public init(lower: Double, upper: Double, range: ClosedRange<Double> = 0...100, step: Double = 1) {
        bounds = UISliderValue(0, range: range, step: step)
        let a = bounds.setting(lower).value
        let b = bounds.setting(upper).value
        self.lower = min(a, b)
        self.upper = max(a, b)
    }
    public func changing(lower: Double? = nil, upper: Double? = nil) -> Self {
        if let lower, let upper {
            return Self(lower: lower, upper: upper, range: bounds.minimum...bounds.maximum, step: bounds.step)
        }
        return Self(
            lower: lower.map { min(self.upper, bounds.setting($0).value) } ?? self.lower,
            upper: upper.map { max(self.lower, bounds.setting($0).value) } ?? self.upper,
            range: bounds.minimum...bounds.maximum, step: bounds.step)
    }
    public var lowerControl: UISliderValue { UISliderValue(lower, range: bounds.minimum...upper, step: bounds.step) }
    public var upperControl: UISliderValue { UISliderValue(upper, range: lower...bounds.maximum, step: bounds.step) }
}
