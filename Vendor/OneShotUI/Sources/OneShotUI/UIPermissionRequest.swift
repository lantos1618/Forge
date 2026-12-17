import Foundation

/// PermissionRequest from OneShot UI 0.13.0, src/lib/ai.tsx:505–704,
/// commit 83a885a0c3893547752ca8f33aea8c3add2ede92. The host performs the
/// requested action and reports its outcome. This model performs no I/O.
public struct UIPermissionRequest: Sendable {
    public enum Phase: String, Sendable {
        case ask, edit, sending, sent, failed, undoing, undone, denying, denied
        case undoFailed = "undo-failed"
    }

    public struct Draft: Sendable, Equatable {
        public var subject, body: String
        public init(subject: String = "", body: String = "") {
            self.subject = subject
            self.body = body
        }
    }

    public struct DeliveryProgress: Sendable, Equatable {
        public let sent, total: Int
        public init(sent: Int, total: Int) {
            self.total = max(0, total)
            self.sent = min(max(0, sent), max(0, total))
        }
        public var isComplete: Bool { sent >= total }
        public var fraction: Double { total > 0 ? Double(sent) / Double(total) : 0 }
    }

    public struct Request: Sendable, Equatable {
        public enum Kind: Equatable, Sendable { case allow, deny, undo }
        public let id: UInt64
        public let kind: Kind
        public let always: Bool
        public let draft: Draft
    }

    /// Immediate success hands work to the app. Successful awaited work can
    /// confirm completion. Explicit false and thrown/rejected work are failures.
    public enum Outcome: Sendable {
        case immediate(Bool?)
        case settled(Bool?)
        case failed
    }

    public enum Action: String, Sendable {
        case allow, deny, edit, back, send, undo, reset, preview, always, subject, message
    }

    public struct Button: Sendable {
        public let action: Action
        public let title: String
        public let rect: Rect
        public let primary, enabled: Bool
    }

    public struct Layout: Sendable {
        public fileprivate(set) var bounds = Rect(0, 0, 0, 0)
        public fileprivate(set) var icon = Rect(0, 0, 0, 0)
        public fileprivate(set) var title = Rect(0, 0, 0, 0)
        public fileprivate(set) var subtitle = Rect(0, 0, 0, 0)
        public fileprivate(set) var badge = Rect(0, 0, 0, 0)
        public fileprivate(set) var reason = Rect(0, 0, 0, 0)
        public fileprivate(set) var preview = Rect(0, 0, 0, 0)
        public fileprivate(set) var draftPreview = Rect(0, 0, 0, 0)
        public fileprivate(set) var always = Rect(0, 0, 0, 0)
        public fileprivate(set) var subjectEditor = Rect(0, 0, 0, 0)
        public fileprivate(set) var messageEditor = Rect(0, 0, 0, 0)
        public fileprivate(set) var subjectText = Rect(0, 0, 0, 0)
        public fileprivate(set) var messageText = Rect(0, 0, 0, 0)
        public fileprivate(set) var progress = Rect(0, 0, 0, 0)
        public fileprivate(set) var footer = Rect(0, 0, 0, 0)
        public fileprivate(set) var countdown = Rect(0, 0, 0, 0)
        public fileprivate(set) var footerText = Rect(0, 0, 0, 0)
        public fileprivate(set) var buttons: [Button] = []
        public fileprivate(set) var titleLines: [String] = []
        public fileprivate(set) var subtitleLines: [String] = []
        public fileprivate(set) var reasonLines: [String] = []
        public fileprivate(set) var subjectLines: [String] = []
        public fileprivate(set) var bodyLines: [String] = []
        public fileprivate(set) var previewLines: [String] = []
    }

    public let title, reason, list: String
    public let recipients: [String]
    public let total: Int
    public let undoSeconds: Double
    public let supportsUndo: Bool
    public private(set) var phase: Phase = .ask
    public private(set) var draft: Draft
    public private(set) var always = false
    public private(set) var preview = false
    public private(set) var confirmed = false
    public private(set) var settled = false
    public private(set) var progress: DeliveryProgress?
    private(set) var changedAt: Double?
    public private(set) var announcement = ""
    private var generation: UInt64 = 0
    private var pending: Request?
    private var lastTime: Double?
    private var sentAt: Double?
    private var lastCountdown = 0

