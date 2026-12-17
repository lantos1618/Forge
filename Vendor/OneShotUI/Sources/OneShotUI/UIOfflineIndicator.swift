import Foundation

#if canImport(CoreText)
    import CoreText
#endif

/// Controlled connectivity presentation. The host supplies time/connectivity and performs retries.
/// OneShot UI 0.13.0, feedback.tsx, commit 83a885a0c3893547752ca8f33aea8c3add2ede92.
public struct UIOfflineIndicator: Sendable {
    public enum Mode: String, Sendable { case hidden, offline, back }
    public enum Retry: Sendable, Equatable { case automatic, manual }
    private struct Tween: Sendable {
        var from: Double, to: Double, start: Double, duration: Double
        func value(_ now: Double) -> Double {
            let p = min(1, max(0, (now - start) / max(0.001, duration)))
            return from + (to - from) * (1 - pow(1 - p, 3))
        }
        func active(_ now: Double) -> Bool { from != to && now < start + duration }
        mutating func set(_ target: Double, at now: Double, duration: Double, snap: Bool) {
            self = Tween(from: snap ? target : value(now), to: target, start: now, duration: duration)
        }
        mutating func settle() { from = to }
    }
    public struct Layout: Sendable {
        public let bounds, icon, message, countdown, retry: Rect
        public let offlineLines, backLines: [String]
    }
    public static let offlineMessage = "You’re offline. Edits are saved locally."
    public static let offlineAnnouncement = "You’re offline. Retrying automatically."
    public private(set) var online: Bool
    public private(set) var mode: Mode
    public private(set) var left: Double
    public private(set) var retryEvery: Double
    public private(set) var backMessage: String
    public private(set) var retrying = false
    /// Empty on mount and when hidden. Never includes countdown or retry activity.
    public private(set) var announcement = ""
    private var changed = false, visible = true, paused = false, reduced = false, started = false
    private var now = 0.0
    private var tickAt: Double?, spinUntil: Double?, backUntil: Double?
    private var slide: Tween, back: Tween, layer: Tween, spin: Tween
    private var prefixWidth = 0.0, digitWidth = 0.0
    private var preparedWidth = -1.0
    private var cachedLayout = Layout(
        bounds: Rect(0, 0, 0, 0), icon: Rect(0, 0, 0, 0), message: Rect(0, 0, 0, 0), countdown: Rect(0, 0, 0, 0),
        retry: Rect(0, 0, 0, 0), offlineLines: [], backLines: [])

