import Foundation

/// The six showcase workflows from OneShot UI v0.13.0 (83a885a0c3893547752ca8f33aea8c3add2ede92),
/// examples/workflows.tsx, examples/transit-sim.tsx and lib/statechart.tsx.
/// This is a typed fixture simulator, not an interpreter for arbitrary JavaScript machines.
/// Random outcomes use a reproducible seed. All usage and costs are synthetic.
public struct UITransitSimulation: Sendable {
    public enum Workflow: String, CaseIterable, Sendable {
        case feature, purchase, regression, intake, smoke, audit
        public var event: String {
            switch self {
            case .feature: "doc.changed"
            case .purchase: "invoice.received"
            case .regression: "test.failed"
            case .intake: "request.received"
            case .smoke: "deploy.finished"
            case .audit: "payment.booked"
            }
        }
        public var name: String {
            switch self {
            case .feature: "Feature spec"
            case .purchase: "Purchase"
            case .regression: "Regression fix"
            case .intake: "Customer request"
            case .smoke: "Smoke test"
            case .audit: "Payment audit"
            }
        }
    }
    public enum Phase: String, Sendable { case move, work, route, queue, approval, join }
    public enum Decision: String, Sendable { case approve, reject, timeout }
    public struct Segment: Sendable {
        public enum Kind: String, Sendable { case work, wait, move }
        public let kind: Kind, label: String, line: String, startedAt: Double, branch: Bool
        public fileprivate(set) var endedAt: Double?
    }
    public struct Job: Sendable {
        public let id: Int, workflow: Workflow, startedAt: Double, queuedAt: Double, parentID: Int?
        public fileprivate(set) var name: String, state: String
        public fileprivate(set) var finishedAt: Double? = nil, rejected = false
        public fileprivate(set) var amount = 0, attempt = 0, approved = false, failed = false
        public fileprivate(set) var usedTokens = 0.0, usd = 0.0, lines: Set<String> = [], segments: [Segment] = []
        public var done: Bool { finishedAt != nil }
    }
    public struct Token: Sendable {
        public let id: Int, jobID: Int
        public fileprivate(set) var state: String, line: String, station: String, phase: Phase
        public fileprivate(set) var remaining = 0.0, duration = 0.0, enteredAt = 0.0
        public fileprivate(set) var from: String?, to: String?, parentID: Int?
        fileprivate var next: String?, kids = 0, returning = false, segment: Int?, queueOrder = 0
        public var progress: Double { phase == .move && duration > 0 ? min(1, max(0, 1 - remaining / duration)) : 1 }
        public var distance: Double {
            let b = UIAgentTransitMap.stationPosition(line: line, station: to ?? station) ?? 0
            guard phase == .move else { return UIAgentTransitMap.stationPosition(line: line, station: station) ?? b }
            let a = UIAgentTransitMap.stationPosition(line: line, station: from ?? station) ?? b
            return a + (b - a) * progress
        }
    }
    public struct Queued: Sendable {
        public let id: Int, workflow: Workflow, from: String, time: Double, parentID: Int?
        public var event: String { workflow.event }
    }
    public struct Event: Sendable {
        public enum Kind: String, Sendable {
            case queued, spawn, enter, move, guardResult, join, done, trigger, approval, resolved, dropped
        }
        public let id: Int, time: Double, kind: Kind, jobID: Int?, message: String
    }
    public struct Metrics: Sendable {
        public fileprivate(set) var completed = 0, rejected = 0, dropped = 0
        public fileprivate(set) var usedTokens = 0.0, usd = 0.0
    }

    public static let order: [Workflow] = [.feature, .purchase, .regression]
    public static let approvalTimeout = 25.0, tokenSpeed = 150.0, loopSpeed = 70.0, queueLimit = 8
    public private(set) var clock = 0.0
    public private(set) var jobs: [Job] = [], queue: [Queued] = [], events: [Event] = []
    public private(set) var metrics = Metrics()
    public var speed = 1.5 {
        didSet {
            speed = speed.isFinite ? min(3, max(0.25, speed)) : oldValue
            hostTime = nil
        }
    }
    public var maxJobs = 3 { didSet { maxJobs = min(6, max(1, maxJobs)) } }
    public var paused = false { didSet { hostTime = nil } }
    public private(set) var hitl = true
    public let automatic: Bool
    private let seed: UInt64
    private var randomState: UInt64, hostTime: Double?, visible = true
    private var live: [Int: Token] = [:], busy: [String: Int] = [:], stationQueues: [String: [Int]] = [:]
    private var sequence = 0, uid = 0, eventID = 0, eventIndex = 0, arrivalOrder = 0
    private var nextLap: Double, nextIntake = 6.0
    private var visits: [String: Int] = [:]

