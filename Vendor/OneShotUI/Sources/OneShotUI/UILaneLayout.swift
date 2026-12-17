import Foundation

/// The reusable shape consumed by layoutLanes (pinned lanes.tsx). A consumer's
/// actual row data remains its own value; layout never substitutes a fixture.
public protocol UILaneNode: Sendable {
    var id: String { get }
    var parents: [String] { get }
    var time: Double? { get }
    var group: String? { get }
}
extension UILaneNode {
    public var time: Double? { nil }
    public var group: String? { nil }
}
public struct UILaneItem<Content: Sendable>: UILaneNode {
    public let id: String, parents: [String], time: Double?, group: String?, content: Content
    public init(_ id: String, parents: [String] = [], time: Double? = nil, group: String? = nil, content: Content) {
        self.id = id
        self.parents = parents
        self.time = time
        self.group = group
        self.content = content
    }
}
public struct UILaneEdge: Sendable, Equatable {
    public enum Kind: Int, Sendable { case pass, merge, fork, missing }
    public enum Half: Int, Sendable { case top, bottom, full }
    public let fromLane, toLane: Int, kind: Kind, half: Half, color: Int, firstParent: Bool, child, parent: Int
}
private final class UILaneStore: Sendable {
    let edges: [Int32], edgeOffsets: [Int], children: [Int], childOffsets: [Int], flip: Bool, count: Int
    init(edges: [Int32], edgeOffsets: [Int], children: [Int], childOffsets: [Int], flip: Bool, count: Int) {
        self.edges = edges
        self.edgeOffsets = edgeOffsets
        self.children = children
        self.childOffsets = childOffsets
        self.flip = flip
        self.count = count
    }
    func index(_ row: Int) -> Int { flip && row >= 0 ? count - 1 - row : row }
    func readEdges(_ row: Int) -> [UILaneEdge] {
        var result: [UILaneEdge] = []
        for edge in edgeOffsets[row]..<edgeOffsets[row + 1] {
            let o = edge * 8
            let a = Int(edges[o])
            let b = Int(edges[o + 1])
            let half = UILaneEdge.Half(rawValue: Int(edges[o + 3]))!
            let shownHalf = flip && half != .full ? (half == .top ? UILaneEdge.Half.bottom : .top) : half
            result.append(
                .init(
                    fromLane: flip ? b : a, toLane: flip ? a : b, kind: .init(rawValue: Int(edges[o + 2]))!,
                    half: shownHalf, color: Int(edges[o + 4]), firstParent: edges[o + 5] == 1,
                    child: index(Int(edges[o + 6])), parent: index(Int(edges[o + 7]))))
        }
        return result
    }
    func readChildren(_ row: Int) -> [Int] {
        let values = children[childOffsets[row]..<childOffsets[row + 1]]
        return flip ? values.reversed().map(index) : Array(values)
    }
}
public struct UILaneRow<Node: UILaneNode>: Sendable {
    public let node: Node, index, lane, color: Int, parents: [Int]
    private let passRow: Int, store: UILaneStore
    fileprivate init(node: Node, index: Int, lane: Int, color: Int, parents: [Int], passRow: Int, store: UILaneStore) {
        self.node = node
        self.index = index
        self.lane = lane
        self.color = color
        self.parents = parents
        self.passRow = passRow
        self.store = store
    }
    /// Only visible/requested rows decode packed edge/CSR children storage.
    public var edges: [UILaneEdge] { store.readEdges(passRow) }
    public var children: [Int] { store.readChildren(passRow) }
}
public struct UILaneLayout<Node: UILaneNode>: Sendable {
    public enum Order: Sendable { case time, topological, input }
    public enum Direction: Sendable { case down, up }
    public struct Options: Sendable {
        public var order: Order?, direction: Direction, pin: [String], palette: [Ink], firstParentLanes: Bool
        public var pinStart: (@Sendable (String, [Node]) -> String?)?
        public var color: (@Sendable (String, [String]) -> Int)?
        public var laneGroup: (@Sendable (Node, Int, Node) -> String?)?
        public init(
            order: Order? = nil, direction: Direction = .down, pin: [String] = [], palette: [Ink] = UILanes.palette,
            firstParentLanes: Bool = true, pinStart: (@Sendable (String, [Node]) -> String?)? = nil,
            color: (@Sendable (String, [String]) -> Int)? = nil,
            laneGroup: (@Sendable (Node, Int, Node) -> String?)? = nil
        ) {
            self.order = order
            self.direction = direction
            self.pin = pin
            self.palette = palette.isEmpty ? UILanes.palette : palette
            self.firstParentLanes = firstParentLanes
            self.pinStart = pinStart
            self.color = color
            self.laneGroup = laneGroup
        }
    }
    public let rows: [UILaneRow<Node>], laneCount: Int, index: [String: Int], direction: Direction, palette: [Ink]
    public func rowOf(_ id: String) -> Int { index[id] ?? -1 }
    public func ancestry(of row: Int) -> Set<Int> {
        var marks = Set<Int>()
        var next = row
        while rows.indices.contains(next), marks.insert(next).inserted { next = rows[next].parents.first ?? -1 }
        return marks
    }
    /// Exact source lane assignment, including malformed cycles/missing links.
    /// One O(nodes × live lanes) pass; edges stay packed instead of per-row
    /// object trees so 50,000-row consumers render/decode a bounded viewport.
    public init(_ input: [Node], options: Options = .init()) {
        let order = options.order ?? (input.contains { $0.time != nil } ? .time : .input)
        let up = options.direction == .up
        var nodes: [Node] = []
        var byID: [String: Int] = [:]
        for node in input where byID[node.id] == nil {
            byID[node.id] = nodes.count
            nodes.append(node)
        }
        let n = nodes.count
        var inputParents = [[Int]](repeating: [], count: n)
        for i in nodes.indices {
            for id in nodes[i].parents {
                let parent = byID[id] ?? -1
                if parent == i || (parent >= 0 && inputParents[i].contains(parent)) { continue }
                inputParents[i].append(parent)
            }
        }
        func time(_ i: Int) -> Double {
            guard let value = nodes[i].time, value.isFinite else { return -.infinity }
            return value
        }
        func before(_ a: Int, _ b: Int) -> Bool {
            if order == .input { return up ? a > b : a < b }
            let ta = time(a)
            let tb = time(b)
            return ta != tb ? ta > tb : nodes[a].id.utf16.lexicographicallyPrecedes(nodes[b].id.utf16)
        }
        var waiting = [Int](repeating: 0, count: n)
        for parents in inputParents { for parent in parents where parent >= 0 { waiting[parent] += 1 } }
        var ready: [Int] = []
        var stack: [Int] = []
        var sequence: [Int] = []
        func pushHeap(_ value: Int) {
            ready.append(value)
            var i = ready.count - 1
            while i > 0 {
                let p = (i - 1) / 2
                if !before(ready[i], ready[p]) { break }
                ready.swapAt(i, p)
                i = p
            }
        }
        func popHeap() -> Int {
            let first = ready[0]
            let last = ready.removeLast()
            if !ready.isEmpty {
                ready[0] = last
                var i = 0
                while true {
                    let l = i * 2 + 1
                    let r = l + 1
                    var m = i
                    if l < ready.count, before(ready[l], ready[m]) { m = l }
                    if r < ready.count, before(ready[r], ready[m]) { m = r }
                    if m == i { break }
                    ready.swapAt(i, m)
                    i = m
                }
            }
            return first
        }
        var roots = nodes.indices.filter { waiting[$0] == 0 }
        if order == .topological {
            roots.sort { before($1, $0) }
            stack = roots
        } else {
            for root in roots { pushHeap(root) }
        }
        while order == .topological ? !stack.isEmpty : !ready.isEmpty {
            let row = order == .topological ? stack.removeLast() : popHeap()
            sequence.append(row)
            for parent in inputParents[row] where parent >= 0 {
                waiting[parent] -= 1
                if waiting[parent] == 0 { if order == .topological { stack.append(parent) } else { pushHeap(parent) } }
            }
        }
        if sequence.count < n {
            let placed = Set(sequence)
            var rest = nodes.indices.filter { !placed.contains($0) }
            rest.sort(by: before)
            sequence.append(contentsOf: rest)
        }
        var rowOfInput = [Int](repeating: 0, count: n)
        for (row, i) in sequence.enumerated() { rowOfInput[i] = row }
        let ordered = sequence.map { nodes[$0] }
        var parentRows: [[Int]] = []
        for i in sequence { parentRows.append(inputParents[i].map { $0 < 0 ? -1 : rowOfInput[$0] }) }
        var passIndex: [String: Int] = [:]
        for (row, node) in ordered.enumerated() { passIndex[node.id] = row }
        var pinned: [String] = []
        var pinnedLane = [Int](repeating: -1, count: n)
        for group in options.pin {
            let start: Int
            if let pinStart = options.pinStart {
                start = pinStart(group, ordered).flatMap { passIndex[$0] } ?? -1
            } else {
                start = ordered.firstIndex { $0.group == group } ?? -1
            }
            guard start >= 0 else { continue }
            let k = pinned.count
            pinned.append(group)
            var row = start
            while row >= 0, pinnedLane[row] < 0 {
                pinnedLane[row] = k
                let next = parentRows[row].first ?? -1
                row = next > row ? next : -1
            }
        }
        func hue(_ group: String) -> Int {
            options.color?(group, pinned) ?? UILanes.color(group, pinned: pinned, paletteSize: options.palette.count)
        }
        var lanes = pinned.map { Lane(color: hue($0)) }
        var widest = pinned.count - 1
        let reserved = pinned.count
        func find(_ row: Int, first: Bool = false) -> Int {
            lanes.firstIndex { $0.waitsFor == row && (!first || $0.first) } ?? -1
        }
        func free(notFreedAt: Int = -2) -> Int {
            if let k = lanes.indices.first(where: {
                $0 >= reserved && lanes[$0].waitsFor == -1 && lanes[$0].freedAt != notFreedAt
            }) {
                return k
            }
            lanes.append(Lane())
            return lanes.count - 1
        }
        var laneOf = [Int](repeating: 0, count: n)
        var colorOf = laneOf
        var edgeOffsets = [Int](repeating: 0, count: n + 1)
        var packed: [Int32] = []
        func edge(
            _ from: Int, _ to: Int, _ kind: UILaneEdge.Kind, _ half: UILaneEdge.Half, _ color: Int, _ first: Bool,
            _ child: Int, _ parent: Int
        ) {
            packed.append(contentsOf: [
                Int32(clamping: from), Int32(clamping: to), Int32(kind.rawValue), Int32(half.rawValue),
                Int32(clamping: color), first ? 1 : 0, Int32(clamping: child), Int32(clamping: parent),
            ])
        }
        for row in 0..<n {
            let node = ordered[row]
            edgeOffsets[row] = packed.count / 8
            let pin = pinnedLane[row]
            let waiting = find(row)
            let firstLine = options.firstParentLanes ? find(row, first: true) : -1
            let lane: Int
            if pin >= 0, lanes[pin].waitsFor == -1 || lanes[pin].waitsFor == row {
                lane = pin
            } else if waiting >= 0 {
                lane = firstLine >= 0 ? firstLine : waiting
            } else {
                lane = free()
            }
            let own = lanes[lane]
            let color: Int
            if lane < reserved {
                color = own.color
            } else if let group = node.group {
                color = hue(group)
            } else {
                color = own.waitsFor == row ? own.color : hue(node.id)
            }
            for k in lanes.indices {
                let line = lanes[k]
                if line.waitsFor == -1 { continue }
                if line.waitsFor != row {
                    edge(k, k, .pass, .full, line.color, line.first, line.from, line.waitsFor)
                    continue
                }
                edge(
                    k, lane, k == lane ? .pass : (line.first ? .fork : .merge), .top, line.color, line.first, line.from,
                    row)
                lanes[k].waitsFor = -1
                lanes[k].freedAt = row
            }
            for (i, parent) in parentRows[row].enumerated() {
                let first = i == 0
                if parent < 0 || parent <= row {
                    edge(lane, lane, .missing, .bottom, color, first, row, -1)
                } else if first {
                    lanes[lane].open(parent: parent, child: row, color: color, first: true)
                    edge(lane, lane, .pass, .bottom, color, true, row, parent)
                } else {
                    var k = find(parent)
                    if k < 0 {
                        k = free(notFreedAt: row)
                        let p = ordered[parent]
                        let group = options.laneGroup?(node, i, p) ?? p.group ?? p.id
                        lanes[k].open(parent: parent, child: row, color: hue(group), first: false)
                    }
                    edge(lane, k, .merge, .bottom, lanes[k].color, false, row, parent)
                }
            }
            widest = max(widest, lanes.count - 1)
            while lanes.count > reserved, lanes.last?.waitsFor == -1 { lanes.removeLast() }
            laneOf[row] = lane
            colorOf[row] = color
        }
        edgeOffsets[n] = packed.count / 8
        var childOffsets = [Int](repeating: 0, count: n + 1)
        for parents in parentRows { for p in parents where p >= 0 { childOffsets[p + 1] += 1 } }
        for row in 0..<n { childOffsets[row + 1] += childOffsets[row] }
        var children = [Int](repeating: 0, count: childOffsets[n])
        var next = Array(childOffsets.prefix(n))
        for (row, parents) in parentRows.enumerated() {
            for p in parents where p >= 0 {
                children[next[p]] = row
                next[p] += 1
            }
        }
        let store = UILaneStore(
            edges: packed, edgeOffsets: edgeOffsets, children: children, childOffsets: childOffsets, flip: up, count: n)
        var result: [UILaneRow<Node>] = []
        result.reserveCapacity(n)
        let passRows = up ? Array((0..<n).reversed()) : Array(0..<n)
        for pass in passRows {
            let index = up ? n - 1 - pass : pass
            let parents = parentRows[pass].map { up && $0 >= 0 ? n - 1 - $0 : $0 }
            result.append(
                .init(
                    node: ordered[pass], index: index, lane: laneOf[pass], color: colorOf[pass], parents: parents,
                    passRow: pass, store: store))
        }
        rows = result
        index = Dictionary(uniqueKeysWithValues: result.map { ($0.node.id, $0.index) })
        laneCount = n > 0 ? widest + 1 : 0
        direction = options.direction
        palette = options.palette
    }
    private struct Lane {
        var waitsFor = -1, from = -1, color = 0, first = true, freedAt = -1
        init(color: Int = 0) { self.color = color }
        mutating func open(parent: Int, child: Int, color: Int, first: Bool) {
            waitsFor = parent
            from = child
            self.color = color
            self.first = first
        }
    }
}
public enum UILanes {
    public static let palette: [Ink] = [
        .accent, .success, .warning, .syntaxNumber, .danger, .syntaxString, .accent, .syntaxNumber,
    ]
    /// FNV-1a over UTF-16, exactly JS charCodeAt/Math.imul (not UTF-8).
    public static func hash(_ text: String) -> UInt32 {
        var h: UInt32 = 0x811c_9dc5
        for unit in text.utf16 {
            h ^= UInt32(unit)
            h = h &* 0x0100_0193
        }
        return h
    }
    public static func color(_ group: String, pinned: [String], paletteSize: Int = 8) -> Int {
        let count = max(1, paletteSize)
        if let k = pinned.firstIndex(of: group) { return k % count }
        let free = count - min(pinned.count, count - 1)
        return count - free + Int(hash(group) % UInt32(free))
    }
    public static func gutterWidth(laneCount: Int, laneWidth: Double = 14, cap: Int = Int.max) -> Double {
        max(28, 8 + Double(min(laneCount, max(0, cap)) + (laneCount > cap ? 1 : 0)) * laneWidth)
    }
}
