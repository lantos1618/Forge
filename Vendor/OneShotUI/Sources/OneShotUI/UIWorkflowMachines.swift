import Foundation

/// Breadth-first source geometry, including unreachable states being omitted,
/// labelled guard outcomes, fork/join dashes and cubic backward transitions.
public struct UIWorkflowMachinesLayout: Sendable {
    public struct Position: Sendable { public let id: String, point: UIStatePoint }
    public struct Edge: Sendable {
        public let id, from, to, label: String, dashed: Bool, controls: [UIStatePoint], samples: [UIStatePoint],
            labelPoint: UIStatePoint
        public func point(_ progress: Double) -> UIStatePoint {
            let t = min(1, max(0, progress.isFinite ? progress : 0))
            let u = 1 - t
            return .init(
                u * u * u * controls[0].x + 3 * u * u * t * controls[1].x + 3 * u * t * t * controls[2].x + t * t * t
                    * controls[3].x,
                u * u * u * controls[0].y + 3 * u * u * t * controls[1].y + 3 * u * t * t * controls[2].y + t * t * t
                    * controls[3].y)
        }
    }
    public let width, height, nodeWidth: Double, positions: [Position], edges: [Edge]
    public init(machine: UIWorkflowMachinesDefinition?, minimumWidth: Double = 900) {
        height = 250
        guard let machine else {
            width = max(900, minimumWidth)
            nodeWidth = 0
            positions = []
            edges = []
            return
        }
        var raw: [(a: String, b: String, label: String, fork: Bool)] = []
        for s in machine.states {
            let d = s.definition
            if let fork = d.fork, let join = d.join {
                for b in fork { raw.append((s.id, b, "fork", true)) }
                for b in fork { raw.append((b, join, "join", true)) }
            } else if let outcomes = d.outcomes {
                for o in outcomes { raw.append((s.id, o.state, o.label, false)) }
            } else if case .state(let next) = d.next, next != "back" {
                raw.append((s.id, next, "", false))
            }
        }
        var depth = [machine.start: 0]
        var queue = [machine.start]
        var discovery = [machine.start]
        var index = 0
        while index < queue.count {
            let id = queue[index]
            index += 1
            for edge in raw where edge.a == id && depth[edge.b] == nil {
                depth[edge.b] = depth[id]! + 1
                queue.append(edge.b)
                discovery.append(edge.b)
            }
        }
        let columns = (depth.values.max() ?? 0) + 1
        let w = max(minimumWidth, Double(columns) * 150 + 40)
        let cw = (w - 40) / Double(columns)
        let nw = min(112, cw - 34)
        width = w
        nodeWidth = nw
        var pos: [Position] = []
        var map: [String: UIStatePoint] = [:]
        for column in 0..<columns {
            let ids = discovery.filter { depth[$0] == column }
            for (i, id) in ids.enumerated() {
                let p = UIStatePoint(
                    20 + (Double(column) + 0.5) * cw, 125 + (Double(i) - Double(ids.count - 1) / 2) * 78)
                pos.append(.init(id: id, point: p))
                map[id] = p
            }
        }
        positions = pos
        edges = raw.compactMap { edge in
            guard let a = map[edge.a], let b = map[edge.b] else { return nil }
            let back = b.x <= a.x
            let p: [UIStatePoint]
            if back {
                p = [.init(a.x, a.y + 22), .init(a.x, a.y + 92), .init(b.x, b.y + 92), .init(b.x, b.y + 22)]
            } else {
                let sx = a.x + nw / 2
                let ex = edge.b == "done" ? b.x - 12 : b.x - nw / 2 - 2
                let mx = (sx + ex) / 2
                p = [.init(sx, a.y), .init(mx, a.y), .init(mx, b.y), .init(ex, b.y)]
            }
            let skeleton = Edge(
                id: edge.a + ">" + edge.b, from: edge.a, to: edge.b, label: edge.label, dashed: edge.fork, controls: p,
                samples: [], labelPoint: .init(0, 0))
            let label = skeleton.point(back ? 0.5 : p[3].x - p[0].x < 80 ? 0.35 : 0.62)
            return Edge(
                id: skeleton.id, from: edge.a, to: edge.b, label: edge.label, dashed: edge.fork, controls: p,
                samples: (0...32).map { skeleton.point(Double($0) / 32) },
                labelPoint: .init(label.x, label.y + (back ? 14 : -6)))
        }
    }
}