    /// No startup wall-clock timers are installed. Hosts may reproduce the source's initial
    /// 400 ms / 2 s fire calls. Automatic lap and intake timers use simulated time.
    public init(seed: UInt64 = 1, automatic: Bool = true) {
        self.seed = seed
        self.randomState = seed
        self.automatic = automatic
        nextLap = (UIAgentTransitMap.length("index") ?? (2 * .pi * 92)) * 0.45 / Self.loopSpeed
    }
    public var tokens: [Token] { live.values.sorted { $0.id < $1.id } }
    public var approvals: [Token] {
        tokens.filter { $0.phase == .approval }.sorted {
            $0.enteredAt == $1.enteredAt ? $0.id < $1.id : $0.enteredAt < $1.enteredAt
        }
    }
    public var activeCount: Int { jobs.filter { !$0.done }.count }
    public var isAnimating: Bool { !paused && (automatic || activeCount > 0 || !queue.isEmpty) }
    public var summary: String {
        "Synthetic agent simulation. \(activeCount) running, \(queue.count) queued, \(approvals.count) awaiting approval. \(metrics.completed) completed, \(metrics.rejected) rejected, \(metrics.dropped) dropped."
    }
    public func job(_ id: Int) -> Job? { jobs.first { $0.id == id } }
    public func queued(at station: String) -> [Token] { (stationQueues[station] ?? []).compactMap { live[$0] } }
    public mutating func synchronize(hostTime: Double? = nil) {
        self.hostTime = hostTime?.isFinite == true ? hostTime : nil
    }
    /// Pass visible:false when leaving the viewport. The next visible call establishes a
    /// fresh origin; neither hidden time nor paused time is applied to the simulation.
    public mutating func advance(hostTime now: Double, visible: Bool = true) {
        guard now.isFinite else {
            hostTime = nil
            return
        }
        guard visible, !paused else {
            self.visible = visible
            hostTime = nil
            return
        }
        guard self.visible else {
            self.visible = true
            hostTime = now
            return
        }
        guard let previous = hostTime else {
            hostTime = now
            return
        }
        guard now >= previous else { return }
        hostTime = now
        advanceSimulation((now - previous) * speed)
    }
    /// A manual step is measured in simulated seconds and works while paused.
    /// A single advance/step is capped at 300 simulated seconds to bound host mistakes.
    public mutating func step(seconds: Double = 0.25) {
        hostTime = nil
        advanceSimulation(seconds)
    }
    public mutating func reset() {
        let controls = (speed, maxJobs, paused, hitl)
        self = Self(seed: seed, automatic: automatic)
        speed = controls.0
        maxJobs = controls.1
        paused = controls.2
        hitl = controls.3
    }
    public mutating func fire(_ workflow: Workflow? = nil) {
        let type = workflow ?? Self.order[eventIndex % Self.order.count]
        if workflow == nil { eventIndex += 1 }
        enqueue(type, from: source(type), parent: nil)
    }
    public mutating func setHitl(_ enabled: Bool) {
        hitl = enabled
        if !enabled { for token in approvals { _ = resolve(tokenID: token.id, decision: .timeout) } }
    }
    @discardableResult public mutating func resolve(tokenID: Int, decision: Decision) -> Bool {
        guard var token = live[tokenID], token.phase == .approval else { return false }
        record(
            .resolved, job: token.jobID,
            decision == .reject
                ? "Rejected by a human"
                : decision == .timeout ? "Auto-approved by policy (timeout)" : "Approved by a human")
        if decision == .reject {
            if let i = jobIndex(token.jobID) { jobs[i].rejected = true }
            finish(token)
        } else {
            token.phase = .work
            token.remaining = 0.4
            token.duration = 0.4
            live[token.id] = token
            segment(token.id, .work, decision == .timeout ? "Auto-approved by policy (timeout)" : "Approved by a human")
        }
        return true
    }

