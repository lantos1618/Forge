import Foundation

/// Native statechart model and renderer, adapted from OneShot UI v0.8.0's
/// src/lib/statechart.tsx at 3c43bd454aab83e316a532934dde9af033497ab8.
/// Events are synthetic and host-owned. No task, timer, network or UI framework is required.
public struct UIStatePoint: Sendable, Equatable {
    public let x, y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}
public struct UIStateNode: Sendable {
    public enum Kind: Sendable { case state, initial, final, composite }
    public let id, label: String
    public let kind: Kind
    /// Coordinates in the renderer's authored canvas. Pseudo states use the box's centre.
    public let box: Rect
    public let parent: String?
    /// Required for a composite; used when its shallow history has no remembered child.
    public let initialChild: String?
    public init(
        _ id: String, _ label: String, box: Rect, kind: Kind = .state, parent: String? = nil,
        initialChild: String? = nil
    ) {
        self.id = id
        self.label = label
        self.box = box
        self.kind = kind
        self.parent = parent
        self.initialChild = initialChild
    }
}
public enum UIStateTarget: Sendable, Equatable {
    case state(String)
    case history(of: String)
}
public struct UIStateTransition<Context: Sendable>: Sendable {
    public let id, event, from: String
    public let to: UIStateTarget
    public let guardLabel, actionLabel: String?
    public let path: [UIStatePoint]
    public let labelPosition: UIStatePoint?
    public let condition: @Sendable (Context) -> Bool
    public let action: @Sendable (inout Context) -> Void
    /// Declaration order breaks ties between transitions from the same state.
    public init(
        _ id: String, event: String, from: String, to: UIStateTarget, guardLabel: String? = nil,
        actionLabel: String? = nil,
        path: [UIStatePoint] = [], labelPosition: UIStatePoint? = nil,
        condition: @escaping @Sendable (Context) -> Bool = { _ in true },
        action: @escaping @Sendable (inout Context) -> Void = { _ in }
    ) {
        self.id = id
        self.event = event
        self.from = from
        self.to = to
        self.guardLabel = guardLabel
        self.actionLabel = actionLabel
        self.path = path
        self.labelPosition = labelPosition
        self.condition = condition
        self.action = action
    }
}
public struct UIStateTrace: Sendable, Equatable {
    public let sequence: Int
    public let transition, event, from, to: String
    public let guardLabel, actionLabel: String?
    public let time: Double
}
public enum UIStateMachineError: Error, Equatable {
    case duplicateState(String)
    case duplicateTransition(String)
    case missingState(String)
    case invalidComposite(String)
    case cyclicParent(String)
    case finalHasTransitions(String)
    case invalidGeometry(String)
}

/// A single active leaf, ancestor events, evaluated guards, atomic actions and shallow history.
/// `send` changes logical state synchronously; token animation is presentation only. Callers
/// supply time in seconds, so pausing, offscreen scheduling and reduced motion stay host-owned.
public struct UIStateMachine<Context: Sendable>: Sendable {
    public let states: [UIStateNode]
    public let transitions: [UIStateTransition<Context>]
    public let initial: String
    public private(set) var current: String
    public private(set) var context: Context
    public private(set) var trace: [UIStateTrace] = []
    public private(set) var history: [String: String] = [:]
    public private(set) var visits: [String: Int] = [:]
    public private(set) var enteredAt: Double = 0
    private let original: Context
    private var sequence = 0
    private var clock = 0.0
    private var flights: [UIStateTrace] = []
    public static var travelDuration: Double { 0.65 }

