import Foundation

/// OneShot v0.13 statechart.tsx workflow contract. These types are independent
/// of the older, single-machine UIWorkflowEngine API. All mutable reference
/// objects are owned by one host executor; no timers or background work start.
public enum UIWorkflowMachinesValue: Sendable, Equatable {
    case number(Double)
    case bool(Bool)
    public var number: Double {
        if case .number(let n) = self { return n }
        return 0
    }
    public var bool: Bool {
        if case .bool(let b) = self { return b }
        return false
    }
}
public enum UIWorkflowMachinesNext: Sendable {
    case state(String)
    case decide(@Sendable (UIWorkflowMachinesJob) throws -> String)
}
public struct UIWorkflowMachinesStateDefinition: Sendable {
    public var line, station, label: String
    public var work: Double?, orch: Bool, hitl: Bool, trigger: Bool
    public var next: UIWorkflowMachinesNext?, fork: [String]?, join: String?, joinLabel: String?, guardLabel: String?
    public var outcomes: [Outcome]?
    public struct Outcome: Sendable {
        public let state, label: String
        public init(_ state: String, _ label: String) {
            self.state = state
            self.label = label
        }
    }
    public init(
        line: String, station: String, label: String, work: Double? = nil, orch: Bool = false,
        hitl: Bool = false, trigger: Bool = false, next: UIWorkflowMachinesNext? = nil,
        fork: [String]? = nil, join: String? = nil, joinLabel: String? = nil,
        guardLabel: String? = nil, outcomes: [Outcome]? = nil
    ) {
        self.line = line
        self.station = station
        self.label = label
        self.work = work
        self.orch = orch
        self.hitl = hitl
        self.trigger = trigger
        self.next = next
        self.fork = fork
        self.join = join
        self.joinLabel = joinLabel
        self.guardLabel = guardLabel
        self.outcomes = outcomes
    }
}
public struct UIWorkflowMachinesDefinition: Sendable {
    /// Ordered entries preserve JavaScript Object.entries traversal and BFS rows.
    public struct State: Sendable {
        public let id: String, definition: UIWorkflowMachinesStateDefinition
        public init(_ id: String, _ definition: UIWorkflowMachinesStateDefinition) {
            self.id = id
            self.definition = definition
        }
    }
    public var name, event, start: String
    public var short: String?, states: [State]
    public var emits: (@Sendable (UIWorkflowMachinesJob) throws -> String?)?
    public var initialData: (@Sendable (Int) throws -> [String: UIWorkflowMachinesValue])?
    public var title: (@Sendable (UIWorkflowMachinesJob) throws -> String)?
    public init(
        name: String, short: String? = nil, event: String, start: String, states: [State],
        emits: (@Sendable (UIWorkflowMachinesJob) throws -> String?)? = nil,
        initialData: (@Sendable (Int) throws -> [String: UIWorkflowMachinesValue])? = nil,
        title: (@Sendable (UIWorkflowMachinesJob) throws -> String)? = nil
    ) {
        self.name = name
        self.short = short
        self.event = event
        self.start = start
        self.states = states
        self.emits = emits
        self.initialData = initialData
        self.title = title
    }
    public func state(_ id: String) -> UIWorkflowMachinesStateDefinition? { states.first { $0.id == id }?.definition }
}
public enum UIWorkflowMachinesError: Error, Sendable, Equatable {
    case duplicate(String)
    case missing(String)
    case invalid(String)
}
/// Immutable graph identity is the native equivalent of the React machines object
/// identity. Replace this object after changing definitions or callback captures.
public final class UIWorkflowMachinesGraph: Sendable {
    public struct Machine: Sendable {
        public let id: String, definition: UIWorkflowMachinesDefinition
        public init(_ id: String, _ definition: UIWorkflowMachinesDefinition) {
            self.id = id
            self.definition = definition
        }
    }
    public let machines: [Machine]
    public init(_ machines: [Machine] = []) throws {
        var ids = Set<String>()
        for entry in machines {
            guard ids.insert(entry.id).inserted else { throw UIWorkflowMachinesError.duplicate(entry.id) }
            let m = entry.definition
            var states = Set<String>()
            for s in m.states {
                guard states.insert(s.id).inserted else {
                    throw UIWorkflowMachinesError.duplicate(entry.id + "." + s.id)
                }
            }
            guard states.contains(m.start) else { throw UIWorkflowMachinesError.missing(entry.id + "." + m.start) }
            for s in m.states {
                let d = s.definition
                let location = entry.id + "." + s.id
                if let w = d.work, !w.isFinite || w < 0 { throw UIWorkflowMachinesError.invalid(location + ".work") }
                if case .state(let nx) = d.next, nx != "done", nx != "back", !states.contains(nx) {
                    throw UIWorkflowMachinesError.missing(location + ".next." + nx)
                }
                for o in d.outcomes ?? [] where o.state != "done" && !states.contains(o.state) {
                    throw UIWorkflowMachinesError.missing(location + ".outcome." + o.state)
                }
                if let fork = d.fork {
                    guard let join = d.join, states.contains(join), !fork.isEmpty else {
                        throw UIWorkflowMachinesError.invalid(location + ".join")
                    }
                    for b in fork where !states.contains(b) {
                        throw UIWorkflowMachinesError.missing(location + ".fork." + b)
                    }
                }
            }
        }
        self.machines = machines
    }
    public var ids: [String] { machines.map(\.id) }
    public func machine(_ id: String) -> UIWorkflowMachinesDefinition? { machines.first { $0.id == id }?.definition }
}
public struct UIWorkflowMachinesOptions: Sendable {
    public var maxJobs: Int, lap: (first: Double, every: Double), intake: String?, hitlWait: Double, queueMax: Int
    private var storedSpeed: Double
    var speedIsExplicit: Bool
    public var speed: Double {
        get { storedSpeed }
        set {
            storedSpeed = newValue
            speedIsExplicit = true
        }
    }
    public var travelTime: @Sendable (String, String, String) throws -> Double
    public var meter: (tokens: Double, usd: Double)
    public var source: (@Sendable (String) throws -> String)?
    public var random: @Sendable () -> Double
    public init(
        maxJobs: Int = 3, speed: Double? = nil, lap: (first: Double, every: Double) = (1.2, 7), intake: String? = nil,
        hitlWait: Double = 4,
        travelTime: @escaping @Sendable (String, String, String) throws -> Double = { _, _, _ in 1 },
        meter: (tokens: Double, usd: Double) = (0, 0), source: (@Sendable (String) throws -> String)? = nil,
        queueMax: Int = 8, random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }
    ) {
        self.maxJobs = maxJobs
        storedSpeed = speed ?? 1
        speedIsExplicit = speed != nil
        self.lap = lap
        self.intake = intake
        self.hitlWait = hitlWait
        self.travelTime = travelTime
        self.meter = meter
        self.source = source
        self.queueMax = queueMax
        self.random = random
    }
}
public final class UIWorkflowMachinesSegment: @unchecked Sendable {
    public enum Kind: String, Sendable { case work, wait, move }
    public let kind: Kind, label: String, line: String, t0: Double, sub: Bool
    public fileprivate(set) var t1: Double?
    fileprivate init(_ kind: Kind, _ label: String, _ line: String, _ t0: Double, sub: Bool) {
        self.kind = kind
        self.label = label
        self.line = line
        self.t0 = t0
        self.sub = sub
    }
}
public final class UIWorkflowMachinesJob: @unchecked Sendable {
    public let id: Int, type: String, t0: Double, parent: Int?, queuedAt: Double?
    public var name: String, data: [String: UIWorkflowMachinesValue]
    public fileprivate(set) var done = false, rejected = false, state: String, t1: Double?
    public fileprivate(set) var tokens: [UIWorkflowMachinesToken] = [], lines: Set<String> = [],
        segments: [UIWorkflowMachinesSegment] = []
    public fileprivate(set) var usage: (tokens: Double, usd: Double) = (0, 0)
    fileprivate init(
        id: Int, type: String, name: String, data: [String: UIWorkflowMachinesValue], state: String, clock: Double,
        queued: UIWorkflowMachinesQueued?
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.data = data
        self.state = state
        t0 = clock
        parent = queued?.parent
        queuedAt = queued?.time
    }
}
public final class UIWorkflowMachinesToken: @unchecked Sendable {
    public enum Phase: String, Sendable { case move, work, route, queue, hitl, join }
    public struct Move: Sendable { public let from, to: String, duration: Double }
    public let uid: Int
    /// Keep the owning job or engine alive while retaining an individual token.
    /// The job owns its branch tokens; this backlink deliberately breaks cycles.
    public unowned let job: UIWorkflowMachinesJob
    public weak var parent: UIWorkflowMachinesToken?
    public fileprivate(set) var state, line: String, phase: Phase = .route, remaining = 0.0, move: Move?, last: Move?,
        next: String?, kids = 0
    fileprivate var segment: UIWorkflowMachinesSegment?, arrival: String?, returning = false
    fileprivate init(
        _ uid: Int, job: UIWorkflowMachinesJob, state: String, line: String, parent: UIWorkflowMachinesToken?
    ) {
        self.uid = uid
        self.job = job
        self.state = state
        self.line = line
        self.parent = parent
    }
    public var progress: Double {
        guard let move, move.duration > 0 else { return 1 }
        return min(1, max(0, 1 - remaining / move.duration))
    }
}
public struct UIWorkflowMachinesQueued: Sendable {
    public let id: Int, event, from: String, time: Double, parent: Int?
}
public struct UIWorkflowMachinesEvent: Sendable {
    public enum Kind: String, Sendable {
        case spawn, enter, move, guardDecision, join, done, trigger, hitl, hitlDone, error, queued, unmatched
    }
    public enum Cause: String, Sendable { case fire, lap, intake, emit }
    public let kind: Kind, job: UIWorkflowMachinesJob?, token: UIWorkflowMachinesToken?, state: String?, to: String?,
        guardLabel: String?, result: String?, event: String?, from: String?, cause: Cause?, message: String?,
        time: Double
}