    // Tokens retain authored line coordinates independently of the native view size.
    // Queue heads stand 34 units back; the first four slots are spaced 24 units apart.
    public func mapTokens(reducedMotion: Bool = false) -> [UIAgentTransitMap.Token] {
        var counts: [String: Int] = [:]
        var slots: [Int: Int] = [:]
        for token in tokens.filter({ $0.phase == .queue }).sorted(by: { $0.queueOrder < $1.queueOrder }) {
            let key = queueSide(token)
            let n = counts[key, default: 0]
            slots[token.id] = n
            counts[key] = n + 1
        }
        return tokens.map { token in
            var distance = token.distance
            if let from = token.from, let to = token.to, token.phase == .move || token.phase == .queue {
                let a = UIAgentTransitMap.stationPosition(line: token.line, station: from) ?? 0
                let b = UIAgentTransitMap.stationPosition(line: token.line, station: to) ?? a
                let direction = b < a ? -1.0 : 1.0
                func back(_ slot: Int) -> Double {
                    let s = b - direction * (34 + 24 * Double(min(slot, 3)))
                    return direction > 0 ? max(s, min(a + 6, b)) : min(s, max(a - 6, b))
                }
                if token.phase == .queue {
                    distance = back(slots[token.id, default: 0])
                } else {
                    distance = reducedMotion ? b : a + (b - a) * token.progress
                    if (busy[to] != nil && busy[to] != token.id) || !(stationQueues[to] ?? []).isEmpty {
                        let limit = back(counts[queueSide(token), default: 0])
                        distance = direction > 0 ? min(distance, limit) : max(distance, limit)
                    }
                }
            }
            return UIAgentTransitMap.Token(
                id: String(token.id), number: token.jobID, line: token.line, distance: distance,
                small: token.parentID != nil, queued: token.phase == .queue)
        }
    }
    public var stationMarks: [UIAgentTransitMap.StationMark] {
        var keys = Set(visits.keys)
        for token in tokens { keys.insert(token.line + "|" + token.station) }
        return keys.sorted().map { key in
            let pieces = key.split(separator: "|", maxSplits: 1).map(String.init)
            let matching = tokens.filter { $0.line == pieces[0] && $0.station == pieces[1] }
            let waiting = matching.filter { $0.phase == .approval }.sorted {
                $0.enteredAt == $1.enteredAt ? $0.id < $1.id : $0.enteredAt < $1.enteredAt
            }
            let q = queued(at: pieces[1])
            let head = q.first
            let a = UIAgentTransitMap.stationPosition(line: pieces[0], station: head?.from ?? pieces[1]) ?? 0
            let b = UIAgentTransitMap.stationPosition(line: pieces[0], station: pieces[1]) ?? a
            return UIAgentTransitMap.StationMark(
                line: pieces[0], station: pieces[1], visits: visits[key, default: 0],
                running: matching.filter { $0.phase == .work }.count, waiting: !waiting.isEmpty,
                waitingCount: waiting.count,
                approvalFraction: waiting.first.map { min(1, max(0, $0.remaining / Self.approvalTimeout)) },
                queuedCount: head?.line == pieces[0] ? q.count : 0, queueDirection: b < a ? -1 : 1)
        }
    }
    public var heat: [UIAgentTransitMap.Heat] {
        UIAgentTransitMap.segments.compactMap { segment in
            let a = segment.from
            let b = segment.to
            let n = tokens.filter { token in
                guard token.line == segment.line, token.phase == .move || token.phase == .queue,
                    let from = token.from, let to = token.to,
                    let x = UIAgentTransitMap.stationPosition(line: token.line, station: from),
                    let y = UIAgentTransitMap.stationPosition(line: token.line, station: to)
                else { return false }
                return min(a, b) >= min(x, y) - 0.5 && max(a, b) <= max(x, y) + 0.5
            }.count
            return n > 0 ? UIAgentTransitMap.Heat(segmentID: segment.id, level: Double(min(3, n))) : nil
        }
    }

