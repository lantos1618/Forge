import Foundation

/// Reusable source LaneGraph owner: virtual variable-height rows, stable IDs,
/// ancestry, row/edge navigation, explicit focus/context/activation intents.
public struct UILaneGraph<Node: UILaneNode>: Sendable {
    public enum Key: Sendable {
        case up, down, left, right, home, end, pageUp, pageDown, enter, escape, contextMenu, tab
    }
    public enum Align: Sendable { case automatic, start, center }
    public enum Anchor: Sendable { case start, end }
    public enum Activation: Sendable { case select, intent }
    public enum Effect: Sendable {
        case selected(String?)
        case activated(String, shift: Bool)
        case active(Int)
        case hovered(String?)
        case focusRow(String)
        case contextMenu(String)
        case fresh(Set<String>)
        case scrolled(Double)
    }
    public struct RowState: Sendable {
        public let active, selected, lit, dimmed, fresh: Bool
        public let opacity: Double
    }
    private(set) var layout: UILaneLayout<Node>
    public private(set) var active = 0, selected = Set<String>()
    private(set) var hover: Int?
    public private(set) var focused = false
    private(set) var scrollOffset = 0.0, horizontalOffset = 0.0, viewportHeight = 0.0, width = 0.0, totalHeight = 0.0
    public private(set) var highlight: Set<Int>?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, metricRevision = 0
    public let anchor: Anchor, controlledSelection, controlledActive: Bool, activation: Activation
    public var highlightAncestry = true
    private(set) var headerHeight = 0.0, laneWidth = 14.0
    public private(set) var maxLanes = Int.max
    private(set) var contentMinimumWidth = 0.0
    public private(set) var automaticRows = false
    private struct SizeKey: Equatable, Sendable {
        let fixed: Double?, estimate, header: Double
        let layoutRevision, measurementRevision: Int
    }
    private var sizeKey: SizeKey?, layoutRevision = 0, measurementRevision = 0, fixedRowHeight: Double? = 32,
        estimateHeight = 72.0
    private var sizes: [Double] = [], starts: [Double] = [], measured: [String: Double] = [:], fresh = Set<String>(),
        freshAt: Double?, effects: [Effect] = [], pinnedToEnd: Bool, prepared = false
    public init(
        layout: UILaneLayout<Node>, selected: Set<String> = [], active: Int = 0, controlledSelection: Bool = false,
        controlledActive: Bool = false, activation: Activation = .select, anchor: Anchor = .start
    ) {
        self.layout = layout
        self.selected = selected
        self.active = min(max(0, active), max(0, layout.rows.count - 1))
        self.controlledSelection = controlledSelection
        self.controlledActive = controlledActive
        self.activation = activation
        self.anchor = anchor
        pinnedToEnd = anchor == .end
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var isAnimating: Bool { visible && freshAt != nil }
    public var nextDeadline: Double? { freshAt.map { $0 + 1.2 } }
    public var maximumScroll: Double { max(0, totalHeight - viewportHeight) }
    public func fittedHeight(maximum: Double, fit: Bool = true) -> Double {
        fit ? min(maximum, max(totalHeight, layout.rows.isEmpty ? 96 : 0)) : maximum
    }
    public var gutterWidth: Double {
        UILanes.gutterWidth(laneCount: layout.laneCount, laneWidth: laneWidth, cap: maxLanes)
    }
    public var rowHeight: Double? { fixedRowHeight }
    public var activeID: String? { layout.rows.indices.contains(active) ? layout.rows[active].node.id : nil }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    private mutating func updateHighlight() {
        let row = hover ?? (focused ? active : nil)
        highlight = highlightAncestry ? row.map { layout.ancestry(of: $0) } : nil
    }
    public mutating func synchronizeSelection(_ selection: Set<String>) { selected = selection }
    public mutating func synchronizeActive(_ row: Int) {
        active = min(max(0, row), max(0, layout.rows.count - 1))
        updateHighlight()
    }
    public mutating func focus(_ focused: Bool) {
        self.focused = focused
        updateHighlight()
    }
    public mutating func hover(_ row: Int?) {
        let next = row.flatMap { layout.rows.indices.contains($0) ? $0 : nil }
        guard next != hover else { return }
        hover = next
        updateHighlight()
        effects.append(.hovered(next.map { layout.rows[$0].node.id }))
    }
    private mutating func setActive(_ row: Int) {
        if !controlledActive { active = row }
        effects.append(.active(row))
        updateHighlight()
    }
    public mutating func select(_ id: String?) {
        if !controlledSelection { selected = id.map { Set([$0]) } ?? [] }
        effects.append(.selected(id))
    }
    public mutating func activate(_ row: Int, shift: Bool = false) {
        guard layout.rows.indices.contains(row) else { return }
        setActive(row)
        let id = layout.rows[row].node.id
        if activation == .select { select(id) } else { effects.append(.activated(id, shift: shift)) }
    }
    public mutating func contextMenu(_ row: Int) {
        guard layout.rows.indices.contains(row) else { return }
        setActive(row)
        effects.append(.contextMenu(layout.rows[row].node.id))
    }
    public func target(_ key: Key, shift: Bool = false, page: Int = 10) -> Int? {
        guard layout.rows.indices.contains(active) else { return nil }
        let row = layout.rows[active]
        func clamp(_ i: Int) -> Int { max(0, min(layout.rows.count - 1, i)) }
        switch key {
        case .up: return clamp(active - 1)
        case .down: return clamp(active + 1)
        case .home: return 0
        case .end: return layout.rows.count - 1
        case .pageUp: return clamp(active - max(1, page))
        case .pageDown: return clamp(active + max(1, page))
        case .left:
            let parents = row.parents.filter { $0 >= 0 }
            return shift ? (parents.dropFirst().first ?? parents.first) : parents.first
        case .right:
            let children = row.children
            if shift { return children.first }
            return children.first { layout.rows[$0].parents.first == row.index && layout.rows[$0].lane == row.lane }
                ?? children.first { layout.rows[$0].parents.first == row.index } ?? children.last
        default: return nil
        }
    }
    @discardableResult public mutating func key(
        _ key: Key, shift: Bool = false, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard !modifiers.reservesNavigation, !isEditing, !isComposing else { return false }
        if key == .tab { return false }
        if key == .contextMenu {
            if let id = activeID { effects.append(.contextMenu(id)) }
            return true
        }
        if key == .enter {
            if layout.rows.indices.contains(active) { activate(active, shift: shift) }
            return !layout.rows.isEmpty
        }
        if key == .escape {
            if !selected.isEmpty {
                select(nil)
                return true
            }
            return false
        }
        let estimate = automaticRows ? 72 : (sizes.first ?? 32)
        let page = max(1, Int(max(0, viewportHeight - headerHeight) / max(1, estimate)) - 1)
        if let to = target(key, shift: shift, page: page) { goTo(to) }
        return true  // A navigation key without a parent/child is still consumed.
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible || reducedMotion || freshAt.map({ now - $0 >= 1.2 }) == true {
            freshAt = nil
            fresh.removeAll(keepingCapacity: true)
        }
    }
    /// rowHeight=nil selects automatic rows. Estimates/measurements are applied
    /// only on change, never during draw. The native host can refine visible
    /// content through measureRows in one batch, preserving the reader's anchor.
    public mutating func prepare(
        width: Double, height: Double, rowHeight: Double? = 32, estimateRowHeight: Double = 72,
        headerHeight: Double = 0, laneWidth: Double = 14, maxLanes: Int = Int.max, contentMinimumWidth: Double = 0
    ) {
        guard [width, height, headerHeight, laneWidth, estimateRowHeight, contentMinimumWidth].allSatisfy(\.isFinite),
            width >= 0, height >= 0
        else { return }
        self.width = width
        viewportHeight = height
        self.headerHeight = max(0, headerHeight)
        self.laneWidth = max(1, laneWidth)
        self.maxLanes = max(0, maxLanes)
        self.contentMinimumWidth = max(0, contentMinimumWidth)
        automaticRows = rowHeight == nil
        let fixed = rowHeight.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let fallback = max(1, estimateRowHeight)
        fixedRowHeight = fixed
        estimateHeight = fallback
        let key = SizeKey(
            fixed: fixed, estimate: fallback, header: self.headerHeight, layoutRevision: layoutRevision,
            measurementRevision: measurementRevision)
        if key != sizeKey {
            sizeKey = key
            var desired: [Double] = []
            desired.reserveCapacity(layout.rows.count)
            for row in layout.rows { desired.append(fixed ?? measured[row.node.id] ?? fallback) }
            rebuildSizes(desired)
        }
        if !prepared, anchor == .end { scrollOffset = maximumScroll }
        prepared = true
        scrollOffset = min(maximumScroll, max(0, scrollOffset))
        horizontalOffset = min(max(0, self.contentMinimumWidth - width), max(0, horizontalOffset))
    }
    private mutating func rebuildSizes(_ desired: [Double]) {
        sizes = desired
        starts = [headerHeight]
        starts.reserveCapacity(desired.count + 1)
        var y = headerHeight
        for height in desired {
            y += height
            starts.append(y)
        }
        totalHeight = y
        metricRevision += 1
    }
    private func rowAt(_ offset: Double) -> Int {
        guard !sizes.isEmpty else { return 0 }
        var lo = 0
        var hi = sizes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid + 1] <= offset { lo = mid + 1 } else { hi = mid }
        }
        return min(sizes.count - 1, lo)
    }
    public mutating func measureRows(_ changes: [String: Double]) {
        let was = rowAt(scrollOffset + headerHeight)
        let id = layout.rows.indices.contains(was) ? layout.rows[was].node.id : nil
        let delta = starts.indices.contains(was) ? scrollOffset - starts[was] : 0
        var changed = false
        for (id, height) in changes where height.isFinite && height > 0 {
            if measured[id] != height {
                measured[id] = height
                changed = true
            }
        }
        guard changed, automaticRows else { return }
        measurementRevision += 1
        sizeKey = nil
        let next = layout.rows.enumerated().map { measured[$0.element.node.id] ?? sizes[$0.offset] }
        rebuildSizes(next)
        if anchor == .end, pinnedToEnd {
            scrollOffset = maximumScroll
        } else if let id, let row = layout.index[id] {
            scrollOffset = min(maximumScroll, max(0, starts[row] + delta))
        }
    }
    public mutating func replace(layout next: UILaneLayout<Node>, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        let top = rowAt(scrollOffset + headerHeight)
        let topID = layout.rows.indices.contains(top) ? layout.rows[top].node.id : nil
        let delta = starts.indices.contains(top) ? scrollOffset - starts[top] : 0
        let oldCount = layout.rows.count
        let previousIndex = layout.index
        let added = Set(next.rows.lazy.filter { previousIndex[$0.node.id] == nil }.map { $0.node.id })
        layout = next
        layoutRevision += 1
        sizeKey = nil
        active = min(active, max(0, next.rows.count - 1))
        hover = nil
        measured = measured.filter { next.index[$0.key] != nil }
        let desired = next.rows.map { fixedRowHeight ?? measured[$0.node.id] ?? estimateHeight }
        rebuildSizes(desired)
        if oldCount > 0, !added.isEmpty, added.count <= 500, visible, !reducedMotion {
            fresh = added
            freshAt = now
            effects.append(.fresh(added))
        } else {
            fresh = []
            freshAt = nil
        }
        if anchor == .end, pinnedToEnd {
            scrollOffset = maximumScroll
        } else if scrollOffset > 0, let id = topID, let row = next.index[id] {
            scrollOffset = min(maximumScroll, max(0, starts[row] + delta))
        }
        updateHighlight()
    }
    @discardableResult public mutating func scroll(by delta: Double, horizontal: Double = 0) -> Bool {
        guard delta.isFinite, horizontal.isFinite else { return false }
        let y = min(maximumScroll, max(0, scrollOffset + delta))
        let x = min(max(0, contentMinimumWidth - width), max(0, horizontalOffset + horizontal))
        let changed = y != scrollOffset || x != horizontalOffset
        scrollOffset = y
        horizontalOffset = x
        pinnedToEnd = maximumScroll - y <= 8
        if changed { effects.append(.scrolled(y)) }
        return changed
    }
    public mutating func goTo(_ row: Int, focus: Bool = true, align: Align = .automatic) {
        guard !sizes.isEmpty else { return }
        let row = min(max(0, row), sizes.count - 1)
        setActive(row)
        revealRow(row, align: align)
        if focus { effects.append(.focusRow(layout.rows[row].node.id)) }
    }
    /// Code-token hover can reveal a row without changing keyboard activity.
    public mutating func revealRow(_ row: Int, align: Align = .automatic) {
        guard sizes.indices.contains(row) else { return }
        let top = starts[row]
        let bottom = starts[row + 1]
        let height = max(0, viewportHeight - headerHeight)
        let offset: Double
        switch align {
        case .start: offset = top - headerHeight
        case .center: offset = top - (height - sizes[row]) / 2 - headerHeight
        case .automatic:
            offset =
                top < scrollOffset + headerHeight
                ? top - headerHeight : (bottom > scrollOffset + viewportHeight ? bottom - viewportHeight : scrollOffset)
        }
        _ = scroll(by: offset - scrollOffset)
    }
    public mutating func scrollToID(_ id: String, align: Align = .center) {
        if let row = layout.index[id] { goTo(row, focus: false, align: align) }
    }
    public func renderedIndices() -> [Int] {
        guard !sizes.isEmpty, viewportHeight > 0 else { return [] }
        let over = automaticRows ? 4 : 8
        let first = max(0, rowAt(scrollOffset + headerHeight) - over)
        let last = min(sizes.count, rowAt(scrollOffset + viewportHeight) + over + 1)
        var result = Array(first..<max(first, last))
        if sizes.indices.contains(active), !result.contains(active) {
            result.append(active)
            result.sort()
        }
        return result
    }
    public func rowRect(_ row: Int, in bounds: Rect) -> Rect? {
        guard sizes.indices.contains(row) else { return nil }
        return Rect(
            bounds.x - horizontalOffset, bounds.y + starts[row] - scrollOffset, max(bounds.width, contentMinimumWidth),
            sizes[row])
    }
    public func rowState(_ row: Int) -> RowState {
        let lit = highlight?.contains(row) == true
        let isFresh = fresh.contains(layout.rows[row].node.id)
        let fade = freshAt.map { reducedMotion ? 1 : UIFeedbackCurve.easeOut.value((lastTime - $0) / 0.15) } ?? 1
        return .init(
            active: active == row, selected: selected.contains(layout.rows[row].node.id), lit: lit,
            dimmed: highlight != nil && !lit, fresh: isFresh, opacity: isFresh ? min(1, max(0, fade)) : 1)
    }
    public func rowIndex(for value: String, id: String) -> Int? {
        let prefix = id + ".row."
        guard value.hasPrefix(prefix) else { return nil }
        return layout.index[String(value.dropFirst(prefix.count))]
    }
    /// Separate keyboard copy; raw AX/pointer records remain untouched.
    public func navigationCandidates<Action: UIControlAction>(_ hits: [ControlRegion<Action>], id: String)
        -> [ControlRegion<Action>]
    {
        guard let activeID else { return hits }
        let value = id + ".row." + activeID
        return hits.map { hit in
            guard hit.value == value else { return hit }
            var copy = hit
            copy.accessibility.only = false
            copy.accessibility.hidden = false
            copy.accessibility.role = .button
            return copy
        }
    }
}