    public init(online: Bool, retryEvery: Double = 5, backMessage: String = "Back online.") {
        self.online = online
        mode = online ? .hidden : .offline
        self.retryEvery = retryEvery.isFinite ? retryEvery : 5
        left = self.retryEvery
        self.backMessage = backMessage
        slide = Tween(from: online ? 0 : 1, to: online ? 0 : 1, start: 0, duration: 0.35)
        back = Tween(from: online ? 1 : 0, to: online ? 1 : 0, start: 0, duration: 0.2)
        layer = back
        spin = Tween(from: 0, to: 0, start: 0, duration: 0.2)
    }
    public var isPresented: Bool { mode != .hidden || slide.value(now) > 0.0001 }
    public var isAnimating: Bool {
        visible && !reduced
            && (slide.active(now) || back.active(now) || layer.active(now) || spin.active(now)
                || (mode == .offline && retrying))
    }
    /// Logical wake only; continuous frames are needed separately while isAnimating.
    public var nextDeadline: Double? {
        guard visible else { return nil }
        return [tickAt, spinUntil, backUntil].compactMap { $0 }.min()
    }
    public var countdownText: String { "Retrying in \(Self.number(left)) s" }
    public var countdownDigits: Int { String(format: "%.0f", max(1, floor(retryEvery))).count }
    private static func number(_ value: Double) -> String {
        value.rounded() == value ? String(format: "%.0f", value) : String(value)
    }
    @discardableResult private mutating func clock(_ time: Double) -> Bool {
        guard time.isFinite, time >= now else { return false }
        now = time
        return true
    }
    private mutating func settleEffects() {
        slide.settle()
        back.settle()
        layer.settle()
        spin.settle()
    }
    private mutating func expire() {
        if let end = spinUntil, now >= end {
            spinUntil = nil
            retrying = false
            spin.set(0, at: now, duration: 0.2, snap: reduced || !visible)
        }
        if let end = backUntil, now >= end {
            backUntil = nil
            mode = .hidden
            announcement = ""
            slide.set(0, at: now, duration: 0.25, snap: reduced || !visible)
        }
    }
    /// Supply a monotonic host clock. Pausing preserves the count, then starts a fresh 1s tick on resume.
    /// A late wake coalesces to one interval handler; it never launches a burst of catch-up retries.
    @discardableResult public mutating func advance(
        at time: Double, visible: Bool = true, paused: Bool = false, reducedMotion: Bool = false
    ) -> Retry? {
        guard clock(time) else { return nil }
        let wasVisible = self.visible
        let wasRunning = started && self.visible && !self.paused
        self.visible = visible
        self.paused = paused
        reduced = reducedMotion
        if !visible || reducedMotion { settleEffects() }
        expire()
        if !wasVisible { settleEffects() }
        let running = visible && !paused && mode == .offline
        if !running { tickAt = nil } else if !wasRunning || tickAt == nil { tickAt = now + 1 }
        started = true
        guard running, let deadline = tickAt, now >= deadline else { return nil }
        tickAt = now + 1
        left -= 1
        if left <= 0 { return runRetry(.automatic) }
        return nil
    }
    /// Only actual host connectivity changes enter Back online; retry callbacks cannot do so.
    @discardableResult public mutating func synchronize(online: Bool, at time: Double, reducedMotion: Bool = false)
        -> Bool
    {
        guard clock(time) else { return false }
        reduced = reducedMotion
        expire()
        guard online != self.online else { return false }
        let wasHidden = mode == .hidden
        self.online = online
        changed = true
        if online {
            mode = .back
            tickAt = nil
            backUntil = now + 2.2
            back.set(1, at: now, duration: 0.3, snap: reduced || !visible)
            layer.set(1, at: now, duration: 0.2, snap: reduced || !visible)
            announcement = backMessage
        } else {
            mode = .offline
            backUntil = nil
            left = retryEvery
            retrying = false
            // The source clears the visible retry state on a new offline transition.
            spin.set(0, at: now, duration: 0.2, snap: reduced || !visible)
            tickAt = visible && !paused ? now + 1 : nil
            back.set(0, at: now, duration: 0.3, snap: wasHidden || reduced || !visible)
            layer.set(0, at: now, duration: 0.2, snap: wasHidden || reduced || !visible)
            announcement = Self.offlineAnnouncement
        }
        slide.set(1, at: now, duration: 0.35, snap: reduced || !visible)
        return true
    }
    /// Updating props preserves the existing count, as in the source, and restarts the interval cadence.
    public mutating func configure(retryEvery: Double, backMessage: String, at time: Double) {
        guard retryEvery.isFinite, clock(time) else { return }
        if self.retryEvery != retryEvery {
            self.retryEvery = retryEvery
            tickAt = started && visible && !paused && mode == .offline ? now + 1 : nil
        }
        self.backMessage = backMessage
        preparedWidth = -1
        if changed && mode == .back { announcement = backMessage }
    }
    @discardableResult public mutating func retry(at time: Double) -> Retry? {
        guard clock(time), mode == .offline else { return nil }
        expire()
        return runRetry(.manual)
    }
    private mutating func runRetry(_ origin: Retry) -> Retry {
        left = retryEvery
        retrying = true
        spinUntil = now + 1
        spin.set(1, at: now, duration: 0.2, snap: reduced || !visible)
        return origin
    }
    /// Release all host scheduling on teardown; connectivity and current count remain unchanged.
    public mutating func suspend() {
        visible = false
        tickAt = nil
        settleEffects()
    }