    public init(
        title: String = "Send an email", reason: String, recipients: [String] = [], total: Int? = nil,
        list: String = "", draft: Draft = Draft(), undoSeconds: Double = 10, supportsUndo: Bool = false
    ) {
        self.title = title
        self.reason = reason
        self.recipients = recipients
        self.total = max(0, total ?? recipients.count)
        self.list = list
        self.draft = draft
        self.undoSeconds = undoSeconds.isFinite ? max(0, undoSeconds) : 10
        self.supportsUndo = supportsUndo
    }

    public var deliveryTotal: Int { progress?.total ?? total }
    public var isBusy: Bool { phase == .sending || phase == .undoing || phase == .denying }
    public var canSend: Bool {
        phase == .ask || (phase == .edit && !draft.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    private mutating func change(_ phase: Phase, at time: Double) {
        self.phase = phase
        changedAt = time
        lastTime = time
    }

    @discardableResult public mutating func setAlways(_ value: Bool) -> Bool {
        guard phase == .ask, always != value else { return false }
        always = value
        return true
    }

    @discardableResult public mutating func togglePreview() -> Bool {
        guard phase == .ask else { return false }
        preview.toggle()
        return true
    }

    @discardableResult public mutating func beginEditing(at time: Double) -> Bool {
        guard phase == .ask, accepts(time) else { return false }
        change(.edit, at: time)
        return true
    }

    @discardableResult public mutating func updateDraft(_ draft: Draft) -> Bool {
        guard phase == .edit, self.draft != draft else { return false }
        self.draft = draft
        return true
    }

    @discardableResult public mutating func back(at time: Double) -> Bool {
        guard phase == .edit, accepts(time) else { return false }
        change(.ask, at: time)
        return true
    }

    public mutating func beginDecision(allowed: Bool, at time: Double) -> Request? {
        guard accepts(time), allowed ? canSend : phase == .ask else { return nil }
        generation &+= 1
        let request = Request(id: generation, kind: allowed ? .allow : .deny, always: always, draft: draft)
        pending = request
        settled = false
        confirmed = false
        if allowed { progress = nil }
        sentAt = nil
        announcement = ""
        change(allowed ? .sending : .denying, at: time)
        return request
    }

    private mutating func finishSending(confirmed: Bool, at time: Double) {
        self.confirmed = confirmed
        sentAt = time
        lastCountdown = remainingUndoSeconds(at: time)
        change(.sent, at: time)
        let result = confirmed ? doneTitle : UIStrings.Status.approved
        announcement =
            supportsUndo
            ? result + ". Undo is available for " + undoSeconds.formatted(.number.precision(.fractionLength(0...1)))
                + " seconds." : result
    }

    /// Progress belongs to the request that produced it. A reset or newer
    /// request rejects late updates from an earlier operation.
    @discardableResult public mutating func updateProgress(
        _ progress: DeliveryProgress, for request: Request, at time: Double
    ) -> Bool {
        guard accepts(time), request.id == generation, request.kind == .allow, phase == .sending else { return false }
        self.progress = progress
        lastTime = time
        if settled, progress.isComplete { finishSending(confirmed: true, at: time) }
        return true
    }

    @discardableResult public mutating func resolve(_ request: Request, outcome: Outcome, at time: Double) -> Bool {
        guard accepts(time), pending == request, request.id == generation else { return false }
        pending = nil
        lastTime = time
        switch request.kind {
        case .allow:
            guard phase == .sending else { return false }
            switch outcome {
            case .failed, .immediate(false), .settled(false):
                change(.failed, at: time)
                announcement = UIStrings.Status.notSent
            case .immediate:
                settled = true
                if let progress {
                    if progress.isComplete { finishSending(confirmed: true, at: time) }
                } else {
                    finishSending(confirmed: false, at: time)
                }
            case .settled:
                settled = true
                if progress?.isComplete ?? true { finishSending(confirmed: true, at: time) }
            }
        case .deny:
            guard phase == .denying else { return false }
            switch outcome {
            case .immediate(true), .settled(true): confirmed = true
            default: confirmed = false
            }
            change(.denied, at: time)
            announcement = "Declined"
        case .undo:
            guard phase == .undoing else { return false }
            switch outcome {
            case .immediate(true), .settled(true):
                change(.undone, at: time)
                announcement = "Send undone"
            default:
                change(.undoFailed, at: time)
                announcement = "Couldn’t undo"
            }
        }
        return true
    }

    public func remainingUndoSeconds(at time: Double) -> Int {
        guard supportsUndo, let sentAt, undoSeconds > 0 else { return 0 }
        let now = time.isFinite ? max(sentAt, time) : (lastTime ?? sentAt)
        let remaining = max(0, undoSeconds - (now - sentAt))
        guard remaining < Double(Int.max) else { return Int.max }
        return Int(ceil(remaining))
    }

    public func undoFraction(at time: Double) -> Double {
        guard supportsUndo, let sentAt, undoSeconds > 0, time.isFinite else { return 0 }
        return min(1, max(0, 1 - max(0, time - sentAt) / undoSeconds))
    }

    public mutating func beginUndo(at time: Double) -> Request? {
        guard accepts(time), phase == .sent, remainingUndoSeconds(at: time) > 0 else { return nil }
        generation &+= 1
        let request = Request(id: generation, kind: .undo, always: always, draft: draft)
        pending = request
        change(.undoing, at: time)
        return request
    }

    public mutating func reset(at time: Double) {
        guard time.isFinite else { return }
        generation &+= 1
        pending = nil
        settled = false
        confirmed = false
        preview = false
        sentAt = nil
        lastCountdown = 0
        announcement = ""
        change(.ask, at: time)
    }

    @discardableResult public mutating func advance(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let remaining = remainingUndoSeconds(at: time)
        let changed = phase == .sent && remaining != lastCountdown
        lastCountdown = remaining
        return changed
    }

    public var nextDeadline: Double? {
        guard phase == .sent, supportsUndo, let sentAt, let lastTime, remainingUndoSeconds(at: lastTime) > 0 else {
            return nil
        }
        let nextTick = floor(max(0, lastTime - sentAt)) + 1
        return min(sentAt + undoSeconds, sentAt + nextTick)
    }

    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard !reducedMotion, time.isFinite else { return false }
        return isBusy || (changedAt.map { time >= $0 && time < $0 + 0.25 } ?? false)
            || (phase == .sent && remainingUndoSeconds(at: time) > 0)
    }

    public var doneTitle: String { "Sent to \(deliveryTotal) " + (deliveryTotal == 1 ? "person" : "people") }
    public var resultTitle: String {
        switch phase {
        case .ask: return title
        case .edit: return "Edit before sending"
        case .sending: return UIStrings.Status.sending
        case .denying: return "Declining…"
        case .undoing: return "Undoing…"
        case .sent: return confirmed ? doneTitle : UIStrings.Status.approved
        case .failed: return UIStrings.Status.notSent
        case .undone: return "Send undone"
        case .undoFailed: return "Couldn’t undo"
        case .denied: return "Declined"
        }
    }

    public var resultSubtitle: String {
        switch phase {
        case .ask: return "Assistant is asking"
        case .edit: return "To " + list + " · \(total) " + (total == 1 ? "person" : "people")
        case .sending:
            if let progress { return "\(progress.sent) of \(progress.total) delivered" }
            return "Waiting for the mail app"
        case .denying: return "Telling the app"
        case .undoing: return "Asking the app to recall it"
        case .sent:
            let delivery = confirmed ? "" : " · handed to the app"
            let future = always ? " · Future requests like this won’t ask" : ""
            return "“\(draft.subject)”\(delivery)\(future)"
        case .failed: return "The app reported a problem. Nothing was confirmed as done."
        case .undone:
            return "Nothing reached the \(deliveryTotal) " + (deliveryTotal == 1 ? "recipient" : "recipients")
                + ". The draft is saved."
        case .undoFailed: return "The app couldn’t recall it, so it may already have gone through."
        case .denied: return confirmed ? "The app confirmed nothing was run." : "You declined this request."
        }
    }

    public struct Presentation: Sendable {
        public let opacity, offset: Double
    }

    public func presentation(at time: Double, reducedMotion: Bool = false) -> Presentation {
        guard !reducedMotion, let changedAt, time.isFinite, time >= changedAt else {
            return Presentation(opacity: 1, offset: 0)
        }
        let fraction = min(1, max(0, (time - changedAt) / 0.25))
        let eased = 1 - pow(1 - fraction, 3)
        return Presentation(opacity: eased, offset: 6 * (1 - eased))
    }

    private static func lines(_ text: String, width: Double, size: Double) -> [String] {
        TextTypography.chunks(text, width: max(1, width), size: size, mono: false).map(\.text)
    }

    private static func buttonWidth(_ title: String) -> Double {
        max(72, UIBadge.width(title, size: .medium) + 8)
    }

    private func actions(at time: Double) -> [(Action, String, Bool, Bool)] {
        switch phase {
        case .ask:
            return [
                (.deny, UIStrings.Action.deny, false, true), (.edit, "Edit draft", false, true),
                (.allow, "Allow and send", true, true),
            ]
        case .edit: return [(.back, UIStrings.Action.back, false, true), (.send, "Send now", true, canSend)]
        case .sent:
            let undo = remainingUndoSeconds(at: time) > 0
            return [(undo ? .undo : .reset, undo ? "Undo send" : UIStrings.Action.startOver, false, true)]
        case .denied: return [(.reset, "Review again", false, true)]
        case .failed, .undone, .undoFailed: return [(.reset, "Back to request", false, true)]
        default: return []
        }
    }

    /// The returned editor and button frames include the finite entering-body
    /// offset. Use the same timestamp and Reduce Motion setting as draw.
    public func layout(in rect: Rect, at time: Double? = nil, compact: Bool? = nil, reducedMotion: Bool = false)
        -> Layout
    {
        guard rect.isFinite, rect.width > 0 else { return Layout() }
        let now = time ?? lastTime ?? 0
        let offset = presentation(at: now, reducedMotion: reducedMotion).offset
        let compact = compact ?? (rect.width < 640)
        let left = rect.x + 12
        let inner = max(0, rect.width - 24)
        let top = rect.y + offset
        var result = Layout()
        result.icon = Rect(left, top + 12, 36, 36)
        let badgeWidth = phase == .ask ? min(inner, UIBadge.width(UIStrings.Status.needsApproval, size: .small)) : 0
        let textX = left + 48
        let textWidth = max(0, inner - 48 - (badgeWidth > 0 ? badgeWidth + 8 : 0))
        result.titleLines = Self.lines(resultTitle, width: textWidth, size: 14)
        result.subtitleLines = Self.lines(resultSubtitle, width: textWidth, size: 11)
        let titleHeight = Double(max(1, result.titleLines.count)) * 18
        let subtitleHeight = Double(max(1, result.subtitleLines.count)) * 16
        result.title = Rect(textX, top + 12, textWidth, titleHeight)
        result.subtitle = Rect(textX, top + 14 + titleHeight, textWidth, subtitleHeight)
        if badgeWidth > 0 { result.badge = Rect(rect.x + rect.width - 12 - badgeWidth, top + 12, badgeWidth, 18) }
        var y = top + 12 + max(36, titleHeight + 2 + subtitleHeight)
        if phase == .ask {
            y += 12
            result.reasonLines = Self.lines(reason, width: max(0, inner - 38), size: 12)
            let height = Double(max(1, result.reasonLines.count)) * 18 + 16
            result.reason = Rect(left, y, inner, height)
            y += height + 12
            let avatarCount = min(3, recipients.count)
            let avatarWidth = avatarCount > 0 ? 24 + Double(avatarCount - 1) * 16 : 0
            let extra = total > avatarCount ? 24.0 : 0
            let previewWidth = max(0, inner - avatarWidth - extra - 40)
            result.previewLines = Self.lines(list + " · “" + draft.subject + "”", width: previewWidth, size: 12)
            let previewHeight = max(40, Double(max(1, result.previewLines.count)) * 16 + 12)
            result.preview = Rect(left, y, inner, previewHeight)
            y += previewHeight
            if preview {
                y += 8
                result.subjectLines = Self.lines(draft.subject, width: max(0, inner - 24), size: 13)
                result.bodyLines = Self.lines(draft.body, width: max(0, inner - 24), size: 13)
                let height =
                    16 + Double(max(1, result.subjectLines.count)) * 18 + 8 + Double(max(1, result.bodyLines.count))
                    * 19 + 24
                result.draftPreview = Rect(left, y, inner, height)
                y += height
            }
            y += 12
            result.always = Rect(left, y, inner, 32)
            y += 32
        } else if phase == .edit {
            y += 12 + 18
            result.subjectEditor = Rect(left, y, inner, 32)
            result.subjectText = Rect(left + 8, y + 6, max(0, inner - 16), 20)
            y += 32 + 12 + 18
            result.messageEditor = Rect(left, y, inner, 88)
            result.messageText = result.messageEditor.inset(8)
            result.bodyLines = Self.lines(draft.body, width: result.messageText.width, size: 12)
            y += 88
        } else if phase == .sending, progress != nil {
            y += 10
            result.progress = Rect(textX, y, max(0, inner - 48), 6)
            y += 6
        }
        y += 12
        let actions = self.actions(at: now)
        if !actions.isEmpty {
            let stacked = compact && (phase == .ask || phase == .edit)
            let footerStart = y
            if stacked {
                let ordered = Array(actions.reversed())
                for (index, item) in ordered.enumerated() {
                    let frame = Rect(left, y + 12 + Double(index) * 40, inner, 32)
                    result.buttons.append(
                        Button(action: item.0, title: item.1, rect: frame, primary: item.2, enabled: item.3))
                }
                y += 24 + Double(actions.count) * 32 + Double(actions.count - 1) * 8
            } else {
                let widths = actions.map { min(inner, Self.buttonWidth($0.1)) }
                var cursor = rect.x + rect.width - 12
                for index in actions.indices.reversed() {
                    let item = actions[index]
                    let width = widths[index]
                    let x = (phase == .ask && index == 0) ? left : cursor - width
                    let frame = Rect(x, y + 12, width, 32)
                    result.buttons.append(
                        Button(action: item.0, title: item.1, rect: frame, primary: item.2, enabled: item.3))
                    cursor = x - 8
                }
                y += 56
                if phase == .sent {
                    let ringWidth = supportsUndo ? 24.0 : 0
                    let right = result.buttons.map(\.rect.x).min() ?? rect.x + rect.width - 12
                    let textWidth = max(0, right - left - ringWidth - 8)
                    let footerText = footerMessage(at: now)
                    let lines = Self.lines(footerText, width: textWidth, size: 11)
                    let textHeight = Double(max(1, lines.count)) * 16
                    let height = max(32, textHeight)
                    y = footerStart + 24 + height
                    result.footerText = Rect(left + ringWidth, footerStart + 12, textWidth, textHeight)
                    if supportsUndo { result.countdown = Rect(left, footerStart + 12 + (height - 16) / 2, 16, 16) }
                    result.buttons = result.buttons.map {
                        Button(
                            action: $0.action, title: $0.title,
                            rect: Rect($0.rect.x, footerStart + 12 + (height - 32) / 2, $0.rect.width, 32),
                            primary: $0.primary, enabled: $0.enabled)
                    }
                }
            }
            result.footer = Rect(rect.x, footerStart, rect.width, y - footerStart)
            // Compact presentation reverses the visual stack, while keyboard
            // navigation retains the source's Deny, Edit, Allow reading order.
            result.buttons.sort { a, b in
                (actions.firstIndex { $0.0 == a.action } ?? 0) < (actions.firstIndex { $0.0 == b.action } ?? 0)
            }
        }
        result.bounds = Rect(rect.x, rect.y, rect.width, max(0, y - top))
        return result
    }

    public func height(width: Double, compact: Bool? = nil) -> Double {
        layout(in: Rect(0, 0, width, 0), compact: compact, reducedMotion: true).bounds.height
    }

    /// Use the current draft when reserving gallery room, so expanding a long
    /// message never silently discards its last lines.
    public func maximumHeight(width: Double, compact: Bool? = nil) -> Double {
        var ask = self
        ask.phase = .ask
        ask.preview = true
        var edit = self
        edit.phase = .edit
        return max(
            ask.height(width: width, compact: compact), edit.height(width: width, compact: compact),
            height(width: width, compact: compact))
    }

    public func footerMessage(at time: Double) -> String {
        let remaining = remainingUndoSeconds(at: time)
        return supportsUndo && remaining > 0
            ? "Undo available for \(remaining) s" : (confirmed ? "Delivered" : "Sent to the app")
    }

    /// Native editors own their text and accessibility. Hidden hit proxies keep
    /// the two native fields in the host's shared keyboard navigation order.
    /// The host may spring shownHeight toward height(width:) without moving the
    /// enclosing catalog card. This component creates no timers or side effects.
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double,
        focused: String? = nil, nativeEditors: Bool = false,
        shownHeight: Double? = nil, alwaysPosition: Double? = nil,
        reducedMotion: Bool = false, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(in: rect, at: time, reducedMotion: reducedMotion)
        let desired = shownHeight.flatMap { $0.isFinite ? $0 : nil } ?? geometry.bounds.height
        let panel = Rect(rect.x, rect.y, rect.width, min(rect.height, max(0, desired)))
        guard panel.height > 0 else { return }
        var body = DrawingList<L.Action>(width: rect.width, height: panel.height)
        func lines(
            _ values: [String], in box: Rect, size: Double, lineHeight: Double, ink: Ink,
            into buffer: inout DrawingList<L.Action>
        ) {
            for (index, line) in values.enumerated() {
                buffer.text(line, box.x, box.y + Double(index) * lineHeight, box.width, size: size, ink: ink)
            }
        }
        body.commands.append(.rounded(geometry.icon, 8, phase == .sent ? Ink.success.opacity(0.12) : .raised))
        let symbol = geometry.icon.inset(9)
        let symbolInk: Ink = phase == .sent ? .success : .muted
        if isBusy {
            let angle = time.isFinite ? time.truncatingRemainder(dividingBy: 0.9) / 0.9 * 2 * Double.pi : 0
            body.commands.append(
                reducedMotion ? .icon(symbol, .spinner, symbolInk) : .rotatedIcon(symbol, .spinner, symbolInk, angle))
        } else {
            let icon: IconName
            switch phase {
            case .sent: icon = .check
            case .failed, .denied: icon = .close
            case .undone: icon = .refresh
            case .undoFailed: icon = .information
            default: icon = .message
            }
            body.commands.append(.icon(symbol, icon, symbolInk))
        }
        for (index, line) in geometry.titleLines.enumerated() {
            let box = Rect(geometry.title.x, geometry.title.y + Double(index) * 18, geometry.title.width, 20)
            body.commands.append(
                .styledText(box, [StyledTextRun(line, .text, style: TextStyle(bold: true))], 14, false))
        }
        lines(geometry.subtitleLines, in: geometry.subtitle, size: 11, lineHeight: 16, ink: .muted, into: &body)
        if phase == .ask {
            UIControls.badge(UIStrings.Status.needsApproval, tone: .warning, in: geometry.badge, into: &body)
            body.commands.append(.rounded(geometry.reason, 6, .raised))
            body.commands.append(
                .icon(Rect(geometry.reason.x + 10, geometry.reason.y + 9, 14, 14), .information, .muted))
            lines(
                geometry.reasonLines,
                in: Rect(
                    geometry.reason.x + 30, geometry.reason.y + 8, max(0, geometry.reason.width - 38),
                    geometry.reason.height - 16),
                size: 12, lineHeight: 18, ink: .muted, into: &body)
            body.hits.append(
                ControlRegion(
                    geometry.reason, .choose, id + ".reason", accessibility: .init(label: reason, role: .staticText)))
            body.commands.append(.rounded(geometry.preview, 6, .panel))
            body.commands.append(.roundedStroke(geometry.preview.inset(0.5), 6, 1, .line))
            UIControls.focus(geometry.preview, state: focused == id + ".preview" ? .focused : .normal, into: &body)
            let people = Array(recipients.prefix(3))
            let avatarY = geometry.preview.y + (geometry.preview.height - 24) / 2
            for (index, name) in people.enumerated() {
                // Names belong to the enclosing disclosure's accessible label.
                var avatar = DrawingList<L.Action>(width: 24, height: 24)
                UIAvatar.draw(
                    UIAvatarPerson(name), id: id + ".recipient.\(index)",
                    in: Rect(geometry.preview.x + 8 + Double(index) * 16, avatarY, 24, 24), into: &avatar)
                body.commands += avatar.commands
            }
            let avatars = people.isEmpty ? 0 : 24 + Double(people.count - 1) * 16
            var textX = geometry.preview.x + 8 + avatars
            if total > people.count {
                let extra = Rect(textX - 4, avatarY, 24, 24)
                body.commands.append(.ellipse(extra, .raised))
                body.commands.append(.arc(extra.inset(1), 0, 2 * Double.pi, 2, .panel))
                body.commands.append(.centerText(extra, "+\(total-people.count)", 10, .muted, false))
                textX += 24
            }
            textX += 8
            lines(
                geometry.previewLines,
                in: Rect(
                    textX, geometry.preview.y + 6, max(0, geometry.preview.x + geometry.preview.width - 24 - textX),
                    geometry.preview.height - 12),
                size: 12, lineHeight: 16, ink: .muted, into: &body)
            body.commands.append(
                .icon(
                    Rect(
                        geometry.preview.x + geometry.preview.width - 20,
                        geometry.preview.y + (geometry.preview.height - 12) / 2, 12, 12),
                    preview ? .chevronDown : .chevronRight, .muted))
            let audience = recipients.joined(separator: ", ")
            let disclosureLabel = "\(self.list), \(total) recipients. \(audience). Subject: \(draft.subject)"
            let disclosure = ControlRegion<L.Action>(
                geometry.preview, .choose, id + ".preview",
                accessibility: .init(label: disclosureLabel, expanded: preview))
            body.hits.append(disclosure)
            if preview {
                body.commands.append(.rounded(geometry.draftPreview, 6, .background))
                body.commands.append(.roundedStroke(geometry.draftPreview.inset(0.5), 6, 1, .line))
                body.text(
                    "Subject", geometry.draftPreview.x + 12, geometry.draftPreview.y + 8,
                    max(0, geometry.draftPreview.width - 24), size: 11, ink: .muted)
                let subjectBox = Rect(
                    geometry.draftPreview.x + 12, geometry.draftPreview.y + 24,
                    max(0, geometry.draftPreview.width - 24), Double(geometry.subjectLines.count) * 18)
                lines(geometry.subjectLines, in: subjectBox, size: 13, lineHeight: 18, ink: .text, into: &body)
                lines(
                    geometry.bodyLines,
                    in: Rect(
                        subjectBox.x, subjectBox.y + subjectBox.height + 8, subjectBox.width,
                        Double(geometry.bodyLines.count) * 19),
                    size: 13, lineHeight: 19, ink: .muted, into: &body)
                body.hits.append(
                    ControlRegion(
                        geometry.draftPreview, .choose, id + ".draft",
                        accessibility: .init(
                            label: "Subject: " + draft.subject + ". Message: " + draft.body, role: .staticText)))
            }
            UIControls.checkbox(
                "Always allow emails to this list", checked: always, in: geometry.always,
                state: focused == id + ".always" ? .focused : .normal, position: alwaysPosition,
                value: id + ".always", into: &body)
        } else if phase == .edit {
            for (action, label, frame, textFrame, value) in [
                (Action.subject, "Subject", geometry.subjectEditor, geometry.subjectText, draft.subject),
                (
                    Action.message, UIStrings.Accessibility.message, geometry.messageEditor, geometry.messageText,
                    draft.body
                ),
            ] {
                body.text(label, frame.x, frame.y - 18, frame.width, size: 12)
                UIControls.field(
                    in: frame, state: focused == id + "." + action.rawValue ? .focused : .normal, into: &body)
                if !nativeEditors {
                    body.commands.append(.clip(textFrame))
                    if action == .subject {
                        body.text(value, textFrame.x, textFrame.y, textFrame.width, size: 12)
                    } else {
                        lines(geometry.bodyLines, in: textFrame, size: 12, lineHeight: 18, ink: .text, into: &body)
                    }
                    body.commands.append(.unclip)
                }
                let proxy = ControlRegion<L.Action>(
                    frame, .choose, id + "." + action.rawValue,
                    accessibility: .init(label: label + (nativeEditors ? "" : ", " + value), hidden: nativeEditors),
                    keyboardID: id + "." + action.rawValue)
                body.hits.append(proxy)
            }
        }
        if geometry.progress.height > 0, let progress {
            body.commands.append(.rounded(geometry.progress, 3, .raised))
            if progress.fraction > 0 {
                body.commands.append(
                    .rounded(
                        Rect(
                            geometry.progress.x, geometry.progress.y, geometry.progress.width * progress.fraction,
                            geometry.progress.height), 3, .success))
            }
        }
        if geometry.footer.height > 0 {
            body.commands.append(.fill(geometry.footer, .raised.opacity(0.45)))
            body.commands.append(
                .line(
                    geometry.footer.x, geometry.footer.y, geometry.footer.x + geometry.footer.width, geometry.footer.y,
                    1, .line))
        }
        if geometry.countdown.width > 0 {
            let ring = geometry.countdown.inset(1)
            body.commands.append(.arc(ring, 0, 2 * Double.pi, 2, .line))
            let fraction = undoFraction(at: time)
            if fraction > 0 {
                body.commands.append(.arc(ring, -Double.pi / 2, -Double.pi / 2 + 2 * Double.pi * fraction, 2, .muted))
            }
        }
        if geometry.footerText.width > 0 {
            lines(
                Self.lines(footerMessage(at: time), width: geometry.footerText.width, size: 11),
                in: geometry.footerText,
                size: 11, lineHeight: 16, ink: .muted, into: &body)
        }
        for button in geometry.buttons {
            let value = id + "." + button.action.rawValue
            UIControls.button(
                button.title, in: button.rect,
                variant: button.primary
                    ? .primary : ((button.action == .deny || button.action == .back) ? .ghost : .secondary),
                state: !button.enabled ? .disabled : (focused == value ? .focused : .normal), action: .choose,
                value: value, into: &body)
        }
        let alpha = presentation(at: time, reducedMotion: reducedMotion).opacity
        list.commands.append(.rounded(panel, 10, .panel))
        list.commands.append(.clipRounded(panel, 10))
        list.commands += body.commands.map { $0.opacity(alpha) }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(panel.inset(0.5), 10, 1, .line))
        // Partial-height animation cannot expose invisible action targets.
        list.hits += body.hits.filter { hit in
            hit.rect.width > 0 && hit.rect.height > 0 && hit.rect.x >= panel.x && hit.rect.y >= panel.y
                && hit.rect.x + hit.rect.width <= panel.x + panel.width + 0.001
                && hit.rect.y + hit.rect.height <= panel.y + panel.height + 0.001
        }
        let status = geometry.icon.clipped(to: panel)
        if status.width > 0, status.height > 0 {
            list.hits.append(
                ControlRegion(
                    status, .choose, id + ".status",
                    accessibility: .init(label: resultTitle + ". " + resultSubtitle, role: .staticText)))
        }
    }

}
