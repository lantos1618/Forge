import Foundation

/// Host-clocked HoldToConfirm from OneShot UI 0.13.0, src/lib/feedback.tsx,
/// commit 83a885a0c3893547752ca8f33aea8c3add2ede92. Hosts route pointer or
/// Space/Return down/up events and cancel on blur, Escape or lost capture.
public struct UIHoldToConfirm: Sendable {
    public enum Phase: String, Sendable { case idle, holding, cancelled, done }
    public enum Input: Equatable, Sendable { case pointer, keyboard }

    public struct Status: Sendable {
        public var idle, holding, cancelled: String
        public var done: String?

        public init(
            idle: String = "", holding: String = "Keep holding…", cancelled: String = UIStrings.Status.cancelled,
            done: String? = nil
        ) {
            self.idle = idle
            self.holding = holding
            self.cancelled = cancelled
            self.done = done
        }
    }

    public struct Layout: Sendable {
        public let bounds, button, status: Rect
    }

    public struct Presentation: Sendable {
        public let phase: Phase
        public let progress, scale: Double
    }

    public let duration, resetAfter: Double
    public private(set) var phase: Phase = .idle
    public private(set) var activeInput: Input?
    public private(set) var isEnabled = true
    private var lastTime: Double?
    private var beganAt: Double?
    private var beganFrom = 0.0
    private var cancelledAt: Double?
    private var cancelledFrom = 0.0
    private var completedAt: Double?
    private static let returnDuration = 0.3
    private static let popDuration = 0.35

    /// Durations are seconds. The configured full hold is at least 500 ms.
    public init(duration: Double = 1.2, resetAfter: Double = 2) {
        self.duration = duration.isFinite ? max(0.5, duration) : 1.2
        self.resetAfter = resetAfter.isFinite ? max(0, resetAfter) : 2
    }

    /// The host can schedule one wake at this absolute time without running an
    /// animation timer. Advance at the deadline to consume the state change.
    public var nextDeadline: Double? {
        switch phase {
        case .holding:
            return beganAt.map { $0 + duration * (1 - beganFrom) }
        case .done:
            return completedAt.map { $0 + resetAfter }
        case .cancelled:
            guard let cancelledAt else { return nil }
            let end = cancelledAt + Self.returnDuration
            return (lastTime ?? cancelledAt) < end ? end : nil
        case .idle:
            return nil
        }
    }

    private func accepts(_ time: Double) -> Bool {
        time.isFinite && (lastTime.map { time >= $0 } ?? true)
    }

    private func progress(at time: Double) -> Double {
        let now = time.isFinite ? max(lastTime ?? time, time) : (lastTime ?? 0)
        switch phase {
        case .holding:
            guard let beganAt else { return 0 }
            return min(1, max(0, beganFrom + (now - beganAt) / duration))
        case .cancelled:
            guard let cancelledAt else { return 0 }
            let remaining = 1 - min(1, max(0, (now - cancelledAt) / Self.returnDuration))
            return cancelledFrom * remaining * remaining * remaining
        case .done:
            return 1
        case .idle:
            return 0
        }
    }

    /// Repeated down events leave the original deadline and input owner intact.
    /// A new press during cancellation resumes the remaining visible fill.
    @discardableResult public mutating func begin(at time: Double, input: Input) -> Bool {
        guard isEnabled, accepts(time), phase != .holding else { return false }
        if phase == .done {
            guard let completedAt, time >= completedAt + resetAfter else { return false }
            reset(at: time)
        }
        let from = progress(at: time)
        lastTime = time
        beganAt = time
        beganFrom = from
        cancelledAt = nil
        completedAt = nil
        activeInput = input
        phase = .holding
        return true
    }

    /// Returns true exactly when this call completes a hold. Only that true
    /// result should invoke the host's confirmation action.
    @discardableResult public mutating func advance(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        if phase == .holding, let beganAt {
            let deadline = beganAt + duration * (1 - beganFrom)
            guard time >= deadline else { return false }
            completedAt = deadline
            activeInput = nil
            phase = .done
            return true
        }
        if phase == .done, let completedAt, time >= completedAt + resetAfter {
            reset(at: time)
        }
        return false
    }

    /// Releasing after a complete hold still confirms when frames were delayed.
    /// A release belonging to another input cannot end the current hold.
    @discardableResult public mutating func release(at time: Double, input: Input) -> Bool {
        guard activeInput == input, accepts(time) else { return false }
        let confirmed = advance(at: time)
        if phase == .holding { cancel(at: time) }
        return confirmed
    }

    /// Cancellation never confirms, including if the host lost visibility at
    /// the deadline before it could present another frame.
    public mutating func cancel(at time: Double) {
        guard phase == .holding else { return }
        let now = time.isFinite ? max(lastTime ?? time, time) : (lastTime ?? 0)
        cancelledFrom = progress(at: now)
        cancelledAt = now
        lastTime = now
        activeInput = nil
        beganAt = nil
        phase = .cancelled
    }

