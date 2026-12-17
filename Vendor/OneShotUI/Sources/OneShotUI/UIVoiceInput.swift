import Foundation

/// VoiceInput, OneShot UI 0.13 ai.tsx:933. The transcript is supplied by the
/// host. This value type never records, opens a device, or owns an ASR service.
public struct UIVoiceInput: Sendable {
    public enum Effect: Sendable, Equatable {
        case listening(Bool)
        case result(String)
    }
    public private(set) var transcript: String
    private(set) var controlledListening: Bool?, lastTime = 0.0
    public private(set) var final: String?, heard = ""
    private(set) var visible = false, reducedMotion = false, disposed = false
    public var listening: Bool { controlledListening ?? innerListening }
    public var isAnimating: Bool {
        visible && !disposed && !reducedMotion && (listening || finalAt != nil || pressAt != nil)
    }
    public var nextDeadline: Double? {
        guard !disposed else { return nil }
        return listening && !words.isEmpty && count < words.count ? lastTime + max(0, 0.38 - wordElapsed) : nil
    }
    public var finalProgress: Double {
        guard let finalAt else { return 1 }
        return min(1, max(0, (motionTime - finalAt) / 0.35))
    }
    public var finalOpacity: Double { 0.4 + 0.6 * finalProgress }
    public var finalBlur: Double { 2 * (1 - finalProgress) }
    public var pulseProgress: Double {
        listening && visible && !reducedMotion ? motionTime.truncatingRemainder(dividingBy: 1.2) / 1.2 : 0
    }
    public var pulseOpacity: Double {
        listening && visible && !reducedMotion
            ? 0.5 * (1 - UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.easeOut, pulseProgress)) : 0
    }
    public var buttonScale: Double {
        guard let pressAt, !reducedMotion else { return 1 }
        let t = min(1, max(0, (motionTime - pressAt) / 0.3))
        return 1.1 - 0.1 * UIFeedbackCurve.pop.value(t)
    }
    public static let peaks: [Double] = (0..<28).map { Double(6 + (($0 * 7) % 22)) / 32 }
    var preparedLines: [String] = [], preparedText = "", preparedWidth = -1.0, preparedSize = 13.0
    private var hasClock = false
    private var innerListening = false, words: [String] = [], count = 0, wordElapsed = 0.0, motionTime = 0.0,
        finalAt: Double?, pressAt: Double?, effects: [Effect] = []
    public init(transcript: String = "", listening: Bool? = nil) {
        self.transcript = String(transcript.prefix(65536))
        controlledListening = listening
        words = Self.words(self.transcript)
    }
    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    public mutating func synchronize(transcript: String? = nil, listening: Bool?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let was = self.listening
        if let transcript {
            self.transcript = String(transcript.prefix(65536))
            words = Self.words(self.transcript)
            count = min(count, words.count)
            heard = words.prefix(count).joined(separator: " ")
        }
        controlledListening = listening
        transition(from: was)
    }
    @discardableResult public mutating func toggle(at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let was = listening
        let next = !was
        if controlledListening == nil {
            innerListening = next
            transition(from: was)
        }
        effects.append(.listening(next))
        return true
    }
    private mutating func transition(from was: Bool) {
        guard was != listening else { return }
        pressAt = visible && !reducedMotion ? motionTime : nil
        if listening {
            final = nil
            finalAt = nil
            count = reducedMotion ? words.count : 0
            wordElapsed = 0
            heard = reducedMotion ? words.joined(separator: " ") : ""
        } else {
            let text = Self.words(transcript).joined(separator: " ")
            final = text.isEmpty ? nil : text
            heard = ""
            count = 0
            wordElapsed = 0
            finalAt = final != nil && visible && !reducedMotion ? motionTime : nil
            effects.append(.result(text))
        }
    }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        let dt = hasClock ? max(0, now - lastTime) : 0
        hasClock = true
        if self.visible && visible { motionTime += dt }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if listening && reducedMotion {
            count = words.count
            wordElapsed = 0
            heard = words.joined(separator: " ")
        } else if listening {
            wordElapsed += dt
            let amount = Int(min(Double(words.count), floor(wordElapsed / 0.38)))
            if amount > 0 {
                count = min(words.count, count + amount)
                wordElapsed -= Double(amount) * 0.38
                heard = words.prefix(count).joined(separator: " ")
            }
        }
        if !visible || reducedMotion {
            finalAt = nil
            pressAt = nil
        }
        if let at = finalAt, motionTime - at >= 0.35 - 1e-9 { finalAt = nil }
        if let at = pressAt, motionTime - at >= 0.3 - 1e-9 { pressAt = nil }
    }
    public var displayText: String {
        listening
            ? (heard.isEmpty ? "Listening… tap to stop" : heard + " ▍")
            : (final.map { "“" + $0 + "”" } ?? "Tap to talk")
    }
    public var displaySize: Double { final != nil && !listening ? 13 : (listening ? 13 : 12) }
    public mutating func prepare(width: Double) {
        guard width.isFinite, width >= 0, width <= 16384 else { return }
        let text = displayText
        let size = displaySize
        guard width != preparedWidth || text != preparedText || size != preparedSize else { return }
        preparedWidth = width
        preparedText = text
        preparedSize = size
        preparedLines = TextTypography.chunks(text, width: max(1, width), size: size, mono: false).map(\.text)
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        visible = false
        disposed = true
        finalAt = nil
        pressAt = nil
        effects = []
    }
    public struct Layout: Sendable { public let bounds, button, waveform, transcript: Rect }
    public func layout(in rect: Rect, coarse: Bool = false) -> Layout {
        let side = coarse ? 44.0 : 36.0
        return .init(
            bounds: rect, button: Rect(rect.x, rect.y, side, side),
            waveform: Rect(rect.x + side + 12, rect.y + (side - 32) / 2, max(0, rect.width - side - 12), 32),
            transcript: Rect(rect.x, rect.y + side + 8, rect.width, max(20, rect.height - side - 8)))
    }
    public func bars(in rect: Rect) -> [Rect] {
        (0..<28).map { i in
            let peak = listening ? Self.peaks[i] : 0
            let duration = 0.5 + Double(i % 5) * 0.12
            let p = motionTime.truncatingRemainder(dividingBy: duration) / duration
            let wave =
                listening && visible && !reducedMotion
                ? UIFeedbackCurve.easeInOut.value(p < 0.5 ? p * 2 : (1 - p) * 2) : 1
            let h = rect.height * (0.125 + (max(0.125, peak) - 0.125) * wave)
            let step = 7.0
            return Rect(rect.x + Double(i) * step, rect.y + (rect.height - h) / 2, 3, h)
        }
    }
}