    private func queueSide(_ token: Token) -> String {
        let a = UIAgentTransitMap.stationPosition(line: token.line, station: token.from ?? token.station) ?? 0
        let b = UIAgentTransitMap.stationPosition(line: token.line, station: token.to ?? token.station) ?? a
        return (token.to ?? token.station) + "|" + token.line + (b < a ? "|-" : "|+")
    }
    private mutating func advanceSimulation(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        var left = seconds
        // Exact phase boundaries avoid frame-rate-dependent work meters and decisions.
        // A bounded interval also prevents a mistaken host timestamp from blocking the UI.
        left = min(left, 300)
        var transitions = 0
        while transitions < 100_000 {
            transitions += 1
            settle()
            guard left > 1e-10 else { break }
            var delta = left
            for token in live.values where token.phase != .queue && token.phase != .join {
                delta = min(delta, max(0, token.remaining))
            }
            if automatic { delta = min(delta, max(0, nextLap - clock), max(0, nextIntake - clock)) }
            guard delta > 1e-10 else { break }
            clock += delta
            left -= delta
            for id in live.keys.sorted() {
                guard var token = live[id], token.phase != .queue && token.phase != .join else { continue }
                token.remaining = max(0, token.remaining - delta)
                live[id] = token
                if token.phase == .work, let index = jobIndex(token.jobID) {
                    jobs[index].usedTokens += 900 * delta
                    jobs[index].usd += 0.0011 * delta
                    metrics.usedTokens += 900 * delta
                    metrics.usd += 0.0011 * delta
                }
            }
        }
        trimJobs()
    }
    private mutating func settle() {
        for _ in 0..<128 {
            var changed = false
            if automatic, nextLap <= clock + 1e-9 {
                nextLap += (UIAgentTransitMap.length("index") ?? (2 * .pi * 92)) / Self.loopSpeed
                fire()
                changed = true
            }
            if automatic, nextIntake <= clock + 1e-9 {
                nextIntake = clock + 9 + random() * 6
                enqueue(.intake, from: "research", parent: nil)
                changed = true
            }
            while !queue.isEmpty && activeCount < maxJobs {
                spawn(queue.removeFirst())
                changed = true
            }
            for station in stationQueues.keys.sorted() where busy[station] == nil {
                guard var q = stationQueues[station], !q.isEmpty else { continue }
                let id = q.removeFirst()
                stationQueues[station] = q
                guard let token = live[id], let next = token.next else {
                    changed = true
                    continue
                }
                busy[station] = id
                enter(id, next)
                changed = true
            }
            for id in live.keys.sorted() {
                guard let token = live[id], token.phase != .queue, token.phase != .join, token.remaining <= 1e-9 else {
                    continue
                }
                if token.phase == .move {
                    arrive(token)
                } else if token.phase == .approval {
                    _ = resolve(tokenID: id, decision: .timeout)
                } else {
                    decide(token)
                }
                changed = true
            }
            if !changed { break }
        }
    }
    private mutating func enqueue(_ type: Workflow, from: String, parent: Int?) {
        if queue.count == Self.queueLimit {
            let removed = queue.removeFirst()
            metrics.dropped += 1
            record(.dropped, job: nil, removed.event)
        }
        uid += 1
        queue.append(Queued(id: uid, workflow: type, from: from, time: clock, parentID: parent))
        record(.queued, job: nil, type.event)
    }
    private mutating func spawn(_ queued: Queued) {
        sequence += 1
        let start = Self.state(
            queued.workflow,
            queued.workflow == .intake
                ? "intake" : queued.workflow == .smoke ? "shipped" : queued.workflow == .audit ? "booked" : "index")
        var job = Job(
            id: sequence, workflow: queued.workflow, startedAt: clock, queuedAt: queued.time, parentID: queued.parentID,
            name: queued.workflow.name, state: start.id)
        if queued.workflow == .purchase {
            job.amount = [3400, 12000, 7800, 18500][sequence % 4]
            job.name = "Purchase CHF \(job.amount)"
        }
        job.lines.insert(start.line)
        jobs.insert(job, at: 0)
        uid += 1
        live[uid] = Token(
            id: uid, jobID: job.id, state: start.id, line: start.line, station: start.station, phase: .route)
        record(.spawn, job: job.id, job.name)
        enter(uid, start.id)
    }
    private mutating func enter(_ id: Int, _ stateID: String) {
        guard var token = live[id], let i = jobIndex(token.jobID) else { return }
        let state = Self.state(jobs[i].workflow, stateID)
        token.state = stateID
        token.station = state.station
        token.line = state.line
        token.enteredAt = clock
        token.returning = false
        if token.parentID == nil { jobs[i].state = stateID }
        visits[state.line + "|" + state.station, default: 0] += 1
        if state.approval && hitl {
            token.phase = .approval
            token.duration = Self.approvalTimeout
        } else if state.orchestrator {
            token.phase = .route
            token.duration = 0.45
        } else if state.work > 0 {
            token.phase = .work
            token.duration = state.work
        } else {
            token.phase = .route
            token.duration = 0.3
        }
        token.remaining = token.duration
        live[id] = token
        record(.enter, job: token.jobID, state.label)
        segment(
            id, token.phase == .work ? .work : .wait,
            token.phase == .approval ? "Waiting for human approval" : state.label)
        if token.phase == .approval { record(.approval, job: token.jobID, state.label) }
    }
    private mutating func arrive(_ token: Token) {
        if token.returning, let parentID = token.parentID {
            closeSegment(token.id)
            live.removeValue(forKey: token.id)
            guard var parent = live[parentID] else { return }
            parent.kids -= 1
            live[parentID] = parent
            if parent.kids == 0 {
                record(.join, job: parent.jobID, "Review branches joined")
                go(parentID, "deploy")
            }
            return
        }
        guard let i = jobIndex(token.jobID), let next = token.next else { return }
        let state = Self.state(jobs[i].workflow, next)
        if state.work > 0 {
            if busy[state.station] != nil || !(stationQueues[state.station] ?? []).isEmpty {
                var queued = token
                queued.phase = .queue
                queued.station = state.station
                arrivalOrder += 1
                queued.queueOrder = arrivalOrder
                live[token.id] = queued
                stationQueues[state.station, default: []].append(token.id)
                segment(token.id, .wait, "Waiting for \(state.station)")
                return
            }
            busy[state.station] = token.id
        }
        enter(token.id, next)
    }
    private mutating func decide(_ token: Token) {
        guard let i = jobIndex(token.jobID) else { return }
        let workflow = jobs[i].workflow
        let state = Self.state(workflow, token.state)
        if workflow == .feature && token.state == "product" && token.parentID == nil {
            var parent = token
            parent.phase = .join
            parent.kids = 2
            live[token.id] = parent
            segment(token.id, .wait, "Waiting for branches to join")
            for branch in ["grade", "risk"] {
                uid += 1
                live[uid] = Token(
                    id: uid, jobID: token.jobID, state: token.state, line: state.line, station: state.station,
                    phase: .route, parentID: token.id)
                go(uid, branch)
            }
            return
        }
        var next = state.next
        if workflow == .purchase && token.state == "finance" {
            next = jobs[i].amount > 10000 && !jobs[i].approved ? "risk" : "ledger"
            record(.guardResult, job: token.jobID, "amount > 10k: \(next)")
        } else if workflow == .purchase && token.state == "risk" {
            jobs[i].approved = true
            next = "financeBack"
        } else if workflow == .regression && token.state == "grade" {
            let passed = jobs[i].attempt >= 1 || random() < 0.55
            jobs[i].attempt += 1
            next = passed ? "ship" : "retry"
            record(.guardResult, job: token.jobID, "tests pass?: \(passed ? "pass" : "fail")")
        } else if workflow == .smoke && token.state == "grade" {
            jobs[i].failed = random() < 0.25
            next = jobs[i].failed ? "done" : "report"
            record(.guardResult, job: token.jobID, "smoke passes?: \(jobs[i].failed ? "fail" : "pass")")
        }
        free(token)
        if next == "back", let parentID = token.parentID, let parent = live[parentID] {
            travel(token.id, line: token.line, from: state.station, to: parent.station, next: "deploy", returning: true)
        } else if next == "done" {
            finish(token)
        } else {
            go(token.id, next)
        }
    }
    private mutating func go(_ id: Int, _ next: String) {
        guard let token = live[id], let i = jobIndex(token.jobID) else { return }
        let state = Self.state(jobs[i].workflow, next)
        free(token)
        jobs[i].lines.insert(state.line)
        travel(id, line: state.line, from: token.station, to: state.station, next: next)
    }
    private mutating func travel(
        _ id: Int, line: String, from: String, to: String, next: String, returning: Bool = false
    ) {
        guard var token = live[id] else { return }
        let a = UIAgentTransitMap.stationPosition(line: line, station: from)
        let b = UIAgentTransitMap.stationPosition(line: line, station: to)
        token.duration = a != nil && b != nil ? abs(b! - a!) / Self.tokenSpeed : 0
        token.remaining = token.duration
        token.phase = .move
        token.line = line
        token.from = from
        token.to = to
        token.next = next
        token.returning = returning
        live[id] = token
        segment(id, .move, "\(line.capitalized) line")
        record(.move, job: token.jobID, "\(from) → \(to)")
    }
    private mutating func finish(_ token: Token) {
        guard let i = jobIndex(token.jobID), !jobs[i].done else { return }
        for other in tokens where other.jobID == token.jobID {
            free(other)
            closeSegment(other.id)
            live.removeValue(forKey: other.id)
            for station in stationQueues.keys { stationQueues[station]?.removeAll { $0 == other.id } }
        }
        jobs[i].finishedAt = clock
        jobs[i].state = "done"
        if jobs[i].rejected { metrics.rejected += 1 } else { metrics.completed += 1 }
        record(.done, job: token.jobID, jobs[i].rejected ? "Rejected" : "Completed")
        guard !jobs[i].rejected else { return }
        let emitted: Workflow?
        switch jobs[i].workflow {
        case .feature, .regression, .intake: emitted = .smoke
        case .purchase: emitted = .audit
        case .smoke: emitted = jobs[i].failed ? .regression : nil
        case .audit: emitted = nil
        }
        if let emitted {
            record(.trigger, job: token.jobID, emitted.event)
            enqueue(emitted, from: token.line, parent: token.jobID)
        }
    }
    private mutating func free(_ token: Token) {
        if busy[token.station] == token.id { busy.removeValue(forKey: token.station) }
    }
    private func source(_ workflow: Workflow) -> String {
        Self.order.contains(workflow) ? "index" : workflow == .audit ? "payments" : "research"
    }
    private func jobIndex(_ id: Int) -> Int? { jobs.firstIndex { $0.id == id } }
    private mutating func closeSegment(_ id: Int) {
        guard var token = live[id], let index = token.segment, let j = jobIndex(token.jobID),
            index < jobs[j].segments.count
        else { return }
        jobs[j].segments[index].endedAt = clock
        token.segment = nil
        live[id] = token
    }
    private mutating func segment(_ id: Int, _ kind: Segment.Kind, _ label: String) {
        guard let token = live[id], let j = jobIndex(token.jobID) else { return }
        closeSegment(id)
        if jobs[j].segments.count >= 128 {
            jobs[j].segments.removeFirst()
            for otherID in live.keys where live[otherID]?.jobID == token.jobID {
                if let index = live[otherID]?.segment { live[otherID]?.segment = index > 0 ? index - 1 : nil }
            }
        }
        jobs[j].segments.append(
            Segment(kind: kind, label: label, line: token.line, startedAt: clock, branch: token.parentID != nil))
        live[id]?.segment = jobs[j].segments.count - 1
    }
    private mutating func record(_ kind: Event.Kind, job: Int?, _ message: String) {
        eventID += 1
        events.append(Event(id: eventID, time: clock, kind: kind, jobID: job, message: message))
        if events.count > 192 { events.removeFirst(events.count - 192) }
    }
    private mutating func trimJobs() {
        var kept = 0
        jobs = jobs.filter { job in
            if !job.done { return true }
            kept += 1
            return kept <= 6
        }
    }
    private mutating func random() -> Double {
        randomState = randomState &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(randomState >> 11) / 9_007_199_254_740_992
    }

