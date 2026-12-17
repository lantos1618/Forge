import Foundation

/// Streaming sources → engine → destinations from oneshot-ui 0.13 network.tsx.
/// Time and visibility are injected. This value owns no timers, providers or I/O.
public struct UIDataFlow: Sendable {
    public struct Source: Sendable, Equatable {
        public var label: String, icon: IconName, color: Ink, rate: Double
        public init(_ label: String, icon: IconName, color: Ink = .accent, rate: Double) {
            self.label = label
            self.icon = icon
            self.color = color
            self.rate = rate.isFinite ? max(0, rate) : 0
        }
    }
    public struct Target: Sendable, Equatable {
        public var label: String, icon: IconName, color: Ink, share: Double
        public init(_ label: String, icon: IconName, color: Ink = .accent, share: Double) {
            self.label = label
            self.icon = icon
            self.color = color
            self.share = share.isFinite ? max(0, share) : 0
        }
    }
    public struct Stats: Sendable, Equatable {
        public var throughput: Double?, p95: Double?
        public init(throughput: Double? = nil, p95: Double? = nil) {
            self.throughput = throughput.flatMap { $0.isFinite ? $0 : nil }
            self.p95 = p95.flatMap { $0.isFinite ? $0 : nil }
        }
    }
    public struct Snapshot: Sendable, Equatable {
        public var throughput = 0.0, processed = 0, inFlight = 0, p95: Double?, delivered: [Int] = []
        public init() {}
    }
    public enum Node: Sendable, Hashable {
        case source(Int)
        case target(Int)
    }
    public struct Particle: Sendable, Equatable {
        public internal(set) var outgoing: Bool, path: Int, progress: Double, speed: Double, source: Int
    }
    public enum Key: Sendable { case left, right, up, down, pageUp, pageDown, home, end, enter, space, escape, tab }
    public private(set) var sources: [Source], targets: [Target], engine: String, stages: [String],
        providedStats: Stats, simulate: Bool
    public private(set) var speed = 1.0, paused = false, highlight: Node?, focused: Node?
    public private(set) var particles: [Particle] = [], processedParticles = 0, deliveredParticles: [Int],
        snapshot = Snapshot(), stage = 0
    private(set) var lastTime = 0.0
    private(set) var visible = false, reducedMotion = false, hasRevealed = false
    var layoutRevision = 0, metricsRevision = 0
    private(set) var randomDrawCount = 0, simulationSteps = 0, ringTime = 0.0, pulseOpacity = 0.08
    var scrollOffset = 0.0
    public static let maximumParticles = 120, eventsPerParticle = 40
    private var randomState: UInt64, accumulators: [Double], stepRemainder = 0.0
    private var initialized = false, statsDeadline: Double?, stageDeadline: Double?, entranceAt: Double?,
        numberAt: Double?, pulseAt: Double?
    private var previousNumbers: [String] = [], currentNumbers: [String] = ["0", "0", "0"]
    private var previousStage = 0, stageAt: Double?
    private var nodeFades: [UIFeedbackValue], routeFades: [UIFeedbackValue]
    var prepared: Prepared?
    public init(
        sources: [Source], targets: [Target], engine: String = "Engine",
        stages: [String] = ["Ingest", "Transform", "Enrich", "Route"], stats: Stats = .init(), simulate: Bool = false,
        seed: UInt64 = 1
    ) {
        self.sources = sources.map {
            var s = $0
            s.rate = s.rate.isFinite ? max(0, s.rate) : 0
            return s
        }
        self.targets = targets.map {
            var t = $0
            t.share = t.share.isFinite ? max(0, t.share) : 0
            return t
        }
        self.engine = engine
        self.stages = stages
        providedStats = Stats(throughput: stats.throughput, p95: stats.p95)
        self.simulate = simulate
        randomState = seed
        accumulators = Array(repeating: 0, count: sources.count)
        deliveredParticles = Array(repeating: 0, count: targets.count)
        nodeFades = Array(repeating: .init(1), count: sources.count + targets.count)
        routeFades = Array(repeating: .init(1), count: sources.count + targets.count)
        snapshot.delivered = Array(repeating: 0, count: targets.count)
        refreshNumbers(at: 0, animate: false)
    }
    public var running: Bool { visible && !paused && !reducedMotion }
    /// Continuous particle/ring frames are needed only while running. Stage and
    /// stat intervals are separate deadlines, including while Reduce Motion is on.
    public var isAnimating: Bool {
        visible
            && (running || entranceAt != nil || numberAt != nil || stageAt != nil
                || nodeFades.contains { $0.isAnimating } || routeFades.contains { $0.isAnimating })
    }
    public var nextDeadline: Double? { [statsDeadline, stageDeadline].compactMap { $0 }.min() }
    public var stageLabel: String { stages.indices.contains(stage) ? stages[stage] : "" }
    public var shownThroughput: Double { paused ? 0 : providedStats.throughput ?? snapshot.throughput }
    public var shownP95: Double? { providedStats.p95 ?? snapshot.p95 }
    public var sliderValue: UISliderValue { .init(speed, range: 0.3...3, step: 0.1) }
    public var metricStrings: [String] { currentNumbers }
    public var previousMetricStrings: [String] { previousNumbers }
    public var numberProgress: Double { numberAt.map { min(1, max(0, (lastTime - $0) / 0.6)) } ?? 1 }
    public var stagePresentation: (old: String, new: String, oldOpacity: Double, newOpacity: Double) {
        guard let at = stageAt else { return ("", stageLabel, 0, 1) }
        let t = max(0, lastTime - at)
        let old = stages.indices.contains(previousStage) ? stages[previousStage] : ""
        return t < 0.18
            ? (old, stageLabel, 1 - UIFeedbackCurve.easeInOut.value(t / 0.18), 0)
            : (old, stageLabel, 0, UIFeedbackCurve.easeInOut.value(min(1, (t - 0.18) / 0.18)))
    }
    private func future(_ now: Double, _ interval: Double) -> Double? {
        let next = now + interval
        return next.isFinite && next > now ? next : nil
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && (!initialized || now >= lastTime) }
    /// A persistent SplitMix stream replaces Math.random. Drawing never consumes
    /// it. The fixed 60Hz particle tick is independent of display refresh rate.
    private mutating func random() -> Double {
        randomState &+= 0x9e37_79b9_7f4a_7c15
        var v = randomState
        v = (v ^ (v >> 30)) &* 0xbf58_476d_1ce4_e5b9
        v = (v ^ (v >> 27)) &* 0x94d0_49bb_1331_11eb
        randomDrawCount += 1
        return Double((v ^ (v >> 31)) >> 11) / 9_007_199_254_740_992
    }
    private mutating func pickTarget() -> Int {
        let total = targets.reduce(0.0) { $0 + $1.share }
        var r = random() * total
        for (i, target) in targets.enumerated() {
            r -= target.share
            if r <= 0 { return i }
        }
        return 0
    }
    private mutating func tick(at now: Double) {
        let dt = 1.0 / 60
        simulationSteps += 1
        for i in sources.indices {
            let addition = dt * (sources[i].rate / Double(Self.eventsPerParticle)) * speed
            let total = accumulators[i] + addition
            // Saturate only overflowing arithmetic; all available slots still
            // spawn and discarded whole capacity slots never accumulate debt.
            let safe = total.isFinite ? max(0, total) : Double(Self.maximumParticles)
            // Rejected capacity slots are consumed just like the source while
            // loop. Avoid work proportional to malformed astronomical rates.
            let due = floor(safe)
            accumulators[i] = safe - due
            let free = max(0, Self.maximumParticles - particles.count)
            let spawn = Int(min(Double(free), due))
            for _ in 0..<spawn {
                particles.append(.init(outgoing: false, path: i, progress: 0, speed: 0.35 + random() * 0.25, source: i))
            }
        }
        for j in particles.indices.reversed() {
            particles[j].progress += dt * particles[j].speed * speed
            if particles[j].progress >= 1 {
                if !particles[j].outgoing {
                    particles[j].outgoing = true
                    particles[j].progress = 0
                    particles[j].path = pickTarget()
                    processedParticles += 1
                    if processedParticles % 6 == 0 { pulseAt = now }
                } else {
                    let i = particles[j].path
                    if deliveredParticles.indices.contains(i) { deliveredParticles[i] += 1 }
                    particles.remove(at: j)
                }
            }
        }
    }
    private mutating func sampleStats(at now: Double) {
        let rate = sources.reduce(0) { $0 + $1.rate } * speed
        let tp = providedStats.throughput ?? (rate + (simulate ? (random() - 0.5) * 12 : 0))
        snapshot.throughput = Self.jsRound(tp.isFinite ? tp : Double.greatestFiniteMagnitude)
        snapshot.processed = processedParticles * Self.eventsPerParticle
        snapshot.inFlight = particles.count
        snapshot.p95 = providedStats.p95 ?? (simulate ? Self.jsRound(42 / max(0.4, speed) + random() * 6) : nil)
        snapshot.delivered = deliveredParticles.map { $0 * Self.eventsPerParticle }
        refreshNumbers(at: now, animate: visible && !reducedMotion)
        metricsRevision += 1
    }
    static func jsRound(_ value: Double) -> Double { floor(value + 0.5) }
    static func integerText(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let rounded = value.rounded()
        let negative = rounded < 0
        let raw = String(format: "%.0f", abs(rounded))
        let chars = Array(raw)
        var text = ""
        for (i, c) in chars.enumerated() {
            if i > 0, (chars.count - i) % 3 == 0 { text += "," }
            text.append(c)
        }
        return (negative ? "-" : "") + text
    }
    private mutating func refreshNumbers(at now: Double, animate: Bool) {
        var next = [
            Self.integerText(shownThroughput), Self.integerText(Double(snapshot.processed)),
            Self.integerText(Double(snapshot.inFlight)),
        ]
        if let p95 = shownP95 { next.append(Self.integerText(p95)) }
        guard next != currentNumbers else { return }
        previousNumbers = currentNumbers
        currentNumbers = next
        numberAt = animate ? now : nil
        metricsRevision += 1
    }
    /// Logical clocks stop offscreen. On reentry the source intervals restart;
    /// elapsed hidden/paused time never creates a catch-up burst of particles.
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false, inView: Bool? = nil) {
        guard accepts(now) else { return }
        let priorTime = lastTime
        let wasVisible = self.visible
        let wasRunning = running
        let first = !initialized
        initialized = true
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if visible && !wasVisible {
            stageDeadline = future(now, 1.8)
            if !paused { statsDeadline = future(now, 1) }
        }
        if !visible {
            stageDeadline = nil
            statsDeadline = nil
            stepRemainder = 0
            numberAt = nil
            stageAt = nil
            if hasRevealed { entranceAt = nil }
            for i in nodeFades.indices {
                nodeFades[i].advance(at: now, snap: true)
                routeFades[i].advance(at: now, snap: true)
            }
        }
        if visible, inView ?? visible, !hasRevealed {
            hasRevealed = true
            entranceAt = now
        }
        if reducedMotion {
            particles.removeAll(keepingCapacity: true)
            stepRemainder = 0
            pulseAt = nil
            pulseOpacity = 0.08
            numberAt = nil
            entranceAt = nil
            stageAt = nil
            ringTime = 0
        }
        if running, wasRunning, !first {
            stepRemainder += min(0.05, max(0, now - priorTime))
            while stepRemainder + 1e-10 >= 1.0 / 60 {
                stepRemainder = max(0, stepRemainder - 1.0 / 60)
                tick(at: now)
            }
            ringTime = now
            if let pulseAt {
                let p = max(0, (now - pulseAt) / 0.5)
                pulseOpacity = p >= 1 ? 0.08 : 0.2 - 0.12 * UIFeedbackCurve.cssEaseOut.value(p)
                if p >= 1 { self.pulseAt = nil }
            }
        }
        if visible {
            if let deadline = statsDeadline, now >= deadline, !paused {
                sampleStats(at: now)
                statsDeadline = future(now, 1)
            }
            if let deadline = stageDeadline, now >= deadline {
                previousStage = stage
                if !stages.isEmpty { stage = (stage + 1) % stages.count }
                stageAt = stages.count > 1 && !reducedMotion ? now : nil
                stageDeadline = future(now, 1.8)
            }
            for i in nodeFades.indices {
                nodeFades[i].advance(at: now)
                routeFades[i].advance(at: now)
            }
            if let entranceAt,
                now - entranceAt
                    >= max(
                        0.8 + 0.1 + Double(max(0, sources.count + targets.count - 1)) * 0.05,
                        0.8 + Double(max(0, targets.count - 1)) * 0.06)
            {
                self.entranceAt = nil
            }
            if let numberAt, now - numberAt >= 0.6 { self.numberAt = nil }
            if let stageAt, now - stageAt >= 0.36 { self.stageAt = nil }
        }
    }
    @discardableResult public mutating func setSpeed(_ value: Double, at now: Double) -> Bool {
        guard accepts(now), value.isFinite else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        let next = sliderValue.setting(value).value
        guard next != speed else { return false }
        speed = next
        if visible && !paused { statsDeadline = future(now, 1) }
        metricsRevision += 1
        return true
    }
    public mutating func setPaused(_ next: Bool, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        guard paused != next else { return }
        paused = next
        stepRemainder = 0
        statsDeadline = visible && !paused ? future(now, 1) : nil
        refreshNumbers(at: now, animate: visible && !reducedMotion)
    }
    public mutating func synchronize(stats: Stats, simulate: Bool? = nil, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        providedStats = Stats(throughput: stats.throughput, p95: stats.p95)
        if let simulate { self.simulate = simulate }
        refreshNumbers(at: now, animate: visible && !reducedMotion)
    }
    public mutating func configure(
        sources: [Source], targets: [Target], engine: String? = nil, stages: [String]? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        self.sources = sources.map {
            var s = $0
            s.rate = s.rate.isFinite ? max(0, s.rate) : 0
            return s
        }
        self.targets = targets.map {
            var t = $0
            t.share = t.share.isFinite ? max(0, t.share) : 0
            return t
        }
        if let engine { self.engine = engine }
        if let stages {
            let changedLength = stages.count != self.stages.count
            self.stages = stages
            if changedLength { stageDeadline = visible ? future(now, 1.8) : nil }
            stageAt = nil
        }
        if accumulators.count < sources.count {
            accumulators += Array(repeating: 0, count: sources.count - accumulators.count)
        }
        if deliveredParticles.count < targets.count {
            deliveredParticles += Array(repeating: 0, count: targets.count - deliveredParticles.count)
        }
        let count = sources.count + targets.count
        nodeFades = Array(repeating: .init(1), count: count)
        routeFades = Array(repeating: .init(1), count: count)
        if let highlight, !contains(highlight) { self.highlight = nil }
        if let focused, !contains(focused) { self.focused = nil }
        retargetHighlight(at: now)
        prepared = nil
        metricsRevision += 1
    }
    public func contains(_ node: Node) -> Bool {
        switch node {
        case .source(let i): return sources.indices.contains(i)
        case .target(let i): return targets.indices.contains(i)
        }
    }
    public mutating func hover(_ node: Node?, at now: Double) { changeHighlight(node, at: now) }
    public mutating func focus(_ node: Node?, at now: Double) {
        guard accepts(now) else { return }
        focused = node.flatMap { contains($0) ? $0 : nil }
        changeHighlight(focused, at: now)
        if let focused { reveal(focused) }
    }
    public mutating func tap(_ node: Node, at now: Double) {
        guard contains(node) else { return }
        changeHighlight(highlight == node ? nil : node, at: now)
    }
    public mutating func dismissTrace(at now: Double) { changeHighlight(nil, at: now) }
    private mutating func changeHighlight(_ node: Node?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        let next = node.flatMap { contains($0) ? $0 : nil }
        guard highlight != next else { return }
        highlight = next
        retargetHighlight(at: now)
    }
    private mutating func retargetHighlight(at now: Double) {
        for i in nodeFades.indices {
            let node: Node = i < sources.count ? .source(i) : .target(i - sources.count)
            nodeFades[i].retarget(
                highlight == nil || highlight == node ? 1 : 0.3, at: now, duration: 0.2, curve: .ease, snap: !visible)
            routeFades[i].retarget(
                highlight == nil || routeIsTraced(node) ? 1 : 0.15, at: now, duration: 0.2, curve: .ease, snap: !visible
            )
        }
    }
    public func routeIsTraced(_ node: Node) -> Bool {
        guard let highlight else { return false }
        switch (highlight, node) {
        case (.source, .target), (.target, .source): return true
        default: return highlight == node
        }
    }
    public func particleIsTraced(_ particle: Particle) -> Bool {
        guard let highlight else { return true }
        return highlight == (particle.outgoing ? .target(particle.path) : .source(particle.path))
    }
    public func id(for node: Node, id: String = "dataflow") -> String {
        switch node {
        case .source(let i): return id + ".source.\(i)"
        case .target(let i): return id + ".target.\(i)"
        }
    }
    public func node(for value: String, id: String = "dataflow") -> Node? {
        let a = id + ".source."
        let b = id + ".target."
        let node: Node? =
            value.hasPrefix(a)
            ? Int(value.dropFirst(a.count)).map(Node.source)
            : value.hasPrefix(b) ? Int(value.dropFirst(b.count)).map(Node.target) : nil
        return node.flatMap { contains($0) ? $0 : nil }
    }
    @discardableResult public mutating func activate(
        _ value: String, id: String = "dataflow", at now: Double, touch: Bool = false
    ) -> Bool {
        guard accepts(now) else { return false }
        if value == id + ".pause" {
            setPaused(!paused, at: now)
            return true
        }
        guard let node = node(for: value, id: id), accepts(now) else { return false }
        if touch { tap(node, at: now) } else { focus(node, at: now) }
        return true
    }
    @discardableResult public mutating func key(
        _ key: Key, from value: String, id: String = "dataflow", at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), !modifiers.reservesNavigation else { return false }
        if key == .escape, highlight != nil {
            dismissTrace(at: now)
            return true
        }
        if value == id + ".speed" {
            let next: Double
            switch key {
            case .left, .down: next = speed - 0.1
            case .right, .up: next = speed + 0.1
            case .pageUp: next = speed + 0.27
            case .pageDown: next = speed - 0.27
            case .home: next = 0.3
            case .end: next = 3
            default: return false
            }
            _ = setSpeed(next, at: now)
            return true
        }
        if key == .enter || key == .space { return activate(value, id: id, at: now) }
        return false
    }
    public func nodeOpacity(_ node: Node) -> Double {
        let i = index(node)
        guard nodeFades.indices.contains(i) else { return 0 }
        return nodeFades[i].value * entranceOpacity(node)
    }
    public func routeOpacity(_ node: Node) -> Double {
        let i = index(node)
        return routeFades.indices.contains(i) ? routeFades[i].value : 0
    }
    private func index(_ node: Node) -> Int {
        switch node {
        case .source(let i): return i
        case .target(let i): return sources.count + i
        }
    }
    public func entranceOpacity(_ node: Node) -> Double {
        guard hasRevealed else { return 0 }
        guard let entranceAt else { return 1 }
        let i: Int
        let delay: Double
        switch node {
        case .source(let n):
            i = n
            delay = 0
        case .target(let n):
            i = n
            delay = 0.4
        }
        return UIFeedbackCurve.easeOut.value((lastTime - entranceAt - delay - Double(i) * 0.06) / 0.4)
    }
    public func routeProgress(_ node: Node) -> Double {
        guard hasRevealed else { return reducedMotion ? 1 : 0 }
        guard !reducedMotion, let entranceAt else { return 1 }
        return UIFeedbackCurve.easeOut.value((lastTime - entranceAt - 0.1 - Double(index(node)) * 0.05) / 0.8)
    }
    public var engineEntrance: (opacity: Double, scale: Double) {
        guard hasRevealed else { return (0, 0.85) }
        guard let entranceAt else { return (1, 1) }
        let t = min(1, max(0, (lastTime - entranceAt) / 0.6))
        let pose = UIFeedbackCurve.spring.value(t)
        return (min(1, max(0, pose)), reducedMotion ? 1 : 0.85 + 0.15 * pose)
    }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool {
        guard delta.isFinite, let prepared else { return false }
        let next = min(max(0, prepared.canvasWidth - prepared.width), max(0, scrollOffset + delta))
        guard next != scrollOffset else { return false }
        scrollOffset = next
        return true
    }
}