    public init(states: [UIStateNode], transitions: [UIStateTransition<Context>], initial: String, context: Context)
        throws
    {
        var ids = Set<String>()
        for n in states {
            guard ids.insert(n.id).inserted else { throw UIStateMachineError.duplicateState(n.id) }
            guard [n.box.x, n.box.y, n.box.width, n.box.height].allSatisfy(\.isFinite), n.box.width > 0,
                n.box.height > 0
            else { throw UIStateMachineError.invalidGeometry(n.id) }
        }
        let nodes = Dictionary(uniqueKeysWithValues: states.map { ($0.id, $0) })
        guard let start = nodes[initial] else { throw UIStateMachineError.missingState(initial) }
        for n in states {
            if let p = n.parent {
                guard let parent = nodes[p] else { throw UIStateMachineError.missingState(p) }
                guard parent.kind == .composite else { throw UIStateMachineError.invalidComposite(p) }
            }
            var seen = Set([n.id])
            var p = n.parent
            while let id = p {
                guard seen.insert(id).inserted else { throw UIStateMachineError.cyclicParent(id) }
                p = nodes[id]?.parent
            }
            if n.kind == .composite {
                guard let child = n.initialChild, nodes[child]?.parent == n.id else {
                    throw UIStateMachineError.invalidComposite(n.id)
                }
            }
        }
        var edgeIDs = Set<String>()
        for t in transitions {
            guard edgeIDs.insert(t.id).inserted else { throw UIStateMachineError.duplicateTransition(t.id) }
            guard let source = nodes[t.from] else { throw UIStateMachineError.missingState(t.from) }
            guard source.kind != .final else { throw UIStateMachineError.finalHasTransitions(t.from) }
            switch t.to {
            case .state(let id): guard nodes[id] != nil else { throw UIStateMachineError.missingState(id) }
            case .history(let id):
                guard nodes[id]?.kind == .composite else { throw UIStateMachineError.invalidComposite(id) }
            }
            guard t.path.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                t.labelPosition.map({ $0.x.isFinite && $0.y.isFinite }) ?? true
            else { throw UIStateMachineError.invalidGeometry(t.id) }
        }
        self.states = states
        self.transitions = transitions
        self.initial = initial
        self.context = context
        self.original = context
        var leaf = start
        while leaf.kind == .composite { leaf = nodes[leaf.initialChild!]! }
        current = leaf.id
        visits[leaf.id] = 1
    }
    public var isFinal: Bool { node(current)?.kind == .final }
    public func node(_ id: String) -> UIStateNode? { states.first { $0.id == id } }
    public func containsCurrent(_ id: String) -> Bool { ancestry(current).contains(id) }
    private func ancestry(_ id: String) -> [String] {
        var result = [id]
        var p = node(id)?.parent
        while let parent = p {
            result.append(parent)
            p = node(parent)?.parent
        }
        return result
    }
    private func resolved(_ target: UIStateTarget) -> String {
        var id: String
        switch target {
        case .state(let state): id = state
        case .history(let parent): id = history[parent] ?? node(parent)!.initialChild!
        }
        while let n = node(id), n.kind == .composite { id = n.initialChild! }
        return id
    }
    /// Includes only events with at least one currently passing guard. Final states are terminal.
    public var availableEvents: [String] {
        guard !isFinal else { return [] }
        var seen = Set<String>()
        return ancestry(current).flatMap { id in transitions.filter { $0.from == id && $0.condition(context) } }
            .compactMap { seen.insert($0.event).inserted ? $0.event : nil }
    }
    /// Guards read the pre-transition context; the selected action runs exactly once.
    @discardableResult public mutating func send(_ event: String, at time: Double) -> Bool {
        guard time.isFinite, time >= clock, !isFinal else { return false }
        let candidates = ancestry(current).flatMap { id in transitions.filter { $0.from == id && $0.event == event } }
        guard let transition = candidates.first(where: { $0.condition(context) }) else { return false }
        let from = current
        // Remember the immediate child of each active composite, including nested composites.
        let chain = ancestry(current)
        for i in 1..<chain.count { history[chain[i]] = chain[i - 1] }
        let to = resolved(transition.to)
        transition.action(&context)
        current = to
        enteredAt = time
        clock = time
        visits[to, default: 0] += 1
        sequence += 1
        let entry = UIStateTrace(
            sequence: sequence, transition: transition.id, event: event, from: from, to: to,
            guardLabel: transition.guardLabel, actionLabel: transition.actionLabel, time: time)
        trace.append(entry)
        if trace.count > 64 { trace.removeFirst(trace.count - 64) }
        flights.removeAll { time - $0.time >= Self.travelDuration }
        flights.append(entry)
        if flights.count > 24 { flights.removeFirst(flights.count - 24) }
        return true
    }
    /// The host can change guard inputs without firing an event or creating a trace entry.
    public mutating func updateContext(_ update: (inout Context) -> Void) { update(&context) }
    public mutating func reset(at time: Double = 0) {
        guard time.isFinite else { return }
        current = resolved(.state(initial))
        context = original
        trace = []
        history = [:]
        visits = [current: 1]
        flights = []
        sequence = 0
        enteredAt = time
        clock = time
    }
    public func transitionProgress(_ entry: UIStateTrace, at time: Double, reducedMotion: Bool = false) -> Double {
        guard !reducedMotion, time.isFinite else { return 1 }
        return min(1, max(0, (time - entry.time) / Self.travelDuration))
    }
    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        !reducedMotion && time.isFinite
            && (flights.contains { time >= $0.time && time - $0.time < Self.travelDuration }
                || (time >= enteredAt && time - enteredAt < 0.4))
    }
    fileprivate func moving(at time: Double) -> [UIStateTrace] {
        flights.filter { time >= $0.time && time - $0.time < Self.travelDuration }
    }
}