    private struct State {
        let id: String, line: String, station: String, label: String, next: String
        var work = 0.0, orchestrator = false, approval = false
    }
    private static func state(_ workflow: Workflow, _ id: String) -> State {
        func s(
            _ line: String, _ station: String, _ label: String, _ next: String = "done", work: Double = 0,
            orch: Bool = false, approval: Bool = false
        ) -> State {
            State(
                id: id, line: line, station: station, label: label, next: next, work: work, orchestrator: orch,
                approval: approval)
        }
        switch (workflow, id) {
        case (.feature, "index"): return s("memory", "Index", "Change detected", "recall")
        case (.purchase, "index"): return s("memory", "Index", "Invoice detected", "recall")
        case (.regression, "index"): return s("memory", "Index", "Failing test detected", "recall")
        case (.feature, "recall"): return s("memory", "Recall", "Recall: load context", "route", work: 1)
        case (.purchase, "recall"): return s("memory", "Recall", "Recall: vendor history", "route", work: 0.8)
        case (.regression, "recall"): return s("memory", "Recall", "Recall: last green build", "route", work: 0.8)
        case (.purchase, "route"): return s("memory", "Research", "Research routes to Payments", "pay", orch: true)
        case (.feature, "route"), (.regression, "route"):
            return s("memory", "Research", "Research routes to Analyst", "analyst", orch: true)
        case (.feature, "analyst"): return s("research", "Analyst", "Analyst: write spec", "product", work: 2.2)
        case (.regression, "analyst"): return s("research", "Analyst", "Analyst: write fix", "product", work: 1.6)
        case (.feature, "product"): return s("research", "Product", "Product forks review", "deploy", orch: true)
        case (.regression, "product"): return s("research", "Product", "Product sends to evals", "grade", orch: true)
        case (.feature, "grade"): return s("evals", "Grader", "Grader: run evals", "back", work: 1.8)
        case (.feature, "risk"): return s("approvals", "Risk", "Risk: check exposure", "back", work: 1.4)
        case (.feature, "deploy"): return s("research", "Deploy", "Deploy: ship", work: 1)
        case (.purchase, "pay"): return s("payments", "Pay agent", "Pay agent: draft PO", "finance", work: 2)
        case (.purchase, "finance"): return s("payments", "Finance", "Finance checks amount", "ledger", orch: true)
        case (.purchase, "risk"):
            return s("approvals", "Risk", "Risk: approve spend", "financeBack", work: 1.8, approval: true)
        case (.purchase, "financeBack"): return s("approvals", "Finance", "Back to Finance", "ledger", orch: true)
        case (.purchase, "ledger"): return s("payments", "Ledger", "Ledger: book entry", work: 1)
        case (.regression, "grade"): return s("evals", "Grader", "Grader: rerun suite", "ship", work: 1.8)
        case (.regression, "retry"): return s("evals", "Product", "Tests failed: retry", "analyst", orch: true)
        case (.regression, "ship"): return s("evals", "Product", "Tests green", "deploy", orch: true)
        case (.regression, "deploy"): return s("research", "Deploy", "Deploy: ship fix", work: 0.8)
        case (.intake, "intake"): return s("research", "Intake", "Request received", "route")
        case (.intake, "route"): return s("research", "Research", "Research triages", "analyst", orch: true)
        case (.intake, "analyst"): return s("research", "Analyst", "Analyst: scope request", "product", work: 1.6)
        case (.intake, "product"): return s("research", "Product", "Product asks for sign-off", "human", orch: true)
        case (.intake, "human"):
            return s("approvals", "Human", "Human: approve scope", "signed", work: 1.4, approval: true)
        case (.intake, "signed"): return s("approvals", "Product", "Approved", "deploy", orch: true)
        case (.intake, "deploy"): return s("research", "Deploy", "Deploy: ship", work: 0.9)
        case (.smoke, "shipped"): return s("research", "Deploy", "Deploy finished", "product")
        case (.smoke, "product"): return s("research", "Product", "Product schedules checks", "grade", orch: true)
        case (.smoke, "grade"): return s("evals", "Grader", "Grader: smoke suite", "report", work: 1.2)
        case (.smoke, "report"): return s("evals", "Evals", "Evals: publish report", work: 0.8)
        case (.audit, "booked"): return s("payments", "Ledger", "Payment booked", "finance")
        case (.audit, "finance"): return s("payments", "Finance", "Finance routes to Audit", "audit", orch: true)
        case (.audit, "audit"): return s("approvals", "Audit", "Audit: reconcile entry", work: 1.6)
        default: preconditionFailure("Invalid typed transit fixture state: \(workflow.rawValue).\(id)")
        }
    }
}
