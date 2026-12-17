import Foundation

public enum UIProcessFlowError: Error, Equatable {
    case invalidGraph
    case duplicateID(String)
    case missingNode(String)
    case invalidGeometry(String)
    case invalidStep
}

/// Interactive process canvas adapted from OneShot UI 0.9.0's network.tsx at
/// e264afeccfda37d0f828feabb68f981a0dc3839d. Execution is a local, deterministic
/// specimen: the host owns input and time; this model starts no work or timers.
public struct UIProcessFlow: Sendable {
    public struct Node: Sendable {
        public let id: String
        public var title, subtitle, body, footer: String
        public var box: Rect
        public var ink: Ink
        public init(
            _ id: String, _ title: String, subtitle: String = "", body: String = "", footer: String = "", box: Rect,
            ink: Ink = .accent
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.body = body
            self.footer = footer
            self.box = box
            self.ink = ink
        }
    }
    public struct Edge: Sendable {
        public let id, from, to: String
        public var label: String
        public var alternate: Bool
        public init(_ id: String, from: String, to: String, label: String = "", alternate: Bool = false) {
            self.id = id
            self.from = from
            self.to = to
            self.label = label
            self.alternate = alternate
        }
    }
    public struct Task: Sendable {
        public let node: String
        public let duration: Double
        public let count: Int?
        public let warning: Bool
        public init(_ node: String, duration: Double, count: Int? = nil, warning: Bool = false) {
            self.node = node
            self.duration = duration
            self.count = count
            self.warning = warning
        }
    }
    /// Tasks within a stage run in parallel; stages run in declaration order.
    public struct Step: Sendable {
        public let log: String
        public let tasks: [Task]
        public init(_ log: String, tasks: [Task]) {
            self.log = log
            self.tasks = tasks
        }
    }
    public enum Status: String, Sendable { case waiting, running, done, warning }
    public enum Key: Sendable {
        case next, previous, left, right, up, down, home, end, zoomIn, zoomOut, fit, run, reset, escape
    }
    private struct Phase: Sendable {
        let step: Int
        let start, duration: Double
        let edges: [String]
        let flight: Bool
    }
    private struct Gesture: Sendable {
        let node: String?
        let start, origin: UIStatePoint
        let scale: Double
    }
    public let nodes: [Node]
    public let edges: [Edge]
    public let steps: [Step]
    public private(set) var positions: [String: UIStatePoint]
    public private(set) var selected: String?
    public private(set) var statuses: [String: Status] = [:]
    public private(set) var counts: [String: Int] = [:]
    public private(set) var times: [String: Double] = [:]
    public private(set) var running = false
    public private(set) var completed = false
    public private(set) var log: String
    private(set) var scale = 1.0
    private(set) var offset = UIStatePoint(0, 0)
    public private(set) var elapsed = 0.0
    public var isDragging: Bool { gesture != nil }
    public var isAnimating: Bool { running }
    public var totalDuration: Double { phases.last.map { $0.start + $0.duration } ?? 0 }
    private var phases: [Phase] = []
    private var startedAt = 0.0, clock = 0.0
    private var viewport = UIStatePoint(0, 0)
    private var gesture: Gesture?
    private var finishedEdges = Set<String>()
    private var liveEdges: [String] = []
    private var flightProgress = 0.0

