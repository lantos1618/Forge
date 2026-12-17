import Foundation

/// Finite caller-clocked poses from StateMachine's source motion.g,
/// motion.span and AnimatePresence. Geometry is never rebuilt by this owner.
/// spring(bounce,duration) uses helpers.tsx's exact 33 rounded samples.
public struct UIWorkflowMachinesMotion: Sendable {
    public struct Pose: Sendable, Equatable {
        public let opacity, scale, offsetY: Double
        public init(opacity: Double = 1, scale: Double = 1, offsetY: Double = 0) {
            self.opacity = opacity
            self.scale = scale
            self.offsetY = offsetY
        }
    }
    public struct NodeInput: Sendable {
        public let id: String, inView: Bool, count: Int
        public init(_ id: String, inView: Bool, count: Int) {
            self.id = id
            self.inView = inView
            self.count = count
        }
    }
    public struct NodePose: Sendable, Equatable { public let opacity, activeLevel: Double, count: Int }
    public struct Row: Sendable {
        public let item: UIWorkflowMachinesState.Log, pose: Pose, exiting: Bool
    }
    private struct Node: Sendable {
        var entered = false, began: Double?, active = UIFeedbackValue(0), count = 0, index = 0
    }
    private struct QueueBadge: Sendable {
        let began: Double
        var settled: Bool
    }
    private struct LogRow: Sendable {
        var item: UIWorkflowMachinesState.Log, fromY: Double, toY: Double, fromOpacity: Double, toOpacity: Double,
            began: Double, settled: Bool, exiting: Bool
        func pose(at time: Double) -> Pose {
            let f = settled ? 1 : UIWorkflowMachinesMotion.spring((time - began) / 0.3, bounce: 0.2)
            return .init(
                opacity: min(1, max(0, fromOpacity + (toOpacity - fromOpacity) * f)), offsetY: fromY + (toY - fromY) * f
            )
        }
    }
    private var nodes: [String: Node] = [:], badges: [Int: QueueBadge] = [:], logRows: [Int: LogRow] = [:],
        logOrder: [Int] = []
    private var time = 0.0, visible = false, reduced = false
    public init() {}
    public mutating func resetNodes() { nodes = [:] }
    public func node(_ id: String) -> NodePose {
        guard let node = nodes[id] else { return .init(opacity: reduced ? 1 : 0, activeLevel: 0, count: 0) }
        let opacity: Double
        if reduced {
            opacity = 1
        } else if let began = node.began {
            let p = (time - began - Double(node.index) * 0.03) / 0.35
            opacity = Self.bezier(p, x1: 0.22, y1: 1, x2: 0.36, y2: 1)
        } else {
            opacity = node.entered ? 1 : 0
        }
        return .init(opacity: opacity, activeLevel: node.active.value, count: node.count)
    }
    public func queue(_ id: Int) -> Pose {
        guard let badge = badges[id], !badge.settled else { return .init() }
        let fraction = Self.spring((time - badge.began) / 0.3, bounce: 0.4)
        return .init(opacity: min(1, max(0, fraction)), scale: 0.8 + 0.2 * fraction)
    }
    /// Active five rows followed by at most five exiting rows, all clipped by
    /// the StateMachine's fixed 96px log region at draw time.
    public var rows: [Row] {
        logOrder.compactMap { key in
            logRows[key].map { .init(item: $0.item, pose: $0.pose(at: time), exiting: $0.exiting) }
        }
    }
    public var nextDeadline: Double? {
        guard visible, !reduced else { return nil }
        var deadlines: [Double] = []
        for node in nodes.values {
            if let began = node.began {
                let end = began + Double(node.index) * 0.03 + 0.35
                if end > time { deadlines.append(end) }
            }
            if let end = node.active.deadline, end > time { deadlines.append(end) }
        }
        for badge in badges.values where !badge.settled && badge.began + 0.3 > time {
            deadlines.append(badge.began + 0.3)
        }
        for row in logRows.values where !row.settled && row.began + 0.3 > time { deadlines.append(row.began + 0.3) }
        return deadlines.min()
    }
    public var isAnimating: Bool { nextDeadline != nil }
    public mutating func update(
        nodes input: [NodeInput], queue: [Int], logs: [UIWorkflowMachinesState.Log], at time: Double, visible: Bool,
        reducedMotion: Bool
    ) {
        guard time.isFinite, time >= self.time else { return }
        self.time = time
        self.visible = visible
        reduced = reducedMotion
        let snap = !visible || reducedMotion
        let ids = Set(input.map(\.id))
        nodes = nodes.filter { ids.contains($0.key) }
        for (index, value) in input.enumerated() {
            let isNew = nodes[value.id] == nil
            var node = nodes[value.id] ?? Node()
            node.index = index
            node.count = value.count
            node.active.retarget(
                value.count > 0 ? 1 : 0, at: time, duration: 0.25, curve: .standard, snap: snap || isNew)
            if snap {
                if node.entered || reducedMotion && value.inView {
                    node.entered = true
                    node.began = nil
                }
            } else if !node.entered && value.inView {
                node.entered = true
                node.began = time
            }
            if let began = node.began, time >= began + Double(index) * 0.03 + 0.35 { node.began = nil }
            nodes[value.id] = node
        }
        let queued = Set(queue)
        badges = badges.filter { queued.contains($0.key) }
        for id in queue {
            if badges[id] == nil { badges[id] = .init(began: time, settled: snap) }
            if snap || time >= badges[id]!.began + 0.3 { badges[id]?.settled = true }
        }
        if logs.isEmpty {
            logRows = [:]
            logOrder = []
            return
        }
        let initial = logRows.isEmpty
        let wanted = Set(logs.map(\.sequence))
        for key in Array(logRows.keys) {
            guard var row = logRows[key] else { continue }
            if row.exiting, snap || time >= row.began + 0.3 {
                logRows.removeValue(forKey: key)
                continue
            }
            if !wanted.contains(key), !row.exiting {
                let pose = row.pose(at: time)
                row.fromY = pose.offsetY
                row.toY = pose.offsetY
                row.fromOpacity = pose.opacity
                row.toOpacity = 0
                row.began = time
                row.settled = false
                row.exiting = true
                if snap { logRows.removeValue(forKey: key) } else { logRows[key] = row }
            }
        }
        for (index, item) in logs.prefix(5).enumerated() {
            let target = Double(index) * 19
            if var row = logRows[item.sequence] {
                if row.toY != target || row.exiting {
                    let pose = row.pose(at: time)
                    row.fromY = pose.offsetY
                    row.fromOpacity = pose.opacity
                    row.toY = target
                    row.toOpacity = 1
                    row.began = time
                    row.settled = snap
                    row.exiting = false
                } else if snap || time >= row.began + 0.3 {
                    row.fromY = target
                    row.toY = target
                    row.fromOpacity = 1
                    row.toOpacity = 1
                    row.settled = true
                }
                row.item = item
                logRows[item.sequence] = row
            } else {
                logRows[item.sequence] = .init(
                    item: item, fromY: target - 6, toY: target, fromOpacity: 0, toOpacity: 1, began: time,
                    settled: snap || initial, exiting: false)
            }
        }
        let exits = logRows.filter { $0.value.exiting }.keys.sorted(by: >).prefix(5)
        logOrder = logs.prefix(5).map(\.sequence) + Array(exits)
        let keep = Set(logOrder)
        logRows = logRows.filter { keep.contains($0.key) }
    }
    private static let queueSpring = UISpringCurve(0.4), logSpring = UISpringCurve(0.2)
    static func spring(_ input: Double, bounce: Double) -> Double {
        (bounce == 0.4 ? queueSpring : logSpring).value(input)
    }
    static func bezier(_ input: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        UIFeedbackCurve.bezier(input, x1, y1, x2, y2)
    }
}