/// Pure Metal-ready drawing commands. Events and Reset are ordinary host controls;
/// this surface exposes one accessible state summary and no invisible event buttons.
public enum UIStateDiagram {
    private static func center(_ rect: Rect) -> UIStatePoint {
        UIStatePoint(rect.x + rect.width / 2, rect.y + rect.height / 2)
    }
    private static func boundary(_ rect: Rect, toward p: UIStatePoint, pseudo: Bool) -> UIStatePoint {
        let c = center(rect)
        let dx = p.x - c.x
        let dy = p.y - c.y
        guard abs(dx) + abs(dy) > 0.001 else { return UIStatePoint(c.x, c.y - rect.height / 2) }
        let scale =
            pseudo
            ? min(rect.width, rect.height) / 2 / hypot(dx, dy)
            : 1 / max(abs(dx) / (rect.width / 2), abs(dy) / (rect.height / 2))
        return UIStatePoint(c.x + dx * scale, c.y + dy * scale)
    }
    public static func point(on path: [UIStatePoint], progress: Double) -> UIStatePoint? {
        guard let first = path.first else { return nil }
        guard path.count > 1 else { return first }
        let lengths = zip(path, path.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = lengths.reduce(0, +)
        var remaining = total * (progress.isFinite ? min(1, max(0, progress)) : 1)
        for i in lengths.indices where lengths[i] > 0 {
            if remaining <= lengths[i] {
                let t = remaining / lengths[i]
                return UIStatePoint(
                    path[i].x + (path[i + 1].x - path[i].x) * t, path[i].y + (path[i + 1].y - path[i].y) * t)
            }
            remaining -= lengths[i]
        }
        return path.last
    }
    public static func draw<C: Sendable, L: ControlDrawing>(
        _ machine: UIStateMachine<C>, id: String, in rect: Rect,
        canvas: Rect = Rect(0, 0, 300, 220), at time: Double, reducedMotion: Bool = false, focused: Bool = false,
        into list: inout L
    ) {
        guard rect.width > 0, rect.height > 0, canvas.width > 0, canvas.height > 0 else { return }
        let scale = min(rect.width / canvas.width, rect.height / canvas.height)
        let origin = UIStatePoint(
            rect.x + (rect.width - canvas.width * scale) / 2, rect.y + (rect.height - canvas.height * scale) / 2)
        func p(_ point: UIStatePoint) -> UIStatePoint {
            UIStatePoint(origin.x + (point.x - canvas.x) * scale, origin.y + (point.y - canvas.y) * scale)
        }
        func r(_ box: Rect) -> Rect {
            let a = p(UIStatePoint(box.x, box.y))
            return Rect(a.x, a.y, box.width * scale, box.height * scale)
        }
        func path(_ t: UIStateTransition<C>, destination: String? = nil) -> [UIStatePoint] {
            if t.path.count >= 2 { return t.path.map(p) }
            let target: String
            switch t.to {
            case .state(let id): target = id
            case .history(let id): target = destination ?? machine.history[id] ?? machine.node(id)?.initialChild ?? id
            }
            guard let from = machine.node(t.from), let to = machine.node(target) else { return [] }
            if from.id == to.id {
                return [
                    UIStatePoint(from.box.x + from.box.width * 0.25, from.box.y),
                    UIStatePoint(from.box.x + from.box.width * 0.25, from.box.y - 20),
                    UIStatePoint(from.box.x + from.box.width * 0.75, from.box.y - 20),
                    UIStatePoint(from.box.x + from.box.width * 0.75, from.box.y),
                ].map(p)
            }
            return [
                boundary(from.box, toward: center(to.box), pseudo: from.kind == .initial || from.kind == .final),
                boundary(to.box, toward: center(from.box), pseudo: to.kind == .initial || to.kind == .final),
            ].map(p)
        }
        let current = machine.node(machine.current)?.label ?? machine.current
        let events = machine.availableEvents
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label:
                    "State diagram. Current state: \(current). \(machine.isFinal ? "Final state.":"Available events: "+events.joined(separator:", ")+".")",
                help: "Use the event controls to advance the machine. Reset returns to its initial state.", role: .group
            ))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        list.commands.append(.rounded(rect, 8, .background))
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 8, 2, .accent)) }
        for node in machine.states where node.kind == .composite {
            let box = r(node.box)
            let active = machine.containsCurrent(node.id)
            list.commands.append(.rounded(box, 10, .accent.opacity(active ? 0.045 : 0.015)))
            list.commands.append(.roundedStroke(box, 10, 1, active ? .accent.opacity(0.45) : .line))
            list.text(node.label, box.x + 8, box.y + 5, box.width - 16, size: max(9, 10 * scale), ink: .muted)
        }
        for transition in machine.transitions {
            let points = path(transition)
            let live =
                machine.trace.last.map {
                    $0.transition == transition.id && time >= $0.time
                        && time - $0.time < UIStateMachine<C>.travelDuration
                } ?? false
            let ink: Ink = live ? .accent : .muted.opacity(0.6)
            for (a, b) in zip(points, points.dropFirst()) {
                list.commands.append(.line(a.x, a.y, b.x, b.y, live ? 2 : 1, ink))
            }
            if let b = points.last, let a = points.dropLast().last {
                let angle = atan2(b.y - a.y, b.x - a.x)
                let length = 5.0
                list.commands.append(
                    .triangle(
                        b.x, b.y, b.x - length * cos(angle - 0.5), b.y - length * sin(angle - 0.5),
                        b.x - length * cos(angle + 0.5), b.y - length * sin(angle + 0.5), ink))
            }
            if let lp = transition.labelPosition {
                let q = p(lp)
                let text = transition.event + (transition.guardLabel.map { " [" + $0 + "]" } ?? "")
                let width = min(rect.width, Double(text.count) * 5.3 + 10)
                list.commands.append(.rounded(Rect(q.x - width / 2, q.y - 1, width, 14), 3, .background))
                list.commands.append(
                    .centerText(
                        Rect(q.x - width / 2, q.y, width, 14), text, max(9, 9 * scale), live ? .accent : .muted, false))
            }
        }
        // The H marker is presentation of a composite's shallow history, never an active leaf.
        for node in machine.states where node.kind == .composite {
            guard
                machine.transitions.contains(where: {
                    if case .history(let id) = $0.to { return id == node.id }
                    return false
                })
            else { continue }
            let q = p(UIStatePoint(node.box.x + node.box.width - 20, node.box.y + node.box.height - 12))
            let radius = 8 * scale
            list.commands.append(.ellipse(Rect(q.x - radius, q.y - radius, 2 * radius, 2 * radius), .panel))
            list.commands.append(
                .arc(Rect(q.x - radius, q.y - radius, 2 * radius, 2 * radius), 0, 2 * Double.pi, 1, .muted))
            list.commands.append(.centerText(Rect(q.x - radius, q.y - 6, 2 * radius, 14), "H", 9, .muted, false))
        }
        for node in machine.states where node.kind != .composite {
            let box = r(node.box)
            let c = center(box)
            let active = node.id == machine.current
            let pulse =
                active && !reducedMotion && time.isFinite && time >= machine.enteredAt
                ? max(0, 1 - (time - machine.enteredAt) / 0.4) : 0
            if pulse > 0 {
                list.commands.append(.roundedStroke(box.inset(-3 - pulse * 3), 8, 1, .accent.opacity(pulse * 0.5)))
            }
            if node.kind == .initial || node.kind == .final {
                let radius = min(box.width, box.height) / 2
                if node.kind == .final {
                    list.commands.append(
                        .arc(
                            Rect(c.x - radius, c.y - radius, 2 * radius, 2 * radius), 0, 2 * Double.pi, 1.5,
                            active ? .accent : .muted))
                }
                let inner = node.kind == .final ? radius * 0.6 : radius
                list.commands.append(
                    .ellipse(Rect(c.x - inner, c.y - inner, inner * 2, inner * 2), active ? .accent : .text))
            } else {
                list.commands.append(.rounded(box, 8, active ? .selected : .panel))
                list.commands.append(
                    .roundedStroke(
                        box, 8, active ? 1.8 : 1,
                        active ? .accent : machine.visits[node.id] != nil ? .accent.opacity(0.4) : .line))
                list.commands.append(
                    .centerText(
                        Rect(box.x + 3, box.y + box.height / 2 - 7, box.width - 6, 16), node.label, max(10, 11 * scale),
                        active ? .text : .muted, false))
            }
        }
        if !reducedMotion, time.isFinite {
            for entry in machine.moving(at: time) {
                guard let transition = machine.transitions.first(where: { $0.id == entry.transition }) else { continue }
                let progress = machine.transitionProgress(entry, at: time)
                let eased = progress * progress * (3 - 2 * progress)
                if let q = point(on: path(transition, destination: entry.to), progress: eased) {
                    list.commands.append(.ellipse(Rect(q.x - 5, q.y - 5, 10, 10), .accent.opacity(0.18)))
                    list.commands.append(.ellipse(Rect(q.x - 2.8, q.y - 2.8, 5.6, 5.6), .accent))
                }
            }
        }
        list.commands.append(.unclip)
    }
}

