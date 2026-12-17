import Foundation

/// Request-only AlertDialog from OneShot UI v0.13 (overlay.tsx:1318–1398).
/// Hosts execute confirmations and own native modal stacking, input masks and focus.
/// This value performs no I/O and never revokes credentials.
public struct UIAsyncAlertDialog: Sendable {
    public enum Tone: Sendable { case danger, normal }
    public enum Action: Sendable { case trigger, cancel, confirm, outside }
    public enum Focus: Sendable, Equatable { case cancel, confirm, panel }
    public struct Request: Sendable, Equatable { public let generation: UInt64 }
    /// Report `.pending` only if the callback returned a promise; a synchronous
    /// callback reports `.completed` directly and never shows a waiting frame.
    public enum Outcome: Sendable {
        case pending, completed
        case failed(String?)
    }
    public enum Effect: Sendable, Equatable {
        case requestConfirm(Request)
        case openChanged(Bool)
        case focus(Focus)
        case restoreFocus
        case cancelled
        case announce(String)
        case exitComplete
    }
    public struct PanelAccessibility: Sendable, Equatable {
        public let role: String, modal: Bool, busy: Bool, title: String?, description: String?
    }
    public let title, description, confirmLabel, cancelLabel: String
    public let descriptionRuns: [StyledTextRun]
    public let tone: Tone
    public let controlled: Bool
    public private(set) var open: Bool, mounted: Bool, pending = false, alive = true
    public private(set) var error: String?, announcement = ""
    private(set) var lastTime = 0.0
    private(set) var visible = false, reducedMotion = false, scrollOffset = 0.0
    private(set) var layoutRevision = 0
    public var modalBounds: Rect { geometry?.panel ?? Rect(0, 0, 0, 0) }
    private var generation: UInt64 = 0, request: Request?, awaitingResult = false
    private var effects: [Effect] = [], entryAt: Double?, exitAt: Double?, shakeAt: Double?, errorAt: Double?
    private var layout: UIAsyncAlertDialogLayout?
    private var coarse = false, preparedError: String?
    private var needsInitialOpen = false

