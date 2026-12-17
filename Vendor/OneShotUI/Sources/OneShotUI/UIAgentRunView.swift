import Foundation

/// Native, reusable presentation of an actual AgentRun, translated from
/// trace.tsx, aiagent.tsx AtRunMap and examples/runs.tsx AgentRunLanes at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. The host supplies all updates and
/// timestamps. No provider, network, task, timer, window or simulation runs here.
public struct UIAgentRunView: Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        case waterfall, transit, lanes
        public var label: String {
            switch self {
            case .waterfall: return "Waterfall"
            case .transit: return "Transit map"
            case .lanes: return "Lanes"
            }
        }
    }
    public enum Selection: Sendable, Equatable {
        case span(String)
        case event(String)
        case station(String)
        case line(String)
    }
    public enum Effect: Sendable, Equatable {
        case selected(Selection?)
        case focus(String)
        case announcement(String)
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
        public init(
            consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
            remainderHorizontal: Double = 0
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public struct Stop: Sendable, Equatable {
        public let line, station: String
        public init(_ line: String, _ station: String) {
            self.line = line
            self.station = station
        }
    }
    public enum StationChoice: Sendable {
        case automatic, hidden
        case stop(Stop)
    }
    public struct TransitRow: Sendable { public let span: UIAgentRun.Span, stop: Stop?, agent: Int }
    public struct Transit: Sendable {
        public let rows: [TransitRow], marks: [UIAgentTransitMap.StationMark], tokens: [UIAgentTransitMap.Token],
            lines: Set<String>
    }
    private static let selectionRoutes: [(String, @Sendable (String) -> Selection)] = [
        ("waterfall.row.", Selection.span), ("waterfall.event.", Selection.event),
        ("lanes.row.", Selection.span), ("transit.row.", Selection.span),
        ("transit.station.", Selection.station), ("transit.line.", Selection.line),
    ]
    private static let transitRowHeight = 42.0, transitViewportHeight = 252.0
    public private(set) var run: UIAgentRun, mode: Mode, selection: Selection?
    public private(set) var waterfall: UITraceWaterfall?
    public private(set) var lanes: UILaneGraph<UILaneItem<UIAgentRun.Span>>
    public private(set) var transit: Transit
    private(set) var horizontal = 0.0, vertical = 0.0, tableHorizontal = 0.0
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, coarse = false
    private(set) var metricRevision = 0, modelRevision = 0
    private(set) var preparedBounds = Rect(0, 0, 0, 0), contentBounds = Rect(0, 0, 0, 0)
    private(set) var preparedCommands: [DrawCommand] = []
    private(set) var preparedHits: [ControlRegion<ControlAction>] = []
    public var displayedTransitTokens: [UIAgentTransitMap.Token] {
        transit.tokens.map { token in
            let p = glides[token.id]
            return UIAgentTransitMap.Token(
                id: token.id, number: token.number, line: p?.line ?? token.line,
                distance: p?.distance ?? token.distance, error: token.error)
        }
    }
    public var stationOverrides: [String: StationChoice] = [:] { didSet { modelDirty = true } }
    public var stationResolver: (@Sendable (UIAgentRun.Span, UIAgentRun) -> StationChoice)? {
        didSet { modelDirty = true }
    }
    private struct Glide: Sendable { var line: String, distance: Double }
    private var glides: [String: Glide] = [:], moving = false, firstPresentation = true, modelDirty = false
    private var effects: [Effect] = [], id = "agent.run", lastModelAt = 0.0, lastLatest = 0.0
    private var transitMaxScroll: Double {
        max(0, Double(transit.rows.count) * Self.transitRowHeight - Self.transitViewportHeight)
    }
    private var selectedSpan: String? {
        if case .span(let span) = selection { return span }
        return nil
    }
    private var hoveredSpan: String?
    private struct FrameKey: Equatable, Sendable {
        let id: String
        let bounds, viewport: Rect
        let model, presentation: Int
        let visible, reduced, coarse: Bool
        let time: Double?
    }
    private var frameKey: FrameKey?, presentationRevision = 0, cachedTextRevision = -1, cachedTextSelection: Selection?,
        lastPointerValue: String?
    private var duration = UIAnimatedNumber("0.0 s"), tokens = UIAnimatedNumber("0"), cost = UIAnimatedNumber("$0.0000")
    private var summary = "", detailTitle = "", detailLines: [String] = [], rowText: [String: RowText] = [:]
    private struct RowText: Sendable { let meta, duration, tokens, cost, label: String }
    public init(run: UIAgentRun, mode: Mode = .waterfall, subtitle: String = "", id: String = "agent.run") {
        let run = Self.valid(run) ? run : UIAgentRun()
        self.run = run
        self.mode = mode
        self.id = id
        lastLatest = run.latestMs
        lanes = UILaneGraph(layout: Self.laneLayout(run))
        transit = Self.transitModel(run)
        waterfall = Self.trace(run, subtitle: subtitle)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public var isAnimating: Bool {
        visible
            && (waterfall?.isAnimating == true && mode == .waterfall || mode == .transit && moving
                || lanes.isAnimating && mode == .lanes || duration.isAnimating || tokens.isAnimating
                || cost.isAnimating)
    }
    public var nextDeadline: Double? {
        guard visible else { return nil }
        if isAnimating { return lastTime + (coarse ? 1.0 / 30 : 1.0 / 60) }
        return [
            duration.nextDeadline, tokens.nextDeadline, cost.nextDeadline, mode == .lanes ? lanes.nextDeadline : nil,
        ].compactMap { $0 }.min()
    }
    public mutating func takeEffects() -> [Effect] {
        _ = lanes.takeEffects()
        return effects.drain(keepingCapacity: true)
    }
    /// A real run update replaces the shared model for all three views. Invalid
    /// or stale host clocks are rejected before any state changes.
    public mutating func replace(run: UIAgentRun, subtitle: String = "", at time: Double) {
        guard accepts(time), Self.valid(run) else { return }
        let previousClosed = waterfall?.closed ?? []
        let previousSelection = selection
        let wasRunning = self.run.status == .running
        let previousRows = transit.rows.count
        self.run = run
        lastTime = time
        lastModelAt = time
        lastLatest = run.latestMs
        modelRevision += 1
        waterfall = Self.trace(run, subtitle: subtitle)
        for closed in previousClosed { _ = waterfall?.toggle(closed) }
        if wasRunning || run.status == .running {
            seekWaterfall(to: lastLatest, at: time)
        } else {
            firstPresentation = true
        }
        lanes.replace(layout: Self.laneLayout(run), at: time)
        let nearEnd = transitMaxScroll - vertical < 67
        transit = Self.transitModel(run, overrides: stationOverrides, resolver: stationResolver)
        if run.status == .running, transit.rows.count > previousRows, nearEnd {
            vertical = transitMaxScroll
        }
        if let previousSelection, !contains(previousSelection) {
            selection = nil
            effects.append(.selected(nil))
        }
        synchronizeSelection()
        modelDirty = false
    }
    @discardableResult public mutating func setMode(_ mode: Mode, at time: Double) -> Bool {
        guard accepts(time), mode != self.mode else { return false }
        self.mode = mode
        lastTime = time
        horizontal = 0
        vertical = 0
        tableHorizontal = 0
        presentationRevision += 1
        return true
    }
    public func recommendedHeight(width: Double) -> Double {
        Self.recommendedHeight(run: run, mode: mode, width: width)
    }
    public static func recommendedHeight(run: UIAgentRun, mode: Mode, width: Double) -> Double {
        guard width.isFinite, width > 0 else { return 0 }
        switch mode {
        case .waterfall:
            return 42 + (width < 660 ? 88 : 60) + 34 + (run.events.isEmpty ? 0 : 32) + Double(
                run.spans.count + (run.roots.count == 1 ? 0 : 1)) * 40 + 112
        case .transit:
            return 52 + Self.mapHeight(width) + Self.legendHeight(width: width, lines: transitModel(run).lines) + 36
                + transitViewportHeight + 112
        case .lanes: return 440 + 112
        }
    }
    /// Preparation caches all formatted strings, lane paths, native commands
    /// and accessibility rows. draw only appends that immutable presentation.
    public mutating func prepare(
        id: String = "agent.run", in bounds: Rect, viewport: Rect, at time: Double, visible: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(bounds), Self.valid(viewport) else { return }
        let wasVisible = self.visible
        let dt = wasVisible && visible ? min(0.05, max(0, time - lastTime)) : 0
        self.id = id
        lastTime = time
        let clipped = bounds.clipped(to: viewport)
        self.visible = visible && clipped.height > 0
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        if modelDirty {
            transit = Self.transitModel(run, overrides: stationOverrides, resolver: stationResolver)
            modelRevision += 1
            modelDirty = false
        }
        if preparedBounds.width != bounds.width || preparedBounds.height != bounds.height { metricRevision += 1 }
        preparedBounds = bounds
        let panelHeight = max(0, bounds.height - 112)
        contentBounds = Rect(bounds.x, bounds.y, bounds.width, panelHeight)
        if firstPresentation, self.visible {
            firstPresentation = false
            lastModelAt = time
            if run.status == .running {
                seekWaterfall(to: lastLatest, at: time)
            } else {
                waterfall?.replay(at: time, reducedMotion: reducedMotion)
            }
        }
        waterfall?.advance(at: time, visible: self.visible && mode == .waterfall, reducedMotion: reducedMotion)
        if run.status == .running, mode == .waterfall, self.visible {
            let now = max(lastLatest, lastLatest + max(0, time - lastModelAt) * 1000)
            seekWaterfall(to: now, at: time)
        }
        lanes.advance(at: time, visible: self.visible && mode == .lanes, reducedMotion: reducedMotion)
        lanes.prepare(
            width: bounds.width, height: mode == .lanes ? min(440, panelHeight) : 440, rowHeight: 42, laneWidth: 14)
        _ = lanes.takeEffects()
        stepGlides(dt: dt, snap: !self.visible || reducedMotion)
        cacheText(at: time)
        let key = FrameKey(
            id: id, bounds: bounds, viewport: viewport, model: modelRevision, presentation: presentationRevision,
            visible: self.visible, reduced: reducedMotion, coarse: coarse, time: isAnimating ? time : nil)
        if frameKey == key { return }
        frameKey = key
        var list = DrawingList<ControlAction>(width: bounds.width, height: bounds.height)
        if self.visible, clipped.width > 0, clipped.height > 0 {
            list.commands.append(.clip(clipped))
            switch mode {
            case .waterfall:
                waterfall?.draw(
                    id: id + ".waterfall", in: contentBounds, at: time, scroll: vertical, horizontal: horizontal,
                    reducedMotion: reducedMotion, visibleIn: viewport, into: &list)
            case .transit: prepareTransit(into: &list)
            case .lanes: prepareLanes(into: &list)
            }
            drawDetails(in: Rect(bounds.x, contentBounds.y + contentBounds.height + 8, bounds.width, 104), into: &list)
            list.commands.append(.unclip)
        }
        preparedCommands = list.commands
        preparedHits = list.hits.map { value in
            var hit = value
            hit.rect = hit.rect.clipped(to: clipped)
            if hit.rect.width <= 0 || hit.rect.height <= 0 { hit.accessibility.only = true }
            return hit
        }
    }
    public func draw<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        list.commands.append(contentsOf: preparedCommands)
        list.hits.append(contentsOf: preparedHits.map { $0.replacingAction(L.Action.choose) })
        if let focused, let hit = preparedHits.first(where: { $0.value == focused }), hit.rect.width > 0,
            hit.rect.height > 0
        {
            list.commands.append(.roundedStroke(hit.rect.inset(1), 4, 1.5, .accent))
        }
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        let prefix = id + "."
        guard accepts(time), value.hasPrefix(prefix) else { return false }
        let action = value.dropFirst(prefix.count)
        let toggle = "waterfall.toggle."
        if action.hasPrefix(toggle) {
            guard waterfall?.toggle(String(action.dropFirst(toggle.count))) == true else { return false }
            lastTime = time
            presentationRevision += 1
            if let selected = waterfall?.selected, selection != .span(selected) {
                selection = .span(selected)
                synchronizeSelection()
                effects.append(.selected(selection))
            }
            return true
        }
        for (route, makeSelection) in Self.selectionRoutes where action.hasPrefix(route) {
            return select(makeSelection(String(action.dropFirst(route.count))), at: time)
        }
        return false
    }
    @discardableResult public mutating func select(_ next: Selection?, at time: Double) -> Bool {
        guard accepts(time), next.map({ contains($0) }) ?? true else { return false }
        lastTime = time
        selection = next
        presentationRevision += 1
        synchronizeSelection()
        effects.append(.selected(next))
        return true
    }
    private func contains(_ value: Selection) -> Bool {
        switch value {
        case .span(let id): return run.spans.contains { $0.id == id }
        case .event(let id): return run.events.contains { $0.id == id }
        case .station(let id):
            return UIAgentTransitMap.stations.contains { $0.id == id }
                || UIAgentTransitMap.hubs.contains { $0.id == id }
        case .line(let id): return UIAgentTransitMap.lineIDs.contains(id)
        }
    }
    private mutating func synchronizeSelection() {
        switch selection {
        case .span(let id):
            waterfall?.select(id)
            lanes.synchronizeSelection([id])
            if let row = lanes.layout.index[id] { lanes.synchronizeActive(row) }
        case .event(let id):
            waterfall?.selectAnnotation(id)
            lanes.synchronizeSelection([])
        default:
            waterfall?.select(nil)
            waterfall?.selectAnnotation(nil)
            lanes.synchronizeSelection([])
        }
    }
    @discardableResult public mutating func key(_ key: UITraceKey, at time: Double, events: Bool = false) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        presentationRevision += 1
        if mode == .waterfall {
            let selected = events ? waterfall?.moveAnnotation(key) : waterfall?.move(key)
            if let selected {
                selection = events ? .event(selected) : .span(selected)
                effects.append(.selected(selection))
            }
            if let waterfall {
                vertical = waterfall.revealSelected(in: contentBounds, scroll: vertical)
                horizontal = waterfall.revealSelectedHorizontal(in: contentBounds, horizontal: horizontal)
            }
            return selected != nil
        }
        if mode == .lanes {
            lanes.focus(true)
            let laneKey: UILaneGraph<UILaneItem<UIAgentRun.Span>>.Key
            switch key {
            case .up: laneKey = .up
            case .down: laneKey = .down
            case .left: laneKey = .left
            case .right: laneKey = .right
            case .home: laneKey = .home
            case .end: laneKey = .end
            case .pageUp: laneKey = .pageUp
            case .pageDown: laneKey = .pageDown
            case .activate: laneKey = .enter
            }
            let handled = lanes.key(laneKey)
            if let selected = lanes.activeID {
                selection = .span(selected)
                synchronizeSelection()
                effects.append(.selected(selection))
                effects.append(.focus(id + ".lanes.row." + selected))
            }
            return handled
        }
        guard !transit.rows.isEmpty else { return false }
        let current = selectedSpan.flatMap { id in transit.rows.firstIndex { $0.span.id == id } } ?? -1
        let next: Int
        switch key {
        case .home: next = 0
        case .end: next = transit.rows.count - 1
        case .up, .left: next = max(0, current - 1)
        case .down, .right: next = min(transit.rows.count - 1, current + 1)
        case .pageUp: next = max(0, current - 5)
        case .pageDown: next = min(transit.rows.count - 1, current + 5)
        case .activate: next = max(0, current)
        }
        vertical = min(
            transitMaxScroll,
            max(
                0, min(vertical, Double(next) * Self.transitRowHeight),
                Double(next + 1) * Self.transitRowHeight - Self.transitViewportHeight))
        return select(.span(transit.rows[next].span.id), at: time)
    }
    @discardableResult public mutating func scroll(
        by delta: Double, horizontal x: Double = 0, table: Bool = false, at time: Double
    ) -> Bool {
        scrollResult(by: delta, horizontal: x, table: table, at: time).handled
    }
    public mutating func scrollResult(by delta: Double, horizontal x: Double = 0, table: Bool = false, at time: Double)
        -> ScrollResult
    {
        guard accepts(time), delta.isFinite, x.isFinite else {
            return ScrollResult(remainderVertical: delta.isFinite ? delta : 0, remainderHorizontal: x.isFinite ? x : 0)
        }
        lastTime = time
        let scrollingLanes = mode == .lanes
        let oldY = scrollingLanes ? lanes.scrollOffset : vertical
        let oldX = scrollingLanes ? lanes.horizontalOffset : (table ? tableHorizontal : horizontal)
        if scrollingLanes {
            _ = lanes.scroll(by: delta, horizontal: x)
        } else if mode == .waterfall, let waterfall {
            let l = waterfall.layout(in: contentBounds)
            vertical = min(l.verticalMaximum, max(0, vertical + delta))
            horizontal = min(l.horizontalMaximum, max(0, horizontal + x))
        } else {
            vertical = min(transitMaxScroll, max(0, vertical + delta))
            if table {
                tableHorizontal = min(max(0, 640 - contentBounds.width), max(0, tableHorizontal + x))
            } else {
                horizontal = min(
                    max(0, (contentBounds.width < 640 ? 820 : contentBounds.width) - contentBounds.width),
                    max(0, horizontal + x))
            }
        }
        let consumedY = (scrollingLanes ? lanes.scrollOffset : vertical) - oldY
        let consumedX = (scrollingLanes ? lanes.horizontalOffset : (table ? tableHorizontal : horizontal)) - oldX
        if consumedY != 0 || consumedX != 0 { presentationRevision += 1 }
        return ScrollResult(
            consumedVertical: consumedY, consumedHorizontal: consumedX, remainderVertical: delta - consumedY,
            remainderHorizontal: x - consumedX)
    }
    public mutating func pointer(_ value: String?, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        if value != lastPointerValue {
            lastPointerValue = value
            presentationRevision += 1
        }
        if mode == .lanes {
            let row = value.flatMap { lanes.rowIndex(for: $0, id: id + ".lanes") }
            lanes.hover(row)
        }
        let prefix = id + ".transit.row."
        hoveredSpan = value.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }
        return value.map { $0.hasPrefix(id) } ?? false
    }
    private static func laneLayout(_ run: UIAgentRun) -> UILaneLayout<UILaneItem<UIAgentRun.Span>> {
        let items = run.laneNodes().map {
            UILaneItem($0.id, parents: $0.parents, time: $0.time, group: $0.group, content: $0.span)
        }
        return UILaneLayout(items, options: .init(order: .input, direction: .up))
    }
    private mutating func seekWaterfall(to latest: Double, at time: Double) {
        waterfall?.seek(to: max(0, (latest - run.startedAt) / 1000), at: time)
        if run.status == .running { waterfall?.resume(at: time) }
    }
    /// Source station dispatch: agents go to the intake/hubs, model calls to
    /// Analyst, retrieval to Recall, people to Human and tools by name.
    public static func station(for span: UIAgentRun.Span, in run: UIAgentRun) -> Stop? {
        switch span.kind {
        case .human: return Stop("approvals", "Human")
        case .retrieval: return Stop("memory", "Recall")
        case .llm: return Stop("research", "Analyst")
        case .chain: return nil
        case .agent:
            let sub = run.nearestAgent(for: span) != nil
            if !sub
                && !run.spans.contains(where: { $0.kind == .agent && $0.id != span.id && $0.startMs < span.startMs })
            {
                return Stop("research", "Intake")
            }
            let others = run.spans.filter { $0.kind == .agent && $0.startMs <= span.startMs && $0.id != span.id }.count
            return [Stop("research", "Research"), Stop("research", "Product"), Stop("payments", "Finance")][
                ((others - 1) % 3 + 3) % 3]
        case .tool:
            let name = span.name.lowercased()
            let patterns: [([String], Stop)] = [
                (["memor", "recall", "remember", "embed", "vector", "index"], Stop("memory", "Recall")),
                (
                    ["search", "web", "browse", "fetch", "lookup", "find", "get", "read", "query", "list"],
                    Stop("payments", "Search")
                ),
                (
                    ["refund", "pay", "charge", "invoice", "bill", "book", "purchase", "order", "checkout"],
                    Stop("payments", "Pay agent")
                ),
                (
                    ["deploy", "publish", "release", "send", "email", "notify", "post", "ship"],
                    Stop("research", "Deploy")
                ),
                (
                    ["ledger", "write", "save", "create", "update", "insert", "ticket", "record", "log", "store"],
                    Stop("payments", "Ledger")
                ),
                (
                    ["eval", "grade", "score", "test", "check", "verify", "validate", "review", "lint"],
                    Stop("evals", "Grader")
                ),
            ]
            return patterns.first { tokens, _ in tokens.contains { name.contains($0) } }?.1 ?? Stop("evals", "Evals")
        }
    }
    public static func transitModel(
        _ run: UIAgentRun, overrides: [String: StationChoice] = [:],
        resolver: (@Sendable (UIAgentRun.Span, UIAgentRun) -> StationChoice)? = nil
    ) -> Transit {
        let byStart: ((offset: Int, element: UIAgentRun.Span), (offset: Int, element: UIAgentRun.Span)) -> Bool = {
            $0.element.startMs == $1.element.startMs ? $0.offset < $1.offset : $0.element.startMs < $1.element.startMs
        }
        let spans = run.spans.enumerated()
        let agents = spans.filter { $0.element.kind == .agent }.sorted(by: byStart).map(\.element)
        var numbers: [String: Int] = [:]
        let byID = arSpanMap(run.spans)
        for (i, agent) in agents.enumerated() { numbers[agent.id] = i + 1 }
        func nearestAgent(_ s: UIAgentRun.Span) -> UIAgentRun.Span? {
            var parent = s.parentId
            var seen = Set([s.id])
            while let id = parent, seen.count <= 64, seen.insert(id).inserted, let p = byID[id] {
                if p.kind == .agent { return p }
                parent = p.parentId
            }
            return nil
        }
        func owner(_ s: UIAgentRun.Span) -> String {
            s.kind == .agent ? s.id : nearestAgent(s)?.id ?? agents.first?.id ?? ""
        }
        let hubs = [Stop("research", "Research"), Stop("research", "Product"), Stop("payments", "Finance")]
        var agentStops: [String: Stop] = [:]
        var groupStart = 0
        while groupStart < agents.count {
            var groupEnd = groupStart + 1
            while groupEnd < agents.count, agents[groupEnd].startMs == agents[groupStart].startMs { groupEnd += 1 }
            for i in groupStart..<groupEnd {
                let agent = agents[i]
                let intake = nearestAgent(agent) == nil && groupStart == 0
                let others = groupEnd - 1
                agentStops[agent.id] = intake ? Stop("research", "Intake") : hubs[((others - 1) % 3 + 3) % 3]
            }
            groupStart = groupEnd
        }
        func defaultStop(_ s: UIAgentRun.Span) -> Stop? {
            s.kind == .agent ? agentStops[s.id] : station(for: s, in: run)
        }
        func stop(_ s: UIAgentRun.Span) -> Stop? {
            switch resolver?(s, run) ?? overrides[s.name] ?? overrides[s.kind.rawValue] ?? .automatic {
            case .hidden: return nil
            case .automatic: return defaultStop(s)
            case .stop(let p):
                return UIAgentTransitMap.stationPosition(line: p.line, station: p.station) != nil ? p : defaultStop(s)
            }
        }
        let rows = spans.sorted(by: byStart).map {
            TransitRow(span: $0.element, stop: stop($0.element), agent: numbers[owner($0.element)] ?? 1)
        }
        var grouped: [String: [String: [TransitRow]]] = [:]
        var lines = Set<String>()
        var order: [Stop] = []
        for row in rows {
            guard let stop = row.stop else { continue }
            if grouped[stop.line]?[stop.station] == nil { order.append(stop) }
            grouped[stop.line, default: [:]][stop.station, default: []].append(row)
            lines.insert(stop.line)
        }
        let marks = order.map { stop -> UIAgentTransitMap.StationMark in
            let all = grouped[stop.line]?[stop.station] ?? []
            let running = all.filter { $0.span.status == .running }
            return .init(
                line: stop.line, station: stop.station, visits: all.count, running: running.count,
                errors: all.filter { $0.span.status == .error }.count,
                waitingCount: running.filter { $0.span.kind == .human }.count)
        }
        let owners: [UIAgentRun.Span?] =
            agents.isEmpty
            ? (run.status == .running ? [nil] : []) : agents.filter { $0.status == .running }.map { Optional($0) }
        let tokens = owners.compactMap { agent -> UIAgentTransitMap.Token? in
            let mine = rows.filter { $0.stop != nil && (agent == nil || owner($0.span) == agent!.id) }
            guard let current = mine.last(where: { $0.span.status == .running && $0.span.kind != .agent }) ?? mine.last,
                let stop = current.stop,
                let position = UIAgentTransitMap.stationPosition(line: stop.line, station: stop.station)
            else { return nil }
            return .init(
                id: agent?.id ?? "run", number: agent.flatMap { numbers[$0.id] } ?? 1, line: stop.line,
                distance: position, error: current.span.status == .error)
        }
        return Transit(
            rows: rows.filter { $0.span.kind != .agent && $0.span.kind != .chain }, marks: marks, tokens: tokens,
            lines: lines)
    }
    private mutating func stepGlides(dt: Double, snap: Bool) {
        moving = false
        let ids = Set(transit.tokens.map(\.id))
        glides = glides.filter { ids.contains($0.key) }
        for token in transit.tokens {
            var g = glides[token.id] ?? Glide(line: token.line, distance: token.distance)
            if snap {
                g = Glide(line: token.line, distance: token.distance)
            } else {
                if g.line != token.line, let p = UIAgentTransitMap.point(on: g.line, distance: g.distance) {
                    g.line = token.line
                    g.distance = UIAgentTransitMap.nearest(on: g.line, to: .init(p.x, p.y)) ?? token.distance
                }
                let gap = token.distance - g.distance
                let step = 340 * dt
                if abs(gap) <= step {
                    g.distance = token.distance
                } else {
                    g.distance += (gap < 0 ? -1 : 1) * step
                    moving = true
                }
            }
            glides[token.id] = g
        }
    }
    private static func trace(_ run: UIAgentRun, subtitle: String) -> UITraceWaterfall? {
        let latest = run.latestMs
        let live = run.status == .running
        let end = max(0.5, (latest - run.startedAt) / 1000)
        let total = live ? max(4, ceil(end * 1.25)) : max(end * 1.15, end)
        let ids = Set(run.spans.map(\.id))
        let roots = run.spans.filter { $0.parentId == nil || !ids.contains($0.parentId!) }
        // Use an ID absent from the caller's namespace, including NUL IDs.
        var root = "\u{0}run"
        while ids.contains(root) { root += "\u{0}" }
        let own = roots.count != 1
        let ownID = own ? root : nil
        var spans = run.spans.map { s -> UITraceSpan in
            let start = max(0, (s.startMs - run.startedAt) / 1000)
            let open = s.endMs == nil && live
            let end = open ? total : max(start, ((s.endMs ?? latest) - run.startedAt) / 1000)
            let kind: UITraceKind = s.kind == .llm ? .llm : (s.kind == .agent || s.kind == .chain ? .agent : .tool)
            let icon: IconName? =
                s.kind == .retrieval ? .search : (s.kind == .human ? .person : (s.kind == .chain ? .stackedPanes : nil))
            return UITraceSpan(
                s.id, s.name, parent: s.parentId.flatMap { ids.contains($0) ? $0 : ownID } ?? ownID, kind: kind,
                start: start, duration: max(0.001, end - start), meta: s.model ?? "", cost: s.costUsd ?? 0,
                tokens: Int(min(Double(Int.max / 2), max(0, (s.tokens?.input ?? 0) + (s.tokens?.output ?? 0)))),
                error: s.status == .error ? s.error ?? "" : nil, cancelled: s.status == .cancelled, open: open,
                icon: icon)
        }
        if own {
            spans.insert(
                UITraceSpan(
                    root, run.name, kind: .agent, start: 0, duration: max(0.001, live ? total : end), open: live), at: 0
            )
        }
        let annotations = run.events.map { e -> UITraceAnnotation in
            let ink: Ink =
                e.kind == .error ? .danger : (e.kind == .approval ? .success : (e.kind == .retry ? .warning : .accent))
            return UITraceAnnotation(
                e.id, e.label, at: max(0, (e.atMs - run.startedAt) / 1000), detail: e.detail ?? "", ink: ink)
        }
        return try? UITraceWaterfall(
            spans: spans, total: total, annotations: annotations, title: run.name, subtitle: subtitle, live: live,
            outcome: run.status == .error ? .failed : (run.status == .cancelled ? .cancelled : .complete))
    }
    private mutating func cacheText(at time: Double) {
        duration.advance(at: time, visible: visible, reducedMotion: reducedMotion)
        tokens.advance(at: time, visible: visible, reducedMotion: reducedMotion)
        cost.advance(at: time, visible: visible, reducedMotion: reducedMotion)
        guard cachedTextRevision != modelRevision || cachedTextSelection != selection else { return }
        cachedTextRevision = modelRevision
        cachedTextSelection = selection
        let totals = run.totals()
        let seconds = String(format: "%.1f s", totals.durationMs / 1000)
        let tokenText = Self.compact(totals.tokens.input + totals.tokens.output)
        let costText = String(format: "$%.4f", totals.costUsd)
        for (metric, text) in [(\Self.duration, seconds), (\Self.tokens, tokenText), (\Self.cost, costText)] {
            self[keyPath: metric].setText(text, at: time)
            self[keyPath: metric].prepare(fontSize: 12)
        }
        summary =
            "\(transit.rows.count) steps · \(seconds) · \(tokenText) tokens · \(costText) · \(totals.llmCalls) model calls · \(totals.toolCalls) tools · \(totals.errors) errors"
        let latest = run.latestMs
        rowText = Dictionary(
            uniqueKeysWithValues: run.spans.map { s in
                let elapsed = max(0, (s.endMs ?? latest) - s.startMs)
                let dur = s.endMs == nil ? "running" : String(format: "%.1f s", elapsed / 1000)
                let tok = s.tokens.map { Self.compact($0.input + $0.output) + " tok" } ?? "—"
                let usd = s.costUsd.map { String(format: "%.4f", $0) } ?? "—"
                let meta = s.model ?? s.kind.rawValue
                return (
                    s.id,
                    RowText(
                        meta: meta, duration: dur, tokens: tok, cost: usd,
                        label: s.name + ", " + s.status.rawValue + ", " + dur + ", " + tok
                            + (s.error.map { ", " + $0 } ?? ""))
                )
            })
        detailTitle = "Inspect a span or an event"
        detailLines = ["All views share the same run and selection."]
        if case .span(let selected) = selection, let span = run.spans.first(where: { $0.id == selected }),
            let text = rowText[span.id]
        {
            detailTitle = span.name + " · " + span.status.rawValue
            detailLines = [
                text.meta + " · " + text.duration + " · " + text.tokens + " · USD " + text.cost,
                "Start " + String(format: "%.3f s", max(0, span.startMs - run.startedAt) / 1000)
                    + (span.error.map { " · " + $0 } ?? ""),
            ]
            if !span.attributes.isEmpty { detailLines.append(Self.attributes(span.attributes)) }
        } else if case .event(let selected) = selection, let event = run.events.first(where: { $0.id == selected }) {
            detailTitle = event.label + " · " + event.kind.rawValue
            detailLines = [
                String(format: "%.3f s", max(0, event.atMs - run.startedAt) / 1000)
                    + (event.detail.map { " · " + $0 } ?? "")
            ]
            if !event.attributes.isEmpty { detailLines.append(Self.attributes(event.attributes)) }
        } else if case .station(let selected) = selection {
            let matching = transit.marks.filter { $0.station == selected }
            detailTitle = selected
            detailLines = [
                "\(matching.reduce(0){$0+$1.visits}) visits · \(matching.reduce(0){$0+$1.running}) running · \(matching.reduce(0){$0+$1.errors}) failed · \(matching.reduce(0){$0+$1.waitingCount}) waiting for approval"
            ]
        } else if case .line(let selected) = selection {
            detailTitle = UIAgentTransitMap.route(selected)?.label ?? selected
            detailLines = ["\(transit.marks.filter{$0.line==selected}.reduce(0){$0+$1.visits}) visits on this line."]
        }
    }
    private func prepareLanes(into list: inout DrawingList<ControlAction>) {
        list.commands.append(.roundedStroke(contentBounds, 8, 1, .line))
        if lanes.layout.rows.isEmpty {
            list.text(
                "No steps yet.", contentBounds.x + 12, contentBounds.y + 12, contentBounds.width - 24, size: 12,
                ink: .muted)
        }
        lanes.draw(
            id: id + ".lanes", label: run.name + " steps", in: contentBounds,
            emphasis: { $0.node.content.status == .running }, rowLabel: { rowText[$0.node.id]?.label ?? $0.node.id },
            renderRow: { row, state, rect, list in
                let s = row.node.content
                let text = rowText[s.id]
                let narrow = rect.width < 540
                let status: Ink =
                    s.status == .error
                    ? .danger : (s.status == .running ? .accent : (s.status == .ok ? .success : .muted))
                list.commands.append(.ellipse(Rect(rect.x + 4, rect.y + 15, 12, 12), status.opacity(0.16)))
                list.commands.append(
                    .centerText(
                        Rect(rect.x + 4, rect.y + 12, 12, 18),
                        s.status == .ok ? "✓" : (s.status == .error ? "!" : (s.status == .running ? "●" : "·")), 11,
                        status, true))
                let nameWidth =
                    narrow
                    ? max(0, rect.width - 100) : min(max(108, Double(s.name.count) * 7), max(108, rect.width * 0.32))
                list.text(
                    s.name, rect.x + 24, rect.y + 11, nameWidth, size: 13, ink: s.status == .error ? .danger : .text)
                if !narrow {
                    var badgeX = rect.x + 30 + nameWidth
                    if row.parents.count > 1 {
                        let width = 84.0
                        UIControls.badge(
                            "waits for \(row.parents.count)", in: Rect(badgeX, rect.y + 10, width, 22), into: &list)
                        badgeX += width + 8
                    }
                    let meta = text?.meta ?? ""
                    let metaWidth = min(160, max(48, Double(meta.count) * 6 + 16))
                    let end = rect.x + rect.width - 156
                    if badgeX + metaWidth < end {
                        UIControls.badge(
                            meta, tone: s.kind == .llm ? .information : (s.kind == .human ? .warning : .neutral),
                            in: Rect(badgeX, rect.y + 10, metaWidth, 22), into: &list)
                        badgeX += metaWidth + 8
                    }
                    if let error = s.error, s.status == .error, end - badgeX > 24 {
                        UIControls.badge(
                            error, tone: .danger, in: Rect(badgeX, rect.y + 10, end - badgeX, 22), into: &list)
                    }
                    if s.tokens != nil {
                        list.commands.append(
                            .rightText(
                                Rect(rect.x + rect.width - 152, rect.y + 12, 70, 18), text?.tokens ?? "", 10, .muted,
                                true))
                    }
                }
                list.commands.append(
                    .rightText(
                        Rect(rect.x + rect.width - 74, rect.y + 12, 66, 18), text?.duration ?? "", 11, .muted, true))
                list.commands.append(
                    .line(rect.x, rect.y + rect.height, rect.x + rect.width, rect.y + rect.height, 0.5, .line))
            }, into: &list)
    }
    private mutating func prepareTransit(into list: inout DrawingList<ControlAction>) {
        list.text(run.name, contentBounds.x, contentBounds.y, max(0, contentBounds.width - 96), size: 14)
        UIControls.badge(
            run.status == .running
                ? "Live"
                : run.status == .ok
                    ? "Complete" : run.status == .error ? UIStrings.Status.failed : UIStrings.Status.cancelled,
            tone: run.status == .error ? .danger : (run.status == .running ? .information : .neutral),
            in: Rect(contentBounds.x + max(0, contentBounds.width - 90), contentBounds.y, 90, 24), into: &list)
        let stats = Rect(contentBounds.x, contentBounds.y + 28, contentBounds.width, 20)
        if stats.width >= 500 {
            list.text("\(transit.rows.count) steps ·", stats.x, stats.y, 92, size: 12, ink: .muted)
            duration.draw(in: Rect(stats.x + 92, stats.y, 80, 18), ink: .muted, into: &list)
            tokens.draw(in: Rect(stats.x + 180, stats.y, 80, 18), ink: .muted, into: &list)
            list.text("tokens", stats.x + 260, stats.y, 52, size: 12, ink: .muted)
            cost.draw(in: Rect(stats.x + 320, stats.y, 110, 18), ink: .muted, into: &list)
        } else {
            list.text(summary, stats.x, stats.y, stats.width, size: 10, ink: .muted)
        }
        let mapHeight = Self.mapHeight(contentBounds.width)
        let map = Rect(contentBounds.x, contentBounds.y + 52, contentBounds.width, mapHeight)
        var lit = transit.lines
        if let selected = hoveredSpan ?? selectedSpan {
            lit = transit.rows.first { $0.span.id == selected }?.stop.map { Set([$0.line]) } ?? []
        }
        if case .line(let line) = selection { lit = [line] }
        let displayed = displayedTransitTokens
        let overlay = UIAgentTransitMap.Overlay(tokens: displayed, marks: transit.marks, litLines: lit)
        let station: String? = {
            if case .station(let value) = selection { return value }
            return nil
        }()
        var kit = DrawingList<ControlAction>(width: map.width, height: UIAgentTransitMap.height(width: map.width))
        UIAgentTransitMap.draw(
            overlay, id: id + ".transit", in: Rect(map.x, map.y, map.width, kit.height), clock: lastTime,
            reducedMotion: reducedMotion, selectedStation: station, showTrain: false, horizontalOffset: horizontal,
            into: &kit)
        list.commands.append(.clip(map))
        list.commands.append(contentsOf: kit.commands)
        list.commands.append(.unclip)
        list.hits.append(
            contentsOf: kit.hits.filter { !$0.value.contains(".line.") }.map { value in
                var hit = value
                hit.rect = hit.rect.clipped(to: map)
                return hit
            })
        let legend = Rect(
            map.x, map.y + map.height, map.width, Self.legendHeight(width: map.width, lines: transit.lines))
        drawLegend(in: legend, into: &list)
        let table = Rect(legend.x, legend.y + legend.height, legend.width, 36 + Self.transitViewportHeight)
        drawTransitRows(in: table, into: &list)
        let waiting = transit.marks.reduce(0) { $0 + $1.waitingCount }
        if waiting > 0 {
            let hit = ControlRegion<ControlAction>(
                Rect(map.x, map.y, 0, 0), .choose, id + ".transit.waiting",
                accessibility: .init(label: "\(waiting) waiting for your approval", role: .staticText, only: true))
            list.hits.append(hit)
        }
    }
    private func drawLegend(in bounds: Rect, into list: inout DrawingList<ControlAction>) {
        var x = bounds.x
        var y = bounds.y + 8
        let items = Self.legendItems(lines: transit.lines)
        for (key, label, ink) in items {
            let width = min(bounds.width, Double(label.count) * 6.5 + 26)
            if x > bounds.x, x + width > bounds.x + bounds.width {
                x = bounds.x
                y += 28
            }
            list.commands.append(.rounded(Rect(x, y + 6, 16, 7), 2, ink))
            list.text(label, x + 22, y, width - 22, size: 11, ink: .muted)
            if UIAgentTransitMap.lineIDs.contains(key) {
                let h = ControlRegion<ControlAction>(
                    Rect(x, y, width, 22), .choose, id + ".transit.line." + key,
                    accessibility: .init(label: label, role: .button, hidden: true))
                list.hits.append(h)
            }
            x += width + 20
        }
    }
    private func drawTransitRows(in bounds: Rect, into list: inout DrawingList<ControlAction>) {
        let width = max(640, bounds.width)
        let x = bounds.x - tableHorizontal
        let nameWidth = max(150, width * 0.28)
        let numWidth = 236.0
        let plotX = x + nameWidth + 12
        let plotWidth = max(1, width - nameWidth - numWidth - 24)
        let latest = run.latestMs
        let range = max(1, latest - run.startedAt)
        let viewport = Rect(bounds.x, bounds.y + 36, bounds.width, Self.transitViewportHeight)
        list.commands.append(.clip(bounds))
        list.commands.append(.line(bounds.x, bounds.y, bounds.x + bounds.width, bounds.y, 1, .line))
        list.text("0", plotX, bounds.y + 9, 24, size: 10, ink: .muted)
        list.commands.append(
            .rightText(
                Rect(plotX, bounds.y + 9, plotWidth, 16), String(format: "%.1f s", range / 1000), 10, .muted, true))
        for (i, label) in ["time", "tokens", "USD"].enumerated() {
            list.commands.append(
                .rightText(Rect(x + width - numWidth + Double(i) * 76, bounds.y + 9, 68, 18), label, 10, .muted, true))
        }
        list.commands.append(.fill(Rect(bounds.x, bounds.y, nameWidth, 36), .panel))
        list.text("Trace", bounds.x, bounds.y + 8, nameWidth, size: 13)
        let group = ControlRegion<ControlAction>(
            viewport, .choose, id + ".transit.rows",
            accessibility: .init(
                label: summary,
                help:
                    "Arrow keys inspect steps. Scroll the six visible rows; horizontal scrolling pans narrow trace tables.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(viewport))
        if transit.rows.isEmpty {
            list.text(
                "Steps appear here as the run reports them.", viewport.x + 8, viewport.y + 12, viewport.width - 16,
                size: 12, ink: .muted)
        }
        for (i, row) in transit.rows.enumerated() {
            let rect = Rect(
                x, viewport.y + Double(i) * Self.transitRowHeight - vertical, width, Self.transitRowHeight)
            let visible = rect.clipped(to: viewport)
            guard visible.height > 0 else { continue }
            let span = row.span
            let text = rowText[span.id]
            let ink =
                span.status == .error ? Ink.danger : UIAgentTransitMap.route(row.stop?.line ?? "")?.color ?? .muted
            if selection == .span(span.id) { list.commands.append(.fill(rect, .selected)) }
            list.commands.append(
                .line(rect.x, rect.y + rect.height, rect.x + rect.width, rect.y + rect.height, 0.5, .line))
            let strip = Rect(plotX, rect.y + 14, plotWidth, 14)
            let start = max(0, span.startMs - run.startedAt) / range
            let end = max(0, (span.endMs ?? latest) - span.startMs) / range
            list.commands.append(.clip(strip))
            list.commands.append(
                .rounded(
                    Rect(strip.x + start * plotWidth, strip.y, max(2, end * plotWidth), strip.height), 3,
                    ink.opacity(span.status == .running ? 0.28 : 0.65)))
            list.commands.append(.unclip)
            for (j, value) in [
                text?.duration ?? "—", text?.tokens.replacingOccurrences(of: " tok", with: "") ?? "—",
                text?.cost ?? "—",
            ].enumerated() {
                list.commands.append(
                    .rightText(
                        Rect(x + width - numWidth + Double(j) * 76, rect.y + 12, 68, 18), value, 11, .muted, true))
            }
            list.commands.append(
                .fill(Rect(bounds.x, rect.y, nameWidth, rect.height), selection == .span(span.id) ? .selected : .panel))
            list.commands.append(.ellipse(Rect(bounds.x + 4, rect.y + 10, 20, 20), ink))
            list.commands.append(
                .centerText(Rect(bounds.x + 4, rect.y + 10, 20, 20), String(row.agent), 10, .onPrimary, true))
            list.text(
                span.name, bounds.x + 30, rect.y + 4, nameWidth - 34, size: 12,
                ink: span.status == .error ? .danger : .text)
            list.text(
                span.error ?? row.stop?.station ?? "off the map", bounds.x + 30, rect.y + 22, nameWidth - 34, size: 9,
                ink: span.status == .error ? .danger : .muted)
            let hit = ControlRegion<ControlAction>(
                visible, .choose, id + ".transit.row." + span.id,
                accessibility: .init(
                    label: text?.label ?? span.name, parentID: id + ".transit.rows", role: .row,
                    checked: selection == .span(span.id), positionInSet: i + 1, setSize: transit.rows.count),
                keyboardID: id + ".transit.rows")
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
    }
    private func drawDetails(in bounds: Rect, into list: inout DrawingList<ControlAction>) {
        list.commands.append(.rounded(bounds, 6, .raised))
        list.commands.append(.clip(bounds))
        list.text(detailTitle, bounds.x + 10, bounds.y + 6, bounds.width - 20, size: 12)
        for (i, text) in detailLines.prefix(3).enumerated() {
            list.text(
                text, bounds.x + 10, bounds.y + 27 + Double(i) * 21, bounds.width - 20, size: 10, ink: .muted,
                mono: i == 2)
        }
        let hit = ControlRegion<ControlAction>(
            bounds, .choose, id + ".details",
            accessibility: .init(
                label: ([detailTitle] + detailLines).joined(separator: ". "), role: .staticText, only: true))
        list.hits.append(hit)
        list.commands.append(.unclip)
    }
    private static func mapHeight(_ width: Double) -> Double { (width < 640 ? max(820, width) : width) * 0.72 }
    private static func legendItems(lines: Set<String>) -> [(String, String, Ink)] {
        UIAgentTransitMap.routes.filter { lines.contains($0.id) }.map { ($0.id, $0.label, $0.color) } + [
            ("agent", "Agent (numbered, matches the trace)", .muted), ("visits", "Stop (visits)", .text),
            ("failed", "Failed here", .danger), ("approval", "Waiting for approval", .warning),
        ]
    }
    private static func legendHeight(width: Double, lines: Set<String>) -> Double {
        var x = 0.0
        var rows = 1
        for (_, label, _) in legendItems(lines: lines) {
            let w = min(width, Double(label.count) * 6.5 + 26)
            if x > 0, x + w > width {
                rows += 1
                x = 0
            }
            x += w + 20
        }
        return Double(rows) * 28 + 14
    }
    private static func compact(_ n: Double) -> String {
        n >= 1_000_000
            ? String(format: "%.1fm", n / 1_000_000)
            : (n >= 1000 ? String(format: "%.1fk", n / 1000) : String(format: "%.0f", n))
    }
    private static func attributes(_ values: [String: UIAgentRunJSON]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(values), let text = String(data: data, encoding: .utf8) else { return "" }
        return String(text.prefix(1000))
    }
    private static func valid(_ rect: Rect) -> Bool {
        rect.isFinite && rect.width >= 0 && rect.height >= 0
    }
    private static func valid(_ run: UIAgentRun) -> Bool {
        guard run.startedAt.isFinite, run.latestMs.isFinite, run.spans.count <= 5000, run.events.count <= 2000 else {
            return false
        }
        var ids = Set<String>()
        for s in run.spans {
            guard ids.insert(s.id).inserted, s.startMs.isFinite,
                s.endMs.map({ $0.isFinite && $0 >= s.startMs }) ?? true,
                s.costUsd.map({ $0.isFinite && $0 >= 0 }) ?? true
            else { return false }
            if let t = s.tokens, ![t.input, t.output, t.cached ?? 0].allSatisfy({ $0.isFinite && $0 >= 0 }) {
                return false
            }
        }
        return run.events.allSatisfy { $0.atMs.isFinite }
    }
}
