import Foundation

/// Scripted Terminal from OneShot UI 0.13.0, code.tsx:495–574 at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. It never executes commands.
/// The host supplies monotonic seconds and random samples; drawing is pure.
public struct UITerminal: Sendable {
    public enum Line: Sendable, Equatable {
        case command(String)
        case output([StyledTextRun])
        public var text: String {
            switch self {
            case .command(let text): return text
            case .output(let runs): return runs.map(\.text).joined()
            }
        }
    }
    public struct Shown: Sendable, Equatable {
        public let lineIndex: Int
        public internal(set) var command: String?, typing: Bool
        var appearedAt: Double
        var prefix: Int
    }
    public struct Layout: Sendable { public let bounds, header, replay, body: Rect }
    struct Row: Sendable { let runs: [StyledTextRun], width: Double }
    struct Prepared: Sendable { let finished: [Row], prefixes: [[Row]], reserved: [Row] }
    enum Event: Sendable {
        case start(Int)
        case type(Int, Int)
        case pause(Int)
        case finish(Int)
    }
    public let lines: [Line], title: String
    public private(set) var shown: [Shown] = []
    public private(set) var done = false, seen = false
    private(set) var visible = false, reducedMotion = false
    private(set) var lastTime = 0.0, generation: UInt64 = 0, preparationRevision = 0
    public private(set) var reservedRowCount = 1
    var prepared: [Prepared] = [], prompt: [Row] = []
    var width = -1.0, coarse = false, cursorPhase = 0.0, intersecting = false, disposed = false
    private var playbackReduced = false
    private var samples: [Double], sampleIndex = 0, event: Event?, eventAt: Double?
    static let lineHeight = 19.2

