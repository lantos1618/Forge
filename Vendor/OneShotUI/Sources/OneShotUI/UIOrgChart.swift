import CoreText
import Foundation

/// scheduler.tsx OrgChart at oneshot-ui0.13 commit83a885a. The source has
/// uncontrolled folds, a Fit/Actual-size toggle and scrolling, not free zoom.
public struct UIOrgChart: Sendable {
    public struct Node: Sendable, Equatable {
        public let id, name, role: String, children: [Node]
        public init(_ id: String, _ name: String, role: String, children: [Node] = []) {
            self.id = id
            self.name = name
            self.role = role
            self.children = children
        }
    }
    public enum Control: Sendable, Equatable {
        case fit, expandAll
        case node(String)
        case canvas
    }
    public enum Effect: Sendable, Equatable { case capturePointer(Bool) }
    public enum Key: Sendable { case enter, space }
    public enum Issue: Sendable, Equatable {
        case duplicateID(String)
        case depthLimit(String)
        case nodeLimit
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal,
            containedHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 || containedHorizontal != 0 }
        public init(
            consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
            remainderHorizontal: Double = 0, containedHorizontal: Double = 0
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
            self.containedHorizontal = containedHorizontal
        }
    }
    public struct Placement: Sendable, Equatable {
        public let id: String, parentID: String?
        public let x, y: Double, shown: Bool
    }
    public struct Layout: Sendable {
        public let bounds, controls, canvas, viewport, content: Rect, fitButton: Rect?, expandAll: Rect
        public let nodes, badges: [String: Rect], scale, targetScale: Double
    }
    struct Entry: Sendable {
        let node: Node, parent: Int?, depth: Int
        var children: [Int] = [], descendants = 0
    }
    struct Label: Sendable {
        let name, role, initials: String, avatar: Ink
        let badge: String, badgeLabel: String, badgeWidth, badgeTextWidth: Double
    }
    struct Connector: Sendable { let child: String, points: [UIChartVertex], lengths: [Double], length: Double }
    struct Prepared: Sendable {
        let width, viewportWidth, controlHeight, scale, treeWidth, innerWidth, innerHeight, offset, maxX, maxY,
            fitWidth, expandWidth: Double, coarse: Bool
        let placements: [Placement], connectors: [Connector], labels: [Label], dots: [UIBatchMark]
    }
    struct Pose: Sendable {
        var x, y, opacity: UIFeedbackValue
        init(x: Double, y: Double, shown: Bool) {
            self.x = UIFeedbackValue(x)
            self.y = UIFeedbackValue(y)
            opacity = UIFeedbackValue(shown ? 1 : 0)
        }
    }
    struct Pan: Sendable { let x, y, startX, startY: Double }
    public static let maximumNodes = 4096, maximumDepth = 64, nodeWidth = 170.0, nodeHeight = 54.0, gapX = 22.0,
        gapY = 56.0
    public private(set) var root: Node, closed: Set<String>, fit = true
    private(set) var scrollX = 0.0, scrollY = 0.0, touched = false
    public private(set) var focusedID: String?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, hasPresented = false, geometryRevision = 0,
        metricRevision = 0, version = 0
    public private(set) var issues: [Issue] = []
    public let height: Double
    var contentSeed: UInt64 = 0
    var entries: [Entry] = [], index: [String: Int] = [:], prepared: Prepared?, poses: [Pose] = [],
        scaleMotion = UIFeedbackValue(1), targetsPending = false, edgeStarted: Double?, panState: Pan?,
        effects: [Effect] = [],
        didCenter = false, centerPending = false
    // Names/roles are shaped only once per root, badge metrics once per mode/fold.
    var labelCache: [String: String] = [:], widthCache: [String: Double] = [:], leftFade = UIFeedbackValue(0),
        rightFade = UIFeedbackValue(0)
    public init(root: Node, defaultCollapsed: Set<String> = [], height: Double = 420) {
        self.root = root
        closed = defaultCollapsed
        self.height = height.isFinite ? min(10_000, max(0, height)) : 420
        indexRoot()
    }
    private mutating func indexRoot() {
        entries = []
        index = [:]
        issues = []
        var stack: [(Node, Int?, Int)] = [(root, nil, 0)]
        while let (node, parent, depth) = stack.popLast() {
            if entries.count >= Self.maximumNodes {
                issues.append(.nodeLimit)
                break
            }
            guard depth <= Self.maximumDepth else {
                issues.append(.depthLimit(node.id))
                continue
            }
            guard index[node.id] == nil else {
                issues.append(.duplicateID(node.id))
                continue
            }
            let i = entries.count
            index[node.id] = i
            entries.append(Entry(node: node, parent: parent, depth: depth))
            if let parent { entries[parent].children.append(i) }
            for child in node.children.reversed() { stack.append((child, i, depth + 1)) }
        }
        for i in entries.indices.reversed() {
            entries[i].descendants = entries[i].children.reduce(0) { $0 + 1 + entries[$1].descendants }
        }
        // Indexed content determines every retained node's pixels. Compute once
        // per root replacement, independent of layout/motion counter resets.
        var fingerprint = UIContentFingerprint("OneShotUI.OrgChart.root.v1")
        fingerprint.append(UInt64(entries.count))
        for entry in entries {
            fingerprint.append(entry.node.id)
            fingerprint.append(entry.node.name)
            fingerprint.append(entry.node.role)
            fingerprint.append(UInt64((entry.parent ?? -1) + 1))
            fingerprint.append(UInt64(entry.children.count))
        }
        contentSeed = fingerprint.value
    }
    public var allNodeIDs: [String] { entries.map { $0.node.id } }
    public var visibleNodeIDs: [String] { prepared?.placements.filter(\.shown).map(\.id) ?? [] }
    public var placements: [Placement] { prepared?.placements ?? [] }
    public var contentSize: (width: Double, height: Double) {
        (prepared?.width ?? 0, (prepared?.controlHeight ?? 30) + 8 + height)
    }
    public var treeWidth: Double { prepared?.treeWidth ?? 0 }
    public var targetScale: Double { prepared?.scale ?? 1 }
    public var scale: Double { scaleMotion.value }
    public var maximumScroll: (x: Double, y: Double) { (prepared?.maxX ?? 0, prepared?.maxY ?? 0) }
    public var isPanning: Bool { panState != nil }
    public var canExpandAll: Bool { !closed.isEmpty }
    public var showsFitControl: Bool { targetScale < 1 || !fit }
    public var nextDeadline: Double? { nil }
    public var isAnimating: Bool {
        visible
            && (edgeStarted != nil || leftFade.isAnimating || rightFade.isAnimating || scaleMotion.isAnimating
                || poses.contains { $0.x.isAnimating || $0.y.isAnimating || $0.opacity.isAnimating })
    }
    public var connectorProgress: Double {
        guard let start = edgeStarted else { return hasPresented ? 1 : 0 }
        return Self.edgeEase(min(1, max(0, (lastTime - start - 0.1) / 0.5)))
    }
    public func directReportCount(_ id: String) -> Int { index[id].map { entries[$0].children.count } ?? 0 }
    public func descendantCount(_ id: String) -> Int { index[id].map { entries[$0].descendants } ?? 0 }
    public func name(_ id: String) -> String? { index[id].map { entries[$0].node.name } }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if targetsPending {
            retarget(at: now, snap: !visible || reducedMotion || !hasPresented)
            targetsPending = false
        }
        if visible, prepared != nil, !hasPresented {
            hasPresented = true
            edgeStarted = reducedMotion ? nil : now
        }
        if !visible || reducedMotion { edgeStarted = nil }
        if let start = edgeStarted, now - start >= 0.6 { edgeStarted = nil }
        leftFade.advance(at: now, snap: !visible || reducedMotion)
        rightFade.advance(at: now, snap: !visible || reducedMotion)
        scaleMotion.advance(at: now, snap: !visible || reducedMotion)
        for i in poses.indices {
            poses[i].x.advance(at: now, snap: !visible || reducedMotion)
            poses[i].y.advance(at: now, snap: !visible || reducedMotion)
            poses[i].opacity.advance(at: now, snap: !visible || reducedMotion)
        }
        if !visible, panState != nil {
            panState = nil
            effects.append(.capturePointer(false))
        }
    }
    private mutating func retarget(at now: Double, snap: Bool) {
        guard let p = prepared else { return }
        let duration = 0.45
        let curve = Self.positionCurve
        scaleMotion.retarget(p.scale, at: now, duration: duration, curve: curve, snap: snap)
        if poses.count != entries.count {
            poses = p.placements.map { Pose(x: $0.x + p.offset, y: $0.y, shown: $0.shown) }
            return
        }
        for i in poses.indices {
            let t = p.placements[i]
            poses[i].x.retarget(t.x + p.offset, at: now, duration: duration, curve: curve, snap: snap)
            poses[i].y.retarget(t.y, at: now, duration: duration, curve: curve, snap: snap)
            poses[i].opacity.retarget(t.shown ? 1 : 0, at: now, duration: duration, curve: curve, snap: snap)
        }
    }
    @discardableResult public mutating func toggle(_ id: String, at now: Double) -> Bool {
        guard accepts(now), let i = index[id], !entries[i].children.isEmpty, prepared?.placements[i].shown == true
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if closed.contains(id) { closed.remove(id) } else { closed.insert(id) }
        version += 1
        rebuildAfterChange(at: now, edges: true)
        return true
    }
    @discardableResult public mutating func expandAll(at now: Double) -> Bool {
        guard accepts(now), !closed.isEmpty else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        closed = []
        version += 1
        rebuildAfterChange(at: now, edges: true)
        return true
    }
    @discardableResult public mutating func toggleFit(at now: Double) -> Bool {
        guard accepts(now), showsFitControl else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        fit.toggle()
        centerPending = true
        rebuildAfterChange(at: now, edges: false)
        return true
    }
    private mutating func rebuildAfterChange(at now: Double, edges: Bool) {
        if let p = prepared {
            prepared = nil
            prepare(width: p.width, viewportWidth: p.viewportWidth, coarse: p.coarse)
            retarget(at: now, snap: !visible || reducedMotion)
            targetsPending = false
        }
        if edges { edgeStarted = visible && !reducedMotion ? now : nil }
        metricRevision += 1
    }
    /// Source root prop replacement preserves the uncontrolled closed Set.
    public mutating func replaceRoot(_ root: Node, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.root = root
        indexRoot()
        poses = []
        labelCache = [:]
        widthCache = [:]
        focusedID = nil
        rebuildAfterChange(at: now, edges: true)
    }
    public func id(for control: Control, id: String = "orgchart") -> String {
        switch control {
        case .fit: return id + ".fit"
        case .expandAll: return id + ".expand"
        case .node(let n): return id + ".node." + n
        case .canvas: return id + ".canvas"
        }
    }
    public func control(for value: String, id: String = "orgchart") -> Control? {
        if value == id + ".fit" { return .fit }
        if value == id + ".expand" { return .expandAll }
        if value == id + ".canvas" { return .canvas }
        let prefix = id + ".node."
        guard value.hasPrefix(prefix), let i = index[String(value.dropFirst(prefix.count))],
            !entries[i].children.isEmpty, prepared?.placements[i].shown == true
        else { return nil }
        return .node(entries[i].node.id)
    }
    @discardableResult public mutating func activate(_ value: String, id: String = "orgchart", at now: Double) -> Bool {
        guard accepts(now), let control = control(for: value, id: id) else { return false }
        switch control {
        case .fit: return toggleFit(at: now)
        case .expandAll: return expandAll(at: now)
        case .node(let n): return toggle(n, at: now)
        case .canvas: return false
        }
    }
    @discardableResult public mutating func key(
        _ key: Key, focused: String, id: String = "orgchart", at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), !modifiers.reservesNavigation else { return false }
        return activate(focused, id: id, at: now)
    }
    public mutating func focus(_ value: String?, id: String = "orgchart", in bounds: Rect, at now: Double) {
        guard accepts(now), value == nil || control(for: value!, id: id) != nil, layout(in: bounds) != nil else {
            return
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        focusedID = value
        guard let value, let control = control(for: value, id: id), case .node(let n) = control,
            let r = layout(in: bounds)?.badges[n], let g = layout(in: bounds)
        else { return }
        var dx = 0.0
        var dy = 0.0
        if r.x < g.viewport.x {
            dx = r.x - g.viewport.x
        } else if r.x + r.width > g.viewport.x + g.viewport.width {
            dx = r.x + r.width - g.viewport.x - g.viewport.width
        }
        if r.y < g.viewport.y {
            dy = r.y - g.viewport.y
        } else if r.y + r.height > g.viewport.y + g.viewport.height {
            dy = r.y + r.height - g.viewport.y - g.viewport.height
        }
        setScroll(x: scrollX + dx, y: scrollY + dy)
    }
    private mutating func setScroll(x: Double, y: Double) {
        guard x.isFinite, y.isFinite, let p = prepared else { return }
        scrollX = min(p.maxX, max(0, x))
        scrollY = min(p.maxY, max(0, y))
        if scrollX > 2 { touched = true }
        leftFade.retarget(
            scrollX > 2 ? 1 : 0, at: lastTime, duration: 0.2, curve: .ease, snap: !visible || reducedMotion)
        rightFade.retarget(
            scrollX < p.maxX - 2 ? 1 : 0, at: lastTime, duration: 0.2, curve: .ease, snap: !visible || reducedMotion)
    }
    public mutating func scrollResult(by vertical: Double, horizontal: Double = 0, in bounds: Rect, at now: Double)
        -> ScrollResult
    {
        guard accepts(now), visible, vertical.isFinite, horizontal.isFinite, layout(in: bounds) != nil else {
            return .init(
                remainderVertical: vertical.isFinite ? vertical : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let oldX = scrollX
        let oldY = scrollY
        setScroll(x: oldX + horizontal, y: oldY + vertical)
        let dx = scrollX - oldX
        let dy = scrollY - oldY
        return .init(
            consumedVertical: dy, consumedHorizontal: dx, remainderVertical: vertical - dy, remainderHorizontal: 0,
            containedHorizontal: horizontal - dx)
    }
    @discardableResult public mutating func beginPan(
        x: Double, y: Double, in bounds: Rect, at now: Double, touch: Bool = false, button: Int = 0
    ) -> Bool {
        guard accepts(now), visible, !touch, button == 0, x.isFinite, y.isFinite, let g = layout(in: bounds),
            g.viewport.contains(x, y),
            !g.badges.contains(where: {
                prepared?.placements[index[$0.key] ?? 0].shown == true && $0.value.contains(x, y)
            })
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if panState != nil { effects.append(.capturePointer(false)) }
        panState = Pan(x: x, y: y, startX: scrollX, startY: scrollY)
        effects.append(.capturePointer(true))
        return true
    }
    @discardableResult public mutating func pan(x: Double, y: Double, at now: Double) -> Bool {
        guard accepts(now), x.isFinite, y.isFinite, let p = panState, (p.startX - (x - p.x)).isFinite,
            (p.startY - (y - p.y)).isFinite
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        setScroll(x: p.startX - (x - p.x), y: p.startY - (y - p.y))
        return true
    }
    public mutating func endPan(at now: Double, cancelled: Bool = false) {
        guard accepts(now), panState != nil else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        panState = nil
        effects.append(.capturePointer(false))
    }
    mutating func recordPreparation() {
        guard let p = prepared else { return }
        geometryRevision += 1
        if !didCenter || centerPending {
            scrollX = p.maxX / 2
            didCenter = p.width > 0
            centerPending = false
        }
        scrollX = min(p.maxX, max(0, scrollX))
        scrollY = min(p.maxY, max(0, scrollY))
        if scrollX > 2 { touched = true }
        leftFade.reset(scrollX > 2 ? 1 : 0)
        rightFade.reset(scrollX < p.maxX - 2 ? 1 : 0)
        if !hasPresented {
            scaleMotion = UIFeedbackValue(p.scale)
            poses = p.placements.map { Pose(x: $0.x + p.offset, y: $0.y, shown: $0.shown) }
            targetsPending = false
        } else {
            targetsPending = true
        }
    }
    private static let positionCurve = UIFeedbackCurve.sampledSpring(UISpringCurve(0.15))
    static func edgeEase(_ value: Double) -> Double { UIFeedbackCurve.cssEaseOut.value(value) }
}
