import Foundation

/// Native, deterministic port of the token/queue/fork model in OneShot UI's
/// src/lib/statechart.tsx, e264afeccfda37d0f828feabb68f981a0dc3839d (v0.9.0).
public enum UIWorkflowDestination: Sendable, Equatable {
    case station(String)
    case complete, fail, returnToJoin
}
public struct UIWorkflowStation: Sendable {
    public enum Kind: Sendable {
        case work(seconds: Double)
        case route
        case approval(timeout: Double?)
        case fork(branches: [String], join: String)
    }
    public let id, label: String
    public let kind: Kind
    public let capacity: Int
    public let box: Rect
    public let onEnter: @Sendable (inout [String: Int]) -> Void
    public init(
        _ id: String, _ label: String, kind: Kind, capacity: Int = 1, box: Rect,
        onEnter: @escaping @Sendable (inout [String: Int]) -> Void = { _ in }
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.capacity = min(32, max(1, capacity))
        self.box = box
        self.onEnter = onEnter
    }
}
public struct UIWorkflowRoute: Sendable {
    public let id, from, label: String
    public let to: UIWorkflowDestination
    public let condition: @Sendable ([String: Int]) -> Bool
    public let action: @Sendable (inout [String: Int]) -> Void
    public init(
        _ id: String, from: String, to: UIWorkflowDestination, label: String = "",
        condition: @escaping @Sendable ([String: Int]) -> Bool = { _ in true },
        action: @escaping @Sendable (inout [String: Int]) -> Void = { _ in }
    ) {
        self.id = id
        self.from = from
        self.to = to
        self.label = label
        self.condition = condition
        self.action = action
    }
}
public struct UIWorkflowJob: Sendable {
    public enum Status: String, Sendable { case active, completed, failed, rejected }
    public let id: Int, startedAt: Double
    public fileprivate(set) var data: [String: Int], status: Status = .active, finishedAt: Double?
}
public struct UIWorkflowToken: Sendable {
    public enum Phase: String, Sendable { case queued, work, moving, approval, joining }
    public let id, jobID: Int
    public fileprivate(set) var state: String, phase: Phase = .queued, remaining: Double = 0, duration: Double = 0
    public fileprivate(set) var from: String?, target: String?, parent: Int?, children: Set<Int> = [],
        returning = false, order: Int = 0
    public var progress: Double { phase == .moving && duration > 0 ? min(1, max(0, 1 - remaining / duration)) : 1 }
}
public struct UIWorkflowQueued: Sendable {
    public let id: Int, queuedAt: Double, data: [String: Int]
}
public struct UIWorkflowTrace: Sendable {
    public enum Kind: String, Sendable {
        case queued, started, entered, move, guarded, forked, joined, approval, approved, completed, failed, rejected,
            dropped
    }
    public let time: Double, jobID: Int, kind: Kind, message: String
}
public enum UIWorkflowError: Error, Equatable {
    case duplicate(String)
    case missing(String)
    case invalid(String)
}

