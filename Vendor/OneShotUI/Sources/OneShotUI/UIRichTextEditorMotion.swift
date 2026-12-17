import Foundation

/// Finite source AnimatePresence poses, sampled only by a host clock. No timer
/// or task is created. Hidden/offscreen and reduced-motion surfaces settle.
public struct UIRichTextEditorMotion: Sendable {
    public struct Pose: Sendable, Equatable {
        public let opacity, offsetY: Double
        public init(opacity: Double = 1, offsetY: Double = 0) {
            self.opacity = opacity
            self.offsetY = offsetY
        }
    }
    private(set) var bubbleRect: Rect?, bubblePose = Pose(opacity: 0), savePose = Pose(opacity: 0)
    private(set) var displayedSave: UIRichTextEditor.SaveState = .idle
    private struct Transition: Sendable { let from: Pose, to: Pose, at: Double, duration: Double, spring: Bool }
    private var bubble: Transition?, save: Transition?, bubbleTarget = false,
        pendingSave: UIRichTextEditor.SaveState = .idle
    private var exitingSave = false, lastTime = 0.0
    public init() {}
    public var isAnimating: Bool { bubble != nil || save != nil }
    public var nextDeadline: Double? {
        [bubble.map { $0.at + $0.duration }, save.map { $0.at + $0.duration }].compactMap { $0 }.min()
    }
    private static func sample(_ transition: Transition, at time: Double) -> Pose {
        let t = min(1, max(0, (time - transition.at) / transition.duration))
        let fraction: Double
        if transition.spring, t < 1 {
            // spring(.3,.25): damping ratio .75, normalized to a finite .3s.
            let z = 0.75
            let w = 11.0
            let k = sqrt(1 - z * z)
            let wd = w * k
            fraction = 1 - exp(-z * w * t) * (cos(wd * t) + z / k * sin(wd * t))
        } else {
            fraction = 1 - pow(1 - t, 3)
        }
        return Pose(
            opacity: min(
                1, max(0, transition.from.opacity + (transition.to.opacity - transition.from.opacity) * fraction)),
            offsetY: transition.from.offsetY + (transition.to.offsetY - transition.from.offsetY) * fraction)
    }
    public mutating func advance(
        bubble target: Rect?, save targetSave: UIRichTextEditor.SaveState, at time: Double, available: Bool = true,
        reducedMotion: Bool = false
    ) {
        guard time.isFinite, time >= lastTime else { return }
        lastTime = time
        let show = target != nil
        if !available || reducedMotion {
            bubbleTarget = show && available
            bubbleRect = available ? target : nil
            bubblePose = Pose(opacity: bubbleTarget ? 1 : 0)
            bubble = nil
            displayedSave = targetSave
            pendingSave = targetSave
            savePose = Pose(opacity: targetSave == .idle ? 0 : 1)
            save = nil
            exitingSave = false
            return
        }
        if let transition = bubble {
            bubblePose = Self.sample(transition, at: time)
            if time >= transition.at + transition.duration {
                bubblePose = transition.to
                bubble = nil
                if !bubbleTarget { bubbleRect = nil }
            }
        }
        if let target { bubbleRect = target }
        if show != bubbleTarget {
            if show, bubbleRect != nil, bubblePose.opacity == 0 { bubblePose = Pose(opacity: 0, offsetY: 4) }
            bubbleTarget = show
            bubble = Transition(
                from: bubblePose, to: Pose(opacity: show ? 1 : 0), at: time, duration: show ? 0.3 : 0.1, spring: show)
        }
        pendingSave = targetSave
        if let transition = save {
            savePose = Self.sample(transition, at: time)
            if time >= transition.at + transition.duration {
                let ended = transition.at + transition.duration
                savePose = transition.to
                save = nil
                if exitingSave {
                    displayedSave = pendingSave
                    exitingSave = false
                    if displayedSave != .idle {
                        savePose = Pose(opacity: 0, offsetY: 3)
                        save = Transition(from: savePose, to: Pose(), at: ended, duration: 0.15, spring: false)
                        savePose = Self.sample(save!, at: time)
                        if time >= ended + 0.15 {
                            savePose = Pose()
                            save = nil
                        }
                    }
                }
            }
        }
        if targetSave != displayedSave, !exitingSave {
            if displayedSave != .idle {
                exitingSave = true
                save = Transition(
                    from: savePose, to: Pose(opacity: 0, offsetY: -3), at: time, duration: 0.15, spring: false)
            } else {
                displayedSave = targetSave
                if targetSave != .idle {
                    savePose = Pose(opacity: 0, offsetY: 3)
                    save = Transition(from: savePose, to: Pose(), at: time, duration: 0.15, spring: false)
                }
            }
        }
    }
}
