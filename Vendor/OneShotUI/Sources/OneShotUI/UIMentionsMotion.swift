import Foundation

/// Pinned helpers.tsx springEasing: spring(bounce, duration), 33 rounded samples.
/// Sampling is finite and deterministic; no scheduler, display link or clock I/O.
public enum UIMentionsMotion {
    private static let panelCurve = UISpringCurve(0.25), tokenCurve = UISpringCurve(0.5),
        bubbleCurve = UISpringCurve(0.3)
    public static func spring(elapsed: Double, duration: Double, bounce: Double) -> Double {
        (bounce >= 0.4 ? tokenCurve : bounce >= 0.28 ? bubbleCurve : panelCurve).value(elapsed / max(0.001, duration))
    }
    public static func easeIn(_ progress: Double) -> Double { UIFeedbackCurve.easeIn.value(progress) }
}