/// Jobs share station capacity and FIFO arrival queues. A fork creates child tokens;
/// its parent advances only after all children return. Guards/actions are local data
/// transformations. Host-supplied time is the only clock; no background work is started.
public struct UIWorkflowEngine: Sendable {
    public let stations: [UIWorkflowStation], routes: [UIWorkflowRoute], start: String, maxJobs: Int, queueLimit: Int,
        travelDuration: Double
    public private(set) var jobs: [UIWorkflowJob] = [], queue: [UIWorkflowQueued] = [], trace: [UIWorkflowTrace] = []
    public private(set) var clock = 0.0, paused = false, dropped = 0
    private var live: [Int: UIWorkflowToken] = [:]
    private var serial = 0, jobSerial = 0, arrival = 0
    private var hostTime: Double?
    private let initialData: @Sendable (Int) -> [String: Int]
    public init(
        stations: [UIWorkflowStation], routes: [UIWorkflowRoute], start: String, maxJobs: Int = 3, queueLimit: Int = 8,
        travelDuration: Double = 0.55,
        initialData: @escaping @Sendable (Int) -> [String: Int] = { _ in [:] }
    ) throws {
        var ids = Set<String>()
        for s in stations {
            guard ids.insert(s.id).inserted else { throw UIWorkflowError.duplicate(s.id) }
            guard [s.box.x, s.box.y, s.box.width, s.box.height].allSatisfy(\.isFinite), s.box.width > 0,
                s.box.height > 0
            else { throw UIWorkflowError.invalid(s.id) }
            switch s.kind {
            case .work(let seconds): guard seconds.isFinite, seconds > 0 else { throw UIWorkflowError.invalid(s.id) }
            case .approval(let timeout):
                guard timeout.map({ $0.isFinite && $0 > 0 }) ?? true else { throw UIWorkflowError.invalid(s.id) }
            default: break
            }
        }
        guard ids.contains(start) else { throw UIWorkflowError.missing(start) }
        for s in stations {
            if case .fork(let branches, let join) = s.kind {
                guard !branches.isEmpty, Set(branches).count == branches.count, branches.count <= 16 else {
                    throw UIWorkflowError.invalid(s.id)
                }
                for id in branches + [join] { guard ids.contains(id) else { throw UIWorkflowError.missing(id) } }
            }
        }
        var edgeIDs = Set<String>()
        for r in routes {
            guard edgeIDs.insert(r.id).inserted else { throw UIWorkflowError.duplicate(r.id) }
            guard ids.contains(r.from) else { throw UIWorkflowError.missing(r.from) }
            if case .station(let id) = r.to { guard ids.contains(id) else { throw UIWorkflowError.missing(id) } }
        }
        self.stations = stations
        self.routes = routes
        self.start = start
        self.maxJobs = min(32, max(1, maxJobs))
        self.queueLimit = min(128, max(1, queueLimit))
        self.travelDuration = travelDuration.isFinite ? max(0.01, travelDuration) : 0.55
        self.initialData = initialData
    }
    public var tokens: [UIWorkflowToken] { live.values.sorted { $0.id < $1.id } }
    public var waiting: [UIWorkflowToken] { tokens.filter { $0.phase == .approval }.sorted { $0.order < $1.order } }
    public var activeCount: Int { jobs.filter { $0.status == .active }.count }
    /// An indefinite approval consumes no animation ticks until the host resolves it.
    public var isRunning: Bool {
        !paused
            && (!queue.isEmpty && activeCount < maxJobs
                || live.values.contains {
                    $0.phase == .moving || $0.phase == .work || ($0.phase == .approval && $0.remaining.isFinite)
                })
    }
    public func station(_ id: String) -> UIWorkflowStation? { stations.first { $0.id == id } }
    public func tokens(for jobID: Int) -> [UIWorkflowToken] { tokens.filter { $0.jobID == jobID } }
    public func count(at station: String, phase: UIWorkflowToken.Phase? = nil) -> Int {
        tokens.filter { $0.state == station && $0.phase != .moving && (phase == nil || $0.phase == phase) }.count
    }
    public func summary(jobID: Int) -> String? {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return nil }
        let locations = tokens(for: jobID).map { (station($0.state)?.label ?? $0.state) + " · " + $0.phase.rawValue }
            .joined(separator: ", ")
        return "Job #\(job.id) · \(job.status.rawValue) · attempt \(job.data["attempt",default:0])"
            + (locations.isEmpty ? "" : " · " + locations)
    }
    private mutating func record(_ kind: UIWorkflowTrace.Kind, _ job: Int, _ message: String) {
        trace.append(.init(time: clock, jobID: job, kind: kind, message: message))
        if trace.count > 96 { trace.removeFirst(trace.count - 96) }
    }
    /// Like the source engine, overflow drops the oldest queued event and records it.
    @discardableResult public mutating func enqueue(data: [String: Int]? = nil) -> Bool {
        let wasRunning = isRunning
        if !wasRunning { hostTime = nil }
        if queue.count >= queueLimit {
            let old = queue.removeFirst()
            dropped += 1
            record(.dropped, old.id, "Oldest queued event dropped")
        }
        jobSerial += 1
        queue.append(.init(id: jobSerial, queuedAt: clock, data: data ?? initialData(jobSerial)))
        record(.queued, jobSerial, "Queued")
        settle()
        return true
    }
    public mutating func setPaused(_ value: Bool) {
        paused = value
        hostTime = nil
    }
    public mutating func reset() {
        jobs = []
        queue = []
        trace = []
        live = [:]
        clock = 0
        paused = false
        dropped = 0
        serial = 0
        jobSerial = 0
        arrival = 0
        hostTime = nil
    }
    /// Reanchor after an offscreen interval without simulating that interval.
    public mutating func synchronize(to time: Double) { if time.isFinite { hostTime = time } }
    /// First call establishes a host-time origin. Paused frames still update the origin.
    public mutating func advance(to time: Double) {
        guard time.isFinite else { return }
        defer { if hostTime == nil || time >= hostTime! { hostTime = time } }
        guard let previous = hostTime, time >= previous else { return }
        advance(by: time - previous)
    }
    /// Processes exact phase boundaries, so one long step agrees with many short steps.
    public mutating func advance(by seconds: Double) {
        guard seconds.isFinite, seconds >= 0, !paused else { return }
        settle()
        var left = seconds
        while left > 0.00000001 {
            let next = live.values.filter { $0.phase == .work || $0.phase == .moving || $0.phase == .approval }.map(
                \.remaining
            ).filter { $0.isFinite && $0 > 0.00000001 }.min()
            let step = min(left, next ?? left)
            clock += step
            left -= step
            for id in live.keys.sorted() {
                if var token = live[id], token.phase == .work || token.phase == .moving || token.phase == .approval {
                    token.remaining -= step
                    live[id] = token
                }
            }
            settle()
        }
    }
    @discardableResult public mutating func resolveOldest(approved: Bool) -> Bool {
        guard let token = waiting.first else { return false }
        return resolve(tokenID: token.id, approved: approved)
    }
    @discardableResult public mutating func resolve(tokenID: Int, approved: Bool) -> Bool {
        guard var token = live[tokenID], token.phase == .approval else { return false }
        if !isRunning { hostTime = nil }
        if !approved {
            finish(token.jobID, status: .rejected)
            settle()
            return true
        }
        record(.approved, token.jobID, "Human approved " + (station(token.state)?.label ?? token.state))
        token.phase = .work
        token.remaining = 0
        live[tokenID] = token
        settle()
        return true
    }
    private mutating func makeToken(jobID: Int, state: String, parent: Int? = nil) -> Int {
        serial += 1
        arrival += 1
        var token = UIWorkflowToken(id: serial, jobID: jobID, state: state)
        token.parent = parent
        token.order = arrival
        live[serial] = token
        return serial
    }
    private mutating func finish(_ jobID: Int, status: UIWorkflowJob.Status) {
        guard let i = jobs.firstIndex(where: { $0.id == jobID }), jobs[i].status == .active else { return }
        jobs[i].status = status
        jobs[i].finishedAt = clock
        live = live.filter { $0.value.jobID != jobID }
        let kind: UIWorkflowTrace.Kind = status == .completed ? .completed : status == .rejected ? .rejected : .failed
        record(kind, jobID, status.rawValue.capitalized)
    }
    private mutating func move(_ id: Int, to target: String, returning: Bool = false) {
        guard var token = live[id] else { return }
        token.from = token.state
        token.target = target
        token.phase = .moving
        token.duration = travelDuration
        token.remaining = travelDuration
        token.returning = returning
        live[id] = token
        record(.move, token.jobID, token.state + " → " + target)
    }
    private mutating func route(_ id: Int) {
        guard let token = live[id], let s = station(token.state),
            let jobIndex = jobs.firstIndex(where: { $0.id == token.jobID })
        else { return }
        if case .fork(let branches, let join) = s.kind {
            // Nesting forks is supported: a joining branch remains a child of its outer fork.
            var parent = token
            parent.phase = .joining
            parent.target = join
            parent.children = []
            live[id] = parent
            for branch in branches {
                let child = makeToken(jobID: token.jobID, state: token.state, parent: id)
                live[id]?.children.insert(child)
                move(child, to: branch)
            }
            record(.forked, token.jobID, "Forked \(branches.count) branches")
            return
        }
        guard let edge = routes.first(where: { $0.from == token.state && $0.condition(jobs[jobIndex].data) }) else {
            finish(token.jobID, status: .failed)
            return
        }
        edge.action(&jobs[jobIndex].data)
        record(.guarded, token.jobID, edge.label.isEmpty ? edge.id : edge.label)
        switch edge.to {
        case .station(let target): move(id, to: target)
        case .complete: finish(token.jobID, status: .completed)
        case .fail: finish(token.jobID, status: .failed)
        case .returnToJoin:
            guard let parent = token.parent, let joining = live[parent], let join = joining.target else {
                finish(token.jobID, status: .failed)
                return
            }
            move(id, to: join, returning: true)
        }
    }
    private mutating func settle() {
        // Timed phases always take positive time except route/approval continuations;
        // bound immediate work defensively for adversarial definitions.
        for _ in 0..<1024 {
            var changed = false
            if !paused {
                while !queue.isEmpty, activeCount < maxJobs {
                    let q = queue.removeFirst()
                    jobs.append(.init(id: q.id, startedAt: clock, data: q.data, finishedAt: nil))
                    _ = makeToken(jobID: q.id, state: start)
                    record(.started, q.id, "Started")
                    changed = true
                }
            }
            for id in live.keys.sorted() {
                guard var token = live[id] else { continue }
                if token.phase == .moving, token.remaining <= 0.00000001, let target = token.target {
                    if token.returning, let parentID = token.parent, var parent = live[parentID] {
                        live.removeValue(forKey: id)
                        parent.children.remove(id)
                        live[parentID] = parent
                        if parent.children.isEmpty {
                            parent.state = target
                            parent.target = nil
                            parent.phase = .queued
                            arrival += 1
                            parent.order = arrival
                            live[parentID] = parent
                            record(.joined, parent.jobID, "All branches joined")
                        }
                    } else {
                        token.state = target
                        token.target = nil
                        token.phase = .queued
                        arrival += 1
                        token.order = arrival
                        live[id] = token
                    }
                    changed = true
                } else if token.phase == .work, token.remaining <= 0.00000001 {
                    route(id)
                    changed = true
                } else if token.phase == .approval, token.remaining <= 0.00000001 {
                    record(.approved, token.jobID, "Approved by timeout policy")
                    token.phase = .work
                    token.remaining = 0
                    live[id] = token
                    changed = true
                }
            }
            for s in stations {
                let occupied = live.values.filter { $0.state == s.id && ($0.phase == .work || $0.phase == .approval) }
                    .count
                let waiting = live.values.filter { $0.state == s.id && $0.phase == .queued }.sorted {
                    $0.order < $1.order
                }
                for queued in waiting.prefix(max(0, s.capacity - occupied)) {
                    guard var token = live[queued.id], let i = jobs.firstIndex(where: { $0.id == token.jobID }) else {
                        continue
                    }
                    s.onEnter(&jobs[i].data)
                    record(.entered, token.jobID, "Entered " + s.label)
                    switch s.kind {
                    case .work(let seconds):
                        token.phase = .work
                        token.duration = seconds
                        token.remaining = seconds
                    case .approval(let timeout):
                        token.phase = .approval
                        token.remaining = timeout ?? .infinity
                        arrival += 1
                        token.order = arrival
                        record(.approval, token.jobID, "Waiting for approval")
                    case .route, .fork:
                        token.phase = .work
                        token.remaining = 0
                    }
                    live[token.id] = token
                    changed = true
                }
            }
            let completed = jobs.filter { $0.status != .active }
            if completed.count > 32 {
                let remove = Set(completed.prefix(completed.count - 32).map(\.id))
                jobs.removeAll { remove.contains($0.id) }
            }
            if !changed { return }
        }
        // A malformed immediate cycle cannot monopolize the host's event loop.
        for id in jobs.filter({ $0.status == .active }).map(\.id) { finish(id, status: .failed) }
    }
}