    public init(nodes: [Node], edges: [Edge], steps: [Step]) throws {
        guard !nodes.isEmpty, nodes.count <= 256, edges.count <= 1024, steps.count <= 256 else {
            throw UIProcessFlowError.invalidGraph
        }
        var ids = Set<String>()
        var edgeIDs = Set<String>()
        for node in nodes {
            guard ids.insert(node.id).inserted else { throw UIProcessFlowError.duplicateID(node.id) }
            guard [node.box.x, node.box.y, node.box.width, node.box.height].allSatisfy(\.isFinite),
                node.box.width >= 80, node.box.height >= 60
            else { throw UIProcessFlowError.invalidGeometry(node.id) }
        }
        for edge in edges {
            guard edgeIDs.insert(edge.id).inserted else { throw UIProcessFlowError.duplicateID(edge.id) }
            for id in [edge.from, edge.to] where !ids.contains(id) { throw UIProcessFlowError.missingNode(id) }
        }
        for step in steps {
            var seen = Set<String>()
            guard !step.tasks.isEmpty else { throw UIProcessFlowError.invalidStep }
            for task in step.tasks {
                guard ids.contains(task.node) else { throw UIProcessFlowError.missingNode(task.node) }
                guard task.duration.isFinite, task.duration > 0, task.duration <= 3600, (task.count ?? 0) >= 0,
                    seen.insert(task.node).inserted
                else { throw UIProcessFlowError.invalidStep }
            }
        }
        self.nodes = nodes
        self.edges = edges
        self.steps = steps
        positions = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, UIStatePoint($0.box.x, $0.box.y)) })
        log = "Idle · \(nodes.count) steps"
        var start = 0.0
        var previous = Set<String>()
        for (i, step) in steps.enumerated() {
            let next = Set(step.tasks.map(\.node))
            let incoming = edges.filter { previous.contains($0.from) && next.contains($0.to) }.map(\.id)
            if !incoming.isEmpty {
                phases.append(Phase(step: i, start: start, duration: 0.7, edges: incoming, flight: true))
                start += 0.7
            }
            let duration = step.tasks.map(\.duration).max() ?? 0
            phases.append(Phase(step: i, start: start, duration: duration, edges: [], flight: false))
            start += duration
            previous = next
        }
    }

    public static func example() -> Self {
        try! Self(
            nodes: [
                .init(
                    "source", "Receive", subtitle: "New submission", body: "{n} records received",
                    footer: "Local sample", box: Rect(0, 56, 146, 88)),
                .init(
                    "validate", "Validate", subtitle: "Schema + rules", body: "{n} checks passed", footer: "Automatic",
                    box: Rect(196, 0, 146, 88), ink: .syntaxNumber),
                .init(
                    "review", "Review", subtitle: "Human checkpoint", body: "{n} item needs review",
                    footer: "Manual branch", box: Rect(196, 116, 146, 88), ink: .warning),
                .init(
                    "publish", "Publish", subtitle: "Ready to deliver", body: "{n} records delivered",
                    footer: "Completed locally", box: Rect(392, 56, 146, 88), ink: .success),
            ],
            edges: [
                .init("check", from: "source", to: "validate", label: "valid"),
                .init("inspect", from: "source", to: "review", label: "review", alternate: true),
                .init("ship", from: "validate", to: "publish"),
                .init("approve", from: "review", to: "publish", alternate: true),
            ],
            steps: [
                .init("Receiving sample records", tasks: [.init("source", duration: 1, count: 128)]),
                .init(
                    "Validating + reviewing in parallel",
                    tasks: [
                        .init("validate", duration: 1.3, count: 127),
                        .init("review", duration: 1.8, count: 1, warning: true),
                    ]),
                .init("Publishing approved records", tasks: [.init("publish", duration: 1.2, count: 127)]),
            ])
    }

    @discardableResult public mutating func run(at time: Double) -> Bool {
        guard !running, !steps.isEmpty, time.isFinite, time >= clock else { return false }
        reset(at: time)
        startedAt = time
        running = true
        advance(at: time)
        return true
    }
    /// Cancels execution and clears run results while preserving authored edits,
    /// selection and camera, as in the reference's Reset control.
    public mutating func reset(at time: Double = 0) {
        guard time.isFinite else { return }
        running = false
        completed = false
        statuses = [:]
        counts = [:]
        times = [:]
        elapsed = 0
        liveEdges = []
        finishedEdges = []
        flightProgress = 0
        clock = time
        startedAt = time
        log = "Idle · \(nodes.count) steps"
    }
    public func status(_ id: String) -> Status { statuses[id] ?? .waiting }
    public mutating func advance(at time: Double, reducedMotion: Bool = false) {
        guard running, time.isFinite, time >= clock else { return }
        clock = time
        elapsed = min(totalDuration, max(0, time - startedAt))
        statuses = [:]
        counts = [:]
        times = [:]
        finishedEdges = []
        liveEdges = []
        flightProgress = 0
        for phase in phases {
            guard elapsed >= phase.start else { break }
            let passed = elapsed - phase.start
            if phase.flight {
                if passed >= phase.duration {
                    finishedEdges.formUnion(phase.edges)
                } else {
                    liveEdges = phase.edges
                    flightProgress = reducedMotion ? 1 : passed / phase.duration
                    log = "Moving to next stage"
                    break
                }
            } else {
                let step = steps[phase.step]
                log = step.log
                for task in step.tasks {
                    let p = min(1, passed / task.duration)
                    let done = p >= 1
                    statuses[task.node] = done ? (task.warning ? .warning : .done) : .running
                    times[task.node] = min(task.duration, passed)
                    if let count = task.count {
                        let eased = reducedMotion ? 1 : 1 - pow(1 - p, 3)
                        counts[task.node] =
                            eased >= 1 ? count : Int(min(Double(Int.max - 1024), Double(count) * eased).rounded())
                    }
                }
                if passed < phase.duration { break }
            }
        }
        if elapsed >= totalDuration {
            running = false
            completed = true
            liveEdges = []
            log = String(format: "Completed in %.1fs", totalDuration)
        }
    }
    public func edgeProgress(_ id: String, reducedMotion: Bool = false) -> Double? {
        !reducedMotion && liveEdges.contains(id) ? flightProgress : nil
    }

    public func canvasRect(in rect: Rect) -> Rect {
        Rect(rect.x, rect.y + 36, max(0, rect.width), max(0, rect.height - 62))
    }
    public func nodeBox(_ id: String) -> Rect? {
        guard let node = nodes.first(where: { $0.id == id }), let p = positions[id] else { return nil }
        return Rect(p.x, p.y, node.box.width, node.box.height)
    }
    public func screenBox(_ id: String, in rect: Rect) -> Rect? {
        guard let box = nodeBox(id) else { return nil }
        let canvas = canvasRect(in: rect)
        return Rect(
            canvas.x + offset.x + box.x * scale, canvas.y + offset.y + box.y * scale, box.width * scale,
            box.height * scale)
    }
    public mutating func prepare(in rect: Rect) {
        let canvas = canvasRect(in: rect)
        if canvas.width != viewport.x || canvas.height != viewport.y { fit(in: rect) }
    }
    public mutating func fit(in rect: Rect) {
        let canvas = canvasRect(in: rect)
        guard canvas.width > 0, canvas.height > 0 else { return }
        let boxes = nodes.compactMap { nodeBox($0.id) }
        let left = boxes.map(\.x).min() ?? 0
        let top = boxes.map(\.y).min() ?? 0
        let right = boxes.map { $0.x + $0.width }.max() ?? 1
        let bottom = boxes.map { $0.y + $0.height }.max() ?? 1
        let fitted = min(
            1.1, min(max(1, canvas.width - 28) / (right - left), max(1, canvas.height - 24) / (bottom - top)))
        guard fitted.isFinite, fitted > 0 else { return }
        scale = fitted
        offset = UIStatePoint(
            (canvas.width - (right - left) * scale) / 2 - left * scale,
            (canvas.height - (bottom - top) * scale) / 2 - top * scale)
        viewport = UIStatePoint(canvas.width, canvas.height)
        gesture = nil
    }
    public mutating func zoom(by factor: Double, at point: UIStatePoint, in rect: Rect) {
        guard factor.isFinite, factor > 0, point.x.isFinite, point.y.isFinite else { return }
        prepare(in: rect)
        let canvas = canvasRect(in: rect)
        let x = point.x - canvas.x
        let y = point.y - canvas.y
        let next = min(2, max(0.2, scale * factor))
        let world = UIStatePoint((x - offset.x) / scale, (y - offset.y) / scale)
        offset = UIStatePoint(x - world.x * next, y - world.y * next)
        scale = next
        gesture = nil
    }
    public mutating func pan(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        offset = UIStatePoint(offset.x + dx, offset.y + dy)
    }
    public mutating func select(_ id: String?) {
        if id == nil || nodes.contains(where: { $0.id == id }) { selected = id }
    }
    @discardableResult public mutating func moveSelection(_ delta: Int) -> String? {
        let current = selected.flatMap { id in nodes.firstIndex(where: { $0.id == id }) }
        let base = current ?? (delta < 0 ? nodes.count : -1)
        let step = delta < 0 ? -1 : 1
        selected = nodes[min(nodes.count - 1, max(0, base + step))].id
        return selected
    }
    public mutating func nudgeSelected(dx: Double, dy: Double) {
        guard let selected, let p = positions[selected], dx.isFinite, dy.isFinite else { return }
        positions[selected] = UIStatePoint(p.x + dx, p.y + dy)
    }
    public func hitTest(at point: UIStatePoint, in rect: Rect) -> String? {
        guard canvasRect(in: rect).contains(point.x, point.y) else { return nil }
        let order = nodes.filter { $0.id != selected } + nodes.filter { $0.id == selected }
        return order.reversed().first(where: { screenBox($0.id, in: rect)?.contains(point.x, point.y) ?? false })?.id
    }
    @discardableResult public mutating func beginDrag(at point: UIStatePoint, in rect: Rect) -> Bool {
        guard point.x.isFinite, point.y.isFinite, canvasRect(in: rect).contains(point.x, point.y) else { return false }
        prepare(in: rect)
        let id = hitTest(at: point, in: rect)
        selected = id
        gesture = Gesture(node: id, start: point, origin: id.flatMap { positions[$0] } ?? offset, scale: scale)
        return true
    }
    public mutating func drag(to point: UIStatePoint) {
        guard let g = gesture, point.x.isFinite, point.y.isFinite else { return }
        let dx = point.x - g.start.x
        let dy = point.y - g.start.y
        if let id = g.node {
            positions[id] = UIStatePoint(g.origin.x + dx / g.scale, g.origin.y + dy / g.scale)
        } else {
            offset = UIStatePoint(g.origin.x + dx, g.origin.y + dy)
        }
    }
    public mutating func endDrag() { gesture = nil }
    @discardableResult public mutating func key(_ key: Key, in rect: Rect, at time: Double) -> Bool {
        let canvas = canvasRect(in: rect)
        let centre = UIStatePoint(canvas.x + canvas.width / 2, canvas.y + canvas.height / 2)
        switch key {
        case .next: moveSelection(1)
        case .previous: moveSelection(-1)
        case .home: selected = nodes.first?.id
        case .end: selected = nodes.last?.id
        case .escape:
            selected = nil
            endDrag()
        case .zoomIn: zoom(by: 1.25, at: centre, in: rect)
        case .zoomOut: zoom(by: 0.8, at: centre, in: rect)
        case .fit: fit(in: rect)
        case .run: return run(at: time)
        case .reset: reset(at: time)
        case .left, .right, .up, .down:
            let dx = key == .left ? -12.0 : (key == .right ? 12 : 0)
            let dy = key == .up ? -12.0 : (key == .down ? 12 : 0)
            if selected != nil { nudgeSelected(dx: dx, dy: dy) } else { pan(dx: dx * 2, dy: dy * 2) }
        }
        return true
    }
    public var accessibilitySummary: String {
        let selection =
            selected.flatMap { id in
                nodes.first(where: { $0.id == id }).map {
                    "Selected \($0.title), \(status(id).rawValue), count \(counts[id] ?? 0). "
                }
            } ?? ""
        return "Process flow, \(nodes.count) nodes, \(edges.count) directed connections. \(selection)\(log). "
            + nodes.map { node in
                "\(node.title): \(status(node.id).rawValue)" + (counts[node.id].map { ", \($0)" } ?? "")
            }.joined(separator: "; ")
    }

    private func edgePoints(_ edge: Edge) -> [UIStatePoint] {
        guard let a = nodeBox(edge.from), let b = nodeBox(edge.to) else { return [] }
        let x0 = a.x + a.width
        let y0 = a.y + a.height / 2
        let x1 = b.x
        let y1 = b.y + b.height / 2
        let c = max(34, abs(x1 - x0) / 2)
        return (0...24).map { i in
            let t = Double(i) / 24
            let u = 1 - t
            return UIStatePoint(
                u * u * u * x0 + 3 * u * u * t * (x0 + c) + 3 * u * t * t * (x1 - c) + t * t * t * x1,
                u * u * u * y0 + 3 * u * u * t * y0 + 3 * u * t * t * y1 + t * t * t * y1)
        }
    }
    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, at time: Double = 0, reducedMotion: Bool = false, focused: String? = nil,
        into list: inout List
    ) {
        guard rect.width >= 120, rect.height >= 100 else { return }
        let canvas = canvasRect(in: rect)
        let first = list.hits.count
        func screen(_ p: UIStatePoint) -> UIStatePoint {
            UIStatePoint(canvas.x + offset.x + p.x * scale, canvas.y + offset.y + p.y * scale)
        }
        for (label, key, x, width) in [
            ("+", "zoomIn", rect.x, 30.0), ("−", "zoomOut", rect.x + 32, 30.0), ("Fit", "fit", rect.x + 64, 38.0),
            (UIStrings.Action.reset, "reset", rect.x + rect.width - 112, 54.0),
            ("Run", "run", rect.x + rect.width - 54, 54.0),
        ] {
            let disabled = key == "run" && running
            UIControls.button(
                "", in: Rect(x, rect.y, width, 30), variant: key == "run" ? .primary : .ghost,
                state: disabled ? .disabled : (focused == id + "." + key ? .focused : .normal), action: .choose,
                value: id + "." + key,
                accessibilityLabel: key == "zoomIn"
                    ? UIStrings.Action.zoomIn : (key == "zoomOut" ? UIStrings.Action.zoomOut : label), into: &list)
            list.commands.append(
                .centerText(
                    Rect(x + 4, rect.y, width - 8, 30), label, 12,
                    disabled ? .muted : (key == "run" ? .onPrimary : .text), false))
        }
        list.commands.append(.rounded(canvas, 8, .background))
        list.commands.append(.roundedStroke(canvas, 8, 1, .line))
        let background = ControlRegion<List.Action>(
            canvas, .choose, id + ".canvas",
            accessibility: .init(
                label: accessibilitySummary,
                help:
                    "Brackets select nodes; arrow keys move a selected node or pan the background. Plus and minus zoom. Fit restores the view.",
                role: .group))
        list.hits.append(background)
        list.commands.append(.clipRounded(canvas, 8))
        let spacing = max(18, 24 * scale)
        let gx = offset.x.truncatingRemainder(dividingBy: spacing)
        let gy = offset.y.truncatingRemainder(dividingBy: spacing)
        for y in stride(from: canvas.y + gy, to: canvas.y + canvas.height, by: spacing) {
            for x in stride(from: canvas.x + gx, to: canvas.x + canvas.width, by: spacing) {
                list.commands.append(.ellipse(Rect(x, y, 1.5, 1.5), .line))
            }
        }
        for edge in edges {
            let points = edgePoints(edge).map(screen)
            let active = liveEdges.contains(edge.id)
            let ink =
                active
                ? (edge.alternate ? Ink.warning : .accent)
                : (finishedEdges.contains(edge.id) ? (edge.alternate ? .warning.opacity(0.6) : .muted) : .line)
            for i in 1..<points.count where !edge.alternate || active || i % 3 != 0 {
                let a = points[i - 1]
                let b = points[i]
                list.commands.append(.line(a.x, a.y, b.x, b.y, max(1, 1.5 * scale), ink))
            }
            if let tip = points.last, points.count > 1 {
                let prev = points[points.count - 2]
                let angle = atan2(tip.y - prev.y, tip.x - prev.x)
                let size = max(4, 5 * scale)
                list.commands.append(
                    .triangle(
                        tip.x, tip.y, tip.x - size * cos(angle - 0.5), tip.y - size * sin(angle - 0.5),
                        tip.x - size * cos(angle + 0.5), tip.y - size * sin(angle + 0.5), ink))
            }
            if !edge.label.isEmpty, points.count > 12 {
                let p = points[12]
                let w = Double(edge.label.count) * max(4, 5 * scale) + 8
                list.commands.append(.rounded(Rect(p.x - w / 2, p.y - 15, w, 13), 3, .background))
                list.commands.append(
                    .centerText(Rect(p.x - w / 2, p.y - 15, w, 13), edge.label, max(7, 10 * scale), .muted, false))
            }
            if let p = edgeProgress(edge.id, reducedMotion: reducedMotion), points.count > 1 {
                let eased = p * p * (3 - 2 * p)
                let location = eased * Double(points.count - 1)
                let i = min(points.count - 2, Int(location))
                let f = location - Double(i)
                let a = points[i]
                let b = points[i + 1]
                let x = a.x + (b.x - a.x) * f
                let y = a.y + (b.y - a.y) * f
                list.commands.append(.ellipse(Rect(x - 5, y - 5, 10, 10), ink.opacity(0.18)))
                list.commands.append(.ellipse(Rect(x - 2.5, y - 2.5, 5, 5), ink))
            }
        }
        let order = nodes.filter { $0.id != selected } + nodes.filter { $0.id == selected }
        for node in order {
            guard let box = screenBox(node.id, in: rect), box.clipped(to: canvas).width > 0,
                box.clipped(to: canvas).height > 0
            else { continue }
            let status = status(node.id)
            let chosen = selected == node.id
            let key = id + ".node." + node.id
            let ink =
                status == .warning ? Ink.warning : (status == .done ? .success : (status == .running ? .accent : .line))
            let p = scale
            if status == .running {
                list.commands.append(.roundedStroke(box.inset(-2), 8 * p, 3, .accent.opacity(0.18)))
            }
            list.commands.append(.rounded(box, 7 * p, .panel))
            list.commands.append(
                .roundedStroke(box, 7 * p, chosen || focused == key ? 2 : 1, chosen || focused == key ? .accent : ink))
            list.commands.append(.clip(box))
            let header = 32 * p
            list.commands.append(.line(box.x, box.y + header, box.x + box.width, box.y + header, 1, .line))
            list.commands.append(.ellipse(Rect(box.x + 8 * p, box.y + 11 * p, 8 * p, 8 * p), node.ink))
            list.text(
                node.title, box.x + 22 * p, box.y + 5 * p, max(0, box.width - 42 * p), size: max(7.5, 12 * p),
                ink: .text)
            list.text(
                node.subtitle, box.x + 22 * p, box.y + 19 * p, max(0, box.width - 28 * p), size: max(6, 8 * p),
                ink: .muted)
            let badge = Rect(box.x + box.width - 16 * p, box.y + 10 * p, 8 * p, 8 * p)
            if status == .running, !reducedMotion {
                let angle = (time.isFinite ? time : 0) * 5
                list.commands.append(.arc(badge, angle, angle + 4.4, max(1, 1.5 * p), .accent))
            } else if status == .done {
                list.commands.append(.icon(badge, .check, .success))
            } else if status == .warning {
                list.commands.append(.centerText(badge, "!", max(7, 9 * p), .warning, false))
            } else {
                list.commands.append(.arc(badge, 0, Double.pi * 2, max(0.7, p), status == .running ? .accent : .muted))
            }
            let body = node.body.replacingOccurrences(of: "{n}", with: String(counts[node.id] ?? 0))
            list.text(
                body, box.x + 8 * p, box.y + 39 * p, max(0, box.width - 16 * p), size: max(6.5, 10 * p), ink: .muted)
            if p >= 0.6 {
                list.commands.append(
                    .line(box.x, box.y + box.height - 22 * p, box.x + box.width, box.y + box.height - 22 * p, 1, .line))
                list.text(
                    node.footer, box.x + 8 * p, box.y + box.height - 16 * p, max(0, box.width - 44 * p), size: 8 * p,
                    ink: .muted)
                if let duration = times[node.id] {
                    list.commands.append(
                        .rightText(
                            Rect(box.x + box.width - 34 * p, box.y + box.height - 16 * p, 28 * p, 14 * p),
                            String(format: "%.1fs", duration), 8 * p, .muted, false))
                }
            }
            list.commands.append(.unclip)
            if canvas.contains(box) {
                let hit = ControlRegion<List.Action>(
                    box, .choose, key,
                    accessibility: .init(
                        label: node.title + ", " + status.rawValue + ", " + body,
                        help: "Drag to move this step. Arrow keys move the selected step.", role: .button,
                        checked: chosen, hidden: true))
                list.hits.append(hit)
            }
        }
        list.commands.append(.unclip)
        let detail =
            selected.flatMap { id in
                nodes.first(where: { $0.id == id }).map {
                    $0.title + " · " + status(id).rawValue + " · "
                        + $0.body.replacingOccurrences(of: "{n}", with: String(counts[id] ?? 0))
                }
            } ?? log
        list.text(detail, rect.x + 2, rect.y + rect.height - 20, rect.width - 4, size: 10, ink: .muted)
        for index in first..<list.hits.count { list.hits[index].rect = list.hits[index].rect.clipped(to: rect) }
    }
}