public final class UIWorkflowMachinesEngine: @unchecked Sendable {
    public let graph: UIWorkflowMachinesGraph, order: [String]
    public private(set) var jobs: [UIWorkflowMachinesJob] = [], queue: [UIWorkflowMachinesQueued] = [],
        busy: [String: UIWorkflowMachinesToken] = [:]
    public private(set) var waiting: [UIWorkflowMachinesToken] = [], queues: [String: [UIWorkflowMachinesToken]] = [:]
    public var paused = false, hitl = true
    public var maxJobs: Int, speed: Double, hitlWait: Double, queueMax: Int
    public private(set) var clock = 0.0, dropped = 0, unmatched = 0, reportedErrors: [String] = []
    public private(set) var eventSequence = 0
    /// Changes only when external code receives a mutable job/token handle.
    /// Native value owners use it to isolate handles retained by callbacks.
    public private(set) var callbackSequence = 0
    public private(set) var recentEvents: [(sequence: Int, event: UIWorkflowMachinesEvent)] = []
    private let options: UIWorkflowMachinesOptions
    private var seq = 0, uid = 0, eventIndex = 0, lapRemaining: Double, intakeRemaining = 6.0, subscriberID = 0
    private var subscribers: [(Int, @Sendable (UIWorkflowMachinesEvent) throws -> Void)] = []
    public init(graph: UIWorkflowMachinesGraph, order: [String], options: UIWorkflowMachinesOptions = .init()) throws {
        for id in order where graph.machine(id) == nil { throw UIWorkflowMachinesError.missing(id) }
        guard options.maxJobs >= 0, options.queueMax > 0, options.speed.isFinite, options.speed >= 0,
            options.hitlWait.isFinite, options.hitlWait >= 0, options.lap.first.isFinite, options.lap.every.isFinite,
            options.meter.tokens.isFinite, options.meter.usd.isFinite
        else { throw UIWorkflowMachinesError.invalid("options") }
        self.graph = graph
        self.order = order
        self.options = options
        maxJobs = options.maxJobs
        speed = options.speed
        hitlWait = options.hitlWait
        queueMax = options.queueMax
        lapRemaining = options.lap.first
    }
    public var activeCount: Int { jobs.filter { !$0.done }.count }
    public var hasScheduledWork: Bool {
        !paused && speed > 0
            && (options.lap.every > 0 && !order.isEmpty || options.intake != nil || activeCount > 0 || !queue.isEmpty)
    }
    @discardableResult public func subscribe(_ f: @escaping @Sendable (UIWorkflowMachinesEvent) throws -> Void) -> Int {
        subscriberID += 1
        subscribers.append((subscriberID, f))
        return subscriberID
    }
    public func unsubscribe(_ id: Int) { subscribers.removeAll { $0.0 == id } }
    private func report(_ error: Error) {
        reportedErrors.append(String(describing: error))
        if reportedErrors.count > 32 { reportedErrors.removeFirst() }
    }
    private func emit(
        _ kind: UIWorkflowMachinesEvent.Kind, _ tk: UIWorkflowMachinesToken? = nil, state: String? = nil,
        to: String? = nil,
        guardLabel: String? = nil, result: String? = nil, event: String? = nil, from: String? = nil,
        cause: UIWorkflowMachinesEvent.Cause? = nil, message: String? = nil
    ) {
        let e = UIWorkflowMachinesEvent(
            kind: kind, job: tk?.job, token: tk, state: state ?? tk?.state, to: to, guardLabel: guardLabel,
            result: result, event: event, from: from, cause: cause, message: message, time: clock)
        eventSequence += 1
        recentEvents.append((eventSequence, e))
        if recentEvents.count > 128 { recentEvents.removeFirst() }
        for (_, f) in subscribers {
            if tk != nil { callbackSequence += 1 }
            do { try f(e) } catch { report(error) }
        }
    }
    public func type(of event: String) -> String? { graph.machines.first { $0.definition.event == event }?.id }
    private func unmatch(_ event: String) {
        unmatched += 1
        emit(.unmatched, event: event)
    }
    private func source(_ type: String) throws -> String {
        if let source = options.source { return try source(type) }
        let m = graph.machine(type)!
        return m.state(m.start)!.line
    }
    public func enqueue(event: String, from: String, cause: UIWorkflowMachinesEvent.Cause = .fire, parent: Int? = nil) {
        if queue.count >= max(1, queueMax) {
            queue.removeFirst()
            dropped += 1
        }
        uid += 1
        queue.append(.init(id: uid, event: event, from: from, time: clock, parent: parent))
        emit(.queued, event: event, from: from, cause: cause)
    }
    public func fire(_ type: String? = nil, cause: UIWorkflowMachinesEvent.Cause = .fire) {
        guard type != nil || !order.isEmpty else { return }
        let t: String
        if let type {
            t = type
        } else {
            t = order[eventIndex % order.count]
            eventIndex += 1
        }
        guard let m = graph.machine(t) else {
            unmatch(t)
            return
        }
        do { enqueue(event: m.event, from: try source(t), cause: cause) } catch { report(error) }
    }
    public func occupancy() -> [String: Int] {
        var counts: [String: Int] = [:]
        for j in jobs where !j.done {
            for t in j.tokens {
                if let m = t.move ?? (t.phase == .queue ? t.last : nil) {
                    counts[t.line + "|" + m.from + "|" + m.to, default: 0] += 1
                }
            }
        }
        return counts
    }
    private func definition(_ t: UIWorkflowMachinesToken, _ state: String? = nil) -> UIWorkflowMachinesStateDefinition {
        graph.machine(t.job.type)!.state(state ?? t.state)!
    }
    private func token(_ job: UIWorkflowMachinesJob, _ state: String, parent: UIWorkflowMachinesToken? = nil)
        -> UIWorkflowMachinesToken
    {
        uid += 1
        return .init(uid, job: job, state: state, line: graph.machine(job.type)!.state(state)!.line, parent: parent)
    }
    private func segment(_ t: UIWorkflowMachinesToken, _ kind: UIWorkflowMachinesSegment.Kind, _ label: String) {
        if let s = t.segment, s.kind == kind, s.label == label, s.line == t.line { return }
        close(t)
        let s = UIWorkflowMachinesSegment(kind, label, t.line, clock, sub: t.parent != nil)
        t.segment = s
        t.job.segments.append(s)
    }
    private func close(_ t: UIWorkflowMachinesToken) {
        t.segment?.t1 = clock
        t.segment = nil
    }
    private func spawn(_ type: String, _ q: UIWorkflowMachinesQueued) throws {
        let m = graph.machine(type)!
        seq += 1
        var data: [String: UIWorkflowMachinesValue] = ["attempt": .number(0)]
        if let initial = m.initialData { data.merge(try initial(seq)) { _, b in b } }
        let j = UIWorkflowMachinesJob(
            id: seq, type: type, name: m.name, data: data, state: m.start, clock: clock, queued: q)
        if let title = m.title {
            callbackSequence += 1
            j.name = try title(j)
        }
        j.lines.insert(m.state(m.start)!.line)
        let t = token(j, m.start)
        j.tokens.append(t)
        jobs.insert(j, at: 0)
        emit(.spawn, t)
        enter(t, m.start)
    }
    private func enter(_ t: UIWorkflowMachinesToken, _ state: String) {
        let s = definition(t, state)
        t.state = state
        t.move = nil
        if t.parent == nil { t.job.state = state }
        emit(.enter, t)
        if s.hitl && hitl {
            t.phase = .hitl
            t.remaining = hitlWait
            segment(t, .wait, "Waiting for human approval")
            waiting.append(t)
            emit(.hitl, t)
            return
        }
        if s.orch {
            t.phase = .route
            t.remaining = 0.45
            segment(t, .wait, s.label)
            return
        }
        if let work = s.work, work > 0 {
            t.phase = .work
            t.remaining = work
            segment(t, .work, s.label)
            return
        }
        t.phase = .route
        t.remaining = 0.3
        segment(t, .wait, s.label)
    }
    private func free(_ t: UIWorkflowMachinesToken) {
        let s = definition(t)
        if s.work != nil, busy[s.station] === t { busy.removeValue(forKey: s.station) }
    }
    private func travel(
        _ t: UIWorkflowMachinesToken, line: String, from: String, to: String, state: String, returning: Bool = false
    ) throws {
        let duration = try options.travelTime(line, from, to)
        guard duration.isFinite else { throw UIWorkflowMachinesError.invalid("travelTime") }
        t.phase = .move
        t.line = line
        t.remaining = max(0, duration)
        t.move = .init(from: from, to: to, duration: max(0, duration))
        t.last = t.move
        t.arrival = state
        t.returning = returning
        segment(t, .move, line.prefix(1).uppercased() + line.dropFirst() + " line")
        emit(.move, t, to: state)
    }
    private func go(_ t: UIWorkflowMachinesToken, _ state: String) throws {
        let s = definition(t, state)
        let cur = definition(t)
        t.next = state
        free(t)
        t.job.lines.insert(s.line)
        try travel(t, line: s.line, from: cur.station, to: s.station, state: state)
    }
    private func arrive(_ t: UIWorkflowMachinesToken, _ state: String) {
        let s = definition(t, state)
        if let work = s.work, work > 0 {
            if !(queues[s.station] ?? []).isEmpty || (busy[s.station] != nil && busy[s.station] !== t) {
                t.phase = .queue
                queues[s.station, default: []].append(t)
                segment(t, .wait, "Waiting for " + s.station)
                return
            }
            busy[s.station] = t
        }
        enter(t, state)
    }
    private func decide(_ t: UIWorkflowMachinesToken) throws {
        let j = t.job
        let s = definition(t)
        if let branches = s.fork, t.parent == nil {
            t.phase = .join
            t.kids = branches.count
            segment(t, .wait, s.joinLabel ?? "Waiting for branches to join")
            for b in branches {
                let kid = token(j, t.state, parent: t)
                kid.line = definition(t, b).line
                j.tokens.append(kid)
                try go(kid, b)
            }
            return
        }
        let nx: String
        switch s.next {
        case .state(let v): nx = v
        case .decide(let f):
            callbackSequence += 1
            nx = try f(j)
        case nil: nx = "done"
        }
        if nx == "back" {
            guard let p = t.parent, let join = definition(p).join else {
                fault(t, "\"back\" from a state that is not a fork branch")
                return
            }
            free(t)
            try travel(t, line: t.line, from: s.station, to: definition(p).station, state: join, returning: true)
            return
        }
        guard nx == "done" || graph.machine(j.type)!.state(nx) != nil else {
            fault(t, "next state \"\(nx)\" is not in machine \"\(j.type)\"")
            return
        }
        if let label = s.guardLabel { emit(.guardDecision, t, guardLabel: label, result: nx) }
        if nx == "done" { try finish(t) } else { try go(t, nx) }
    }
    private func finish(_ t: UIWorkflowMachinesToken) throws {
        let j = t.job
        free(t)
        close(t)
        emit(.move, t, to: "done")
        j.done = true
        j.t1 = clock
        j.state = "done"
        emit(.done, t, state: "done")
        if !j.rejected, let callback = graph.machine(j.type)!.emits {
            callbackSequence += 1
            if let event = try callback(j) {
                emit(.trigger, t, state: "done", event: event)
                enqueue(event: event, from: t.line, cause: .emit, parent: j.id)
            }
        }
    }
    private func fault(_ t: UIWorkflowMachinesToken, _ message: String) {
        t.job.rejected = true
        emit(.error, t, message: message)
        for other in t.job.tokens {
            free(other)
            close(other)
            other.move = nil
            other.phase = .join
            waiting.removeAll { $0 === other }
            for station in Array(queues.keys) { queues[station]?.removeAll { $0 === other } }
        }
        t.job.tokens = [t]
        try? finish(t)
    }
    public enum Resolution: Sendable, Equatable { case approve, reject, timeout }
    public func resolve(_ t: UIWorkflowMachinesToken, how: Resolution) {
        guard let i = waiting.firstIndex(where: { $0 === t }) else { return }
        waiting.remove(at: i)
        if how == .reject {
            t.job.rejected = true
            segment(t, .wait, "Rejected by a human")
            emit(.hitlDone, t, result: "rejected")
            faultlessReject(t)
            return
        }
        segment(t, .work, how == .timeout ? "Auto-approved by policy (timeout)" : "Approved by a human")
        emit(.hitlDone, t, result: how == .timeout ? "auto-approved" : "approved")
        t.phase = .work
        t.remaining = 0.4
    }
    private func faultlessReject(_ t: UIWorkflowMachinesToken) {
        // Release siblings too; a rejected fork must not occupy another agent.
        for other in t.job.tokens where other !== t {
            free(other)
            close(other)
            waiting.removeAll { $0 === other }
            for station in Array(queues.keys) { queues[station]?.removeAll { $0 === other } }
        }
        try? finish(t)
    }
    public func setHitl(_ value: Bool) {
        hitl = value
        if !value { for t in waiting { resolve(t, how: .timeout) } }
    }
    /// Source semantics: one phase transition per token per host tick. No frame
    /// count drives the clock and hidden time is excluded by the view owner.
    public func tick(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0, !paused, speed.isFinite, speed >= 0 else { return }
        let dt = seconds * speed
        guard dt.isFinite, (clock + dt).isFinite else { return }
        clock += dt
        if options.lap.every > 0 {
            lapRemaining -= dt
            if lapRemaining <= 0 {
                lapRemaining += options.lap.every
                fire(cause: .lap)
            }
        }
        if let event = options.intake {
            intakeRemaining -= dt
            if intakeRemaining <= 0 {
                let random = options.random()
                intakeRemaining = 9 + (random.isFinite ? min(1, max(0, random)) : 0) * 6
                if let type = type(of: event) {
                    do { enqueue(event: event, from: try source(type), cause: .intake) } catch { report(error) }
                } else {
                    unmatch(event)
                }
            }
        }
        while !queue.isEmpty, activeCount < maxJobs {
            let q = queue.removeFirst()
            if let t = type(of: q.event) { do { try spawn(t, q) } catch { report(error) } } else { unmatch(q.event) }
        }
        for j in jobs where !j.done {
            for t in j.tokens where !j.done {
                do { try step(t, dt) } catch {
                    report(error)
                    if !j.done { fault(t, String(describing: error)) }
                }
            }
        }
        while jobs.count > 6, jobs.last?.done == true { jobs.removeLast() }
    }
    private func step(_ t: UIWorkflowMachinesToken, _ dt: Double) throws {
        switch t.phase {
        case .move:
            t.remaining -= dt
            if t.remaining <= 0, let arrival = t.arrival {
                t.move = nil
                t.arrival = nil
                if t.returning, let p = t.parent {
                    close(t)
                    t.job.tokens.removeAll { $0 === t }
                    p.kids -= 1
                    if p.kids == 0 {
                        emit(.join, p)
                        try go(p, arrival)
                    }
                } else {
                    arrive(t, arrival)
                }
            }
        case .work, .route:
            t.remaining -= dt
            if t.phase == .work {
                t.job.usage.tokens += options.meter.tokens * dt
                t.job.usage.usd += options.meter.usd * dt
            }
            if t.remaining <= 0 { try decide(t) }
        case .queue:
            guard let nx = t.next else { return }
            let station = definition(t, nx).station
            if busy[station] == nil, queues[station]?.first === t {
                queues[station]?.removeFirst()
                busy[station] = t
                enter(t, nx)
            }
        case .hitl:
            t.remaining -= dt
            if t.remaining <= 0 { resolve(t, how: .timeout) }
        case .join: break
        }
    }
    /// Deep copy for value-semantic native view owners. Subscriber closures are
    /// copied, while all jobs, tokens, open segments and capacity queues detach.
    public func copy() -> UIWorkflowMachinesEngine {
        let e = try! UIWorkflowMachinesEngine(graph: graph, order: order, options: options)
        e.paused = paused
        e.hitl = hitl
        e.maxJobs = maxJobs
        e.speed = speed
        e.hitlWait = hitlWait
        e.queueMax = queueMax
        e.clock = clock
        e.dropped = dropped
        e.unmatched = unmatched
        e.reportedErrors = reportedErrors
        e.seq = seq
        e.uid = uid
        e.eventIndex = eventIndex
        e.lapRemaining = lapRemaining
        e.intakeRemaining = intakeRemaining
        e.subscriberID = subscriberID
        e.subscribers = subscribers
        e.eventSequence = eventSequence
        e.callbackSequence = callbackSequence
        var tokens: [Int: UIWorkflowMachinesToken] = [:]
        var jobCopies: [Int: UIWorkflowMachinesJob] = [:]
        var parentIDs: [Int: Int] = [:]
        var allJobs = jobs
        for record in recentEvents {
            if let job = record.event.job, !allJobs.contains(where: { $0.id == job.id }) { allJobs.append(job) }
        }
        for j in allJobs {
            let q = UIWorkflowMachinesQueued(id: 0, event: "", from: "", time: j.queuedAt ?? j.t0, parent: j.parent)
            let n = UIWorkflowMachinesJob(
                id: j.id, type: j.type, name: j.name, data: j.data, state: j.state, clock: j.t0, queued: q)
            n.done = j.done
            n.rejected = j.rejected
            n.t1 = j.t1
            n.lines = j.lines
            n.usage = j.usage
            var segments: [ObjectIdentifier: UIWorkflowMachinesSegment] = [:]
            for s in j.segments {
                let c = UIWorkflowMachinesSegment(s.kind, s.label, s.line, s.t0, sub: s.sub)
                c.t1 = s.t1
                n.segments.append(c)
                segments[ObjectIdentifier(s)] = c
            }
            var allTokens = j.tokens
            for record in recentEvents {
                if let token = record.event.token, token.job === j, !allTokens.contains(where: { $0.uid == token.uid })
                {
                    allTokens.append(token)
                }
            }
            for t in allTokens {
                let c = UIWorkflowMachinesToken(t.uid, job: n, state: t.state, line: t.line, parent: nil)
                c.phase = t.phase
                c.remaining = t.remaining
                c.move = t.move
                c.last = t.last
                c.next = t.next
                c.kids = t.kids
                c.arrival = t.arrival
                c.returning = t.returning
                c.segment = t.segment.flatMap { segments[ObjectIdentifier($0)] }
                if let parent = t.parent { parentIDs[t.uid] = parent.uid }
                tokens[t.uid] = c
                if j.tokens.contains(where: { $0 === t }) { n.tokens.append(c) }
            }
            jobCopies[j.id] = n
            if jobs.contains(where: { $0 === j }) { e.jobs.append(n) }
        }
        for (uid, parentID) in parentIDs { tokens[uid]?.parent = tokens[parentID] }
        e.busy = busy.compactMapValues { tokens[$0.uid] }
        e.waiting = waiting.compactMap { tokens[$0.uid] }
        e.queues = queues.mapValues { $0.compactMap { tokens[$0.uid] } }
        e.queue = queue
        e.recentEvents = recentEvents.map { record in
            let old = record.event
            let event = UIWorkflowMachinesEvent(
                kind: old.kind, job: old.job.flatMap { jobCopies[$0.id] }, token: old.token.flatMap { tokens[$0.uid] },
                state: old.state, to: old.to, guardLabel: old.guardLabel, result: old.result, event: old.event,
                from: old.from, cause: old.cause, message: old.message, time: old.time)
            return (record.sequence, event)
        }
        return e
    }
}