    public init(lines: [Line], title: String = "zsh", delaySamples: [Double] = [0.5]) {
        self.lines = lines
        self.title = title
        self.samples = Self.validSamples(delaySamples)
    }
    private static func validSamples(_ values: [Double]) -> [Double] {
        let valid = values.filter(\.isFinite).map { min(1, max(0, $0)) }
        return valid.isEmpty ? [0.5] : valid
    }
    public var headerHeight: Double { coarse ? 44 : 34 }
    /// CSS border-box min-height includes its 24px padding. Both 1px borders
    /// are outside the source's 34px header and reserved body.
    public var preferredHeight: Double { 2 + headerHeight + max(210, 24 + Double(reservedRowCount) * Self.lineHeight) }
    public var hasCursor: Bool { !disposed && (done || shown.last?.typing == true) }
    public var cursorVisible: Bool {
        hasCursor && (reducedMotion || cursorPhase.truncatingRemainder(dividingBy: 1) < 0.5)
    }
    public var isAnimating: Bool {
        !disposed && intersecting && !reducedMotion
            && shown.contains { $0.command == nil && lastTime - $0.appearedAt < 0.2 }
    }
    /// Playback timers continue after the first 50% intersection, even hidden.
    /// Only the cursor loop pauses below the intersection threshold.
    public var nextDeadline: Double? {
        guard !disposed else { return nil }
        var result = eventAt
        if visible && !reducedMotion && hasCursor {
            let boundary = lastTime + max(0.000001, 0.5 - cursorPhase.truncatingRemainder(dividingBy: 0.5))
            result = result.map { min($0, boundary) } ?? boundary
        }
        return result
    }
    public var logText: String {
        (shown.map { $0.command.map { "❯ " + $0 } ?? lines[$0.lineIndex].text } + (done ? ["❯ "] : [])).joined(
            separator: "\n")
    }
    public func outputOpacity(at index: Int) -> Double {
        guard shown.indices.contains(index), shown[index].command == nil else { return 1 }
        return reducedMotion ? 1 : UIFeedbackCurve.ease.value((lastTime - shown[index].appearedAt) / 0.2)
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    public mutating func prepare(width: Double, coarse: Bool = false, at now: Double) {
        guard accepts(now), width.isFinite, width >= 0 else { return }
        self.coarse = coarse
        guard self.width != width else { return }
        self.width = width
        let available = max(1, width - 26)
        prepared = lines.map { line in
            switch line {
            case .output(let runs):
                let rows = Self.wrap(runs, width: available)
                return Prepared(finished: rows, prefixes: [], reserved: rows)
            case .command(let command):
                let units = Array(command.utf16)
                let prefixes = (0...units.count).map { count in
                    Self.commandRows(
                        String(decoding: units.prefix(count), as: UTF16.self), width: available, cursor: true)
                }
                return Prepared(
                    finished: Self.commandRows(command, width: available, cursor: false), prefixes: prefixes,
                    reserved: prefixes.last ?? [])
            }
        }
        prompt = Self.commandRows("", width: available, cursor: false)
        reservedRowCount = prepared.reduce(prompt.count) { $0 + $1.reserved.count }
        preparationRevision += 1
    }
    @discardableResult public mutating func replay(at now: Double, delaySamples: [Double]? = nil) -> UInt64? {
        guard accepts(now), generation < UInt64.max else { return nil }
        lastTime = now
        generation += 1
        playbackReduced = reducedMotion
        if let values = delaySamples { samples = Self.validSamples(values) }
        sampleIndex = 0
        shown = []
        done = false
        cursorPhase = 0
        event = .start(0)
        eventAt = now
        run(until: now, from: now)
        return generation
    }
    /// Optional generation protects host timer callbacks queued before Replay.
    public mutating func advance(
        at now: Double, visibleFraction: Double = 1, reducedMotion: Bool = false, generation expected: UInt64? = nil
    ) {
        guard accepts(now), visibleFraction.isFinite, expected == nil || expected == generation else { return }
        let previous = lastTime
        self.reducedMotion = reducedMotion
        run(until: now, from: previous)
        lastTime = now
        visible = visibleFraction >= 0.5
        intersecting = visibleFraction > 0
        if !seen, visible {
            seen = true
            _ = replay(at: now)
        }
    }
    /// Source effect cleanup invalidates the async generation. Hiding merely
    /// pauses the cursor; unmounting ends this player's lifetime permanently.
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if generation < UInt64.max { generation += 1 }
        event = nil
        eventAt = nil
        visible = false
        intersecting = false
        cursorPhase = 0
        disposed = true
    }
    private mutating func run(until now: Double, from previous: Double) {
        var cursorAt = previous
        while let deadline = eventAt, deadline <= now, let next = event {
            if visible && !reducedMotion { cursorPhase += max(0, deadline - cursorAt) }
            cursorAt = max(cursorAt, deadline)
            event = nil
            eventAt = nil
            switch next {
            case .start(let i):
                guard lines.indices.contains(i) else {
                    done = true
                    cursorPhase = 0
                    continue
                }
                switch lines[i] {
                case .command(let command):
                    let count = command.utf16.count
                    let prefix = min(1, count)
                    shown.append(
                        .init(
                            lineIndex: i, command: Self.prefix(command, prefix), typing: true, appearedAt: deadline,
                            prefix: prefix))
                    cursorPhase = 0
                    if count == 0 {
                        schedule(.finish(i), at: deadline, after: 0.35)
                    } else {
                        schedule(
                            prefix < count ? .type(i, prefix + 1) : .pause(i), at: deadline, after: characterDelay())
                    }
                case .output:
                    shown.append(.init(lineIndex: i, command: nil, typing: false, appearedAt: deadline, prefix: 0))
                    schedule(.start(i + 1), at: deadline, after: 0.26)
                }
            case .type(let i, let prefix):
                let command = lines[i].text
                shown[shown.count - 1].command = Self.prefix(command, prefix)
                shown[shown.count - 1].prefix = prefix
                schedule(
                    prefix < command.utf16.count ? .type(i, prefix + 1) : .pause(i), at: deadline,
                    after: characterDelay())
            case .pause(let i): schedule(.finish(i), at: deadline, after: 0.35)
            case .finish(let i):
                shown[shown.count - 1].typing = false
                schedule(.start(i + 1), at: deadline, after: 0)
            }
        }
        if visible && !reducedMotion { cursorPhase += max(0, now - cursorAt) }
        cursorPhase = cursorPhase.truncatingRemainder(dividingBy: 1)
    }
    private static func prefix(_ text: String, _ count: Int) -> String {
        String(decoding: text.utf16.prefix(count), as: UTF16.self)
    }
    private mutating func characterDelay() -> Double {
        let value = samples[sampleIndex % samples.count]
        sampleIndex += 1
        return 0.028 + value * 0.040
    }
    private mutating func schedule(_ next: Event, at time: Double, after delay: Double) {
        event = next
        eventAt = time + (playbackReduced ? 0 : delay)
    }
    public func layout(in rect: Rect) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            let z = Rect(0, 0, 0, 0)
            return .init(bounds: z, header: z, replay: z, body: z)
        }
        let inner = rect.inset(min(1, min(rect.width, rect.height) / 2))
        let hh = min(headerHeight, inner.height)
        let header = Rect(inner.x, inner.y, inner.width, hh)
        let side = min(coarse ? 36 : 28, max(0, inner.width - 12), hh)
        let replay = Rect(inner.x + max(0, inner.width - 6 - side), inner.y + (hh - side) / 2, side, side)
        return .init(
            bounds: rect, header: header, replay: replay,
            body: Rect(inner.x, inner.y + hh, inner.width, max(0, inner.height - hh)))
    }
}
