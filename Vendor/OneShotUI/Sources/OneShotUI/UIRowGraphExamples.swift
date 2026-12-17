import Foundation

public struct UIChatBranchMessage: Sendable, Equatable {
    public enum Part: Sendable, Equatable {
        case text(String)
        case tool(name: String, arguments: String, result: String)
    }
    public var id, role: String, parts: [Part], parentID: String?, parents: [String]?
    public init(id: String, role: String, text: String, parentID: String? = nil, parents: [String]? = nil) {
        self.id = id
        self.role = role
        parts = [.text(text)]
        self.parentID = parentID
        self.parents = parents
    }
    public init(id: String, role: String, parts: [Part], parentID: String? = nil, parents: [String]? = nil) {
        self.id = id
        self.role = role
        self.parts = parts
        self.parentID = parentID
        self.parents = parents
    }
    public var parentIDs: [String] { parents ?? parentID.map { [$0] } ?? [] }
    public var text: String {
        parts.compactMap {
            if case .text(let text) = $0 { return text }
            return nil
        }.joined(separator: "\n")
    }
}
public struct UIChatBranchNode: UILaneNode {
    public let message: UIChatBranchMessage, siblings: [String]
    public var id: String { message.id }
    public var parents: [String] { message.parentIDs }
    public var group: String? { siblings.count > 1 && siblings.first != id ? "branch:" + id : nil }
}
public struct UIChatBranchGraph: Sendable {
    public let nodes: [UIChatBranchNode], active: Set<String>, children: [String: [String]]
    public init(messages: [UIChatBranchMessage], leaf: String?) {
        var children: [String: [String]] = [:]
        var by: [String: UIChatBranchMessage] = [:]
        for message in messages {
            by[message.id] = message
            for parent in message.parentIDs { children[parent, default: []].append(message.id) }
        }
        self.children = children
        nodes = messages.map { m in
            let parents = m.parentIDs
            let siblings =
                parents.count == 1 ? (children[parents[0]] ?? [m.id]).filter { by[$0]?.role == m.role } : [m.id]
            return .init(message: m, siblings: siblings)
        }
        var active = Set<String>()
        var stack = leaf.flatMap { by[$0] != nil ? [$0] : nil } ?? []
        while let id = stack.popLast() {
            guard active.insert(id).inserted, let message = by[id] else { continue }
            stack.append(contentsOf: message.parentIDs.filter { by[$0] != nil })
        }
        self.active = active
    }
    public func leaf(below id: String) -> String {
        var next = id
        for _ in 0..<10_000 {
            guard let last = children[next]?.last else { return next }
            next = last
        }
        return next
    }
    public static func fork(_ messages: [UIChatBranchMessage], of id: String, with message: UIChatBranchMessage)
        -> [UIChatBranchMessage]
    {
        guard let original = messages.first(where: { $0.id == id }) else { return messages }
        var message = message
        message.parents = original.parents
        message.parentID = original.parentID
        return messages + [message]
    }
}
public struct UIChatBranches: Sendable {
    public private(set) var messages: [UIChatBranchMessage], leaf: String, branches: UIChatBranchGraph,
        graph: UILaneGraph<UIChatBranchNode>, collapseOthers = false
    private(set) var revision = 0
    public init(messages: [UIChatBranchMessage]) {
        self.messages = messages
        leaf = messages.last?.id ?? ""
        branches = UIChatBranchGraph(messages: messages, leaf: leaf)
        let leaf = leaf
        graph = UILaneGraph(
            layout: UILaneLayout(
                branches.nodes,
                options: .init(order: .input, direction: .up, pin: ["active"], pinStart: { _, _ in leaf })),
            selected: leaf.isEmpty ? [] : [leaf], activation: .intent, anchor: .end)
    }
    private mutating func rebuild(at time: Double) {
        revision += 1
        branches = UIChatBranchGraph(messages: messages, leaf: leaf)
        let leaf = leaf
        graph.replace(
            layout: UILaneLayout(
                branches.nodes,
                options: .init(order: .input, direction: .up, pin: ["active"], pinStart: { _, _ in leaf })), at: time)
        graph.synchronizeSelection(leaf.isEmpty ? [] : [leaf])
    }
    public mutating func continueBranch(_ id: String, at time: Double) {
        guard time.isFinite, time >= graph.lastTime, messages.contains(where: { $0.id == id }) else { return }
        leaf = branches.leaf(below: id)
        rebuild(at: time)
    }
    public mutating func switchSibling(of id: String, direction: Int, at time: Double) {
        guard let node = branches.nodes.first(where: { $0.id == id }), let k = node.siblings.firstIndex(of: id) else {
            return
        }
        let next = k + (direction < 0 ? -1 : 1)
        guard node.siblings.indices.contains(next) else { return }
        continueBranch(node.siblings[next], at: time)
    }
    public mutating func fork(
        of id: String, message: UIChatBranchMessage, reply: UIChatBranchMessage? = nil, at time: Double
    ) {
        guard time.isFinite, time >= graph.lastTime else { return }
        let next = UIChatBranchGraph.fork(messages, of: id, with: message)
        guard next.count > messages.count else { return }
        messages = next
        if let reply { messages.append(reply) }
        leaf = reply?.id ?? message.id
        rebuild(at: time)
    }
    public mutating func setCollapseOthers(_ collapse: Bool) {
        if collapse != collapseOthers {
            collapseOthers = collapse
            revision += 1
        }
    }
    public mutating func editGraph(_ action: (inout UILaneGraph<UIChatBranchNode>) -> Void, at time: Double)
        -> [UILaneGraph<UIChatBranchNode>.Effect]
    {
        guard time.isFinite, time >= graph.lastTime else { return [] }
        action(&graph)
        var output: [UILaneGraph<UIChatBranchNode>.Effect] = []
        for effect in graph.takeEffects() {
            if case .activated(let id, _) = effect { continueBranch(id, at: time) } else { output.append(effect) }
        }
        return output
    }
    public func collapsed(_ id: String) -> Bool { collapseOthers && !branches.active.contains(id) }
}
public struct UIAgentLaneStep: UILaneNode, Sendable {
    public enum Status: String, Sendable { case done, active, failed, pending }
    public let id, name: String, tool: String?, status: Status, milliseconds: Double?, parents: [String], note: String?
    public init(
        id: String, name: String, tool: String? = nil, status: Status, milliseconds: Double? = nil,
        after: [String] = [], note: String? = nil
    ) {
        self.id = id
        self.name = name
        self.tool = tool
        self.status = status
        self.milliseconds = milliseconds
        parents = after
        self.note = note
    }
}
public struct UIDependencyLanePackage: UILaneNode, Sendable {
    public let name, version: String, size: Int, parents: [String]
    public var id: String { name }
    public init(name: String, version: String, size: Int, dependencies: [String]) {
        self.name = name
        self.version = version
        self.size = size
        parents = dependencies
    }
}