extension UIWorkflowEngine {
    public static func example() -> Self {
        let stations: [UIWorkflowStation] = [
            .init(
                "build", "Build", kind: .work(seconds: 1.2), box: Rect(4, 64, 57, 36),
                onEnter: { $0["attempt", default: 0] += 1 }),
            .init(
                "fork", "Fork", kind: .fork(branches: ["review", "test"], join: "approve"), box: Rect(87, 64, 43, 36)),
            .init("review", "Review", kind: .work(seconds: 1.5), box: Rect(151, 16, 58, 36)),
            .init("test", "Test", kind: .work(seconds: 2), box: Rect(151, 114, 58, 36)),
            .init("approve", "Approve", kind: .approval(timeout: nil), box: Rect(234, 64, 60, 36)),
        ]
        let routes: [UIWorkflowRoute] = [
            .init(
                "exhausted", from: "build", to: .fail, label: "Retry limit reached",
                condition: {
                    $0["attempt", default: 0] >= 3 && $0["attempt", default: 0] < $0["requiredAttempts", default: 1]
                }),
            .init(
                "ready", from: "build", to: .station("fork"), label: "Build passed",
                condition: { $0["attempt", default: 0] >= $0["requiredAttempts", default: 1] }),
            .init("retry", from: "build", to: .station("build"), label: "Retry build"),
            .init("reviewed", from: "review", to: .returnToJoin, label: "Reviewed"),
            .init("tested", from: "test", to: .returnToJoin, label: "Tests passed"),
            .init("publish", from: "approve", to: .complete, label: "Approved → complete"),
        ]
        return try! Self(
            stations: stations, routes: routes, start: "build",
            initialData: { ["attempt": 0, "requiredAttempts": $0 % 2 + 1] })
    }
}

