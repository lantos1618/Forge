import Foundation

/// MiniAudioPlayer and VoiceNote, media.tsx pinned at 83a885a. A view can render
/// a shared track snapshot; the resource and one-at-a-time playback live in host.
public struct UICompactAudioPlayer: Sendable {
    public enum Style: Equatable, Sendable { case mini, voice }
    public enum Effect: Equatable, Sendable {
        case capturePointer(Int, Bool)
        case focus(String)
    }
    public struct Layout: Sendable { public let bounds, play, seek, track, title, time, speed: Rect }
    public let style: Style, title: String
    public private(set) var track: UIAudioTrack
    private(set) var layout: Layout?, lastTime = 0.0, metricRevision = 0, visible = false, coarse = false,
        reducedMotion = false
    private(set) var pointerID: Int?, hover: Double?
    public var isCapturing: Bool { pointerID != nil && dragging }
    public var isAnimating: Bool { visible && !reducedMotion && (introAt != nil || pressAt != nil) }
    private static let introStep = 4.8 / (34.0 * 8), introDuration = 0.4 + 33 * (4.8 / (34.0 * 8))
    public var nextDeadline: Double? {
        [introAt.map { $0 + Self.introDuration }, pressAt.map { $0 + 0.15 }].compactMap { $0 }.filter { $0 > lastTime }
            .min()
    }
    private var peaks: [Double], bars: [Rect] = [], effects: [Effect] = [], dragging = false, startX = 0.0,
        startY = 0.0, touch = false, preparedWidth = -1.0, seen = false, introAt: Double?, pressAt: Double?
    private var timeText = "0:00", rateText = "1×", speedLabel = "Playback speed 1×", seekHelp = "0:00"
    private var viewport = Rect(0, 0, 0, 0)
    public init(source: String, title: String = "", duration: Double = 0, style: Style = .mini, peaks: [Double] = []) {
        self.style = style
        self.title = String(title.prefix(4096))
        track = UIAudioTrack(source: source, duration: duration)
        self.peaks = Array(peaks.prefix(4096)).map { $0.isFinite ? min(1, max(0, $0)) : 0 }
        refreshText()
    }
    private mutating func refreshText() {
        let s = track.snapshot
        let shown =
            style == .voice ? (s.time == 0 ? s.duration : s.time) : (!s.playing && s.time == 0 ? s.duration : s.time)
        timeText = Self.clock(shown)
        rateText = String(format: "%g", s.rate) + "×"
        speedLabel = "Playback speed " + rateText
        seekHelp = Self.clock(s.time) + (style == .voice ? " of " + Self.clock(s.duration) : "")
    }
    public func id(_ control: String, prefix: String) -> String { prefix + "." + control }
    public var height: Double { style == .mini ? (coarse ? 54 : 50) : (coarse ? 58 : 46) }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= max(lastTime, track.lastTime) }
    public mutating func setPeaks(_ values: [Double], at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        let next = Array(values.prefix(4096)).map { $0.isFinite ? min(1, max(0, $0)) : 0 }
        if next != peaks {
            peaks = next
            preparedWidth = -1
        }
    }
    public mutating func prepare(
        in bounds: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard accepts(time),
            [bounds.x, bounds.y, bounds.width, bounds.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite), bounds.width >= 0, bounds.width <= 16384, bounds.height >= 0
        else { return }
        lastTime = time
        track.advance(at: time)
        self.viewport = viewport
        self.reducedMotion = reducedMotion
        let clip = bounds.clipped(to: viewport)
        visible = available && clip.width > 0 && clip.height > 0
        if !available { cancel(at: time) }
        if visible { _ = track.send(.load, at: time) }
        if reducedMotion || !visible || introAt.map({ time - $0 >= Self.introDuration }) == true { introAt = nil }
        if pressAt.map({ time - $0 >= 0.15 }) == true { pressAt = nil }
        let changed = preparedWidth != bounds.width || self.coarse != coarse
        self.coarse = coarse
        let side = style == .mini ? (coarse ? 36.0 : 32.0) : (coarse ? 36.0 : 28.0)
        let w = style == .voice ? min(280, bounds.width) : bounds.width
        let x = style == .voice ? bounds.x + bounds.width - w : bounds.x
        let r = Rect(x, bounds.y, w, height)
        let padding = style == .mini ? 9.0 : 8.0
        let play = Rect(x + padding, bounds.y + (height - side) / 2, side, side)
        let gap = coarse ? 12.0 : 10.0
        let timeWidth = coarse ? 35.0 : 31.0
        let speedWidth = style == .voice ? (coarse ? 36.0 : 29.0) : 0
        let timeX = x + w - 12 - speedWidth - (style == .voice ? 8 : 0) - timeWidth
        let timeRect = Rect(timeX, r.y + (r.height - 14) / 2, timeWidth, 14)
        let speed = Rect(
            x + w - 10 - speedWidth, r.y + (r.height - (coarse ? 32 : 24)) / 2, speedWidth, coarse ? 32 : 24)
        let contentX = play.x + side + gap
        let contentW = max(0, timeRect.x - play.x - side - gap * 2)
        let textY = r.y + (height - 20) / 2
        let trackRect =
            style == .mini
            ? Rect(contentX, textY + 16, contentW, 4)
            : Rect(contentX, r.y + (r.height - (coarse ? 32 : 22)) / 2, contentW, coarse ? 32 : 22)
        let seek =
            style == .mini ? Rect(trackRect.x, trackRect.y - (coarse ? 14 : 6), contentW, coarse ? 32 : 16) : trackRect
        layout = Layout(
            bounds: r, play: play, seek: seek, track: trackRect, title: Rect(contentX, textY, contentW, 13),
            time: timeRect, speed: speed)
        let waveClip = trackRect.clipped(to: viewport)
        if style == .voice, visible, !seen,
            waveClip.width * waveClip.height >= trackRect.width * trackRect.height * 0.5, trackRect.width > 0
        {
            seen = true
            introAt = reducedMotion ? nil : time
        }
        if changed || preparedWidth < 0 {
            metricRevision += 1
            preparedWidth = bounds.width
            bars = []
            for i in 0..<34 {
                let peak = peaks.isEmpty ? 0.5 : peaks[min(peaks.count - 1, i * peaks.count / 34)]
                let h = max(0.14, peak) * trackRect.height
                let step = trackRect.width / 34
                bars.append(Rect(Double(i) * step, (trackRect.height - h) / 2, max(1, step - 2), h))
            }
        }
    }
    @discardableResult public mutating func activate(_ control: String, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        lastTime = time
        if control == "play" {
            pressAt = reducedMotion ? nil : time
            return track.toggle(at: time)
        }
        if control == "speed", style == .voice {
            let values = [1.0, 1.5, 2.0]
            let index = values.firstIndex(of: track.snapshot.rate) ?? -1
            return track.send(.rate(values[(index + 1) % values.count]), at: time)
        }
        return false
    }
    @discardableResult public mutating func key(
        _ key: String, control: String, at time: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(time), modifiers.isEmpty, visible else { return false }
        if control != "seek" {
            return (key == .enter || key == .space || key == .spaceName) && activate(control, at: time)
        }
        let s = track.snapshot
        let target: Double
        switch key {
        case .arrowRight, .arrowUp: target = s.time + 2
        case .arrowLeft, .arrowDown: target = s.time - 2
        case .home: target = 0
        case .end: target = max(0, s.duration - 0.1)
        case .space, .spaceName: return activate("play", at: time)
        default: return false
        }
        lastTime = time
        return track.send(.seek(target), at: time)
    }
    @discardableResult public mutating func seek(_ value: Double, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        lastTime = time
        return track.send(.seek(value), at: time)
    }
    /// A second view of a shared track remains actionable when this view is offscreen.
    @discardableResult public mutating func requestPlaybackToggle(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        return track.toggle(at: time)
    }
    @discardableResult public mutating func requestSeek(_ value: Double, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        return track.send(.seek(value), at: time)
    }
    private mutating func seekX(_ x: Double, at time: Double) {
        guard let g = layout else { return }
        let fraction = min(1, max(0, (x - g.track.x) / max(1, g.track.width)))
        hover = fraction
        _ = seek(fraction * track.snapshot.duration, at: time)
    }
    @discardableResult public mutating func pointerDown(
        id: Int = 0, x: Double, y: Double, touch: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time), visible, pointerID == nil, x.isFinite, y.isFinite, let g = layout,
            g.seek.clipped(to: g.bounds).clipped(to: viewport).contains(x, y)
        else { return false }
        lastTime = time
        pointerID = id
        startX = x
        startY = y
        self.touch = touch
        dragging = !touch
        if dragging {
            effects.append(.capturePointer(id, true))
            seekX(x, at: time)
        }
        return true
    }
    @discardableResult public mutating func pointerMove(id: Int = 0, x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite, pointerID == id else { return false }
        lastTime = time
        if !dragging {
            let dx = abs(x - startX)
            let dy = abs(y - startY)
            if dy > 6 && dy >= dx {
                pointerID = nil
                return false
            }
            if dx > 6 && dx > dy {
                dragging = true
                effects.append(.capturePointer(id, true))
            }
        }
        if dragging { seekX(x, at: time) }
        return true
    }
    public mutating func pointerHover(x: Double?, y: Double?, at time: Double) {
        guard accepts(time), !dragging else { return }
        lastTime = time
        guard visible, let x, let y, x.isFinite, y.isFinite, let g = layout,
            g.seek.clipped(to: g.bounds).clipped(to: viewport).contains(x, y)
        else {
            hover = nil
            return
        }
        hover = min(1, max(0, (x - g.track.x) / max(1, g.track.width)))
    }
    @discardableResult public mutating func pointerUp(
        id: Int = 0, x: Double, y: Double, cancelled: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time), pointerID == id, x.isFinite, y.isFinite else { return false }
        if !cancelled { seekX(x, at: time) }
        cancel(at: time)
        return true
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if let id = pointerID, dragging { effects.append(.capturePointer(id, false)) }
        pointerID = nil
        dragging = false
        hover = nil
    }
    /// Explicit reload releases the old provider generation and requests a
    /// fresh decoder, retaining the user's rate/volume and mounted control.
    @discardableResult public mutating func requestReload(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        cancel(at: time)
        _ = track.send(.release, at: time)
        let requested = track.send(.load, at: time)
        refreshText()
        return requested
    }
    public mutating func release(at time: Double) {
        guard accepts(time) else { return }
        cancel(at: time)
        _ = track.send(.release, at: time)
        visible = false
        refreshText()
    }
    @discardableResult public mutating func acknowledge(
        _ request: UIAudioTrack.Request, snapshot: UIAudioTrack.Snapshot, error: String? = nil, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted = track.acknowledge(request, snapshot: snapshot, error: error, at: time)
        if accepted {
            lastTime = time
            refreshText()
        }
        return accepted
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func takeTrackEffects() -> [UIAudioTrack.Effect] { track.takeEffects() }
    public static func clock(_ value: Double) -> String {
        let seconds = Int(min(999999, max(0, value.isFinite ? value : 0)))
        return "\(seconds/60):" + String(format: "%02d", seconds % 60)
    }
    public func draw<L: ControlDrawing>(id: String, focused: String? = nil, hovered: String? = nil, into list: inout L)
    {
        guard let g = layout, g.bounds.width > 0 else { return }
        let voice = style == .voice
        let s = track.snapshot
        let ink: Ink = voice ? .onPrimary : .text
        let fraction = s.duration > 0 ? s.time / s.duration : 0
        list.commands.append(.clip(g.bounds.clipped(to: viewport)))
        list.commands.append(.rounded(g.bounds, voice ? 18 : g.bounds.height / 2, voice ? .text : .panel))
        if voice {
            list.commands.append(
                .rounded(
                    Rect(
                        g.bounds.x + max(0, g.bounds.width - 18), g.bounds.y + max(0, g.bounds.height - 18),
                        min(18, g.bounds.width), min(18, g.bounds.height)), 4, .text))
        }
        if !voice { list.commands.append(.roundedStroke(g.bounds.inset(0.5), g.bounds.height / 2, 1, .line)) }
        let press = pressAt.map { max(0, 1 - (lastTime - $0) / 0.15) } ?? 0
        let button = g.play.inset(press * g.play.width * 0.06)
        list.commands.append(.ellipse(button, voice ? .onPrimary.opacity(0.18) : .text))
        list.commands.append(.icon(button.inset(button.width * 0.31), s.playing ? .pause : .play, .onPrimary))
        if !voice {
            list.commands.append(
                .styledText(g.title, [StyledTextRun(title, .text, style: TextStyle(bold: true))], 12, false))
            list.commands.append(.rounded(g.track, 2, .raised))
            list.commands.append(
                .rounded(
                    Rect(g.track.x, g.track.y - (dragging ? 1.2 : 0), g.track.width * fraction, dragging ? 6.4 : 4), 2,
                    .text))
        } else {
            let on = Int(floor(fraction * 34))
            let hov = hover.map { Int(floor($0 * 34)) } ?? -1
            for (i, bar) in bars.enumerated() {
                let growth =
                    introAt.map {
                        0.1 + 0.9 * UIFeedbackCurve.easeOut.value((lastTime - $0 - Double(i) * Self.introStep) / 0.4)
                    } ?? (seen ? 1 : 0.1)
                let r = Rect(
                    g.track.x + bar.x, g.track.y + (g.track.height - bar.height * growth) / 2, bar.width,
                    bar.height * growth)
                list.commands.append(.rounded(r, 2, ink.opacity(i < on ? 1 : i < hov ? 0.6 : 0.35)))
            }
        }
        list.commands.append(
            .centerText(g.time, timeText, coarse && !voice ? 12 : 11, voice ? ink.opacity(0.8) : .muted, true))
        if voice {
            list.commands.append(.rounded(g.speed, g.speed.height / 2, ink.opacity(0.16)))
            list.commands.append(.centerText(g.speed, rateText, 11, ink, true))
        }
        list.commands.append(.unclip)
        guard visible else { return }
        let input = g.bounds.clipped(to: viewport)
        var play = ControlRegion<L.Action>(
            g.play.clipped(to: input), .choose, id + ".play",
            accessibility: .init(
                label: s.playing
                    ? (voice ? "Pause voice note" : "Pause " + title) : (voice ? "Play voice note" : "Play " + title),
                role: .button))
        play.keyboardID = play.value
        play.accessibility.busy = !s.ready && track.sequence > track.acknowledgedSequence
        if play.rect.width > 0, play.rect.height > 0 { list.hits.append(play) }
        var seek = ControlRegion<L.Action>(
            g.seek.clipped(to: input), .choose, id + ".seek",
            accessibility: .init(label: voice ? "Seek voice note" : "Seek"))
        seek.keyboardID = seek.value
        seek.slider = .init(s.time, range: 0...max(0.001, s.duration), step: 2, snapsToStep: false)
        seek.accessibility.help = seekHelp
        if seek.rect.width > 0, seek.rect.height > 0 { list.hits.append(seek) }
        if voice {
            var speed = ControlRegion<L.Action>(
                g.speed.clipped(to: input), .choose, id + ".speed",
                accessibility: .init(label: speedLabel, role: .button))
            speed.keyboardID = speed.value
            if speed.rect.width > 0, speed.rect.height > 0 { list.hits.append(speed) }
        }
        list.commands.append(.clip(viewport))
        for (key, rect) in [(id + ".play", g.play), (id + ".seek", g.seek), (id + ".speed", g.speed)]
        where key == focused {
            list.commands.append(.roundedStroke(rect.inset(-2), 5, 2, voice ? .onPrimary : .accent))
        }
        list.commands.append(.unclip)
    }
}
