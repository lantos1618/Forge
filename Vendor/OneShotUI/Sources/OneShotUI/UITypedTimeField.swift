import Foundation

/// TimeField wall-string conversion and bounds. Suggested-time popup/zone
/// formatting compose this engine in UITimePicker, rather than owning I/O here.
public struct UITypedTimeField: Sendable {
    public enum Effect: Sendable {
        case change(String)
        case segment(UIDateSegments.Effect)
    }
    public private(set) var segments: UIDateSegments, value: String, defaultValue: String
    public var minimum: String?, maximum: String?
    private var externalInvalid = false
    public init(
        value: String, defaultValue: String = "", seed: UICalendarDate, hourCycle: Int = 24,
        granularity: UIDateSegments.Granularity = .minute, minimum: String? = nil, maximum: String? = nil,
        presentation: UIDateSegmentsPresentation = .source
    ) {
        self.value = value
        self.defaultValue = defaultValue
        self.minimum = minimum
        self.maximum = maximum
        let c = UIDateSegments.Configuration(
            showDate: false, granularity: granularity == .day ? .minute : granularity, hourCycle: hourCycle,
            presentation: presentation)
        segments = .init(
            configuration: c, values: Self.read(value, configuration: c),
            seed: .init(year: seed.year, month: seed.month, day: seed.day))
    }
    public init(
        defaultValue: String = "", seed: UICalendarDate, hourCycle: Int = 24,
        granularity: UIDateSegments.Granularity = .minute, minimum: String? = nil, maximum: String? = nil,
        presentation: UIDateSegmentsPresentation = .source
    ) {
        self.init(
            value: defaultValue, defaultValue: defaultValue, seed: seed, hourCycle: hourCycle, granularity: granularity,
            minimum: minimum, maximum: maximum, presentation: presentation)
    }
    /// Controlled value conversion is deliberately narrower than paste.
    private static func timeParts(_ text: String) -> UIDateSegments.Wall? {
        let pattern = "^\\s*T?(\\d{1,2}):(\\d{2})(?::(\\d{2})(?:[.,]\\d+)?)?\\s*$"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
            let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        func number(_ index: Int) -> Int? { Range(match.range(at: index), in: text).flatMap { Int(text[$0]) } }
        guard let hour = number(1), let minute = number(2) else { return nil }
        return .init(year: 2000, month: 1, day: 1, hour: hour, minute: minute, second: number(3) ?? 0)
    }
    private static func read(_ text: String, configuration c: UIDateSegments.Configuration) -> UIDateSegments.Values {
        timeParts(text).map { UIDateSegments.values(from: $0, hourCycle: c.hourCycle) } ?? .init()
    }
    private static func seconds(_ text: String?) -> Int? {
        guard let text, let w = timeParts(text) else { return nil }
        return w.hour * 3600 + w.minute * 60 + w.second
    }
    private func caption(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = seconds % 3600 / 60
        let p = segments.configuration.presentation
        if segments.configuration.hourCycle == 12 {
            return p.display("\(h%12==0 ? 12:h%12):" + String(format: "%02d", m)) + p.dayPeriods[h >= 12 ? 1 : 0]
        }
        return p.display(String(format: "%02d:%02d", h, m))
    }
    public var constraintMessage: String? {
        guard let v = Self.seconds(value) else { return nil }
        if let minimum = Self.seconds(minimum), v < minimum {
            return UIStrings.Validation.chooseOrLater(caption(minimum))
        }
        if let maximum = Self.seconds(maximum), v > maximum {
            return UIStrings.Validation.chooseOrEarlier(caption(maximum))
        }
        return nil
    }
    public var validationMessage: String? {
        constraintMessage ?? segments.validationMessage
            ?? (segments.required && value.isEmpty ? UIStrings.Validation.fillOutField : nil)
    }
    public var serializedValue: String { value }
    private mutating func updateInvalid(at now: Double) {
        segments.configure(
            disabled: segments.disabled, readOnly: segments.readOnly, required: segments.required,
            invalid: externalInvalid || (segments.focused == nil && constraintMessage != nil), at: now)
    }
    public mutating func configure(
        disabled: Bool = false, readOnly: Bool = false, required: Bool = false, invalid: Bool = false, at now: Double
    ) {
        guard segments.accepts(now) else { return }
        externalInvalid = invalid
        segments.configure(disabled: disabled, readOnly: readOnly, required: required, invalid: invalid, at: now)
        updateInvalid(at: now)
    }
    public mutating func setClock(hourCycle: Int, granularity: UIDateSegments.Granularity? = nil, at now: Double) {
        guard segments.accepts(now) else { return }
        let c = UIDateSegments.Configuration(
            showDate: false, granularity: granularity ?? segments.configuration.granularity, hourCycle: hourCycle,
            presentation: segments.configuration.presentation)
        guard c != segments.configuration else { return }
        segments.setConfiguration(c, values: Self.read(value, configuration: c), at: now)
        updateInvalid(at: now)
    }
    public mutating func edit(at now: Double, _ action: (inout UIDateSegments) -> UIDateSegments.Event) -> [Effect] {
        guard segments.accepts(now) else { return [] }
        let e = action(&segments)
        var effects: [Effect] = []
        for effect in e.effects {
            if case .change(_, let wall) = effect {
                let next =
                    wall.map {
                        String(
                            format: segments.configuration.granularity == .second ? "%02d:%02d:%02d" : "%02d:%02d",
                            $0.hour, $0.minute, $0.second)
                    } ?? ""
                if next != value {
                    value = next
                    effects.append(.change(next))
                }
            } else {
                effects.append(.segment(effect))
            }
        }
        updateInvalid(at: segments.lastTime)
        return effects
    }
    public mutating func synchronize(_ text: String, at now: Double, force: Bool = false) {
        guard segments.accepts(now) else { return }
        if force || text != value {
            value = text
            segments.synchronize(Self.read(text, configuration: segments.configuration), at: now)
        }
        updateInvalid(at: now)
    }
    public mutating func reset(at now: Double) { synchronize(defaultValue, at: now, force: true) }
}

extension UITypedTimeField {
    public mutating func prepare(
        width: Double, coarse: Bool = false, icon: IconName? = .clock, suffix: String? = nil, trailingWidth: Double = 0
    ) {
        updateInvalid(at: segments.lastTime)
        segments.prepare(width: width, coarse: coarse, icon: icon, suffix: suffix, trailingWidth: trailingWidth)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        segments.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if segments.accepts(now) { updateInvalid(at: now) }
    }
}
