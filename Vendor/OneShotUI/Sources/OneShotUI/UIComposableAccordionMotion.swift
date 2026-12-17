import Foundation

/// Pinned helpers.tsx's sampled `springEasing(.1)` and CSS timing functions.
/// Tables are shared immutable data; clocks and retargets remain instance-owned.
enum UIComposableAccordionMotion {
    enum Curve: Sendable { case springSoft, easeOut, ease, standardTransition }
    static let springSoft = UISpringCurve(0.1)
    static func sample(_ progress: Double, curve: Curve) -> Double {
        switch curve {
        case .springSoft: return springSoft.value(progress)
        case .easeOut: return UIFeedbackCurve.easeOut.value(progress)
        case .ease: return UIFeedbackCurve.ease.value(progress)
        case .standardTransition: return UIFeedbackCurve.standard.value(progress)
        }
    }
}
