import Foundation

/// OneShot UI 0.13 ModelComparison (ai.tsx:1031), driven by a caller's monotonic
/// clock. Streams are local playback; vote recording is an explicit host effect.
/// The source is internally owned state, not a controlled value/onChange pair.
public struct UIModelComparison: Sendable {
    public struct Model: Sendable, Equatable {
        public let name, tier, text, cost: String
        public let color: Ink
        /// Source token retained for hosts with a matching theme-token resolver.
        public let colorToken: String?
        public let firstToken, speed, tps: Double
        public init(
            name: String, tier: String, color: Ink = .accent, colorToken: String? = nil, firstToken: Double,
            speed: Double, tps: Double, cost: String, text: String
        ) {
            self.name = name
            self.tier = tier
            self.color = color
            self.colorToken = colorToken
            self.firstToken = firstToken.isFinite ? max(0, firstToken) : 0
            self.speed = speed.isFinite && speed > 0 ? speed : 1
            self.tps = tps.isFinite ? tps : 0
            self.cost = cost
            self.text = text
        }
    }
    public enum Phase: String, Sendable, Equatable { case idle, thinking, streaming, done }
    public struct Stream: Sendable, Equatable {
        public internal(set) var phase: Phase = .idle, words = 0, text = ""
        public var status: String {
            phase == .thinking ? UIStrings.Status.thinking : (phase == .streaming ? "Streaming" : "")
        }
    }
    public struct VoteRequest: Sendable, Equatable { public let generation: UInt64, model: Model, index: Int }
    public struct Toast: Sendable, Equatable {
        public let title, description: String, success: Bool
        public init(title: String, description: String, success: Bool) {
            self.title = title
            self.description = description
            self.success = success
        }
    }
    public enum VoteResult: Sendable, Equatable { case recorded, unconfirmed, failed }
    public enum Effect: Sendable, Equatable {
        case vote(VoteRequest)
        case cancelVote(UInt64)
        case toast(Toast)
        case focus(id: String)
        case announcement(String)
    }
    public let prompt: String, models: [Model], autoRun: Bool, canVote: Bool
    public internal(set) var streams: [Stream], winner: Int?, pendingVote: VoteRequest?
    var generation: UInt64 = 0, voteGeneration: UInt64 = 0, revision: UInt64 = 0, lastTime = 0.0
    var visible = false
    public internal(set) var seen = false
    var ranAutomatically = false, reducedMotion = false, coarse = false
    public internal(set) var focusedID: String?
    var layout: Layout?
    public var isRunning: Bool { deadlines.contains { $0 != nil } }
    public var runLabel: String { streams.contains { $0.phase != .idle } ? "Run again" : "Run" }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (visibleColumns.contains {
                deadlines[$0] != nil && (streams[$0].phase == .thinking || streams[$0].phase == .streaming)
            } || (winnerMotionRemaining && winner.map { visibleColumns.contains($0) } == true))
    }
    public var nextDeadline: Double? {
        guard !disposed else { return nil }
        let stream = deadlines.compactMap { $0 }.min()
        let motion = isAnimating ? lastTime + 1.0 / (coarse ? 30 : 60) : nil
        return [stream, motion].compactMap { $0 }.min()
    }
    public var preferredFrameInterval: Double { 1.0 / (coarse ? 30 : 60) }
    var playbackReduced = false
    var prefix = "ai.comparison", disposed = false, effects: [Effect] = [], deadlines: [Double?], words: [[String]],
        winnerAt: Double?
    var visibleColumns: Set<Int> = [], lastViewport = Rect(0, 0, 0, 0), motionTime = 0.0, lastAdvance = 0.0
    var preparedWidth = -1.0, preparedViewportWidth = -1.0, preparedCoarse: Bool?, cacheRevision: UInt64 = UInt64.max
    var promptLines: [String] = [], fullLines: [[String]] = [], shownLines: [[String]] = [],
        columnHeights: [Double] = [], headerHeight = 0.0, bodyHeight = 0.0
    var shownTailWidths: [Double] = []
    var columnCommands: [[DrawCommand]] = [], layerRevision: UInt64 = 0
    public init(prompt: String, models: [Model], autoRun: Bool = false, canVote: Bool = false) {
        self.prompt = prompt
        self.models = models
        self.autoRun = autoRun
        self.canVote = canVote
        streams = models.map { _ in Stream() }
        deadlines = models.map { _ in nil }
        words = models.map { $0.text.components(separatedBy: " ") }
    }
    func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    mutating func changed() { revision &+= 1 }
    /// Run is always enabled, including while running. It supersedes all three
    /// stream generations but leaves a pending vote untouched, as in the source.
    @discardableResult public mutating func run(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        playbackReduced = reducedMotion
        generation &+= 1
        winner = nil
        winnerAt = nil
        streams = models.map { _ in Stream(phase: .thinking, words: 0, text: "") }
        deadlines = models.map { time + (reducedMotion ? 0 : $0.firstToken) }
        changed()
        updateStreams(at: time)
        refreshCaches()
        return true
    }
    /// Lifecycle stop has no extra gallery button: the source offers Run again.
    public mutating func stop(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        generation &+= 1
        deadlines = models.map { _ in nil }
        changed()
    }
    @discardableResult public mutating func vote(for index: Int, at time: Double) -> Bool {
        guard accepts(time), models.indices.contains(index) else { return false }
        lastTime = time
        let changedWinner = winner != index
        winner = index
        if changedWinner { winnerAt = motionTime + (visible ? max(0, time - lastAdvance) : 0) }
        changed()
        guard canVote else { return true }
        if let pendingVote { effects.append(.cancelVote(pendingVote.generation)) }
        voteGeneration &+= 1
        let request = VoteRequest(generation: voteGeneration, model: models[index], index: index)
        pendingVote = request
        effects.append(.vote(request))
        return true
    }
    @discardableResult public mutating func completeVote(generation: UInt64, result: VoteResult, at time: Double)
        -> Bool
    {
        guard accepts(time), let pending = pendingVote, pending.generation == generation else { return false }
        lastTime = time
        pendingVote = nil
        switch result {
        case .recorded:
            effects.append(
                .toast(
                    .init(title: "Vote recorded", description: "\(pending.model.name) wins this round", success: true)))
        case .failed:
            effects.append(
                .toast(.init(title: "Vote not recorded", description: "The app reported a problem.", success: false)))
        case .unconfirmed: break
        }
        changed()
        return true
    }
    public mutating func cancelVote(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if let pendingVote { effects.append(.cancelVote(pendingVote.generation)) }
        pendingVote = nil
        voteGeneration &+= 1
        changed()
    }
    public mutating func advance(
        at time: Double, visible: Bool = true, reducedMotion: Bool = false, coarse: Bool = false, inView: Bool? = nil
    ) {
        guard accepts(time) else { return }
        if self.visible && visible { motionTime += max(0, time - lastAdvance) }
        lastTime = time
        lastAdvance = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        if inView ?? visible { seen = true }
        if !visible {
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        if autoRun && seen && !ranAutomatically {
            ranAutomatically = true
            _ = run(at: time)
        }
        // Source setTimeout playback continues offscreen; only decorative motion
        // is suspended. One arithmetic projection handles missed host frames.
        updateStreams(at: time)
        refreshCaches()
    }
    mutating func updateStreams(at time: Double) {
        for i in models.indices {
            guard let deadline = deadlines[i], time >= deadline else { continue }
            let count = words[i].count
            if playbackReduced {
                streams[i] = .init(phase: .done, words: count, text: models[i].text)
                deadlines[i] = nil
                changed()
                continue
            }
            let step = 1 / models[i].speed
            if streams[i].phase == .thinking {
                let revealed = min(count, max(1, 1 + Int(min(Double(count), floor((time - deadline) / step + 1e-9)))))
                let done = time + 1e-9 >= deadline + Double(count) * step
                streams[i] = .init(
                    phase: done ? .done : .streaming, words: revealed,
                    text: words[i].prefix(revealed).joined(separator: " "))
                deadlines[i] = done ? nil : deadline + Double(revealed) * step
                changed()
            } else if streams[i].phase == .streaming {
                let extra = 1 + Int(min(Double(count), floor((time - deadline) / step + 1e-9)))
                let revealed = min(count, streams[i].words + extra)
                let done = time + 1e-9 >= deadline + Double(count - streams[i].words) * step
                streams[i] = .init(
                    phase: done ? .done : .streaming, words: revealed,
                    text: words[i].prefix(revealed).joined(separator: " "))
                deadlines[i] = done ? nil : deadline + Double(extra) * step
                changed()
            }
        }
    }
    var winnerMotionRemaining: Bool { winnerAt.map { motionTime - $0 < 0.35 } ?? false }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        focusedID = id
        changed()
    }
    public mutating func takeEffects() -> [Effect] {
        if !visible {
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        return effects.drain()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        effects.removeAll(keepingCapacity: true)
        if let pendingVote { effects.append(.cancelVote(pendingVote.generation)) }
        pendingVote = nil
        voteGeneration &+= 1
        generation &+= 1
        deadlines = models.map { _ in nil }
        visible = false
        visibleColumns = []
        disposed = true
        changed()
    }
}