    public mutating func setEnabled(_ enabled: Bool, at time: Double) {
        if !enabled { cancel(at: time) }
        isEnabled = enabled
    }

    public mutating func reset(at time: Double) {
        guard time.isFinite else { return }
        phase = .idle
        activeInput = nil
        beganAt = nil
        completedAt = nil
        cancelledAt = nil
        beganFrom = 0
        cancelledFrom = 0
        lastTime = time
    }

    public func presentation(at time: Double, reduceMotion: Bool = false) -> Presentation {
        var scale = 1.0
        if !reduceMotion, phase == .done, let completedAt {
            let age = max(0, (time.isFinite ? time : (lastTime ?? completedAt)) - completedAt)
            if age < Self.popDuration { scale += 0.06 * sin(Double.pi * age / Self.popDuration) }
        }
        let fill = reduceMotion && phase == .cancelled ? 0 : progress(at: time)
        return Presentation(phase: phase, progress: fill, scale: scale)
    }

    public func isAnimating(at time: Double, reduceMotion: Bool = false) -> Bool {
        guard !reduceMotion, time.isFinite else { return false }
        switch phase {
        case .holding: return true
        case .cancelled: return cancelledAt.map { time < $0 + Self.returnDuration } ?? false
        case .done: return completedAt.map { time < $0 + Self.popDuration } ?? false
        case .idle: return false
        }
    }

    /// Bounds include the optional 16-point status line and 8-point gap.
    public static func layout(in rect: Rect, showsStatus: Bool = true) -> Layout {
        let height = max(0, rect.height)
        let buttonHeight = showsStatus ? max(0, height - 24) : height
        return Layout(
            bounds: rect, button: Rect(rect.x, rect.y, max(0, rect.width), buttonHeight),
            status: Rect(
                rect.x, rect.y + buttonHeight + 8, max(0, rect.width),
                showsStatus ? min(16, max(0, height - buttonHeight - 8)) : 0))
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double,
        label: String = "Hold to delete", doneLabel: String = "Deleted",
        status: Status? = Status(), focused: Bool = false, hovered: Bool = false,
        reduceMotion: Bool = false, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty
        else { return }
        let geometry = Self.layout(in: rect, showsStatus: status != nil)
        let target = geometry.button
        let shown = presentation(at: time, reduceMotion: reduceMotion)
        guard target.width > 0, target.height > 0 else { return }
        let button = Rect(
            target.x + target.width * (1 - shown.scale) / 2, target.y + target.height * (1 - shown.scale) / 2,
            target.width * shown.scale, target.height * shown.scale)
        let fill = Rect(button.x, button.y, button.width * shown.progress, button.height)
        let ink: Ink = isEnabled ? .danger : .muted
        let text = phase == .done ? doneLabel : label
        func drawLabel(_ color: Ink) {
            if phase == .done {
                list.commands.append(
                    .icon(Rect(button.x + 12, button.y + (button.height - 13) / 2, 13, 13), .check, color))
                list.commands.append(
                    .centerText(
                        Rect(button.x + 31, button.y, max(0, button.width - 43), button.height), text, 12, color, false)
                )
            } else {
                list.commands.append(.centerText(button.inset(8), text, 12, color, false))
            }
        }
        list.commands.append(.rounded(button, UIControls.radius, ink.opacity(hovered ? 0.1 : 0.04)))
        list.commands.append(.clipRounded(button, UIControls.radius))
        list.fill(fill, ink)
        drawLabel(ink)
        list.commands.append(.clip(fill))
        drawLabel(.onPrimary)
        list.commands.append(.unclip)
        list.commands.append(.unclip)
        list.commands.append(
            .roundedStroke(button, UIControls.radius, 1, ink.opacity(phase == .holding || phase == .done ? 1 : 0.6)))
        UIControls.focus(button, state: focused ? .focused : .normal, into: &list)
        if isEnabled {
            var hit = ControlRegion<L.Action>(target, .choose, id, accessibility: .init(label: text, role: .button))
            let seconds = duration.formatted(.number.precision(.fractionLength(0...2)))
            hit.accessibility.help =
                "Press and hold Space or Return for " + seconds + " seconds. Release early or press Escape to cancel."
            list.hits.append(hit)
        }
        if let status, geometry.status.height > 0 {
            let message: String
            switch phase {
            case .idle: message = status.idle
            case .holding: message = status.holding
            case .cancelled: message = status.cancelled
            case .done: message = status.done ?? doneLabel
            }
            list.text(
                message, geometry.status.x, geometry.status.y, geometry.status.width, size: 11,
                ink: phase == .done ? ink : .muted)
            list.hits.append(
                ControlRegion(
                    geometry.status, .choose, id + ".status", accessibility: .init(label: message, role: .staticText)))
        }
    }
}
