import Foundation

/// Host-clocked, undirected force graph. Reference: oneshot-ui 0.9.0,
/// src/lib/network.tsx, NetworkGraph (e264afeccfda37d0f828feabb68f981a0dc3839d).
/// The host owns visibility, frame scheduling, keyboard focus and pointer capture.
public struct UINetworkGraph: Sendable {
    public struct Node: Sendable {
        public let id, label, group: String
        public let color: Ink
        public let radius: Double
        public init(_ id: String, _ label: String, group: String, color: Ink = .accent, radius: Double = 8) {
            self.id = id
            self.label = label.isEmpty ? id : label
            self.group = group
            self.color = color
            self.radius = radius.isFinite ? min(20, max(3, radius)) : 8
        }
    }
    public struct Edge: Sendable, Equatable {
        public let id, from, to: String
        public init(_ id: String, from: String, to: String) {
            self.id = id
            self.from = from
            self.to = to
        }
    }
    private struct Particle: Sendable {
        var x, y: Double
        var vx = 0.0, vy = 0.0
    }
    public let nodes: [Node], edges: [Edge]
    public private(set) var width, height: Double
    public private(set) var selectedID: String?
    private(set) var hoveredID: String?, draggingID: String?
    private(set) var temperature = 1.0
    private var particles: [Particle]
    private let indices: [String: Int]
    private var accumulator = 0.0
    private var seedState: UInt64 = 1
    private var dragOffset = UIChartVertex(0, 0)
    public var isAnimating: Bool { !nodes.isEmpty && temperature > 0.0201 }
    public var activeID: String? { hoveredID ?? selectedID }
    public var positions: [String: UIChartVertex] {
        Dictionary(
            uniqueKeysWithValues: nodes.enumerated().map {
                ($0.element.id, UIChartVertex(particles[$0.offset].x, particles[$0.offset].y))
            })
    }