/// Host-driven owner of the generic StateMachine. Graph identity/order values
/// rebuild the engine; options are sampled only on rebuild. Selection never
/// resets that engine or changes its shared canvas size. Value copies detach on
/// mutation so gallery snapshots do not share live jobs or capacity queues.
public struct UIWorkflowMachinesState: Sendable {
    public enum Effect: Sendable, Equatable { case focus(String) }
    public enum ScrollArea: Sendable, Equatable { case picker, chart, queue }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
        public init(
            consumedVertical: Double, consumedHorizontal: Double, remainderVertical: Double, remainderHorizontal: Double
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public struct Log: Sendable {
        public let sequence, jobID: Int, name, text: String, error: Bool
        public init(sequence: Int, jobID: Int, name: String, text: String, error: Bool = false) {
            self.sequence = sequence
            self.jobID = jobID
            self.name = name
            self.text = text
            self.error = error
        }
    }
    public struct Dot: Sendable { public let sequence: Int, edge: String, started: Double }
    private final class Storage: @unchecked Sendable {
        var engine: UIWorkflowMachinesEngine
        init(_ engine: UIWorkflowMachinesEngine) { self.engine = engine }
    }
    private var storage: Storage
    /// Detached inspection copy; use updateEngine for controlled mutation.
    public var engine: UIWorkflowMachinesEngine { storage.engine.copy() }
    private var liveEngine: UIWorkflowMachinesEngine { storage.engine }
    public private(set) var graph: UIWorkflowMachinesGraph, order: [String], selected: String
    private(set) var layout: UIWorkflowMachinesLayout, layoutRevision = 1, engineRevision = 1
    /// Completed callback batches detached from externally retained handles.
    /// Ordinary work/move frames without callbacks do not copy the engine.
    private(set) var callbackIsolationRevision = 0
    public private(set) var logs: [Log] = []
    private(set) var dots: [Dot] = [], lastTime = 0.0, horizontalOffset = 0.0
    private(set) var motion = UIWorkflowMachinesMotion()
    private(set) var chartViewport = Rect(0, 0, 0, 0), chartFrame = Rect(0, 0, 0, 0), queueViewport = Rect(0, 0, 0, 0)
    public private(set) var focusedID: String?
    private(set) var isVisible = false, isAvailable = false
    private var layouts: [String: UIWorkflowMachinesLayout] = [:], canvasWidth = 900.0, seenEvent = 0, picked = ""
    private var effects: [Effect] = [], disposed = false, reduced = false, coarse = false, id = "workflow"
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), selectorViewport = Rect(0, 0, 0, 0),
        fireRect = Rect(0, 0, 0, 0), logRect = Rect(0, 0, 0, 0)
    private var choices: [(String, Rect)] = [], selectorOffset = 0.0, selectorWidth = 0.0, queueOffset = 0.0,
        queueWidth = 0.0
    private var choiceWidths: [(String, Double)] = [], pickerNeedsReveal = true
    public var pickerViewport: Rect { selectorViewport.clipped(to: body) }
    public var pickerHorizontalOffset: Double { selectorOffset }
    public var maximumPickerOffset: Double { max(0, selectorWidth - selectorViewport.width) }
    public var queueHorizontalOffset: Double { queueOffset }
    public var maximumQueueOffset: Double { max(0, queueWidth - queueViewport.width) }
    public init(
        graph: UIWorkflowMachinesGraph = try! .init(), order: [String]? = nil,
        options: UIWorkflowMachinesOptions? = nil, defaultValue: String? = nil
    ) throws {
        let o = order ?? Array(graph.ids.prefix(3))
        self.graph = graph
        self.order = o
        selected = defaultValue ?? graph.ids.first ?? ""
        picked = selected
        var settings = options ?? .init()
        if !settings.speedIsExplicit { settings.speed = 1.5 }
        storage = Storage(try UIWorkflowMachinesEngine(graph: graph, order: o, options: settings))
        layout = .init(machine: nil)
        rebuildLayouts()
        repairSelection()
    }
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(storage.engine.copy()) }
    }
    private mutating func isolateCallbacks(since sequence: Int) {
        guard liveEngine.callbackSequence != sequence else { return }
        storage = Storage(liveEngine.copy())
        callbackIsolationRevision += 1
    }
    private mutating func rebuildLayouts() {
        canvasWidth = graph.machines.map { UIWorkflowMachinesLayout(machine: $0.definition).width }.max() ?? 900
        layouts = Dictionary(
            uniqueKeysWithValues: graph.machines.map {
                ($0.id, UIWorkflowMachinesLayout(machine: $0.definition, minimumWidth: canvasWidth))
            })
        choiceWidths = graph.machines.map {
            ($0.id, max(58, Double(($0.definition.short ?? $0.definition.name).count) * 7 + 24))
        }
        selectorWidth = choiceWidths.reduce(0) { $0 + $1.1 }
        pickerNeedsReveal = true
    }
    private mutating func repairSelection() {
        selected = graph.machine(picked) != nil ? picked : graph.ids.first ?? ""
        layout = layouts[selected] ?? .init(machine: nil, minimumWidth: canvasWidth)
    }
    public mutating func configure(
        graph: UIWorkflowMachinesGraph, order: [String]? = nil, options: UIWorkflowMachinesOptions? = nil
    ) throws {
        guard !disposed else { return }
        let order = order ?? Array(graph.ids.prefix(3))
        guard self.graph !== graph || self.order != order else { return }
        var settings = options ?? .init()
        if !settings.speedIsExplicit { settings.speed = 1.5 }
        let engine = try UIWorkflowMachinesEngine(graph: graph, order: order, options: settings)
        let changed = self.graph !== graph
        self.graph = graph
        self.order = order
        storage = Storage(engine)
        seenEvent = 0
        engineRevision += 1
        if changed {
            rebuildLayouts()
            layoutRevision += 1
        }
        repairSelection()
        dots = []
        logs = []
        horizontalOffset = 0
        motion = .init()
    }
    public func recommendedHeight(width: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width > 0 else { return 0 }
        let chartWidth = max(coarse || width < 640 ? canvasWidth : 900, width)
        return headerHeight(width: width) + 12 + chartWidth / canvasWidth * 250 + 12 + 22 + 12 + 96
    }
    private func headerHeight(width: Double) -> Double {
        !choiceWidths.isEmpty && min(width, selectorWidth) + 102 > width ? 76 : 36
    }
    private mutating func refreshChoices() {
        selectorOffset = min(maximumPickerOffset, max(0, selectorOffset))
        choices = []
        var x = selectorViewport.x - selectorOffset
        for (id, width) in choiceWidths {
            choices.append((id, Rect(x, selectorViewport.y, width, 36)))
            x += width
        }
    }
    private static func revealOffset(start: Double, width: Double, viewport: Double, offset: Double, maximum: Double)
        -> Double
    {
        let target: Double
        if width >= viewport || start < offset {
            target = start
        } else if start + width > offset + viewport {
            target = start + width - viewport
        } else {
            target = offset
        }
        return min(maximum, max(0, target))
    }
    private mutating func revealChoice(_ value: String) {
        guard let choice = choices.first(where: { $0.0 == value }), selectorViewport.width > 0 else { return }
        let start = choice.1.x - selectorViewport.x + selectorOffset
        selectorOffset = Self.revealOffset(
            start: start, width: choice.1.width, viewport: selectorViewport.width, offset: selectorOffset,
            maximum: maximumPickerOffset)
        refreshChoices()
    }
    private mutating func refreshQueueGeometry() {
        if liveEngine.queue.isEmpty {
            queueWidth = queueViewport.width
        } else {
            queueWidth = 42 + liveEngine.queue.reduce(0) { $0 + Double($1.event.count) * 6.5 + 22 } - 6
        }
        queueOffset = min(maximumQueueOffset, max(0, queueOffset))
    }
    /// Positive visible nested viewport for wheel routing. This prevents zero
    /// area or host-clipped strips from capturing an outer catalog's gesture.
    public func scrollArea(x: Double, y: Double) -> ScrollArea? {
        guard !disposed, isAvailable, isVisible, x.isFinite, y.isFinite else { return nil }
        for (area, rect) in [(ScrollArea.picker, pickerViewport), (.chart, chartViewport), (.queue, queueViewport)] {
            let r = rect.clipped(to: body).clipped(to: viewport)
            if r.width > 0, r.height > 0, r.contains(x, y) { return area }
        }
        return nil
    }
    public var maximumHorizontalOffset: Double { max(0, chartFrame.width - chartViewport.width) }
    public var isAnimating: Bool {
        !disposed && isVisible && (liveEngine.hasScheduledWork || !dots.isEmpty || motion.isAnimating)
    }
    public var nextDeadline: Double? {
        guard isAnimating else { return nil }
        return min(lastTime + 1 / 30, motion.nextDeadline ?? lastTime + 1 / 30)
    }
    private func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    private mutating func consumeEvents(at time: Double) {
        for record in liveEngine.recentEvents where record.sequence > seenEvent {
            let e = record.event
            guard let j = e.job, j.type == selected else { continue }
            if e.kind == .move, let state = e.state, let to = e.to, !reduced {
                dots.append(.init(sequence: record.sequence, edge: state + ">" + to, started: time))
                if dots.count > 24 { dots.removeFirst() }
            }
            let text: String?
            switch e.kind {
            case .hitl: text = "waiting for human approval"
            case .hitlDone: text = "human: " + (e.result ?? "")
            case .trigger: text = "emits " + (e.event ?? "") + " → queued"
            case .guardDecision: text = (e.guardLabel ?? "") + "? → " + (e.result ?? "")
            case .join: text = "branches joined"
            case .spawn: text = (graph.machine(j.type)?.event ?? "") + " → started"
            case .done: text = "done"
            case .error: text = "error: " + (e.message ?? "")
            default: text = nil
            }
            if let text {
                logs.insert(
                    .init(sequence: record.sequence, jobID: j.id, name: j.name, text: text, error: e.kind == .error),
                    at: 0)
                if logs.count > 5 { logs.removeLast() }
            }
        }
        seenEvent = liveEngine.eventSequence
        refreshQueueGeometry()
    }
    public mutating func prepare(
        in rect: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false, id: String = "workflow"
    ) {
        guard accepts(time),
            [rect.x, rect.y, rect.width, rect.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite), rect.width > 0, rect.width <= 16384, rect.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        unique()
        self.id = id
        body = rect
        self.viewport = viewport
        self.coarse = coarse
        reduced = reducedMotion
        isAvailable = available
        let intersection = rect.clipped(to: viewport)
        let visible =
            available && rect.height > 0 && intersection.width * intersection.height >= rect.width * rect.height * 0.15
        if isVisible && visible {
            let sequence = liveEngine.callbackSequence
            liveEngine.tick(time - lastTime)
            isolateCallbacks(since: sequence)
        }
        lastTime = time
        isVisible = visible
        if reduced || !visible { dots = [] }
        consumeEvents(at: time)
        dots.removeAll { time - $0.started >= 0.7 }
        if !available {
            focusedID = nil
            effects = []
        }
        let header = headerHeight(width: rect.width)
        let wraps = header > 36
        let chartWidth = max(coarse || rect.width < 640 ? canvasWidth : 900, rect.width)
        let chartHeight = chartWidth / canvasWidth * 250
        chartViewport = Rect(rect.x, rect.y + header + 12, rect.width, chartHeight).clipped(to: rect)
        horizontalOffset = min(maximumHorizontalOffsetFor(width: chartWidth), max(0, horizontalOffset))
        chartFrame = Rect(rect.x - horizontalOffset, chartViewport.y, chartWidth, chartHeight)
        fireRect = Rect(rect.x + max(0, rect.width - 94), rect.y + (wraps ? 40 : 0), min(94, rect.width), 36)
        let pickerWidth = min(selectorWidth, max(0, rect.width - (wraps ? 0 : 102)))
        let previousPickerWidth = selectorViewport.width
        selectorViewport = Rect(
            wraps ? rect.x + rect.width - pickerWidth : fireRect.x - 8 - pickerWidth, rect.y, pickerWidth, 36
        ).clipped(to: rect)
        refreshChoices()
        if pickerNeedsReveal || pickerWidth != previousPickerWidth {
            let prefix = id + ".machine."
            let target =
                focusedID.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil } ?? selected
            revealChoice(target)
            pickerNeedsReveal = false
        }
        queueViewport = Rect(rect.x, chartViewport.y + chartHeight + 12, rect.width, 22).clipped(to: rect)
        refreshQueueGeometry()
        logRect = Rect(rect.x, queueViewport.y + 22 + 12, rect.width, 96).clipped(to: rect)
        updatePresentation(at: time)
    }
    private func stateCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for job in liveEngine.jobs where !job.done && job.type == selected {
            for token in job.tokens {
                counts[token.phase == .queue ? token.next ?? token.state : token.state, default: 0] += 1
            }
        }
        return counts
    }
    private mutating func updatePresentation(at time: Double) {
        let counts = stateCounts()
        let scale = chartFrame.width / layout.width
        let visibleChart = chartViewport.clipped(to: viewport)
        let nodes = layout.positions.map { position -> UIWorkflowMachinesMotion.NodeInput in
            let size = position.id == "done" ? 20.0 : 44.0
            let width = position.id == "done" ? 20.0 : layout.nodeWidth
            let r = Rect(
                chartFrame.x + (position.point.x - width / 2) * scale,
                chartFrame.y + (position.point.y - size / 2) * scale, width * scale, size * scale)
            let intersection = r.clipped(to: visibleChart)
            return .init(
                position.id, inView: isVisible && intersection.width > 0 && intersection.height > 0,
                count: counts[position.id, default: 0])
        }
        motion.update(
            nodes: nodes, queue: liveEngine.queue.map(\.id), logs: logs, at: time, visible: isVisible,
            reducedMotion: reduced)
    }
    private func maximumHorizontalOffsetFor(width: Double) -> Double { max(0, width - chartViewport.width) }
    /// Advance through prepare to retain viewport visibility and host-clock rules.
    public mutating func advance(at time: Double) {
        prepare(
            in: body, viewport: viewport, at: time, available: isAvailable, reducedMotion: reduced, coarse: coarse,
            id: id)
    }
    @discardableResult public mutating func fire(at time: Double) -> Bool {
        guard accepts(time), isAvailable, isVisible, graph.machine(selected) != nil else { return false }
        advance(at: time)
        unique()
        let sequence = liveEngine.callbackSequence
        liveEngine.fire(selected)
        isolateCallbacks(since: sequence)
        consumeEvents(at: time)
        updatePresentation(at: time)
        return true
    }
    @discardableResult public mutating func select(_ type: String, at time: Double) -> Bool {
        guard accepts(time), isAvailable, graph.machine(type) != nil else { return false }
        advance(at: time)
        picked = type
        if selected != type {
            repairSelection()
            dots = []
            logs = []
            horizontalOffset = 0
            chartFrame.x = chartViewport.x
            seenEvent = liveEngine.eventSequence
            motion.resetNodes()
        }
        revealChoice(type)
        updatePresentation(at: time)
        return true
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), isAvailable, isVisible else { return false }
        if value == id + ".fire" { return fire(at: time) }
        let prefix = id + ".machine."
        if value.hasPrefix(prefix), select(String(value.dropFirst(prefix.count)), at: time) {
            effects.append(.focus(value))
            return true
        }
        return false
    }
    public mutating func focus(_ actualID: String?, at time: Double) {
        guard accepts(time) else { return }
        advance(at: time)
        focusedID =
            isAvailable
                && (actualID == id + ".fire" || actualID == id + ".chart"
                    || choices.contains { id + ".machine." + $0.0 == actualID })
            ? actualID : nil
        if let actualID = focusedID, actualID.hasPrefix(id + ".machine.") {
            revealChoice(String(actualID.dropFirst((id + ".machine.").count)))
        }
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), isAvailable, isVisible, !isEditing, !isComposing, modifiers.isEmpty,
            let focus = focused ?? focusedID
        else { return false }
        if key == .enter || key == .space { return activate(focus, at: time) }
        if focus == id + ".chart" {
            let delta: Double
            switch key {
            case .arrowLeft: delta = -60
            case .arrowRight: delta = 60
            case .home: delta = -horizontalOffset
            case .end: delta = maximumHorizontalOffset - horizontalOffset
            default: return false
            }
            return scrollResult(by: 0, horizontal: delta, x: chartViewport.x + 1, y: chartViewport.y + 1, at: time)
                .handled
        }
        guard let index = choices.firstIndex(where: { id + ".machine." + $0.0 == focus }), !choices.isEmpty else {
            return false
        }
        let next: Int
        switch key {
        case .arrowLeft: next = (index + choices.count - 1) % choices.count
        case .arrowRight: next = (index + 1) % choices.count
        case .home: next = 0
        case .end: next = choices.count - 1
        default: return false
        }
        let value = choices[next].0
        guard select(value, at: time) else { return false }
        effects.append(.focus(id + ".machine." + value))
        return true
    }
    /// Horizontal wheel goes to the nested strip; vertical deltas are untouched.
    /// Hosts can use the exact remainder to continue scrolling an outer catalog.
    @discardableResult public mutating func scrollResult(
        by vertical: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> ScrollResult {
        guard accepts(time), [vertical, horizontal, x, y].allSatisfy(\.isFinite), isAvailable, isVisible else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0, remainderVertical: vertical.isFinite ? vertical : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        advance(at: time)
        var used = 0.0
        switch scrollArea(x: x, y: y) {
        case .chart:
            let old = horizontalOffset
            horizontalOffset = min(maximumHorizontalOffset, max(0, old + horizontal))
            used = horizontalOffset - old
            chartFrame.x = chartViewport.x - horizontalOffset
            updatePresentation(at: time)
        case .picker:
            let old = selectorOffset
            selectorOffset = min(maximumPickerOffset, max(0, old + horizontal))
            used = selectorOffset - old
            refreshChoices()
        case .queue:
            let old = queueOffset
            queueOffset = min(maximumQueueOffset, max(0, old + horizontal))
            used = queueOffset - old
        case nil: break
        }
        return .init(
            consumedVertical: 0, consumedHorizontal: used, remainderVertical: vertical,
            remainderHorizontal: horizontal - used)
    }
    /// Optional host reveal for an inspected queued event; normal enqueueing
    /// preserves the user's queue position, as the source overflow strip does.
    @discardableResult public mutating func revealQueuedEvent(_ eventID: Int, at time: Double) -> Bool {
        guard accepts(time), isAvailable, isVisible, queueViewport.width > 0 else { return false }
        advance(at: time)
        var start = 42.0
        for event in liveEngine.queue {
            let width = Double(event.event.count) * 6.5 + 16
            if event.id == eventID {
                queueOffset = Self.revealOffset(
                    start: start, width: width, viewport: queueViewport.width, offset: queueOffset,
                    maximum: maximumQueueOffset)
                return true
            }
            start += width + 6
        }
        return false
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    /// Mutate engine policy or resolve a human approval while retaining owner COW.
    public mutating func updateEngine(_ update: (UIWorkflowMachinesEngine) -> Void) {
        guard !disposed else { return }
        unique()
        let detached = liveEngine.copy()
        update(detached)
        storage = Storage(detached.copy())
        consumeEvents(at: lastTime)
        updatePresentation(at: lastTime)
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        unique()
        liveEngine.paused = true
        disposed = true
        isVisible = false
        isAvailable = false
        lastTime = time
        dots = []
        effects = []
        focusedID = nil
        motion = .init()
    }
}

extension UIWorkflowMachinesState {
    public func draw<L: ControlDrawing>(
        id: String? = nil, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard !disposed, isAvailable, body.width > 0 else { return }
        let id = id ?? self.id
        let actualFocus = focused ?? focusedID
        let clip = body.clipped(to: viewport)
        guard clip.width > 0, clip.height > 0 else { return }
        func hit(
            _ rect: Rect, _ value: String, _ label: String, role: ControlRegion<L.Action>.AccessibilityRole = .button,
            checked: Bool? = nil
        ) {
            let r = rect.clipped(to: clip)
            guard r.width > 0, r.height > 0 else { return }
            let h = ControlRegion<L.Action>(
                r, .choose, value, accessibility: .init(label: label, role: role, checked: checked), keyboardID: value)
            list.hits.append(h)
        }
        func focusRing(_ rect: Rect, _ value: String) {
            if actualFocus == value { list.commands.append(.roundedStroke(rect.inset(1), 7, 2, .accent)) }
        }
        list.commands.append(.clip(clip))
        list.commands.append(.clip(selectorViewport))
        for (type, rect) in choices {
            let chosen = selected == type
            let name = graph.machine(type).map { $0.short ?? $0.name } ?? type
            let value = id + ".machine." + type
            list.commands.append(.rounded(rect.inset(2), 7, chosen ? .selected : .panel))
            list.commands.append(.centerText(rect, name, 12, chosen ? .text : .muted, false))
            focusRing(rect, value)
            hit(rect.clipped(to: selectorViewport), value, name, role: .radio, checked: chosen)
        }
        list.commands.append(.unclip)
        let pickerClip = pickerViewport.clipped(to: clip)
        if pickerClip.width > 0, pickerClip.height > 0 {
            let selectorGroup = ControlRegion<L.Action>(
                pickerClip, .choose, id + ".machines",
                accessibility: .init(
                    label: "Workflow", help: maximumPickerOffset > 0 ? "Scrolls sideways to more workflows." : nil,
                    role: .radioGroup, only: true))
            list.hits.append(selectorGroup)
        }
        let enabled = graph.machine(selected) != nil
        let fireID = id + ".fire"
        let fireState: UIControls.State =
            !enabled ? .disabled : actualFocus == fireID ? .focused : hovered == fireID ? .hovered : .normal
        UIControls.button("Fire event", in: fireRect, variant: .primary, state: fireState, into: &list)
        if enabled { hit(fireRect, fireID, "Fire event") }
        list.commands.append(.clip(chartViewport))
        list.commands.append(.rounded(chartViewport, 10, .background))
        let scale = chartFrame.width / layout.width
        func point(_ p: UIStatePoint) -> UIStatePoint { .init(chartFrame.x + p.x * scale, chartFrame.y + p.y * scale) }
        func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
            let p = point(.init(x, y))
            return Rect(p.x, p.y, width * scale, height * scale)
        }
        var background: [UIBatchMark] = []
        for y in stride(from: chartViewport.y + 8, to: chartViewport.y + chartViewport.height, by: 16) {
            for x in stride(from: chartFrame.x + 8, to: chartFrame.x + chartFrame.width, by: 16)
            where x >= chartViewport.x && x <= chartViewport.x + chartViewport.width {
                background.append(.init(x, y, 1.5))
            }
        }
        list.commands.append(.marks(background, .circle, .line))
        for edge in layout.edges {
            for (i, pair) in zip(edge.samples, edge.samples.dropFirst()).enumerated() where !edge.dashed || i % 3 != 2 {
                let a = point(pair.0)
                let b = point(pair.1)
                list.commands.append(.line(a.x, a.y, b.x, b.y, 1.4 * scale, .muted))
            }
            if let end = edge.samples.last, let before = edge.samples.dropLast().last {
                let p = point(end)
                let q = point(before)
                let angle = atan2(p.y - q.y, p.x - q.x)
                let length = 7 * scale
                list.commands.append(
                    .triangle(
                        p.x, p.y, p.x - length * cos(angle - 0.45), p.y - length * sin(angle - 0.45),
                        p.x - length * cos(angle + 0.45), p.y - length * sin(angle + 0.45), .muted))
            }
            if !edge.label.isEmpty {
                let p = point(edge.labelPoint)
                let w = Double(edge.label.count) * 7 * scale + 8
                let r = Rect(p.x - w / 2, p.y - 10 * scale, w, 15 * scale)
                list.commands.append(.rounded(r, 2, .background))
                list.commands.append(.centerText(r, edge.label, 11 * scale, .muted, true))
            }
        }
        let counts = stateCounts()
        let machine = graph.machine(selected)
        for position in layout.positions {
            let p = position.point
            let pose = motion.node(position.id)
            let opacity = pose.opacity
            if position.id == "done" {
                list.commands.append(.ellipse(box(p.x - 10, p.y - 10, 20, 20), .text.opacity(opacity)))
                list.commands.append(.ellipse(box(p.x - 5, p.y - 5, 10, 10), .background.opacity(opacity)))
                continue
            }
            guard let state = machine?.state(position.id) else { continue }
            let r = box(p.x - layout.nodeWidth / 2, p.y - 22, layout.nodeWidth, 44)
            let count = pose.count
            let level = pose.activeLevel
            list.commands.append(.rounded(r, 10 * scale, .panel.opacity(opacity)))
            if level > 0 { list.commands.append(.rounded(r, 10 * scale, .selected.opacity(opacity * level))) }
            if state.orch {
                let dashedOutlineStrokes: [(Ink, Double)] = [
                    (.line.opacity(opacity * (1 - level)), 1.5 * scale),
                    (.accent.opacity(opacity * level), (1.5 + 0.7 * level) * scale),
                ]
                for (ink, width) in dashedOutlineStrokes where ink.a > 0 {
                    for x in stride(from: r.x + 5, to: r.x + r.width - 3, by: 7 * scale) {
                        let end = min(r.x + r.width - 3, x + 4 * scale)
                        list.commands.append(.line(x, r.y, end, r.y, width, ink))
                        list.commands.append(.line(x, r.y + r.height, end, r.y + r.height, width, ink))
                    }
                    for y in stride(from: r.y + 5, to: r.y + r.height - 3, by: 7 * scale) {
                        let end = min(r.y + r.height - 3, y + 4 * scale)
                        list.commands.append(.line(r.x, y, r.x, end, width, ink))
                        list.commands.append(.line(r.x + r.width, y, r.x + r.width, end, width, ink))
                    }
                }
            } else {
                list.commands.append(.roundedStroke(r, 10 * scale, 1.5 * scale, .line.opacity(opacity * (1 - level))))
                if level > 0 {
                    list.commands.append(
                        .roundedStroke(r, 10 * scale, (1.5 + 0.7 * level) * scale, .accent.opacity(opacity * level)))
                }
            }
            let label = state.trigger ? machine?.event ?? "" : state.station
            let secs = String(format: "%gs", state.work ?? 0)
            let sub =
                state.hitl
                ? "human approval"
                : (state.work ?? 0) > 0
                    ? (state.trigger ? secs : "agent · " + secs)
                    : state.orch
                        ? (state.guardLabel != nil ? "decision" : state.fork != nil ? "fork → join" : "orchestrator")
                        : "trigger"
            list.commands.append(
                .styledText(
                    Rect(r.x + 10 * scale, r.y + 5 * scale, max(0, r.width - 16 * scale), 18 * scale),
                    [.init(label, .text.opacity(opacity), style: .init(bold: true))], 12 * scale, false))
            list.commands.append(
                .text(
                    Rect(r.x + 10 * scale, r.y + 23 * scale, max(0, r.width - 16 * scale), 15 * scale), sub, 11 * scale,
                    .muted.opacity(opacity), false))
            if count > 0 {
                let badge = box(p.x + layout.nodeWidth / 2 - 11, p.y - 29, 18, 18)
                list.commands.append(.ellipse(badge, .accent.opacity(opacity)))
                list.commands.append(.centerText(badge, String(count), 10 * scale, .onPrimary.opacity(opacity), false))
            }
        }
        if !reduced {
            for dot in dots {
                guard let edge = layout.edges.first(where: { $0.id == dot.edge }) else { continue }
                let t = min(1, max(0, (lastTime - dot.started) / 0.7))
                let eased = t * t * (3 - 2 * t)
                let p = point(edge.point(eased))
                list.commands.append(.ellipse(Rect(p.x - 4, p.y - 4, 8, 8), .accent))
                list.commands.append(.arc(Rect(p.x - 5.5, p.y - 5.5, 11, 11), 0, 2 * Double.pi, 1, .panel))
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(chartViewport, 10, 1, .line))
        focusRing(chartViewport, id + ".chart")
        let chartLabel = machine.map { $0.name + " statechart" } ?? "Workflow statechart (no workflows)"
        let chart = ControlRegion<L.Action>(
            chartViewport.clipped(to: clip), .choose, id + ".chart",
            accessibility: .init(
                label: chartLabel,
                help: maximumHorizontalOffset > 0 ? "Scrolls sideways. Use Left and Right arrow keys." : nil,
                role: .group,
                valueDescription: counts.keys.sorted().map { "\($0): \(counts[$0]!)" }.joined(separator: ", ")),
            keyboardID: id + ".chart")
        if chart.rect.width > 0, chart.rect.height > 0 { list.hits.append(chart) }
        list.commands.append(.clip(queueViewport))
        var qx = queueViewport.x - queueOffset
        list.commands.append(.text(Rect(qx, queueViewport.y, 40, 22), "Queue", 12, .muted, false))
        qx += 42
        if liveEngine.queue.isEmpty {
            list.commands.append(
                .text(
                    Rect(qx, queueViewport.y, max(0, queueViewport.width - 42), 22),
                    "empty · jobs start as soon as one of \(liveEngine.maxJobs) slots is free", 12, .muted, false))
        }
        for q in liveEngine.queue {
            let w = Double(q.event.count) * 6.5 + 16
            let pose = motion.queue(q.id)
            let r = Rect(
                qx + w * (1 - pose.scale) / 2, queueViewport.y + 1 + 10 * (1 - pose.scale), w * pose.scale,
                20 * pose.scale)
            let accent = q.event == machine?.event
            list.commands.append(.rounded(r, 5 * pose.scale, (accent ? Ink.selected : Ink.panel).opacity(pose.opacity)))
            list.commands.append(
                .centerText(r, q.event, 11 * pose.scale, (accent ? Ink.accent : Ink.muted).opacity(pose.opacity), true))
            qx += w + 6
        }
        list.commands.append(.unclip)
        list.commands.append(.clip(logRect))
        if logs.isEmpty {
            let text =
                machine.map {
                    "Live engine. Fire an event to start a " + $0.name.lowercased()
                        + " job, or wait for the next trigger."
                } ?? "No workflows yet: pass `machines` to run them here."
            list.commands.append(.text(logRect, text, 12, .muted, false))
        } else {
            for row in motion.rows {
                let log = row.item
                let opacity = row.pose.opacity
                list.commands.append(
                    .styledText(
                        Rect(logRect.x, logRect.y + row.pose.offsetY, logRect.width, 17),
                        [
                            .init("#\(log.jobID)  ", .muted.opacity(opacity)),
                            .init(log.name + "  ", .text.opacity(opacity)),
                            .init(log.text, (log.error ? Ink.danger : Ink.muted).opacity(opacity)),
                        ], 12, true))
            }
        }
        list.commands.append(.unclip)
        let logSummary = ControlRegion<L.Action>(
            logRect.clipped(to: clip), .choose, id + ".log",
            accessibility: .init(
                label: logs.map { "#\($0.jobID) \($0.name): \($0.text)" }.joined(separator: ". "), role: .staticText,
                only: true))
        if logSummary.rect.width > 0, logSummary.rect.height > 0 { list.hits.append(logSummary) }
        list.commands.append(.unclip)
    }
}