/// Compact native station diagram plus bounded job/queue inspection rows.
public enum UIWorkflowDiagram {
    /// Shared edge/token geometry. Endpoints sit outside the actual scaled boxes,
    /// so a wide layout cannot paint over its arrowheads or travelling tokens.
    public static func path(from: String, to: String, engine: UIWorkflowEngine, in rect: Rect) -> [UIStatePoint] {
        guard rect.width > 0, rect.height > 0, let source = engine.station(from), let target = engine.station(to) else {
            return []
        }
        let sx = rect.width / 300
        let sy = min(164, rect.height) / 164
        func box(_ station: UIWorkflowStation) -> Rect {
            Rect(
                rect.x + station.box.x * sx, rect.y + station.box.y * sy, station.box.width * sx,
                station.box.height * sy)
        }
        let a = box(source)
        let b = box(target)
        if from == to {
            return [
                .init(a.x + a.width * 0.25, a.y - 2), .init(a.x + a.width * 0.25, a.y - 18),
                .init(a.x + a.width * 0.75, a.y - 18), .init(a.x + a.width * 0.75, a.y - 3),
            ]
        }
        let ac = UIStatePoint(a.x + a.width / 2, a.y + a.height / 2)
        let bc = UIStatePoint(b.x + b.width / 2, b.y + b.height / 2)
        func boundary(_ box: Rect, _ center: UIStatePoint, _ toward: UIStatePoint, pad: Double) -> UIStatePoint {
            let dx = toward.x - center.x
            let dy = toward.y - center.y
            let length = hypot(dx, dy)
            guard length > 0.0001 else { return center }
            let factor = 1 / max(abs(dx) / (box.width / 2), abs(dy) / (box.height / 2))
            return .init(center.x + dx * factor + dx / length * pad, center.y + dy * factor + dy / length * pad)
        }
        return [boundary(a, ac, bc, pad: 2), boundary(b, bc, ac, pad: 3)]
    }
    public static func draw<L: ControlDrawing>(
        _ engine: UIWorkflowEngine, id: String, in rect: Rect, selectedJob: Int? = nil, reducedMotion: Bool = false,
        into list: inout L
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let diagram = Rect(rect.x, rect.y, rect.width, min(164, rect.height))
        let sx = diagram.width / 300
        let sy = diagram.height / 164
        func box(_ s: UIWorkflowStation) -> Rect {
            Rect(diagram.x + s.box.x * sx, diagram.y + s.box.y * sy, s.box.width * sx, s.box.height * sy)
        }
        func edge(_ from: String, _ to: String, ink: Ink) {
            let points = path(from: from, to: to, engine: engine, in: rect)
            for (a, b) in zip(points, points.dropFirst()) { list.commands.append(.line(a.x, a.y, b.x, b.y, 1, ink)) }
            guard let end = points.last, let previous = points.dropLast().last else { return }
            let angle = atan2(end.y - previous.y, end.x - previous.x)
            list.commands.append(
                .triangle(
                    end.x, end.y, end.x - 5 * cos(angle - 0.5), end.y - 5 * sin(angle - 0.5),
                    end.x - 5 * cos(angle + 0.5), end.y - 5 * sin(angle + 0.5), ink))
            if from == to, let source = engine.station(from) {
                let r = box(source)
                list.commands.append(.centerText(Rect(r.x, r.y - 32, r.width, 12), "retry", 9, .muted, false))
            }
        }
        let status =
            engine.paused
            ? "Paused."
            : engine.isRunning
                ? "Running."
                : !engine.waiting.isEmpty
                    ? "Waiting for approval."
                    : engine.activeCount > 0
                        ? "Waiting for station capacity." : !engine.queue.isEmpty ? "Queued." : "Idle."
        let inspection = selectedJob.flatMap { engine.summary(jobID: $0) }.map { " Selected: " + $0 + "." } ?? ""
        let summary =
            "Workflow. \(engine.activeCount) active jobs, \(engine.queue.count) queued, \(engine.waiting.count) waiting for approval. \(status)\(inspection)"
        list.hits.append(ControlRegion(rect, .choose, id, accessibility: .init(label: summary, role: .group)))
        list.commands.append(.clip(rect))
        list.commands.append(.rounded(diagram, 8, .background))
        for s in engine.stations {
            if case .fork(let branches, let join) = s.kind {
                for branch in branches {
                    edge(s.id, branch, ink: .muted.opacity(0.5))
                    edge(branch, join, ink: .muted.opacity(0.5))
                }
            }
        }
        for route in engine.routes {
            if case .station(let to) = route.to { edge(route.from, to, ink: .muted.opacity(0.5)) }
        }
        for s in engine.stations {
            let r = box(s)
            let count = engine.count(at: s.id)
            let queued = engine.count(at: s.id, phase: .queued)
            let approvals = engine.count(at: s.id, phase: .approval)
            let ink: Ink = approvals > 0 ? .warning : count > 0 ? .accent : .muted
            list.commands.append(.rounded(r, 6, count > 0 ? .selected : .panel))
            list.commands.append(.roundedStroke(r, 6, 1, ink.opacity(count > 0 ? 1 : 0.4)))
            list.commands.append(.centerText(Rect(r.x, r.y + 5, r.width, 14), s.label, 10, ink, false))
            let detail =
                approvals > 0
                ? "\(approvals) waiting"
                : queued > 0 ? "\(count-queued) / \(s.capacity) +\(queued) Q" : "\(count) / \(s.capacity)"
            list.commands.append(.centerText(Rect(r.x, r.y + 20, r.width, 12), detail, 9, .muted, false))
        }
        for token in engine.tokens where token.phase == .moving {
            guard let from = token.from, let to = token.target else { continue }
            let t = reducedMotion ? 1 : token.progress
            guard let point = UIStateDiagram.point(on: path(from: from, to: to, engine: engine, in: rect), progress: t)
            else { continue }
            let ink: Ink = selectedJob == nil || selectedJob == token.jobID ? .accent : .muted
            list.commands.append(.ellipse(Rect(point.x - 3, point.y - 3, 6, 6), ink))
        }
        let statusY = rect.y + diagram.height + 3
        let queuedIDs = engine.queue.prefix(3).map { "#\($0.id)" }.joined(separator: ",")
        list.text(
            "Q \(engine.queue.count)/\(engine.queueLimit) \(queuedIDs) · active \(engine.activeCount)/\(engine.maxJobs) · approval \(engine.waiting.count)",
            rect.x, statusY, rect.width, size: 10, ink: .muted)
        let selectedIndex = selectedJob.flatMap { id in engine.jobs.firstIndex { $0.id == id } }
        let end = selectedIndex.map { min(engine.jobs.count, max(3, $0 + 2)) } ?? engine.jobs.count
        let visible = Array(engine.jobs[max(0, end - 3)..<end].reversed())
        for (i, job) in visible.enumerated() {
            let y = statusY + 17 + Double(i) * 18
            guard y + 17 <= rect.y + rect.height else { break }
            let row = Rect(rect.x, y, rect.width, 17)
            let selected = selectedJob == job.id
            if selected { list.commands.append(.rounded(row, 4, .selected)) }
            let location = engine.tokens(for: job.id).filter { $0.phase != .joining }.map {
                engine.station($0.state)?.label ?? $0.state
            }.joined(separator: " + ")
            let text =
                "#\(job.id) · \(job.status == .active ? location:job.status.rawValue) · try \(job.data["attempt",default:0])"
            list.text(
                text, row.x + 4, row.y + 2, row.width - 8, size: 10,
                ink: job.status == .failed || job.status == .rejected ? .danger : selected ? .accent : .text)
            list.hits.append(
                ControlRegion(
                    row, .choose, id + ".job.\(job.id)",
                    accessibility: .init(label: engine.summary(jobID: job.id), role: .button, hidden: true)))
        }
        list.commands.append(.unclip)
    }
}
