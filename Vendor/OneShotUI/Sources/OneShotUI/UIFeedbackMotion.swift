import CoreText
import Foundation

/// The one CSS timing-function evaluator. Named cases are the source's tokens;
/// `bezier` serves any other cubic-bezier(x1,y1,x2,y2).
enum UIFeedbackCurve: Sendable {
    case linear, ease, easeOut, easeInOut, standard, soft, spring, pop, cssEaseOut, easeIn
    case sampledSpring(UISpringCurve)
    private static let softCurve = UISpringCurve(0.1), springCurve = UISpringCurve(0.25), popCurve = UISpringCurve(0.5)
    func value(_ input: Double) -> Double {
        switch self {
        case .linear: return min(1, max(0, input))
        case .soft: return Self.softCurve.value(input)
        case .spring: return Self.springCurve.value(input)
        case .pop: return Self.popCurve.value(input)
        case .ease: return Self.bezier(input, 0.25, 0.1, 0.25, 1)
        case .easeOut: return Self.bezier(input, 0.22, 1, 0.36, 1)
        case .standard: return Self.bezier(input, 0.4, 0, 0.2, 1)
        case .easeInOut: return Self.bezier(input, 0.42, 0, 0.58, 1)
        case .cssEaseOut: return Self.bezier(input, 0, 0, 0.58, 1)
        case .easeIn: return Self.bezier(input, 0.4, 0, 1, 1)
        case .sampledSpring(let curve): return curve.value(input)
        }
    }
    /// Clamped input, exact endpoints, 24 bisection steps on x (t within 2^-25).
    static func bezier(_ input: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        let x = min(1, max(0, input))
        if x == 0 || x == 1 { return x }
        func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<24 {
            let m = (lo + hi) / 2
            if cubic(m, x1, x2) < x { lo = m } else { hi = m }
        }
        return cubic((lo + hi) / 2, y1, y2)
    }
}
/// helpers.tsx springEasing(bounce): the 33 linear() samples, rounded to 3
/// decimals as the source emits them, prepared once rather than solved while drawing.
struct UISpringCurve: Sendable {
    let samples: [Double]
    init(_ bounce: Double, rounded: Bool = true) {
        let z = 1 - bounce
        let w = Self.frequency(damping: z)
        let wd = w * sqrt(1 - z * z)
        samples = (0...32).map { i in
            if i == 32 { return 1 }
            let t = Double(i) / 32
            let x = 1 - exp(-z * w * t) * (cos(wd * t) + (z * w / wd) * sin(wd * t))
            return rounded ? (x * 1000).rounded() / 1000 : x
        }
    }
    func value(_ input: Double) -> Double { Self.sample(samples, input) }
    /// Linear interpolation over a 33-point table at clamped input; 1 lands on the last sample exactly.
    static func sample(_ samples: [Double], _ input: Double) -> Double {
        let f = min(1, max(0, input)) * 32
        if f >= 32 { return samples[32] }
        let i = Int(f)
        return samples[i] + (samples[i + 1] - samples[i]) * (f - Double(i))
    }
    /// Angular frequency (per unit duration) whose envelope falls to 0.001 at t=1; critical damping uses (1+w)e^-w.
    static func frequency(damping z: Double) -> Double {
        var lo = 0.5
        var hi = 200.0
        for _ in 0..<40 {
            let w = (lo + hi) / 2
            if (z < 1 ? exp(-z * w) / sqrt(1 - z * z) : (1 + w) * exp(-w)) > 0.001 { lo = w } else { hi = w }
        }
        return hi
    }
}
struct UIFeedbackValue: Sendable {
    var value: Double, target: Double, from: Double
    private var began: Double?, duration = 0.0, curve: UIFeedbackCurve = .ease
    var isAnimating: Bool { began != nil }
    var deadline: Double? { began.map { $0 + duration } }
    init(_ value: Double) {
        self.value = value
        target = value
        from = value
    }
    mutating func retarget(
        _ target: Double, at now: Double, duration: Double, curve: UIFeedbackCurve, snap: Bool = false
    ) {
        advance(at: now, snap: snap)
        guard target != self.target else { return }
        self.target = target
        retime(at: now, duration: duration, curve: curve)
        if snap || duration <= 0 { settle() }
    }
    mutating func retime(at now: Double, duration: Double, curve: UIFeedbackCurve) {
        from = value
        self.duration = max(0, duration)
        self.curve = curve
        began = now
    }
    mutating func advance(at now: Double, snap: Bool = false) {
        guard let began else { return }
        if snap || now - began >= duration {
            settle()
            return
        }
        value = from + (target - from) * curve.value((now - began) / duration)
    }
    mutating func settle() {
        value = target
        began = nil
    }
    mutating func reset(_ value: Double) { self = Self(value) }
}
enum UIFeedbackText {
    static func lines(_ text: String, width: Double, size: Double, bold: Bool = false) -> [String] {
        TextTypography.chunks(
            runs: [StyledTextRun(text, .text, style: bold ? TextStyle(bold: true) : nil)], width: max(1, width),
            size: size, mono: false
        ).map(\.text)
    }
    static func width(_ text: String, size: Double) -> Double {
        let line = CTLineCreateWithAttributedString(TextTypography.attributed([StyledTextRun(text, .text)], size: size))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    static func draw<L: ControlDrawing>(
        _ lines: [String], in rect: Rect, size: Double, pitch: Double, ink: Ink = .text, opacity: Double = 1,
        bold: Bool = false, into list: inout L
    ) {
        for (i, line) in lines.enumerated() {
            if bold {
                list.commands.append(
                    .styledText(
                        Rect(rect.x, rect.y + Double(i) * pitch, rect.width, size * 1.6),
                        [StyledTextRun(line, ink.opacity(opacity), style: TextStyle(bold: true))], size, false))
            } else {
                list.text(line, rect.x, rect.y + Double(i) * pitch, rect.width, size: size, ink: ink.opacity(opacity))
            }
        }
    }
    static func clipHits<L: ControlDrawing>(from first: Int, to rect: Rect, into list: inout L) {
        for i in first..<list.hits.count {
            var hit = list.hits[i].rect.clipped(to: rect)
            hit.x = min(rect.x + rect.width, max(rect.x, hit.x))
            hit.y = min(rect.y + rect.height, max(rect.y, hit.y))
            list.hits[i].rect = hit
            if hit.width <= 0 || hit.height <= 0 { list.hits[i].accessibility.hidden = true }
        }
    }
}