    private static func measure(_ text: String, bold: Bool = false, mono: Bool = false) -> Double {
        #if canImport(CoreText)
            let line = CTLineCreateWithAttributedString(
                TextTypography.attributed(
                    [StyledTextRun(text, .text, style: TextStyle(bold: bold))], size: 12, mono: mono))
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        #else
            return Double(text.count) * 7.2
        #endif
    }
    /// Cache typography on width/props changes, never per animation frame.
    public mutating func prepare(width: Double) {
        let width = width.isFinite ? max(0, width) : 0
        guard width != preparedWidth else { return }
        preparedWidth = width
        let retryWidth = Self.measure("Retry now", bold: true)
        let content = max(1, width - 24 - 22 - retryWidth - 8)
        let lines = TextTypography.chunks(Self.offlineMessage, width: content, size: 12, mono: false).map(\.text)
        prefixWidth = Self.measure("Retrying in ")
        digitWidth = Double(countdownDigits) * Self.measure("0", mono: true)
        let countWidth = max(prefixWidth + digitWidth + Self.measure(" s"), Self.measure("Retrying…") + 14)
        let lastWidth = Self.measure(lines.last ?? "") + 4
        let sameLine = lastWidth + countWidth <= content
        let row = Double(max(0, lines.count - 1)) + (sameLine ? 0 : 1)
        let backLines = TextTypography.chunks(backMessage, width: max(1, width - 46), size: 12, mono: false).map(\.text)
        let height = max(36, max((row + 1) * 18, Double(backLines.count) * 18) + 12)
        let textY = (height - (row + 1) * 18) / 2
        cachedLayout = Layout(
            bounds: Rect(0, 0, width, height), icon: Rect(12, (height - 14) / 2, 14, 14),
            message: Rect(34, textY, content, (row + 1) * 18),
            countdown: Rect(34 + (sameLine ? lastWidth : 0), textY + row * 18, min(countWidth, content), 18),
            retry: Rect(max(0, width - 12 - retryWidth), (height - 24) / 2, retryWidth, 24), offlineLines: lines,
            backLines: backLines)
    }
    public func layout(in rect: Rect) -> Layout {
        func moved(_ r: Rect) -> Rect { Rect(r.x + rect.x, r.y + rect.y, r.width, r.height) }
        return Layout(
            bounds: moved(cachedLayout.bounds), icon: moved(cachedLayout.icon), message: moved(cachedLayout.message),
            countdown: moved(cachedLayout.countdown), retry: moved(cachedLayout.retry),
            offlineLines: cachedLayout.offlineLines, backLines: cachedLayout.backLines)
    }
    public func draw<List: ControlDrawing>(id: String, in rect: Rect, focused: Bool = false, into list: inout List) {
        guard isPresented, preparedWidth > 0 else { return }
        let base = layout(in: rect)
        let reveal = slide.value(now)
        let dy = -base.bounds.height * (1 - reveal)
        let l = layout(in: Rect(rect.x, rect.y + dy, rect.width, rect.height))
        let tone = back.value(now)
        let offlineOpacity = 1 - min(1, max(0, layer.value(now)))
        let backOpacity = 1 - offlineOpacity
        list.commands.append(.clip(base.bounds))
        list.fill(l.bounds, .warning.opacity(0.14 * (1 - tone)))
        list.fill(l.bounds, .success.opacity(0.14 * tone))
        if offlineOpacity > 0.001 {
            let ink = Ink.warning.opacity(offlineOpacity)
            let icon = l.icon
            list.commands.append(.arc(Rect(icon.x, icon.y + 2, 14, 14), Double.pi * 1.2, Double.pi * 1.8, 1.3, ink))
            list.commands.append(.arc(Rect(icon.x + 3, icon.y + 6, 8, 8), Double.pi * 1.2, Double.pi * 1.8, 1.3, ink))
            list.commands.append(.ellipse(Rect(icon.x + 6, icon.y + 11, 2, 2), ink))
            list.commands.append(.line(icon.x, icon.y, icon.x + 14, icon.y + 14, 1.4, ink))
            for (i, line) in l.offlineLines.enumerated() {
                list.text(line, l.message.x, l.message.y + Double(i) * 18, l.message.width, size: 12, ink: ink)
            }
            let retryAlpha = spin.value(now)
            let countInk = ink.opacity(1 - retryAlpha)
            list.text("Retrying in ", l.countdown.x, l.countdown.y, prefixWidth, size: 12, ink: countInk)
            list.commands.append(
                .centerText(
                    Rect(l.countdown.x + prefixWidth, l.countdown.y, digitWidth, 18), Self.number(left), 12, countInk,
                    true))
            list.text(
                " s", l.countdown.x + prefixWidth + digitWidth, l.countdown.y,
                max(0, l.countdown.width - prefixWidth - digitWidth), size: 12, ink: countInk)
            if retryAlpha > 0.001 {
                let phase = reduced ? 0 : now * Double.pi * 2
                list.commands.append(
                    .arc(
                        Rect(l.countdown.x, l.countdown.y + 4, 10, 10), phase, phase + Double.pi * 1.5, 1.5,
                        ink.opacity(retryAlpha)))
                list.text(
                    "Retrying…", l.countdown.x + 14, l.countdown.y, max(0, l.countdown.width - 14), size: 12,
                    ink: ink.opacity(retryAlpha))
            }
            list.commands.append(
                .styledText(l.retry, [StyledTextRun("Retry now", ink, style: TextStyle(bold: true))], 12, false))
            list.commands.append(.line(l.retry.x, l.retry.y + 18, l.retry.x + l.retry.width, l.retry.y + 18, 0.7, ink))
        }
        if backOpacity > 0.001 {
            list.commands.append(.icon(l.icon, .check, .success.opacity(backOpacity)))
            let y = l.bounds.y + (l.bounds.height - Double(l.backLines.count) * 18) / 2
            for (i, line) in l.backLines.enumerated() {
                list.text(
                    line, l.message.x, y + Double(i) * 18, max(0, l.bounds.width - 46), size: 12,
                    ink: .success.opacity(backOpacity))
            }
        }
        if mode == .offline, reveal > 0.999, base.bounds.contains(l.retry), l.retry.width > 0 {
            list.hits.append(
                ControlRegion(l.retry, .choose, id + ".retry", accessibility: .init(label: "Retry now", role: .button)))
            if focused { list.commands.append(.roundedStroke(l.retry.inset(-2), 3, 2, .accent)) }
        }
        if mode != .hidden {
            list.hits.append(
                ControlRegion(
                    base.bounds, .choose, id + ".status",
                    accessibility: .init(label: mode == .offline ? Self.offlineMessage : backMessage, role: .staticText)
                ))
        }
        list.commands.append(.unclip)
    }
}
