import Foundation

/// Source guards/actions in this diagram are labels, not billing operations or retry counters.
public struct UISubscriptionContext: Sendable, Equatable { public init() {} }

extension UIStateMachine where Context == UISubscriptionContext {
    public static func subscriptionExample() -> Self {
        try! Self(
            states: UISubscriptionDiagram.states, transitions: UISubscriptionDiagram.edges.map(\.transition),
            initial: "init", context: .init())
    }
}

/// Literal subscription specimen from OneShot UI v0.13.0 DiagramsSection.tsx29–49,
/// commit83a885a0c3893547752ca8f33aea8c3add2ede92. The existing state-machine core
/// owns transitions/history; this fixture renderer supplies the authored UML geometry.
public enum UISubscriptionDiagram {
    public enum Anchor: Sendable { case start, middle, end }
    public struct Edge: Sendable {
        public let id, event, from, to, label: String
        public let guardLabel, actionLabel: String?
        public let path: [UIStatePoint], labelPosition: UIStatePoint, anchor: Anchor, weight: Double
        public var transition: UIStateTransition<UISubscriptionContext> {
            .init(
                id, event: event, from: from, to: to == "H" ? .history(of: "active") : .state(to),
                guardLabel: guardLabel, actionLabel: actionLabel, path: path, labelPosition: labelPosition)
        }
    }
    public struct Layout: Sendable {
        public let viewport, content: Rect
        public let horizontal, maximumHorizontal: Double
        public var maxHorizontal: Double { maximumHorizontal }
        public func screen(_ point: UIStatePoint) -> UIStatePoint { .init(content.x + point.x, content.y + point.y) }
    }
    public static let canvas = Rect(0, 0, 940, 340)
    public static let historyPoint = UIStatePoint(282, 262)
    public static let states: [UIStateNode] = [
        .init("init", "Start", box: Rect(29, 113, 14, 14), kind: .initial),
        .init("trial", "Trial", box: Rect(70, 98, 110, 44)),
        .init("expired", "Expired", box: Rect(70, 238, 110, 44)),
        .init("active", "Active", box: Rect(258, 40, 384, 252), kind: .composite, initialChild: "paying"),
        .init("paying", "Paying", box: Rect(300, 90, 120, 44), parent: "active"),
        .init("pastdue", "Past due", box: Rect(300, 200, 120, 44), parent: "active"),
        .init("paused", "Paused", box: Rect(720, 60, 110, 44)),
        .init("cancelled", "Cancelled", box: Rect(720, 200, 110, 44)),
        .init("end1", "Final", box: Rect(765, 282, 20, 20), kind: .final),
        .init("end2", "Final", box: Rect(115, 308, 20, 20), kind: .final),
    ]
    private static func line(_ x: Double, _ y: Double, _ a: Double, _ b: Double) -> [UIStatePoint] {
        [.init(x, y), .init(a, b)]
    }
    private static func cubic(_ start: UIStatePoint, _ c1: UIStatePoint, _ c2: UIStatePoint, _ end: UIStatePoint)
        -> [UIStatePoint]
    {
        (0...32).map { i in
            let t = Double(i) / 32
            let s = 1 - t
            return .init(
                s * s * s * start.x + 3 * s * s * t * c1.x + 3 * s * t * t * c2.x + t * t * t * end.x,
                s * s * s * start.y + 3 * s * s * t * c1.y + 3 * s * t * t * c2.y + t * t * t * end.y)
        }
    }
    private static func edge(
        _ index: Int, _ event: String, _ from: String, _ to: String, _ path: [UIStatePoint], _ label: String,
        _ x: Double, _ y: Double,
        anchor: Anchor = .middle, guardLabel: String? = nil, action: String? = nil, weight: Double = 1
    ) -> Edge {
        Edge(
            id: "t\(index)", event: event, from: from, to: to, label: label, guardLabel: guardLabel,
            actionLabel: action, path: path, labelPosition: .init(x, y), anchor: anchor, weight: weight)
    }
    public static let historyPath = cubic(.init(288, 253), .init(300, 210), .init(300, 150), .init(300, 136))
    public static let edges: [Edge] = [
        edge(0, "signup", "init", "trial", line(43, 120, 68, 120), "signup", 28, 98, anchor: .start),
        edge(
            1, "add card", "trial", "paying", cubic(.init(180, 112), .init(230, 112), .init(260, 112), .init(298, 112)),
            "add card / charge", 238, 102, action: "charge"),
        edge(
            2, "trial ends", "trial", "expired", line(150, 142, 150, 236), "trial ends [no card]", 157, 192,
            anchor: .start, guardLabel: "no card"),
        edge(3, "extend", "expired", "trial", line(100, 238, 100, 144), "extend", 93, 192, anchor: .end),
        edge(
            4, "archive", "expired", "end2", line(125, 282, 125, 306), "archive", 133, 297, anchor: .start, weight: 0.4),
        edge(
            5, "renew", "paying", "paying", cubic(.init(420, 100), .init(468, 70), .init(468, 154), .init(420, 124)),
            "renew / charge", 470, 112, anchor: .start, action: "charge", weight: 1.5),
        edge(
            6, "payment fails", "paying", "pastdue", line(335, 134, 335, 198), "payment fails / email", 341, 160,
            anchor: .start, action: "email"),
        edge(
            7, "payment succeeds", "pastdue", "paying", line(395, 200, 395, 136), "payment succeeds", 401, 184,
            anchor: .start),
        edge(
            8, "3rd failure", "pastdue", "cancelled",
            cubic(.init(420, 222), .init(540, 222), .init(640, 222), .init(718, 222)),
            "3rd failure [retries = 3] / cancel", 570, 212, guardLabel: "retries = 3", action: "cancel", weight: 0.4),
        edge(9, "pause", "active", "paused", line(642, 82, 718, 82), "pause", 680, 72),
        edge(
            10, "cancel", "active", "cancelled",
            cubic(.init(642, 160), .init(690, 160), .init(720, 170), .init(760, 198)), "cancel / refund", 692, 150,
            anchor: .start, action: "refund", weight: 0.4),
        edge(
            11, "resume", "paused", "H",
            cubic(.init(830, 82), .init(925, 82), .init(925, 326), .init(600, 326))
                + Array(cubic(.init(600, 326), .init(400, 326), .init(300, 322), .init(289, 273)).dropFirst()),
            "resume (back to where you paused)", 600, 318),
        edge(
            12, "after 30 days", "cancelled", "end1", line(775, 244, 775, 280), "30 days", 783, 266, anchor: .start,
            weight: 0.4),
    ]