public struct UIReviewContext: Sendable, Equatable {
    public var attempts: Int
    public init(attempts: Int = 0) { self.attempts = max(0, attempts) }
}
extension UIStateMachine where Context == UIReviewContext {
    /// Submit → Check returns for revision once; the next Submit → Check completes.
    /// Pause / Resume exercises composite shallow history from either working state.
    public static func reviewExample() -> Self {
        let nodes: [UIStateNode] = [
            .init("working", "Editing", box: Rect(28, 16, 195, 118), kind: .composite, initialChild: "draft"),
            .init("start", "Start", box: Rect(5, 73, 14, 14), kind: .initial),
            .init("draft", "Draft", box: Rect(40, 61, 66, 38), parent: "working"),
            .init("review", "Review", box: Rect(145, 61, 66, 38), parent: "working"),
            .init("done", "Complete", box: Rect(274, 70, 20, 20), kind: .final),
            .init("paused", "Paused", box: Rect(91, 168, 78, 34)),
        ]
        let transitions: [UIStateTransition<UIReviewContext>] = [
            .init("begin", event: "Begin", from: "start", to: .state("draft")),
            .init(
                "submit", event: "Submit", from: "draft", to: .state("review"), actionLabel: "attempt + 1",
                labelPosition: .init(125, 77), action: { $0.attempts += 1 }),
            .init(
                "pass", event: "Check", from: "review", to: .state("done"), guardLabel: "≥2",
                labelPosition: .init(249, 60), condition: { $0.attempts >= 2 }),
            .init(
                "revise", event: "Check", from: "review", to: .state("draft"), guardLabel: "<2",
                path: [.init(178, 61), .init(178, 43), .init(73, 43), .init(73, 61)], labelPosition: .init(126, 33),
                condition: { $0.attempts < 2 }),
            .init(
                "pause", event: "Pause", from: "working", to: .state("paused"),
                path: [.init(103, 134), .init(103, 168)], labelPosition: .init(78, 145)),
            .init(
                "resume", event: "Resume", from: "paused", to: .history(of: "working"), actionLabel: "restore history",
                path: [.init(154, 168), .init(154, 149), .init(203, 149), .init(203, 130)],
                labelPosition: .init(196, 156)),
        ]
        // The fixture is a validated, authored native statechart, not a user-supplied definition.
        return try! Self(states: nodes, transitions: transitions, initial: "start", context: .init())
    }
}
