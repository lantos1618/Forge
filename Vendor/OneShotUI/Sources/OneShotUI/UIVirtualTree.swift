import Foundation

/// TreeView's virtual branch (layout.tsx, oneshot-ui 0.13). Documents are
/// indexed once; an open-set change rebuilds the visible index and prefix sums.
/// Preparing a scrolled frame and drawing it never walk the document.
public struct UIVirtualTree: Sendable {
    public struct Node: Sendable, Equatable {
        public let id, label: String, size: String?, icon: IconName?, children: [Node]?
        public init(_ id: String, _ label: String, size: String? = nil, icon: IconName? = nil, children: [Node]? = nil)
        {
            self.id = id
            self.label = label
            self.size = size
            self.icon = icon
            self.children = children
        }
    }
    public struct Entry: Sendable {
        public let id, label, count: String, icon: IconName?, parent: Int?, depth, position, siblings: Int,
            folder: Bool, path: [Int], rails: [Bool]
        public fileprivate(set) var end: Int
    }
    public enum Issue: Sendable, Equatable {
        case duplicateID(String)
        case depthLimit(String)
        case nodeLimit
    }
    public struct Document: Sendable {
        public let entries: [Entry], index: [String: Int], folderIDs: Set<String>, issues: [Issue]
        public init(_ nodes: [Node]) {
            enum Work {
                case node(Node, Int?, Int, Int, Int, [Int], [Bool])
                case end(Int)
            }
            var work = nodes.enumerated().reversed().map {
                Work.node($0.element, nil, 0, $0.offset + 1, nodes.count, [], [])
            }
            var entries: [Entry] = []
            var index: [String: Int] = [:]
            var folders: Set<String> = []
            var issues: [Issue] = []
            while let next = work.popLast() {
                switch next {
                case .end(let i): entries[i].end = entries.count
                case .node(let n, let parent, let depth, let pos, let count, let path, let rails):
                    guard entries.count < 50_000 else {
                        issues.append(.nodeLimit)
                        work = []
                        continue
                    }
                    guard depth < 128 else {
                        issues.append(.depthLimit(n.id))
                        continue
                    }
                    guard index[n.id] == nil else {
                        issues.append(.duplicateID(n.id))
                        continue
                    }
                    let i = entries.count
                    let own = rails + [pos < count]
                    index[n.id] = i
                    entries.append(
                        Entry(
                            id: n.id, label: n.label, count: n.children.map { String($0.count) } ?? n.size ?? "",
                            icon: n.icon, parent: parent, depth: depth, position: pos, siblings: count,
                            folder: n.children != nil, path: path, rails: own, end: i + 1))
                    work.append(.end(i))
                    if let children = n.children {
                        folders.insert(n.id)
                        for (j, child) in children.enumerated().reversed() {
                            work.append(.node(child, i, depth + 1, j + 1, children.count, path + [i], own))
                        }
                    }
                }
            }
            // A node-limit exit may have outstanding close markers.
            for i in entries.indices.reversed() {
                if let p = entries[i].parent { entries[p].end = max(entries[p].end, entries[i].end) }
            }
            self.entries = entries
            self.index = index
            folderIDs = folders
            self.issues = issues
        }
    }
    public enum Key: Sendable { case up, down, left, right, home, end, pageUp, pageDown, enter }
    public enum Effect: Sendable, Equatable {
        case focus(String)
        case announce(String)
        case opened(id: String, label: String)
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal, containedVertical,
            containedHorizontal: Double
        public var handled: Bool {
            consumedVertical != 0 || consumedHorizontal != 0 || containedVertical != 0 || containedHorizontal != 0
        }
        public init(
            consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
            remainderHorizontal: Double = 0, containedVertical: Double = 0, containedHorizontal: Double = 0
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
            self.containedVertical = containedVertical
            self.containedHorizontal = containedHorizontal
        }
    }
    public let document: Document, compact: Bool, lines: Bool, ariaLabel: String
    public private(set) var expanded: Set<String>, selectedID: String?, focusedID: String?
    private(set) var hotOwner: String?, lastTime = 0.0, visible = false, reducedMotion = false, isDisposed = false,
        scrollY = 0.0
    public private(set) var rowHeight: Double
    private(set) var flattenRevision = 0, prefixRevision = 0, mountRevision = 0
    private(set) var visibleIndices: [Int] = [], visibleIndex: [String: Int] = [:], starts: [Double] = [0],
        mountedPositions: [Int] = []
    private(set) var bounds = Rect(0, 0, 0, 0), clip = Rect(0, 0, 0, 0), pageViewportHeight = 0.0
    var effects: [Effect] = []
    private struct Rotation: Sendable { let from, to, start: Double }
    private var rotations: [String: Rotation] = [:]
    public init(
        document: Document, defaultExpanded: Set<String> = [], compact: Bool = false, lines: Bool = false,
        ariaLabel: String = "Files"
    ) {
        self.document = document
        expanded = defaultExpanded.intersection(document.folderIDs)
        self.compact = compact
        self.lines = lines
        self.ariaLabel = ariaLabel
        selectedID = document.entries.first?.id
        rowHeight = compact ? 24 : 28
        rebuildVisible()
    }
    public init(
        nodes: [Node], defaultExpanded: Set<String> = [], compact: Bool = false, lines: Bool = false,
        ariaLabel: String = "Files"
    ) {
        self.init(
            document: Document(nodes), defaultExpanded: defaultExpanded, compact: compact, lines: lines,
            ariaLabel: ariaLabel)
    }
    public var totalHeight: Double { starts.last ?? 0 }
    public var maximumScroll: Double { max(0, totalHeight - bounds.height) }
    public var tabStopID: String? {
        selectedID.flatMap { visibleIndex[$0] != nil ? $0 : nil }
            ?? visibleIndices.first.map { document.entries[$0].id }
    }
    public var mountedNodeIDs: [String] { mountedPositions.map { document.entries[visibleIndices[$0]].id } }
    public var visibleNodeIDs: [String] { visibleIndices.map { document.entries[$0].id } }
    public var isAnimating: Bool { visible && !rotations.isEmpty }
    public var preferredFrameInterval: Double { 1 / (rowHeight == 36 ? 30 : 60) }
    public var nextDeadline: Double? {
        guard isAnimating, let end = rotations.values.map({ $0.start + 0.25 }).min() else { return nil }
        return max(lastTime, min(lastTime + preferredFrameInterval, end))
    }
    public func accepts(_ now: Double) -> Bool { !isDisposed && now.isFinite && now >= lastTime }
    public static func valid(_ r: Rect) -> Bool {
        r.isFinite && r.width >= 0 && r.height >= 0 && r.width <= 1_000_000
            && r.height <= 1_000_000
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    /// Permanent native-owner disposal differs from temporarily hiding a card.
    /// Drop queued focus/open effects before any host can deliver them later.
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        isDisposed = true
        visible = false
        focusedID = nil
        hotOwner = nil
        rotations = [:]
        effects = []
        mountedPositions = []
        bounds = Rect(0, 0, 0, 0)
        clip = Rect(0, 0, 0, 0)
        pageViewportHeight = 0
    }
    private mutating func rebuildVisible() {
        visibleIndices = []
        visibleIndex = [:]
        var i = 0
        while i < document.entries.count {
            let e = document.entries[i]
            visibleIndex[e.id] = visibleIndices.count
            visibleIndices.append(i)
            i = e.folder && !expanded.contains(e.id) ? e.end : i + 1
        }
        flattenRevision += 1
        rebuildPrefix()
    }
    private mutating func rebuildPrefix() {
        starts = (0...visibleIndices.count).map { Double($0) * rowHeight }
        prefixRevision += 1
        scrollY = min(maximumScroll, max(0, scrollY))
        updateMounted()
    }
    private mutating func updateMounted() {
        var mounted: [Int] = []
        if visible, !visibleIndices.isEmpty, bounds.height > 0, clip.width > 0, clip.height > 0 {
            // Exact source six-row overscan; the selected row is retained even
            // after wheel scrolling, for roving focus and accessibility.
            let first = max(0, min(visibleIndices.count - 1, Int(floor(scrollY / rowHeight))))
            let last = max(
                first, min(visibleIndices.count - 1, Int(ceil((scrollY + pageViewportHeight) / rowHeight)) - 1))
            mounted = Array(max(0, first - 6)...min(visibleIndices.count - 1, last + 6))
            if let selectedID, let p = visibleIndex[selectedID], !mounted.contains(p) {
                mounted.append(p)
                mounted.sort()
            }
        }
        if mounted != mountedPositions {
            mountedPositions = mounted
            mountRevision += 1
        }
    }
    public mutating func prepare(
        in bounds: Rect, viewport: Rect, at now: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false, pageViewportHeight: Double? = nil
    ) {
        guard accepts(now), Self.valid(bounds), Self.valid(viewport),
            pageViewportHeight.map({ $0.isFinite && $0 >= 0 && $0 <= 1_000_000 }) ?? true
        else { return }
        lastTime = now
        self.bounds = bounds
        self.pageViewportHeight = pageViewportHeight ?? bounds.height
        clip = bounds.clipped(to: viewport)
        visible = available && clip.width > 0 && clip.height > 0
        self.reducedMotion = reducedMotion
        if !visible || reducedMotion {
            rotations = [:]
            hotOwner = nil
        } else {
            rotations = rotations.filter { now - $0.value.start < 0.25 }
        }
        let height = coarse ? 36.0 : compact ? 24.0 : 28.0
        if height != rowHeight {
            rowHeight = height
            rebuildPrefix()
        } else {
            scrollY = min(maximumScroll, max(0, scrollY))
            updateMounted()
        }
        if !visible { focusedID = nil }
    }
    public func rowID(_ id: String, prefix: String = "tree") -> String { prefix + ".row." + id }
    public func lineID(owner: String, row: String, prefix: String = "tree") -> String {
        prefix + ".line." + String(owner.utf8.count) + ":" + owner + row
    }
    public func row(for value: String, prefix: String = "tree") -> String? {
        let p = prefix + ".row."
        guard value.hasPrefix(p) else { return nil }
        let id = String(value.dropFirst(p.count))
        return visibleIndex[id] != nil ? id : nil
    }
    public func rect(for id: String) -> Rect? {
        guard let p = visibleIndex[id] else { return nil }
        return Rect(bounds.x, bounds.y + starts[p] - scrollY, bounds.width, rowHeight)
    }
    private mutating func reveal(_ id: String) {
        guard let p = visibleIndex[id] else { return }
        let y = starts[p]
        if y < scrollY {
            scrollY = y
        } else if y + rowHeight > scrollY + bounds.height {
            scrollY = y + rowHeight - bounds.height
        }
        scrollY = min(maximumScroll, max(0, scrollY))
        updateMounted()
    }
    private mutating func select(_ id: String, prefix: String) {
        guard visibleIndex[id] != nil else { return }
        selectedID = id
        reveal(id)
        effects.append(.focus(rowID(id, prefix: prefix)))
    }
    private mutating func fold(_ id: String, open: Bool, at now: Double) {
        guard document.folderIDs.contains(id), expanded.contains(id) != open else { return }
        let from = rotation(for: id)
        if open { expanded.insert(id) } else { expanded.remove(id) }
        if visible && !reducedMotion {
            rotations[id] = Rotation(from: from, to: open ? 1 : 0, start: now)
        } else {
            rotations.removeValue(forKey: id)
        }
        rebuildVisible()
    }
    /// A keyed source remount resets both the uncontrolled selection and scroll.
    public mutating func remount(defaultExpanded: Set<String>, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        expanded = defaultExpanded.intersection(document.folderIDs)
        selectedID = document.entries.first?.id
        focusedID = nil
        hotOwner = nil
        rotations = [:]
        scrollY = 0
        effects = []
        rebuildVisible()
    }
    @discardableResult public mutating func activate(_ value: String, prefix: String = "tree", at now: Double) -> Bool {
        guard accepts(now), visible else { return false }
        if let id = row(for: value, prefix: prefix), let p = visibleIndex[id], mountedPositions.contains(p),
            let i = document.index[id]
        {
            lastTime = now
            select(id, prefix: prefix)
            if document.entries[i].folder { fold(id, open: !expanded.contains(id), at: now) }
            return true
        }
        let line = prefix + ".line."
        guard lines, value.hasPrefix(line), let id = lineOwner(for: value, prefix: prefix), expanded.contains(id) else {
            return false
        }
        lastTime = now
        fold(id, open: false, at: now)
        select(id, prefix: prefix)
        return true
    }
    @discardableResult public mutating func key(
        _ key: Key, focused: String, prefix: String = "tree", at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), visible, !modifiers.reservesNavigation, let id = row(for: focused, prefix: prefix),
            let pos = visibleIndex[id], let i = document.index[id]
        else { return false }
        lastTime = now
        let e = document.entries[i]
        let page = max(1, Int(floor(pageViewportHeight / rowHeight)) - 1)
        func target(_ p: Int) -> String { document.entries[visibleIndices[p]].id }
        switch key {
        case .up: if pos > 0 { select(target(pos - 1), prefix: prefix) }
        case .down: if pos + 1 < visibleIndices.count { select(target(pos + 1), prefix: prefix) }
        case .home: if !visibleIndices.isEmpty { select(target(0), prefix: prefix) }
        case .end: if !visibleIndices.isEmpty { select(target(visibleIndices.count - 1), prefix: prefix) }
        case .pageUp: select(target(max(0, pos - page)), prefix: prefix)
        case .pageDown: select(target(min(visibleIndices.count - 1, pos + page)), prefix: prefix)
        case .right:
            if e.folder {
                if !expanded.contains(id) {
                    fold(id, open: true, at: now)
                } else if pos + 1 < visibleIndices.count {
                    select(target(pos + 1), prefix: prefix)
                }
            }
        case .left:
            if e.folder, expanded.contains(id) {
                fold(id, open: false, at: now)
            } else if let parent = e.parent {
                select(document.entries[parent].id, prefix: prefix)
            }
        case .enter:
            if e.folder {
                fold(id, open: !expanded.contains(id), at: now)
            } else {
                effects.append(.opened(id: id, label: e.label))
            }
        }
        return true
    }
    public mutating func focus(_ value: String?, prefix: String = "tree", at now: Double) {
        guard accepts(now) else { return }
        guard let value else {
            lastTime = now
            focusedID = nil
            return
        }
        guard visible, let id = row(for: value, prefix: prefix) else { return }
        lastTime = now
        focusedID = value
        reveal(id)
    }
    public mutating func hover(_ value: String?, prefix: String = "tree", at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        hotOwner = value.flatMap { lineOwner(for: $0, prefix: prefix) }
    }
    private func lineOwner(for value: String, prefix: String) -> String? {
        for p in mountedPositions {
            let e = document.entries[visibleIndices[p]]
            for (d, i) in e.path.enumerated() where d == e.depth - 1 || e.rails[d + 1] {
                let owner = document.entries[i].id
                if lineID(owner: owner, row: e.id, prefix: prefix) == value { return owner }
            }
        }
        return nil
    }
    public mutating func scrollResult(by vertical: Double, horizontal: Double = 0, at now: Double) -> ScrollResult {
        guard accepts(now), visible, vertical.isFinite, horizontal.isFinite else {
            return .init(
                remainderVertical: vertical.isFinite ? vertical : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        lastTime = now
        let before = scrollY
        scrollY = min(maximumScroll, max(0, scrollY + vertical))
        updateMounted()
        let dy = scrollY - before
        // overscroll-contain is part of the source virtual tree contract.
        return .init(consumedVertical: dy, containedVertical: vertical - dy, containedHorizontal: horizontal)
    }
    public func navigationCandidates<Action: UIControlAction>(hits: [ControlRegion<Action>], prefix: String = "tree")
        -> [ControlRegion<Action>]
    {
        let selected = tabStopID.map { rowID($0, prefix: prefix) }
        return hits.filter { hit in
            if hit.value == prefix || hit.value.hasPrefix(prefix + ".line.") { return false }
            if hit.value.hasPrefix(prefix + ".row.") {
                return hit.value == selected && hit.accessibility.hidden != true
            }
            return true
        }
    }
    func rotation(for id: String) -> Double {
        guard let r = rotations[id] else { return expanded.contains(id) ? 1 : 0 }
        let t = min(1, max(0, (lastTime - r.start) / 0.25))
        return r.from + (r.to - r.from) * Self.spring(t)
    }
    private static let springCurve = UISpringCurve(0.25)
    static func spring(_ t: Double) -> Double { springCurve.value(t) }
}