    public static func layout(in rect: Rect, horizontal: Double = 0) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            return Layout(viewport: Rect(0, 0, 0, 0), content: Rect(0, 0, 0, 0), horizontal: 0, maximumHorizontal: 0)
        }
        let maximum = max(0, canvas.width - rect.width)
        let offset = horizontal.isFinite ? min(maximum, max(0, horizontal)) : 0
        return Layout(
            viewport: rect,
            content: Rect(
                rect.x + max(0, (rect.width - canvas.width) / 2) - offset,
                rect.y + max(0, (rect.height - canvas.height) / 2), canvas.width, canvas.height), horizontal: offset,
            maximumHorizontal: maximum)
    }
    public static func weightedEvent(_ machine: UIStateMachine<UISubscriptionContext>, unitRandom: Double) -> String? {
        let choices = edges.filter { machine.availableEvents.contains($0.event) }
        let total = choices.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        var value = min(Double(1).nextDown, max(0, unitRandom.isFinite ? unitRandom : 0)) * total
        for edge in choices {
            value -= edge.weight
            if value <= 0 { return edge.event }
        }
        return choices.last?.event
    }
    private static func duration(_ entry: UIStateTrace) -> Double {
        entry.transition == "t11" && entry.to == "paying" ? 1 : 0.65
    }
    public static func isTransitioning(
        _ machine: UIStateMachine<UISubscriptionContext>, at time: Double, reducedMotion: Bool = false
    ) -> Bool {
        guard !reducedMotion, time.isFinite, let entry = machine.trace.last else { return false }
        return time >= entry.time && time - entry.time < duration(entry)
    }
    public static func isAnimating(
        _ machine: UIStateMachine<UISubscriptionContext>, at time: Double, reducedMotion: Bool = false
    ) -> Bool {
        guard !reducedMotion, time.isFinite, let entry = machine.trace.last else { return false }
        return time >= entry.time && time - entry.time < duration(entry) + 0.35
    }
    public static func displayedState(
        _ machine: UIStateMachine<UISubscriptionContext>, at time: Double, reducedMotion: Bool = false
    ) -> String {
        isTransitioning(machine, at: time, reducedMotion: reducedMotion) ? machine.trace.last!.from : machine.current
    }
    public static func context(_ machine: UIStateMachine<UISubscriptionContext>, current: String? = nil) -> String {
        let id = current ?? machine.current
        if machine.node(id)?.parent == "active" { return "inside Active" }
        if id == "paused" {
            return "history remembers " + (machine.node(machine.history["active"] ?? "paying")?.label ?? "Paying")
        }
        if machine.node(id)?.kind == .final { return "terminated · press Reset" }
        return ""
    }
    public static func availableEvents(_ machine: UIStateMachine<UISubscriptionContext>, current: String? = nil)
        -> [String]
    {
        let id = current ?? machine.current
        let parent = machine.node(id)?.parent
        return edges.filter { $0.from == id || $0.from == parent }.map(\.event)
    }
    public static func summary(_ machine: UIStateMachine<UISubscriptionContext>, current: String? = nil) -> String {
        let id = current ?? machine.current
        let name = machine.node(id)?.label ?? id
        let detail = context(machine, current: id)
        let events = availableEvents(machine, current: id)
        return "Subscription state diagram. Current state: \(name)." + (detail.isEmpty ? "" : " " + detail + ".")
            + (events.isEmpty
                ? " No events from here; Reset starts again."
                : " Available events: " + events.joined(separator: ", ") + ".")
    }

    public static func draw<L: ControlDrawing>(
        _ machine: UIStateMachine<UISubscriptionContext>, id: String, in rect: Rect, at time: Double,
        reducedMotion: Bool = false, horizontal: Double = 0, focused: Bool = false, into list: inout L
    ) {
        let geometry = layout(in: rect, horizontal: horizontal)
        guard geometry.viewport.width > 0 else { return }
        let current = displayedState(machine, at: time, reducedMotion: reducedMotion)
        let latest = machine.trace.last
        let elapsed = latest.map { time - $0.time } ?? .infinity
        let moving = isTransitioning(machine, at: time, reducedMotion: reducedMotion)
        func point(_ p: UIStatePoint) -> UIStatePoint { geometry.screen(p) }
        func box(_ r: Rect) -> Rect { Rect(geometry.content.x + r.x, geometry.content.y + r.y, r.width, r.height) }
        func arrow(_ path: [UIStatePoint], ink: Ink, width: Double, dashed: Bool = false) {
            if dashed {
                // Dash by arc distance, rather than by the cubic sampling density.
                let length = zip(path, path.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
                var at = 0.0
                while at < length {
                    if let a = UIStateDiagram.point(on: path, progress: at / length),
                        let b = UIStateDiagram.point(on: path, progress: min(length, at + 5) / length)
                    {
                        let a = point(a)
                        let b = point(b)
                        list.commands.append(.line(a.x, a.y, b.x, b.y, width, ink))
                    }
                    at += 9
                }
            } else {
                for (a, b) in zip(path, path.dropFirst()) {
                    let a = point(a)
                    let b = point(b)
                    list.commands.append(.line(a.x, a.y, b.x, b.y, width, ink))
                }
            }
            if let tip = path.last, let before = path.dropLast().last {
                let b = point(tip)
                let angle = atan2(tip.y - before.y, tip.x - before.x)
                let size = 7.0
                list.commands.append(
                    .triangle(
                        b.x, b.y, b.x - size * cos(angle - 0.45), b.y - size * sin(angle - 0.45),
                        b.x - size * cos(angle + 0.45), b.y - size * sin(angle + 0.45), ink))
            }
        }
        let region = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(machine, current: current),
                help:
                    "Use the event buttons to walk the subscription lifecycle. Pan horizontally to inspect the full diagram. Reset returns to Start.",
                role: .group))
        list.hits.append(region)
        list.commands.append(.clip(rect))
        list.commands.append(.rounded(rect, 10, .background))
        if let active = machine.node("active") {
            let r = box(active.box)
            let on = machine.node(current)?.parent == "active"
            list.commands.append(.rounded(r, 16, .accent.opacity(on ? 0.05 : 0.015)))
            list.commands.append(.roundedStroke(r, 16, 1.5, on ? .accent : .line))
            list.text("Active", r.x + 14, r.y + 8, r.width - 28, size: 12, ink: .muted)
        }
        let historyLive = moving && latest?.transition == "t11" && latest?.to == "paying" && elapsed >= 0.65
        arrow(historyPath, ink: historyLive ? .accent : .muted, width: historyLive ? 2.2 : 1.4, dashed: true)
        for edge in edges {
            let live = moving && elapsed < 0.65 && latest?.transition == edge.id
            let ink: Ink = live ? .accent : .muted
            arrow(edge.path, ink: ink, width: live ? 2.2 : 1.4)
            let p = point(edge.labelPosition)
            let width = Double(edge.label.count) * 6.6 + 8
            let x = edge.anchor == .start ? p.x : edge.anchor == .end ? p.x - width : p.x - width / 2
            list.commands.append(.rounded(Rect(x - 2, p.y - 11, width + 4, 15), 2, .background))
            list.text(edge.label, x, p.y - 11, width, size: 11, ink: live ? .accent : .muted, mono: true)
        }
        let h = point(historyPoint)
        list.commands.append(.ellipse(Rect(h.x - 10, h.y - 10, 20, 20), .panel))
        list.commands.append(.arc(Rect(h.x - 10, h.y - 10, 20, 20), 0, 2 * .pi, 1.5, .text))
        list.commands.append(.centerText(Rect(h.x - 10, h.y - 8, 20, 16), "H", 11, .text, true))
        for node in machine.states where node.kind != .composite {
            let r = box(node.box)
            let on = node.id == current
            if node.kind == .initial || node.kind == .final {
                if node.kind == .final { list.commands.append(.arc(r, 0, 2 * .pi, 1.5, .text)) }
                let radius = node.kind == .initial ? 7.0 : 6.0
                list.commands.append(
                    .ellipse(
                        Rect(r.x + r.width / 2 - radius, r.y + r.height / 2 - radius, radius * 2, radius * 2),
                        on ? .accent : .text))
            } else {
                let remembered = current == "paused" && node.id == (machine.history["active"] ?? "paying")
                list.commands.append(.rounded(r, 12, on ? .accent.opacity(0.13) : .panel))
                list.commands.append(
                    .roundedStroke(r, 12, on ? 2.2 : 1.5, on ? .accent : remembered ? .accent.opacity(0.5) : .line))
                list.commands.append(
                    .centerText(Rect(r.x + 4, r.y + 11, r.width - 8, 22), node.label, 13, .text, false))
                if on, !reducedMotion, let latest, elapsed >= duration(latest), elapsed < duration(latest) + 0.35 {
                    let pulse = sin((elapsed - duration(latest)) / 0.35 * .pi)
                    list.commands.append(.roundedStroke(r.inset(-3 * pulse), 12, 1, .accent.opacity(0.5 * pulse)))
                }
            }
        }
        if moving, let entry = latest, let edge = edges.first(where: { $0.id == entry.transition }) {
            let historyLeg = historyLive
            let path = historyLeg ? historyPath : edge.path
            let fraction = min(
                1, max(0, historyLeg ? (elapsed - 0.65) / 0.35 : machine.transitionProgress(entry, at: time)))
            if let p = UIStateDiagram.point(on: path, progress: fraction * fraction * (3 - 2 * fraction)) {
                let p = point(p)
                list.commands.append(.ellipse(Rect(p.x - 5, p.y - 5, 10, 10), .accent.opacity(0.18)))
                list.commands.append(.ellipse(Rect(p.x - 2.8, p.y - 2.8, 5.6, 5.6), .accent))
            }
        }
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 10, 1.5, .accent)) }
        list.commands.append(.unclip)
    }
}