    public init(
        title: String, description: String, confirmLabel: String = UIStrings.Action.`continue`,
        cancelLabel: String = UIStrings.Action.cancel,
        tone: Tone = .danger, open: Bool? = nil, defaultOpen: Bool = false, descriptionRuns: [StyledTextRun]? = nil
    ) {
        self.title = title
        self.description = description
        self.confirmLabel = confirmLabel
        self.cancelLabel = cancelLabel
        self.descriptionRuns = descriptionRuns ?? [StyledTextRun(description, .muted)]
        self.tone = tone
        controlled = open != nil
        self.open = open ?? defaultOpen
        mounted = open ?? defaultOpen
        if self.open {
            effects = [.focus(.cancel)]
            needsInitialOpen = true
        }
    }
    public var busy: Bool { pending || awaitingResult }
    public var focusCandidates: [Focus] { open ? (busy ? [.panel] : [.cancel, .confirm]) : [] }
    public var panelAccessibility: PanelAccessibility {
        .init(
            role: "alertdialog", modal: true, busy: busy, title: title.isEmpty ? nil : title,
            description: description.isEmpty ? nil : description)
    }
    public var isAnimating: Bool {
        visible && mounted
            && (entryAt != nil || exitAt != nil || (!reducedMotion && (shakeAt != nil || errorAt != nil || pending)))
    }
    /// Animation completion only. A provider's promise deadline belongs to the host.
    public var nextDeadline: Double? {
        guard visible else { return nil }
        return [
            entryAt.map { $0 + (reducedMotion ? 0.15 : 0.4) }, exitAt.map { $0 + (reducedMotion ? 0.1 : 0.2) },
            shakeAt.map { $0 + 0.35 }, errorAt.map { $0 + 0.18 },
        ].compactMap { $0 }.min()
    }
    private func accepts(_ now: Double) -> Bool { alive && now.isFinite && now >= lastTime }
    private mutating func invalidate() {
        generation &+= 1
        request = nil
        awaitingResult = false
        pending = false
    }
    private mutating func commitOpen(_ value: Bool, at now: Double) {
        guard open != value else { return }
        open = value
        needsInitialOpen = false
        invalidate()
        shakeAt = nil
        errorAt = nil
        scrollOffset = 0
        if value {
            error = nil
            announcement = ""
            mounted = true
            exitAt = nil
            entryAt = visible ? now : nil
            effects.append(.focus(.cancel))
        } else {
            entryAt = nil
            effects.append(.restoreFocus)
            if visible { exitAt = now } else { finishExit() }
        }
    }
    private mutating func finishExit() {
        guard mounted, !open else { return }
        mounted = false
        exitAt = nil
        effects.append(.exitComplete)
    }
    private mutating func requestOpen(_ value: Bool, at now: Double) {
        effects.append(.openChanged(value))
        if !controlled { commitOpen(value, at: now) }
    }
    /// Controlled state changes must be supplied by the owner; requests never
    /// silently mutate `open` when this instance was initialized controlled.
    public mutating func synchronizeOpen(_ value: Bool, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        commitOpen(value, at: now)
    }
    @discardableResult public mutating func activate(_ action: Action, at now: Double, defaultPrevented: Bool = false)
        -> Bool
    {
        guard accepts(now), !defaultPrevented else { return false }
        lastTime = now
        switch action {
        case .trigger:
            requestOpen(true, at: now)
            return true
        case .outside:
            guard open else { return false }
            shakeAt = visible && !reducedMotion ? now : nil
            return true
        case .cancel:
            guard open, !busy else { return false }
            effects.append(.cancelled)
            requestOpen(false, at: now)
            return true
        case .confirm:
            guard open, !busy else { return false }
            error = nil
            errorAt = nil
            announcement = ""
            generation &+= 1
            let next = Request(generation: generation)
            request = next
            awaitingResult = true
            effects.append(.requestConfirm(next))
            return true
        }
    }
    @discardableResult public mutating func resolve(_ value: Request, outcome: Outcome, at now: Double) -> Bool {
        guard accepts(now), open, request == value, value.generation == generation else { return false }
        lastTime = now
        switch outcome {
        case .pending:
            guard awaitingResult else { return false }
            awaitingResult = false
            pending = true
            effects.append(.focus(.panel))
        case .completed:
            request = nil
            awaitingResult = false
            pending = false
            requestOpen(false, at: now)
        case .failed(let message):
            request = nil
            awaitingResult = false
            pending = false
            let text = (message?.isEmpty == false ? message : nil) ?? "Something went wrong. Try again."
            error = text
            announcement = text
            errorAt = visible && !reducedMotion ? now : nil
            effects.append(.announce(text))
        }
        return true
    }
    /// Escape is consumed while pending, as the source ModalLayer consumes it,
    /// but it cannot cancel. Tab always stays within the topmost host modal.
    @discardableResult public mutating func key(
        _ key: String, focused: Focus? = nil, shift: Bool = false, defaultPrevented: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now), open, !defaultPrevented else { return false }
        lastTime = now
        switch key {
        case .escape:
            _ = activate(.cancel, at: now)
            return true
        case .tab:
            let candidates = focusCandidates
            let index = focused.flatMap { candidates.firstIndex(of: $0) }
            let next =
                index.map { ($0 + (shift ? candidates.count - 1 : 1)) % candidates.count }
                ?? (shift ? candidates.count - 1 : 0)
            effects.append(.focus(candidates[next]))
            return true
        case .enter, .space:
            if focused == .cancel { return activate(.cancel, at: now) }
            if focused == .confirm { return activate(.confirm, at: now) }
            return false
        default: return false
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if needsInitialOpen {
            needsInitialOpen = false
            if open { entryAt = visible ? now : nil }
        }
        if !visible {
            entryAt = nil
            shakeAt = nil
            errorAt = nil
            if !open { finishExit() }
        }
        if reducedMotion {
            shakeAt = nil
            errorAt = nil
        }
        if let at = entryAt, now >= at + (reducedMotion ? 0.15 : 0.4) { entryAt = nil }
        if let at = exitAt, now >= at + (reducedMotion ? 0.1 : 0.2) { finishExit() }
        if let at = shakeAt, now >= at + 0.35 { shakeAt = nil }
        if let at = errorAt, now >= at + 0.18 { errorAt = nil }
    }
    public mutating func prepare(viewport: Rect, coarse: Bool = false) {
        if let layout, layout.viewport == viewport, self.coarse == coarse, preparedError == error,
            layout.scrollOffset == scrollOffset
        {
            return
        }
        self.coarse = coarse
        preparedError = error
        let next = UIAsyncAlertDialogLayout(
            viewport: viewport, title: title, description: description, error: error,
            confirmLabel: confirmLabel, cancelLabel: cancelLabel, coarse: coarse, scroll: scrollOffset,
            descriptionRuns: descriptionRuns)
        scrollOffset = next.scrollOffset
        layout = next
        layoutRevision += 1
    }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool {
        guard open, delta.isFinite, let layout else { return false }
        let next = min(max(0, scrollOffset + delta), layout.maximumScroll)
        guard next != scrollOffset else { return false }
        scrollOffset = next
        prepare(viewport: layout.viewport, coarse: coarse)
        return true
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        invalidate()
        alive = false
        open = false
        mounted = false
        entryAt = nil
        exitAt = nil
        shakeAt = nil
        errorAt = nil
        effects.append(.restoreFocus)
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public var errorProgress: Double {
        guard let at = errorAt, !reducedMotion else { return 1 }
        return min(1, max(0, UIFeedbackCurve.easeOut.value((lastTime - at) / 0.18)))
    }
    public var geometry: UIAsyncAlertDialogLayout? { layout?.revealingError(errorProgress) }
    public var opacity: Double {
        if let at = exitAt {
            return 1 - UIFeedbackCurve.bezier((lastTime - at) / (reducedMotion ? 0.1 : 0.15), 0.4, 0, 1, 1)
        }
        if let at = entryAt {
            return reducedMotion
                ? min(1, max(0, (lastTime - at) / 0.15))
                : min(1, max(0, UIFeedbackCurve.spring.value((lastTime - at) / 0.4)))
        }
        return 1
    }
    public var backdropOpacity: Double {
        if let at = exitAt {
            return 1 - UIFeedbackCurve.bezier((lastTime - at) / (reducedMotion ? 0.1 : 0.2), 0.4, 0, 1, 1)
        }
        if let at = entryAt { return min(1, max(0, (lastTime - at) / (reducedMotion ? 0.15 : 0.2))) }
        return 1
    }
    public var scale: Double {
        guard !reducedMotion else { return 1 }
        if let at = exitAt { return 1 - 0.04 * UIFeedbackCurve.bezier((lastTime - at) / 0.15, 0.4, 0, 1, 1) }
        if let at = entryAt { return 0.94 + 0.06 * UIFeedbackCurve.spring.value((lastTime - at) / 0.4) }
        return 1
    }
    public var offsetY: Double {
        guard !reducedMotion, let at = entryAt else { return 0 }
        return 8 * (1 - UIFeedbackCurve.spring.value((lastTime - at) / 0.4))
    }
    public var shakeX: Double {
        guard !reducedMotion, let at = shakeAt else { return 0 }
        let p = 5 * UIFeedbackCurve.bezier((lastTime - at) / 0.35, 0, 0, 0.58, 1)
        let index = min(4, Int(p))
        let frames = [0.0, -6, 6, -3, 3, 0]
        return frames[index] + (frames[index + 1] - frames[index]) * (p - Double(index))
    }
    public var spinnerRotation: Double { reducedMotion ? 0 : lastTime * 2 * Double.pi / 0.8 }
}
