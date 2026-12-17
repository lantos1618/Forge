import Foundation

/// TypingDots' source CSS samples. Hosts supply elapsed visible time; this
/// primitive never schedules frames or reads a clock.
public enum UITypingDots {
    public static let count = 3, diameter = 6.0, gap = 4.0, padding = 6.0, period = 0.7, stagger = 0.12
    public static let width = 26.0, height = 18.0
    public struct Sample: Sendable, Equatable {
        public let opacity: Double, offsetY: Double
        public init(opacity: Double, offsetY: Double) {
            self.opacity = opacity
            self.offsetY = offsetY
        }
    }
    /// Positive CSS delays retain opacity .6 until that dot's animation starts.
    /// Reduced motion and invalid times retain the same stationary base style.
    public static func sample(dot: Int, at time: Double, reducedMotion: Bool = false) -> Sample {
        let delay = Double(min(count - 1, max(0, dot))) * stagger
        guard !reducedMotion, time.isFinite, time >= delay else { return .init(opacity: 0.6, offsetY: 0) }
        let phase = (time - delay).truncatingRemainder(dividingBy: period) / period
        let wave =
            phase < 0.5
            ? UIFeedbackCurve.easeInOut.value(phase * 2) : 1 - UIFeedbackCurve.easeInOut.value((phase - 0.5) * 2)
        return .init(opacity: 0.4 + 0.6 * wave, offsetY: -4 * wave)
    }
    public static func samples(at time: Double, reducedMotion: Bool = false) -> [Sample] {
        (0..<count).map { sample(dot: $0, at: time, reducedMotion: reducedMotion) }
    }
}

public enum UITypingDotsDrawing {
    /// Emits three 6pt dots, 4pt gaps and 6pt top padding. The host pauses elapsed
    /// time while hidden and owns frame scheduling. Only one passive status group
    /// is exposed to accessibility; individual decorative dots are not targets.
    public static func draw<List: ControlDrawing>(
        in rect: Rect, id: String = "typing", label: String = "Assistant is typing", time: Double = 0,
        reducedMotion: Bool = false, into list: inout List
    ) {
        guard rect.isFiniteAndNonEmpty
        else { return }
        list.commands.append(.clip(rect))
        for (index, sample) in UITypingDots.samples(at: time, reducedMotion: reducedMotion).enumerated() {
            let dot = Rect(
                rect.x + Double(index) * (UITypingDots.diameter + UITypingDots.gap),
                rect.y + UITypingDots.padding + sample.offsetY, UITypingDots.diameter, UITypingDots.diameter)
            list.commands.append(.ellipse(dot, .muted.opacity(sample.opacity)))
        }
        list.commands.append(.unclip)
        let status = ControlRegion<List.Action>(
            rect, .choose, id, accessibility: .init(label: label, role: .group, only: true, busy: true))
        list.hits.append(status)
    }
}
