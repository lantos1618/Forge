import Foundation

/// A native quota/upgrade prompt. Request-only is the reusable default; the
/// gallery opts into the reference's local preview and never processes a charge.
public struct UIUpgradePrompt: Sendable {
    public enum Card: String, Sendable { case hidden, offer, pro }
    public enum Behavior: Sendable { case requestOnly, sourcePreview }
    public enum Action: String, Sendable { case newProject, later, upgrade }
    public enum Effect: Sendable, Equatable {
        case none, createProjectRequested, upgradeRequested
        case previewProjectAdded(Int)
        case previewProEnabled
        case lastFreeProject(title: String, description: String)
    }
    public struct Layout: Sendable {
        public var bounds, summary, progress, newProject, card, later, upgrade: Rect
        public var title, subtitle: [String]
        public var features: [[String]]
    }
    public let limit: Int, behavior: Behavior, upgradeLabel: String, features: [String]
    public private(set) var used: Int, card: Card = .hidden
    private(set) var displayedCard: Card = .hidden
    private(set) var visible = false, reducedMotion = false, lastTime = 0.0
    private(set) var layoutRevision = 0
    public private(set) var announcement = ""
    private(set) var confettiBegan: Double?, confettiSeed: UInt64 = 0
    private(set) var burstOrigin: UIChartVertex?
    private(set) var burstOriginIsLocal = true
    private var preparedWidth = -1.0, preparedCoarse = false, layout: Layout?
    private var entrance = UIFeedbackValue(1), progress: UIFeedbackValue, toneMix = UIFeedbackValue(1),
        oldTone: Ink = .warning
    private var pulseAt: Double?, shakeAt: Double?, exitAt: Double?, exitFrom = 1.0, exitYFrom = 0.0,
        exitScaleFrom = 1.0, pendingCard: Card?
    private var entryOpacityFrom = 0.0, entryYFrom = 8.0, entryScaleFrom = 0.98
    public init(
        used: Int = 8, limit: Int = 10, behavior: Behavior = .requestOnly, upgradeLabel: String = "Upgrade · €24/mo",
        features: [String] = ["Unlimited projects", "Advanced analytics", "Priority support"]
    ) {
        self.limit = max(1, limit)
        self.used = max(0, used)
        self.behavior = behavior
        self.upgradeLabel = upgradeLabel
        self.features = features
        progress = UIFeedbackValue(min(1, Double(max(0, used)) / Double(max(1, limit))))
    }
    public var isPro: Bool { card == .pro }
    public var isExiting: Bool { exitAt != nil }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (entrance.isAnimating || progress.isAnimating || toneMix.isAnimating || pulseAt != nil || shakeAt != nil
                || exitAt != nil || confettiBegan != nil)
    }
    public var nextDeadline: Double? { visible && !reducedMotion ? exitAt.map { $0 + 0.15 } : nil }
    public var tone: Ink {
        isPro ? .success : (used >= limit ? .danger : (Double(used) >= Double(limit) * 0.8 ? .warning : .text))
    }
    public var displayedProgress: Double { progress.value }
    public var progressInk: Ink {
        if !toneMix.isAnimating { return tone }
        let p = min(1, max(0, toneMix.value))
        let to = tone
        return Ink(
            oldTone.r + (to.r - oldTone.r) * p, oldTone.g + (to.g - oldTone.g) * p, oldTone.b + (to.b - oldTone.b) * p)
    }
    public var cardOpacity: Double {
        if let at = exitAt { return exitFrom * (1 - UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15)) }
        return min(1, max(0, entryOpacityFrom + (1 - entryOpacityFrom) * entrance.value))
    }
    public var cardScale: Double {
        if let at = exitAt {
            return exitScaleFrom + (1 - exitScaleFrom) * UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15)
        }
        return entryScaleFrom + (1 - entryScaleFrom) * entrance.value
    }
    public var cardY: Double {
        if let at = exitAt {
            return exitYFrom + (6 - exitYFrom) * UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15)
        }
        return entryYFrom * (1 - entrance.value)
    }
    public var barScaleY: Double {
        guard let at = pulseAt else { return 1 }
        let p = min(1, max(0, (lastTime - at) / 0.35))
        let wave = p < 0.5 ? UIFeedbackCurve.easeInOut.value(p * 2) : 1 - UIFeedbackCurve.easeInOut.value((p - 0.5) * 2)
        return 1 + 0.8 * wave
    }
    public var shakeX: Double {
        guard let at = shakeAt else { return 0 }
        let f = min(3, max(0, (lastTime - at) / 0.3 * 3))
        let i = min(2, Int(f))
        let values = [0.0, -4, 4, 0]
        return values[i] + (values[i + 1] - values[i]) * UIFeedbackCurve.easeInOut.value(f - Double(i))
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    private mutating func updateProgress(at now: Double, from tone: Ink) {
        oldTone = tone
        if tone == self.tone {
            toneMix.reset(1)
        } else {
            toneMix.reset(0)
            toneMix.retarget(1, at: now, duration: 0.3, curve: .ease, snap: reducedMotion || !visible)
        }
        progress.retarget(
            isPro ? 1 : min(1, Double(used) / Double(limit)), at: now, duration: 0.5, curve: .soft,
            snap: reducedMotion || !visible)
    }
    /// The host supplies confirmed usage; setting it does not create a project.
    public mutating func setUsed(_ value: Int, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let old = progressInk
        used = max(0, value)
        updateProgress(at: now, from: old)
    }
    /// Called only from a host-confirmed entitlement update (or the explicit preview path).
    public mutating func confirmPro(at now: Double) {
        guard accepts(now), !isPro else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let old = progressInk
        changeCard(.pro, at: now)
        updateProgress(at: now, from: old)
        announcement = "You’re on Pro. Unlimited projects unlocked."
    }
    @discardableResult public mutating func activate(
        _ action: Action, at now: Double, confettiOrigin: UIChartVertex? = nil
    ) -> Effect {
        guard accepts(now) else { return .none }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch action {
        case .newProject:
            if isPro || used < limit {
                guard behavior == .sourcePreview else { return .createProjectRequested }
                let old = progressInk
                used = min(Int.max - 1, used) + 1
                updateProgress(at: now, from: old)
                if !isPro { pulseAt = visible && !reducedMotion ? now : nil }
                if used == limit && !isPro {
                    announcement = "That was your last free project. Upgrade for unlimited"
                    return .lastFreeProject(
                        title: "That was your last free project", description: "Upgrade for unlimited")
                }
                return .previewProjectAdded(used)
            }
            if card == .offer { shakeAt = visible && !reducedMotion ? now : nil }
            changeCard(.offer, at: now)
            return .none
        case .later:
            guard card == .offer, !isExiting else { return .none }
            changeCard(.hidden, at: now)
            return .none
        case .upgrade:
            guard card == .offer, !isExiting else { return .none }
            guard behavior == .sourcePreview else { return .upgradeRequested }
            let origin =
                confettiOrigin
                ?? layout.map {
                    UIChartVertex($0.card.x + $0.card.width / 2 + shakeX, $0.card.y + $0.card.height / 2 + cardY)
                }
            confirmPro(at: now)
            confettiSeed &+= 1
            confettiBegan = visible && !reducedMotion ? now : nil
            burstOrigin = confettiBegan == nil ? nil : origin
            burstOriginIsLocal = confettiOrigin == nil
            return .previewProEnabled
        }
    }
    private mutating func changeCard(_ next: Card, at now: Double) {
        guard card != next else { return }
        card = next
        layout = nil
        if !visible || reducedMotion {
            displayedCard = next
            pendingCard = nil
            exitAt = nil
            entrance.reset(1)
            return
        }
        if next == displayedCard && exitAt != nil {
            let alpha = cardOpacity
            let y = cardY
            let scale = cardScale
            exitAt = nil
            pendingCard = nil
            entryOpacityFrom = alpha
            entryYFrom = y
            entryScaleFrom = scale
            entrance.reset(0)
            entrance.retarget(1, at: now, duration: 0.35, curve: .spring)
        } else if displayedCard == .hidden {
            displayedCard = next
            entryOpacityFrom = 0
            entryYFrom = 8
            entryScaleFrom = 0.98
            entrance.reset(0)
            entrance.retarget(1, at: now, duration: 0.35, curve: .spring)
        } else {
            exitFrom = cardOpacity
            exitYFrom = cardY
            exitScaleFrom = cardScale
            exitAt = now
            pendingCard = next
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        if snap {
            if displayedCard != card { layout = nil }
            displayedCard = card
            pendingCard = nil
            exitAt = nil
            entrance.reset(1)
            pulseAt = nil
            shakeAt = nil
            confettiBegan = nil
            burstOrigin = nil
        } else if let at = exitAt, now >= at + 0.15 {
            displayedCard = pendingCard ?? card
            pendingCard = nil
            exitAt = nil
            shakeAt = nil
            layout = nil
            entryOpacityFrom = 0
            entryYFrom = 8
            entryScaleFrom = 0.98
            entrance.reset(displayedCard == .hidden ? 1 : 0)
            if displayedCard != .hidden { entrance.retarget(1, at: at + 0.15, duration: 0.35, curve: .spring) }
        }
        entrance.advance(at: now, snap: snap)
        progress.advance(at: now, snap: snap)
        toneMix.advance(at: now, snap: snap)
        if let at = pulseAt, now - at >= 0.35 { pulseAt = nil }
        if let at = shakeAt, now - at >= 0.3 { shakeAt = nil }
        if let at = confettiBegan, now - at >= UIConfetti.duration {
            confettiBegan = nil
            burstOrigin = nil
        }
    }
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        if layout != nil, width == preparedWidth, coarse == preparedCoarse { return }
        preparedWidth = width
        preparedCoarse = coarse
        let pad = 12.0
        let buttonHeight = coarse ? 36.0 : 30.0
        let bodyWidth = max(0, width - 2 * pad)
        let offer = displayedCard == .offer
        let title = UIFeedbackText.lines(
            offer ? "You’ve used all \(limit) projects" : "You’re on Pro", width: max(1, bodyWidth - (offer ? 0 : 20)),
            size: 14, bold: true)
        let subtitle = UIFeedbackText.lines(
            offer ? "Upgrade to Pro to keep building." : "Unlimited projects unlocked.", width: bodyWidth, size: 12)
        let featureLines = features.map { UIFeedbackText.lines($0, width: max(1, bodyWidth - 20), size: 12) }
        let titleHeight = Double(title.count) * 20
        let subtitleHeight = Double(subtitle.count) * 17
        let featureHeight = featureLines.reduce(0) { $0 + Double($1.count) * 17 + 4 }
        let buttonsY = pad + titleHeight + 2 + subtitleHeight + 8 + featureHeight + 8
        let laterWidth = min(bodyWidth, UIFeedbackText.width("Maybe later", size: 12) + 24)
        let upgradeWidth = min(bodyWidth, UIFeedbackText.width(upgradeLabel, size: 12) + 24)
        let wrap = laterWidth + upgradeWidth + 8 > bodyWidth
        let cardHeight =
            displayedCard == .hidden
            ? 0
            : (offer
                ? buttonsY + buttonHeight + (wrap ? buttonHeight + 8 : 0) + pad
                : pad + titleHeight + 2 + subtitleHeight + pad)
        let cardY = 96.0
        layout = Layout(
            bounds: Rect(0, 0, width, cardY + cardHeight), summary: Rect(0, 0, width, 20),
            progress: Rect(0, 28, width, 6),
            newProject: Rect(0, 48, min(width, UIFeedbackText.width("New project", size: 12) + 44), buttonHeight),
            card: Rect(0, cardY, width, cardHeight), later: Rect(pad, cardY + buttonsY, laterWidth, buttonHeight),
            upgrade: Rect(
                wrap ? pad : width - pad - upgradeWidth, cardY + buttonsY + (wrap ? buttonHeight + 8 : 0), upgradeWidth,
                buttonHeight), title: title, subtitle: subtitle, features: featureLines)
        layoutRevision += 1
    }
    public func geometry(in rect: Rect) -> Layout? {
        guard var g = layout, rect.width == preparedWidth else { return nil }
        func shift(_ r: Rect) -> Rect { Rect(r.x + rect.x, r.y + rect.y, r.width, r.height) }
        g.bounds = shift(g.bounds)
        g.summary = shift(g.summary)
        g.progress = shift(g.progress)
        g.newProject = shift(g.newProject)
        g.card = shift(g.card)
        g.later = shift(g.later)
        g.upgrade = shift(g.upgrade)
        return g
    }
    public func burstAnchor(in rect: Rect) -> UIChartVertex? {
        geometry(in: rect).map { .init($0.card.x + $0.card.width / 2 + shakeX, $0.card.y + $0.card.height / 2 + cardY) }
    }
    public var contentHeight: Double { layout?.bounds.height ?? 96 }
}
