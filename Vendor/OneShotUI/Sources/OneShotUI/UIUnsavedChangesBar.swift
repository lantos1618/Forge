import Foundation

/// Container-local save bar. Time and saving are caller-owned; no timers or I/O.
public struct UIUnsavedChangesBar: Sendable {
    public var message = "Unsaved changes", saveLabel = "Save changes"
    public private(set) var open = false, saving = false, mounted = false
    private(set) var visible = false, reducedMotion = false, disposed = false, lastTime = 0.0
    private var slide = UIFeedbackValue(80), shakeAt: Double?, messageAt: Double?, lastShake: UInt64 = 0
    public init(message: String = "Unsaved changes", saveLabel: String = "Save changes") {
        self.message = message
        self.saveLabel = saveLabel
    }
    public var y: Double { slide.value }
    public var shakeX: Double {
        guard let shakeAt, !reducedMotion, visible else { return 0 }
        return Self.keyframes([0, -4, 4, -2, 2, 0], progress: (lastTime - shakeAt) / 0.35, eased: true)
    }
    public var messageOpacity: Double {
        guard let messageAt else { return 1 }
        return min(1, max(0, (lastTime - messageAt) / 0.3))
    }
    public var spinnerAngle: Double { saving && visible && !reducedMotion ? lastTime * 2 * Double.pi : 0 }
    public var isAnimating: Bool {
        !disposed && visible && (slide.isAnimating || shakeAt != nil || messageAt != nil || saving && !reducedMotion)
    }
    public mutating func prepare(
        open: Bool, saving: Bool = false, message: String? = nil, shake: UInt64 = 0, at now: Double,
        visible: Bool = true, reducedMotion: Bool = false
    ) {
        guard !disposed, now.isFinite, now >= lastTime else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        self.saving = saving
        let snap = !visible || reducedMotion
        slide.advance(at: now, snap: snap)
        if self.open != open {
            self.open = open
            if open {
                mounted = true
                messageAt = snap ? nil : now
            }
            slide.retarget(
                open ? 0 : 80, at: now, duration: open ? 0.4 : 0.2, curve: open ? .spring : .easeInOut, snap: snap)
        }
        if let message, message != self.message {
            self.message = message
            messageAt = snap ? nil : now
        }
        if shake != lastShake {
            lastShake = shake
            shakeAt = shake == 0 || snap ? nil : now
        }
        if snap || shakeAt.map({ now - $0 >= 0.35 }) == true { shakeAt = nil }
        if snap || messageAt.map({ now - $0 >= 0.3 }) == true { messageAt = nil }
        if !open && !slide.isAnimating { mounted = false }
    }
    public mutating func dispose() {
        disposed = true
        mounted = false
        open = false
        shakeAt = nil
        messageAt = nil
        slide.reset(80)
    }
    /// Evenly spaced WAAPI keyframes; helper shake uses the library ease-out,
    /// while ProfileForm's direct mail animate uses linear timing.
    public static func keyframes(_ values: [Double], progress: Double, eased: Bool = false) -> Double {
        guard values.count > 1, progress.isFinite, progress >= 0, progress < 1 else { return 0 }
        let p = (eased ? UIFeedbackCurve.easeOut.value(progress) : progress) * Double(values.count - 1)
        let i = min(values.count - 2, Int(p))
        return values[i] + (values[i + 1] - values[i]) * (p - Double(i))
    }
    public struct Layout: Sendable, Equatable {
        public let bounds, message, reset, save: Rect
        public init(in container: Rect) {
            let width = max(0, container.width - 24)
            let h = 48.0
            let x = container.x + min(12, container.width / 2)
            let y = container.y + container.height - 12 - h
            bounds = Rect(x, y, width, h)
            let saveWidth = min(104, max(0, width - 16))
            let resetWidth = min(58, max(0, width - 24 - saveWidth))
            let saveX = x + width - 8 - saveWidth
            let resetX = saveX - 8 - resetWidth
            save = Rect(saveX, y + 8, saveWidth, 32)
            reset = Rect(resetX, y + 8, resetWidth, 32)
            message = Rect(x + 27, y + 14, max(0, resetX - 8 - (x + 27)), 20.8)
        }
    }
    public func draw<L: ControlDrawing>(
        id: String, in container: Rect, focused: String? = nil, hovered: String? = nil, available: Bool = true,
        into list: inout L
    ) {
        guard mounted, !disposed, container.width > 0, container.height > 0 else { return }
        let g = Layout(in: container)
        var bar = DrawingList<L.Action>(width: container.width, height: container.height)
        bar.commands.append(.backdrop(g.bounds, 6, 1))
        bar.commands.append(.rounded(g.bounds, 6, .text))
        bar.commands.append(.ellipse(Rect(g.bounds.x + 12, g.bounds.y + 20.5, 7, 7), .warning))
        bar.commands.append(.clip(g.message))
        bar.text(message, g.message.x, g.message.y, g.message.width, size: 13, ink: .onPrimary.opacity(messageOpacity))
        bar.commands.append(.unclip)
        let region = ControlRegion<L.Action>(
            g.bounds, .choose, id + ".region", accessibility: .init(label: "Unsaved changes", role: .group, only: true))
        bar.hits.append(region)
        let status = ControlRegion<L.Action>(
            g.message, .choose, id + ".message", accessibility: .init(label: message, role: .staticText, only: true))
        bar.hits.append(status)
        for (rect, key, title) in [(g.reset, "reset", UIStrings.Action.reset), (g.save, "save", saveLabel)] {
            let value = id + "." + key
            let isSave = key == "save"
            let disabled = saving || !available
            if isSave {
                bar.commands.append(.rounded(rect, 6, .onPrimary))
            } else if hovered == value && !disabled {
                bar.commands.append(.rounded(rect, 6, .onPrimary.opacity(0.12)))
            }
            bar.commands.append(.roundedStroke(rect.inset(0.5), 6, 1, .onPrimary.opacity(isSave ? 1 : 0.3)))
            if isSave && saving {
                bar.commands.append(
                    .rotatedIcon(
                        Rect(rect.x + (rect.width - 14) / 2, rect.y + 9, 14, 14), .spinner, .text, spinnerAngle))
            } else {
                bar.commands.append(
                    .centerText(rect, title, 12, (isSave ? Ink.text : Ink.onPrimary).opacity(disabled ? 0.5 : 1), false)
                )
            }
            UIControls.focus(rect, state: focused == value && !disabled ? .focused : .normal, into: &bar)
            let hit = ControlRegion<L.Action>(
                rect, .choose, value,
                accessibility: .init(
                    label: isSave && saving ? "Saving" : title, enabled: !disabled, busy: isSave && saving))
            bar.hits.append(hit)
        }
        UIFeedbackDrawing.append(bar, dx: shakeX, dy: y, interactive: open && available, clip: container, into: &list)
    }
}