    public init(nodes: [Node], edges: [Edge], width: Double = 444, height: Double = 214, seed: UInt64 = 1) {
        var seen = Set<String>()
        self.nodes = nodes.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        indices = Dictionary(uniqueKeysWithValues: self.nodes.enumerated().map { ($0.element.id, $0.offset) })
        let ids = Set(self.nodes.map(\.id))
        var edgeIDs = Set<String>()
        var pairs = Set<String>()
        self.edges = edges.filter { edge in
            guard !edge.id.isEmpty, ids.contains(edge.from), ids.contains(edge.to), edge.from != edge.to else {
                return false
            }
            let pair = [edge.from, edge.to].sorted().map { "\($0.utf8.count):\($0)" }.joined()
            guard !edgeIDs.contains(edge.id), !pairs.contains(pair) else { return false }
            edgeIDs.insert(edge.id)
            pairs.insert(pair)
            return true
        }
        self.width = Self.dimension(width)
        self.height = Self.dimension(height)
        particles = Array(repeating: Particle(x: 0, y: 0), count: self.nodes.count)
        shuffle(seed: seed)
    }
    private static func dimension(_ value: Double) -> Double { value.isFinite ? min(10_000, max(1, value)) : 1 }
    private static func random(_ state: inout UInt64) -> Double {
        state &+= 0x9e37_79b9_7f4a_7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return Double((value ^ (value >> 31)) >> 11) / 9_007_199_254_740_992
    }
    private func bounded(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(lower, upper), max(min(lower, upper), value))
    }
    private func clamped(_ point: UIChartVertex, index: Int) -> UIChartVertex {
        let radius = nodes[index].radius
        let pad = min(radius + 4, min(width, height) / 2)
        let right = max(pad, width - radius - min(70, width * 0.24))
        return UIChartVertex(
            bounded(point.x, lower: pad, upper: right), bounded(point.y, lower: pad, upper: max(pad, height - pad)))
    }
    public mutating func shuffle(seed: UInt64? = nil) {
        seedState = seed ?? (seedState &+ 0x9e37_79b9_7f4a_7c15)
        var rng = seedState
        for i in particles.indices {
            let angle = Double(i) * 2.39996 + (Self.random(&rng) - 0.5) * 0.4
            let radius = min(width, height) * 0.35 * sqrt((Double(i) + 0.5) / Double(max(1, nodes.count)))
            let p = clamped(UIChartVertex(width / 2 + cos(angle) * radius, height / 2 + sin(angle) * radius), index: i)
            particles[i] = Particle(x: p.x, y: p.y)
        }
        draggingID = nil
        hoveredID = nil
        selectedID = nil
        accumulator = 0
        temperature = nodes.isEmpty ? 0.02 : 1
    }
    public mutating func reheat(_ amount: Double = 0.4) {
        if amount.isFinite, !nodes.isEmpty { temperature = max(temperature, min(1, max(0.02, amount))) }
    }
    public mutating func resize(width: Double, height: Double) {
        let w = Self.dimension(width)
        let h = Self.dimension(height)
        guard w != self.width || h != self.height else { return }
        let sx = w / self.width
        let sy = h / self.height
        self.width = w
        self.height = h
        for i in particles.indices {
            let p = clamped(UIChartVertex(particles[i].x * sx, particles[i].y * sy), index: i)
            particles[i].x = p.x
            particles[i].y = p.y
            particles[i].vx = 0
            particles[i].vy = 0
        }
        dragOffset = UIChartVertex(dragOffset.x * sx, dragOffset.y * sy)
        reheat(0.3)
    }
    public func neighbours(of id: String) -> [String] {
        var adjacent = Set<String>()
        for edge in edges {
            if edge.from == id { adjacent.insert(edge.to) }
            if edge.to == id { adjacent.insert(edge.from) }
        }
        return nodes.compactMap { adjacent.contains($0.id) ? $0.id : nil }
    }
    public mutating func hover(_ id: String?) { hoveredID = id.flatMap { indices[$0] != nil ? $0 : nil } }
    public mutating func select(_ id: String?, toggle: Bool = false) {
        let valid = id.flatMap { indices[$0] != nil ? $0 : nil }
        selectedID = toggle && valid == selectedID ? nil : valid
    }
    public func summary(of id: String) -> String {
        guard let i = indices[id] else { return "Network graph" }
        let node = nodes[i]
        let neighbours = neighbours(of: id)
        let connected = neighbours.compactMap { indices[$0].map { nodes[$0].label } }.joined(separator: ", ")
        return node.label + ", " + node.group + ", \(neighbours.count) connection\(neighbours.count==1 ? "":"s")"
            + (connected.isEmpty ? "" : ". Connected to " + connected)
    }
    public static func canvas(in rect: Rect) -> Rect {
        Rect(rect.x, rect.y, max(0, rect.width), max(0, rect.height - 28))
    }
    public func point(for id: String, in rect: Rect) -> UIChartVertex? {
        guard let i = indices[id] else { return nil }
        let canvas = Self.canvas(in: rect)
        let p = particles[i]
        return UIChartVertex(canvas.x + p.x / width * canvas.width, canvas.y + p.y / height * canvas.height)
    }
    public func hit(x: Double, y: Double, in rect: Rect) -> String? {
        let canvas = Self.canvas(in: rect)
        guard x.isFinite, y.isFinite, canvas.contains(x, y), canvas.width > 0, canvas.height > 0 else { return nil }
        var nearest: String?
        var distance = Double.infinity
        for node in nodes {
            guard let p = point(for: node.id, in: rect) else { continue }
            let d = hypot(x - p.x, y - p.y)
            let ring = max(18, node.radius + 6)
            if d <= ring, d < distance {
                nearest = node.id
                distance = d
            }
        }
        return nearest
    }
    private func modelPoint(x: Double, y: Double, in rect: Rect) -> UIChartVertex? {
        let c = Self.canvas(in: rect)
        guard x.isFinite, y.isFinite, c.width > 0, c.height > 0 else { return nil }
        return UIChartVertex((x - c.x) / c.width * width, (y - c.y) / c.height * height)
    }
    @discardableResult public mutating func beginDrag(_ id: String, x: Double, y: Double, in rect: Rect) -> Bool {
        guard let i = indices[id], Self.canvas(in: rect).contains(x, y), let p = modelPoint(x: x, y: y, in: rect) else {
            return false
        }
        draggingID = id
        selectedID = id
        hoveredID = id
        dragOffset = UIChartVertex(particles[i].x - p.x, particles[i].y - p.y)
        particles[i].vx = 0
        particles[i].vy = 0
        reheat()
        return true
    }
    @discardableResult public mutating func drag(x: Double, y: Double, in rect: Rect) -> Bool {
        guard let id = draggingID, let i = indices[id], let p = modelPoint(x: x, y: y, in: rect) else { return false }
        let next = clamped(UIChartVertex(p.x + dragOffset.x, p.y + dragOffset.y), index: i)
        let changed = next.x != particles[i].x || next.y != particles[i].y
        particles[i].x = next.x
        particles[i].y = next.y
        particles[i].vx = 0
        particles[i].vy = 0
        reheat(0.3)
        return changed
    }
    public mutating func endDrag() {
        guard draggingID != nil else { return }
        draggingID = nil
        reheat(0.3)
    }

    /// A fixed 60Hz integrator makes the simulation deterministic across host frame rates.
    /// Reduce Motion computes the settled layout immediately instead of scheduling animation.
    @discardableResult public mutating func advance(delta: Double, reducedMotion: Bool = false) -> Bool {
        guard isAnimating else { return false }
        if reducedMotion {
            for _ in 0..<400 {
                if !isAnimating { break }
                tick()
            }
            temperature = 0.02
            accumulator = 0
            for i in particles.indices {
                particles[i].vx = 0
                particles[i].vy = 0
            }
            return true
        }
        guard delta.isFinite, delta > 0 else { return false }
        accumulator += min(0.1, delta)
        var changed = false
        while accumulator + 0.000000001 >= 1.0 / 60, isAnimating {
            accumulator = max(0, accumulator - 1.0 / 60)
            tick()
            changed = true
        }
        return changed
    }
    private mutating func tick() {
        let alpha = temperature
        for i in particles.indices {
            for j in particles.indices where j > i {
                var dx = particles[j].x - particles[i].x
                var dy = particles[j].y - particles[i].y
                if abs(dx) + abs(dy) < 0.0001 {
                    let angle = Double(i * 31 + j * 17)
                    dx = cos(angle) * 0.1
                    dy = sin(angle) * 0.1
                }
                let squared = max(1, dx * dx + dy * dy)
                let distance = sqrt(squared)
                let repulsion = 3200 / squared * alpha
                var fx = dx / distance * repulsion
                var fy = dy / distance * repulsion
                let separation = nodes[i].radius + nodes[j].radius + 24
                if distance < separation {
                    let collision = (separation - distance) / distance * 0.25
                    fx += dx * collision
                    fy += dy * collision
                }
                if abs(dy) < 18, abs(dx) < nodes[i].radius + nodes[j].radius + 65 {
                    fy += (dy >= 0 ? 1 : -1) * (18 - abs(dy)) * 0.15 * max(alpha, 0.3)
                }
                particles[i].vx -= fx
                particles[i].vy -= fy
                particles[j].vx += fx
                particles[j].vy += fy
            }
        }
        for edge in edges {
            guard let i = indices[edge.from], let j = indices[edge.to] else { continue }
            let dx = particles[j].x - particles[i].x
            let dy = particles[j].y - particles[i].y
            let d = max(0.01, hypot(dx, dy))
            let rest = min(92, min(width, height) * 0.43)
            let force = (d - rest) * 0.025 * alpha
            particles[i].vx += dx / d * force
            particles[i].vy += dy / d * force
            particles[j].vx -= dx / d * force
            particles[j].vy -= dy / d * force
        }
        for i in particles.indices {
            guard draggingID != nodes[i].id else {
                particles[i].vx = 0
                particles[i].vy = 0
                continue
            }
            particles[i].vx = (particles[i].vx + (width / 2 - 25 - particles[i].x) * 0.002 * alpha) * 0.82
            particles[i].vy = (particles[i].vy + (height / 2 - particles[i].y) * 0.01 * alpha) * 0.82
            let next = clamped(
                UIChartVertex(particles[i].x + particles[i].vx, particles[i].y + particles[i].vy), index: i)
            if next.x == particles[i].x { particles[i].vx = 0 }
            if next.y == particles[i].y { particles[i].vy = 0 }
            particles[i].x = next.x
            particles[i].y = next.y
        }
        temperature = max(0.02, alpha * 0.982)
        if temperature < 0.08, particles.allSatisfy({ abs($0.vx) + abs($0.vy) < 0.04 }) { temperature = 0.02 }
    }

    public func draw<L: ControlDrawing>(id: String, in rect: Rect, focused: Bool = false, into list: inout L) {
        let canvas = Self.canvas(in: rect)
        let active = activeID
        let near = Set(active.map { neighbours(of: $0) } ?? [])
        let description = active.map { summary(of: $0) } ?? "Network graph. \(nodes.count) nodes, \(edges.count) links."
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: description, help: "Arrow keys inspect nodes; Escape clears selection. Drag a node to move it.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        for edge in edges {
            guard let a = point(for: edge.from, in: rect), let b = point(for: edge.to, in: rect) else { continue }
            let lit = active == edge.from || active == edge.to
            list.commands.append(
                .line(
                    a.x, a.y, b.x, b.y, lit ? 1.8 : 1.2,
                    (lit ? Ink.muted : Ink.line).opacity(active == nil || lit ? 1 : 0.15)))
        }
        for node in nodes {
            guard let p = point(for: node.id, in: rect) else { continue }
            let lit = active == nil || active == node.id || near.contains(node.id)
            let opacity = lit ? 1.0 : 0.25
            let r = node.radius
            list.commands.append(.ellipse(Rect(p.x - r, p.y - r, r * 2, r * 2), node.color.opacity(opacity)))
            list.commands.append(
                .arc(
                    Rect(p.x - r, p.y - r, r * 2, r * 2), 0, Double.pi * 2, active == node.id ? 2 : 1,
                    active == node.id ? .text : .panel))
            list.text(
                node.label, p.x + r + 5, p.y - 7, min(70, max(0, canvas.x + canvas.width - p.x - r - 5)), size: 11,
                ink: .text.opacity(opacity))
            let ring = max(18, r + 6)
            let hit = Rect(p.x - ring, p.y - ring, ring * 2, ring * 2).clipped(to: canvas)
            list.hits.append(
                ControlRegion(
                    hit, .choose, id + ".node." + node.id,
                    accessibility: .init(
                        label: summary(of: node.id), role: .button, checked: selectedID == node.id, hidden: true)))
        }
        if focused { list.commands.append(.roundedStroke(canvas.inset(1), 5, 1.5, .accent)) }
        if let active, let i = indices[active] {
            let tip = Rect(rect.x + 6, canvas.y + canvas.height - 43, max(0, rect.width - 12), 39)
            list.commands.append(.rounded(tip, 5, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 5, 1, .line))
            list.text(nodes[i].label + " · " + nodes[i].group, tip.x + 7, tip.y + 4, tip.width - 14, size: 11)
            let names = neighbours(of: active).compactMap { indices[$0].map { nodes[$0].label } }.joined(
                separator: ", ")
            list.text(
                names.isEmpty ? "No connections" : "Connected: " + names, tip.x + 7, tip.y + 21, tip.width - 14,
                size: 10, ink: .muted)
        }
        list.text(
            "\(nodes.count) nodes · \(edges.count) links", rect.x, rect.y + rect.height - 21, rect.width, size: 10,
            ink: .muted)
        list.commands.append(.unclip)
    }
    public static func example() -> UINetworkGraph {
        let nodes: [Node] = [
            .init("app", "App", group: "Product", radius: 11), .init("web", "Web", group: "Product"),
            .init("mobile", "Mobile", group: "Product"),
            .init("api", "API", group: "Services", color: .success, radius: 10),
            .init("auth", "Auth", group: "Services", color: .success),
            .init("jobs", "Jobs", group: "Services", color: .success),
            .init("data", "Data", group: "Storage", color: .syntaxNumber, radius: 10),
            .init("cache", "Cache", group: "Storage", color: .syntaxNumber),
            .init("files", "Files", group: "Storage", color: .syntaxNumber),
        ]
        let pairs = [
            ("app", "web"), ("app", "mobile"), ("web", "api"), ("mobile", "api"), ("api", "auth"), ("api", "jobs"),
            ("api", "data"), ("jobs", "data"), ("api", "cache"), ("jobs", "files"), ("data", "files"),
        ]
        return UINetworkGraph(
            nodes: nodes, edges: pairs.enumerated().map { Edge("e\($0.offset)", from: $0.element.0, to: $0.element.1) })
    }
}
