import Foundation

public enum UITraceKind: String, Sendable { case agent, llm, tool }
public struct UITraceSpan: Sendable {
    public let id, name: String
    public let parent: String?
    public let kind: UITraceKind
    public let start, duration: Double
    public let meta: String
    public let cost: Double
    public let tokens: Int
    public let error: String?
    public let cancelled, open: Bool
    public let icon: IconName?
    public init(
        _ id: String, _ name: String, parent: String? = nil, kind: UITraceKind = .tool, start: Double, duration: Double,
        meta: String = "", cost: Double = 0, tokens: Int = 0, error: String? = nil, cancelled: Bool = false,
        open: Bool = false, icon: IconName? = nil
    ) {
        self.id = id
        self.name = name
        self.parent = parent
        self.kind = kind
        self.start = start
        self.duration = duration
        self.meta = meta
        self.cost = cost
        self.tokens = tokens
        self.error = error
        self.cancelled = cancelled
        self.open = open
        self.icon = icon
    }
}
/// All times are seconds relative to the trace start, including annotation times.
public struct UITraceAnnotation: Sendable {
    public let id, label, detail: String
    public let at: Double
    public let ink: Ink
    public let icon: IconName?
    public init(
        _ id: String, _ label: String, at: Double, detail: String = "", ink: Ink = .accent, icon: IconName? = nil
    ) {
        self.id = id
        self.label = label
        self.at = at
        self.detail = detail
        self.ink = ink
        self.icon = icon
    }
}
public enum UITraceKey: Sendable { case up, down, left, right, home, end, pageUp, pageDown, activate }
public enum UITraceError: Error, Equatable {
    case capacity
    case invalidSpan(String)
    case duplicateSpan(String)
    case missingParent(String)
    case cyclicParent(String)
    case invalidAnnotation(String)
    case duplicateAnnotation(String)
    case invalidTotal
}

/// Native TraceWaterfall, source trace.tsx at OneShot UI 0.13.0 commit
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. The host owns its clock, playback
/// scheduling, reduced motion and native events. No timer or ingestion SDK runs here.
public struct UITraceWaterfall: Sendable {
    public enum Status: String, Sendable { case waiting, running, complete, failed, cancelled }
    public enum Outcome: Sendable { case complete, failed, cancelled }
    public struct Entry: Sendable {
        public let span: UITraceSpan
        public let parent: Int?, depth: Int
        public fileprivate(set) var end: Int
    }
    public struct Presentation: Sendable { public let status: Status, elapsed, fraction: Double }
    public struct Statistics: Sendable {
        public let duration, cost: Double
        public let tokens, llmCalls, toolCalls, errors, cancelled: Int
    }
    public struct Row: Sendable {
        public let index: Int
        public let y, height, opacity: Double
        public let box, label, bar: Rect
        public let presentation: Presentation
    }
    public struct Event: Sendable {
        public let index: Int
        public let x: Double
        public let rect: Rect
        public let flag, flipped: Bool
    }
    public struct Layout: Sendable {
        public let bounds, titleRect, statsRect, axisRect, annotationRect, rowsViewport, laneViewport: Rect
        public let labelWidth, contentWidth, contentHeight, verticalMaximum, horizontalMaximum, scroll,
            horizontal: Double
        public let rows: [Row], events: [Event], ticks: [Double]
        public let playheadX: Double
    }
    public private(set) var entries: [Entry]
    public private(set) var annotations: [UITraceAnnotation]
    public var title, subtitle: String
    public private(set) var closed = Set<String>()
    public private(set) var selected: String?
    public private(set) var selectedAnnotation: String?
    public private(set) var clock = 0.0
    public private(set) var total: Double
    public private(set) var endAt: Double
    public private(set) var playing = false
    public private(set) var isLive: Bool
    private var endOutcome: Outcome
    private var indices: [String: Int]
    private var children: [Int: [Int]]
    private var lastTime: Double?
    private var wasVisible = true
    private var rate = 1.2
    public var speed: Double {
        get { rate }
        set { if newValue.isFinite { rate = min(4, max(0.25, newValue)) } }
    }
    public var finished: Bool { !isLive && clock >= endAt }
    public var isAnimating: Bool { playing && !finished }
    public var spans: [UITraceSpan] { entries.map(\.span) }
    public var slowestToolID: String? {
        entries.filter { $0.span.kind == .tool && !$0.span.open }.max(by: { $0.span.duration < $1.span.duration })?.span
            .id
    }

    /// Rejects duplicate IDs, missing/cyclic parents, negative/nonfinite times,
    /// costs or token counts, and an explicit end before a recorded span ends.
    /// Multiple roots are supported and retain declaration order within parents.
    public init(
        spans: [UITraceSpan], total requested: Double? = nil, annotations: [UITraceAnnotation] = [],
        title: String = "Trace", subtitle: String = "", live: Bool = false, outcome: Outcome = .complete
    ) throws {
        // A full AgentRun has 5000 spans and 2000 events. Its trace adapter may
        // add one synthetic root without dropping recorded spans or annotations.
        guard spans.count <= 5_001, annotations.count <= 2_000 else { throw UITraceError.capacity }
        var source: [String: Int] = [:]
        var childSource: [Int: [Int]] = [:]
        var roots: [Int] = []
        var latest = 0.0
        for (i, span) in spans.enumerated() {
            guard !span.id.isEmpty, span.start.isFinite, span.duration.isFinite, span.start >= 0, span.duration > 0,
                (span.start + span.duration).isFinite, span.start + span.duration <= 1e12, span.cost.isFinite,
                span.cost >= 0, span.tokens >= 0
            else { throw UITraceError.invalidSpan(span.id) }
            guard source[span.id] == nil else { throw UITraceError.duplicateSpan(span.id) }
            source[span.id] = i
            latest = max(latest, span.start + span.duration)
        }
        for (i, span) in spans.enumerated() {
            if let parent = span.parent {
                guard let p = source[parent] else { throw UITraceError.missingParent(parent) }
                childSource[p, default: []].append(i)
            } else {
                roots.append(i)
            }
            var seen = Set([span.id])
            var parent = span.parent
            while let id = parent {
                guard seen.insert(id).inserted else { throw UITraceError.cyclicParent(id) }
                guard seen.count <= 128 else { throw UITraceError.capacity }
                parent = source[id].flatMap { spans[$0].parent }
            }
        }
        var eventIDs = Set<String>()
        for event in annotations {
            guard !event.id.isEmpty, event.at.isFinite, event.at >= 0, event.at <= 1e12 else {
                throw UITraceError.invalidAnnotation(event.id)
            }
            guard eventIDs.insert(event.id).inserted else { throw UITraceError.duplicateAnnotation(event.id) }
        }
        let duration = requested ?? max(1, latest)
        guard duration.isFinite, duration > 0, duration <= 1e12, live || duration >= latest else {
            throw UITraceError.invalidTotal
        }
        var ordered: [Entry] = []
        var lookup: [String: Int] = [:]
        var childEntries: [Int: [Int]] = [:]
        func walk(_ i: Int, parent: Int?, depth: Int) {
            let index = ordered.count
            ordered.append(Entry(span: spans[i], parent: parent, depth: depth, end: index + 1))
            lookup[spans[i].id] = index
            if let parent { childEntries[parent, default: []].append(index) }
            for c in childSource[i] ?? [] { walk(c, parent: index, depth: depth + 1) }
            ordered[index].end = ordered.count
        }
        for i in roots { walk(i, parent: nil, depth: 0) }
        entries = ordered
        indices = lookup
        children = childEntries
        self.annotations = annotations
        self.title = title
        self.subtitle = subtitle
        total = duration
        endAt = duration
        isLive = live
        endOutcome = outcome
        playing = live
    }

    public static func example(failure: Bool = false) -> Self {
        var spans: [UITraceSpan] = [
            .init("orc", "Orchestrator", kind: .agent, start: 0, duration: 22, meta: "Opus 5.5", cost: 0.22),
            .init(
                "plan", "Plan the launch", parent: "orc", kind: .llm, start: 0.9, duration: 6.9, meta: "Opus 5.5",
                cost: 0.12, tokens: 18_400),
            .init(
                "res", "Researcher", parent: "orc", kind: .agent, start: 8, duration: 14, meta: "Sonnet 5.5", cost: 0.01
            ),
            .init(
                "ws1", "web_search", parent: "res", start: 8.9, duration: 5.4, meta: "Linear pricing", cost: 0.005,
                tokens: 900, icon: .search),
            .init(
                "ws2", "web_search", parent: "res", start: 9.2, duration: failure ? 2.6 : 7.2, meta: "Notion pricing",
                cost: 0.005, tokens: 1_100, error: failure ? "429 rate limited" : nil, icon: .search),
        ]
        if failure {
            spans.append(
                .init(
                    "ws2r", "web_search", parent: "res", start: 12.1, duration: 4.2, meta: "Notion pricing · retry",
                    cost: 0.005, tokens: 1_100, icon: .refresh))
        }
        spans += [
            .init("q", "Query plan usage", parent: "res", start: 9.7, duration: 3.5, meta: "Postgres"),
            .init("g2", "Read G2 reviews", parent: "res", start: 14.7, duration: 7.3, meta: "128 pages"),
            .init("wr", "Writer", parent: "orc", kind: .agent, start: 11, duration: 11, meta: "Sonnet 5.5", cost: 0.04),
            .init("bv", "Read brand voice", parent: "wr", start: 11.6, duration: 3.6, meta: "Docs", icon: .note),
            .init("pf2", "Read pricing frames", parent: "wr", start: 11.9, duration: 5.1, meta: "Design file"),
            .init(
                "dc", "Draft plan copy", parent: "wr", kind: .llm, start: 17.7, duration: 4.3, meta: "Sonnet 5.5",
                cost: 0.04, tokens: 7_800),
            .init(
                "cd", "Coder", parent: "orc", kind: .agent, start: 15.3, duration: 6.7, meta: "GPT-6 Sol", cost: 0.06,
                icon: .code),
            .init("br", "Create branch", parent: "cd", start: 15.9, duration: 2.1, meta: "Git"),
            .init(
                "wp", "Write pricing page", parent: "cd", kind: .llm, start: 18.3, duration: 3.7, meta: "GPT-6 Sol",
                cost: 0.06, tokens: 6_000, icon: .code),
        ]
        return try! Self(
            spans: spans, total: 22,
            annotations: [
                .init("approval", "Plan approved", at: 7.9, detail: "Signed off by Dana", ink: .success, icon: .check),
                .init("retry", "Retry", at: 12.1, detail: "web_search after 429", ink: .warning, icon: .refresh),
                .init(
                    "deploy", "Preview deployed", at: 20.6, detail: "pricing-v2.vercel.app", ink: .syntaxNumber,
                    icon: .rocket),
            ], title: "Trace", subtitle: "Launch the new pricing page by Friday")
    }

    public mutating func reset(at time: Double) {
        guard time.isFinite else { return }
        clock = 0
        playing = false
        lastTime = time
        wasVisible = true
    }
    public mutating func replay(at time: Double, reducedMotion: Bool = false) {
        guard time.isFinite, !isLive else { return }
        clock = reducedMotion ? endAt : 0
        playing = !reducedMotion
        lastTime = time
        wasVisible = true
    }
    public mutating func pause(at time: Double) {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return }
        advance(at: time)
        playing = false
    }
    public mutating func resume(at time: Double) {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true, !finished else { return }
        playing = true
        lastTime = time
        wasVisible = true
    }
    public mutating func seek(to seconds: Double, at time: Double) {
        guard seconds.isFinite, time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return }
        clock = max(0, isLive ? min(seconds, total) : min(seconds, endAt))
        playing = false
        lastTime = time
        wasVisible = true
    }
    private static func step(_ total: Double) -> Double {
        let rough = total / 6
        let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1_800, 3_600]
        if let value = steps.first(where: { $0 >= rough }) { return value }
        let magnitude = pow(10, floor(log10(rough)))
        let ratio = rough / magnitude
        return (ratio <= 1 ? 1 : (ratio <= 2 ? 2 : (ratio <= 5 ? 5 : 10))) * magnitude
    }
    /// A hidden/offscreen frame records the host timestamp but consumes no run
    /// time. The first frame after returning also consumes no hidden interval.
    public mutating func advance(at time: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return }
        let dt = lastTime.map { max(0, time - $0) } ?? 0
        lastTime = time
        let resumed = !wasVisible
        wasVisible = visible
        guard visible, !resumed, playing else { return }
        if reducedMotion, !isLive {
            clock = endAt
            playing = false
            return
        }
        clock = min(1e12, clock + dt * (isLive ? 1 : speed))
        if isLive {
            let wanted = max(4, clock * 1.25)
            let step = Self.step(wanted)
            total = max(total, ceil(wanted / step) * step)
        } else if clock >= endAt {
            clock = endAt
            playing = false
        }
    }
    /// Ends an open trace without requiring any particular agent-run or SDK
    /// representation. Adapters may close their spans before constructing a run.
    public mutating func finish(at time: Double, outcome: Outcome = .complete) {
        guard time.isFinite, isLive else { return }
        advance(at: time)
        for i in entries.indices where entries[i].span.open {
            let e = entries[i]
            let s = e.span
            let duration = max(0.001, clock - s.start)
            let span = UITraceSpan(
                s.id, s.name, parent: s.parent, kind: s.kind, start: s.start, duration: duration, meta: s.meta,
                cost: s.cost, tokens: s.tokens, error: s.error, cancelled: s.cancelled, icon: s.icon)
            entries[i] = Entry(span: span, parent: e.parent, depth: e.depth, end: e.end)
        }
        isLive = false
        playing = false
        endAt = max(0.001, clock)
        total = max(total, endAt * 1.15)
        endOutcome = outcome
    }
    public func presentation(_ span: UITraceSpan) -> Presentation {
        guard clock >= span.start else { return Presentation(status: .waiting, elapsed: 0, fraction: 0) }
        let open = isLive && span.open
        let elapsed = open ? max(0, clock - span.start) : min(span.duration, max(0, clock - span.start))
        let fraction = min(1, elapsed / span.duration)
        let finished = !open && clock >= span.start + span.duration
        let status: Status =
            !finished ? .running : (span.error != nil ? .failed : (span.cancelled ? .cancelled : .complete))
        return Presentation(status: status, elapsed: elapsed, fraction: fraction)
    }
    public var statistics: Statistics {
        var cost = 0.0
        var tokens = 0.0
        var llm = 0
        var tool = 0
        var errors = 0
        var cancelled = 0
        for entry in entries {
            let s = entry.span
            let v = presentation(s)
            if v.status == .failed { errors += 1 }
            if v.status == .cancelled { cancelled += 1 }
            if s.kind == .agent { continue }
            cost += s.cost * v.fraction
            tokens += Double(s.tokens) * v.fraction
            if v.status != .waiting { if s.kind == .llm { llm += 1 } else { tool += 1 } }
        }
        if finished, let root = entries.first(where: { $0.parent == nil }), root.span.cost > 0 { cost = root.span.cost }
        let count = tokens >= Double(Int.max) ? Int.max : Int(tokens.rounded())
        return Statistics(
            duration: isLive ? clock : min(clock, endAt), cost: cost.isFinite ? cost : Double.greatestFiniteMagnitude,
            tokens: count, llmCalls: llm, toolCalls: tool, errors: errors, cancelled: cancelled)
    }
    public var outcomeLabel: String {
        if !finished { return !playing && clock > 0 ? "Paused" : "Live" }
        switch endOutcome {
        case .failed: return UIStrings.Status.failed
        case .cancelled: return UIStrings.Status.cancelled
        case .complete:
            let errors = statistics.errors
            return errors > 0 ? "Completed with \(errors) \(errors==1 ? "error":"errors")" : "Complete"
        }
    }
    public var visibleRows: [Int] {
        var result: [Int] = []
        var i = 0
        while i < entries.count {
            result.append(i)
            i = closed.contains(entries[i].span.id) ? entries[i].end : i + 1
        }
        return result
    }
    public mutating func select(_ id: String?) {
        if id == nil || id.flatMap({ indices[$0] }) != nil {
            selected = id
            selectedAnnotation = nil
        }
    }
    public mutating func selectAnnotation(_ id: String?) {
        if id == nil || annotations.contains(where: { $0.id == id }) {
            selectedAnnotation = id
            selected = nil
        }
    }
    @discardableResult public mutating func toggle(_ id: String) -> Bool {
        guard let i = indices[id], entries[i].end > i + 1 else { return false }
        if closed.remove(id) == nil {
            closed.insert(id)
            if let selected, let child = indices[selected], child > i, child < entries[i].end { self.selected = id }
        }
        return true
    }
    @discardableResult public mutating func move(_ key: UITraceKey, page: Int = 6) -> String? {
        let visible = visibleRows
        guard !visible.isEmpty else { return nil }
        if selected.flatMap({ indices[$0] }).flatMap({ visible.firstIndex(of: $0) }) == nil {
            selected = entries[key == .end ? visible[visible.count - 1] : visible[0]].span.id
            selectedAnnotation = nil
            return selected
        }
        let position = selected.flatMap { indices[$0] }.flatMap { visible.firstIndex(of: $0) } ?? 0
        let index = visible[position]
        let entry = entries[index]
        switch key {
        case .up: selected = entries[visible[max(0, position - 1)]].span.id
        case .down: selected = entries[visible[min(visible.count - 1, position + 1)]].span.id
        case .home: selected = entries[visible[0]].span.id
        case .end: selected = entries[visible[visible.count - 1]].span.id
        case .pageUp: selected = entries[visible[max(0, position - max(1, page))]].span.id
        case .pageDown: selected = entries[visible[min(visible.count - 1, position + max(1, page))]].span.id
        case .left:
            if entry.end > index + 1, !closed.contains(entry.span.id) {
                toggle(entry.span.id)
            } else if let parent = entry.parent {
                selected = entries[parent].span.id
            }
        case .right:
            if closed.contains(entry.span.id) {
                toggle(entry.span.id)
            } else if let child = children[index]?.first {
                selected = entries[child].span.id
            }
        case .activate: toggle(entry.span.id)
        }
        selectedAnnotation = nil
        return selected
    }
    @discardableResult public mutating func moveAnnotation(_ key: UITraceKey) -> String? {
        let order = annotations.indices.sorted {
            annotations[$0].at == annotations[$1].at ? $0 < $1 : annotations[$0].at < annotations[$1].at
        }
        guard !order.isEmpty else { return nil }
        if selectedAnnotation == nil {
            selectedAnnotation = annotations[key == .end ? order[order.count - 1] : order[0]].id
            selected = nil
            return selectedAnnotation
        }
        let position = selectedAnnotation.flatMap { id in order.firstIndex(where: { annotations[$0].id == id }) } ?? 0
        let next: Int
        switch key {
        case .left, .up, .pageUp: next = max(0, position - 1)
        case .right, .down, .pageDown: next = min(order.count - 1, position + 1)
        case .home: next = 0
        case .end: next = order.count - 1
        case .activate: next = position
        }
        selectedAnnotation = annotations[order[next]].id
        selected = nil
        return selectedAnnotation
    }
    private static let rowHeight = 40.0
    private static let titleHeight = 42.0
    private static let axisHeight = 34.0
    private static let annotationHeight = 32.0
    private static func statsHeight(width: Double) -> Double { width < 660 ? 88 : 60 }

    /// Height for an expanded trace hosted in an outer scroll view.
    public func expandedHeight(width: Double) -> Double {
        let events = annotations.isEmpty ? 0 : Self.annotationHeight
        return Self.titleHeight + Self.statsHeight(width: width) + Self.axisHeight + events + Double(entries.count)
            * Self.rowHeight
    }

    private func rows(progress: [String: Double]) -> [(Int, Double, Double)] {
        var result: [(Int, Double, Double)] = []
        var stack: [(end: Int, weight: Double, open: Double)] = []
        var y = 0.0
        var i = 0
        while i < entries.count {
            while let last = stack.last, last.end <= i { stack.removeLast() }
            let entry = entries[i]
            let weight = stack.last.map { $0.weight * $0.open } ?? 1
            if weight > 0 {
                result.append((i, y, weight))
                y += Self.rowHeight * weight
            }
            if entry.end > i + 1 {
                let value = progress[entry.span.id] ?? (closed.contains(entry.span.id) ? 0 : 1)
                let open = value.isFinite ? min(1, max(0, value)) : 0
                stack.append((entry.end, weight, open))
                if open <= 0 {
                    i = entry.end
                    continue
                }
            }
            i += 1
        }
        return result
    }
    public func contentHeight(progress: [String: Double] = [:]) -> Double {
        rows(progress: progress).last.map { $0.1 + Self.rowHeight * $0.2 } ?? 0
    }
    public func layout(in rect: Rect, scroll: Double = 0, horizontal: Double = 0, progress: [String: Double] = [:])
        -> Layout
    {
        let width = max(0, rect.width)
        let height = max(0, rect.height)
        let titleHeight = min(Self.titleHeight, height)
        let statsHeight = min(Self.statsHeight(width: width), max(0, height - titleHeight))
        let axisHeight = min(Self.axisHeight, max(0, height - titleHeight - statsHeight))
        let eventHeight = min(
            annotations.isEmpty ? 0 : Self.annotationHeight, max(0, height - titleHeight - statsHeight - axisHeight))
        let gutter = min(width, max(0, width < 640 ? min(168, width - 60) : width * 0.38))
        let titleRect = Rect(rect.x, rect.y, width, titleHeight)
        let statsRect = Rect(rect.x, rect.y + titleHeight, width, statsHeight)
        let axisRect = Rect(rect.x, statsRect.y + statsRect.height, width, axisHeight)
        let annotationRect = Rect(rect.x + gutter, axisRect.y + axisHeight, max(0, width - gutter), eventHeight)
        let viewport = Rect(
            rect.x, annotationRect.y + eventHeight, width,
            max(0, height - titleHeight - statsHeight - axisHeight - eventHeight))
        let lane = Rect(rect.x + gutter, viewport.y, max(0, width - gutter), viewport.height)
        let content = max(lane.width, 560 - gutter)
        let horizontalMaximum = max(0, content - lane.width)
        let hx = horizontal.isFinite ? min(horizontalMaximum, max(0, horizontal)) : 0
        let all = rows(progress: progress)
        let contentHeight = all.last.map { $0.1 + Self.rowHeight * $0.2 } ?? 0
        let verticalMaximum = max(0, contentHeight - viewport.height)
        let sy = scroll.isFinite ? min(verticalMaximum, max(0, scroll)) : 0
        func x(_ time: Double) -> Double { lane.x + time / total * content - hx }
        let rendered = all.map { i, y, opacity -> Row in
            let box = Rect(rect.x, viewport.y + y - sy, width, Self.rowHeight * opacity)
            let span = entries[i].span
            let v = presentation(span)
            let end = span.start + v.elapsed
            let barWidth = v.status == .waiting ? 0 : max(2, x(end) - x(span.start))
            let bar = Rect(x(span.start), box.y + box.height / 2 - 7 * opacity, barWidth, 14 * opacity)
            return Row(
                index: i, y: y, height: box.height, opacity: opacity, box: box,
                label: Rect(box.x, box.y, gutter, box.height), bar: bar, presentation: v)
        }
        let order = annotations.indices.sorted {
            annotations[$0].at == annotations[$1].at ? $0 < $1 : annotations[$0].at < annotations[$1].at
        }
        var lastEnd = annotationRect.x - 2
        var events: [Event] = []
        for i in order {
            let event = annotations[i]
            let px = x(event.at)
            let w = min(168, Double(event.label.count) * 6.2 + 26)
            let flag = px >= lastEnd + 2 && px + w <= annotationRect.x + annotationRect.width
            let flipped = !flag && px + w > annotationRect.x + annotationRect.width && px - w >= lastEnd + 2
            let box = Rect(
                flipped ? px - w : (flag ? px : px - 8), annotationRect.y + 4, flag || flipped ? w : 16,
                max(0, eventHeight - 8))
            if flag || flipped { lastEnd = box.x + box.width }
            events.append(
                Event(index: i, x: px, rect: box.clipped(to: annotationRect), flag: flag || flipped, flipped: flipped))
        }
        let step = Self.step(total)
        let ticks = (0...min(12, max(0, Int(floor(total / step + 1e-9))))).map { Double($0) * step }
        return Layout(
            bounds: rect, titleRect: titleRect, statsRect: statsRect, axisRect: axisRect,
            annotationRect: annotationRect, rowsViewport: viewport, laneViewport: lane, labelWidth: gutter,
            contentWidth: content, contentHeight: contentHeight, verticalMaximum: verticalMaximum,
            horizontalMaximum: horizontalMaximum, scroll: sy, horizontal: hx, rows: rendered, events: events,
            ticks: ticks, playheadX: x(min(clock, total)))
    }
    public func revealSelected(in rect: Rect, scroll: Double, progress: [String: Double] = [:]) -> Double {
        let geometry = layout(in: rect, scroll: scroll, progress: progress)
        guard let selected, let row = geometry.rows.first(where: { entries[$0.index].span.id == selected }) else {
            return geometry.scroll
        }
        return min(
            geometry.verticalMaximum,
            max(0, min(geometry.scroll, row.y), row.y + row.height - geometry.rowsViewport.height))
    }
    public func revealSelectedHorizontal(in rect: Rect, horizontal: Double) -> Double {
        let geometry = layout(in: rect, horizontal: horizontal)
        let span = selected.flatMap { indices[$0] }.map { entries[$0].span }
        let seconds = span?.start ?? selectedAnnotation.flatMap { id in annotations.first(where: { $0.id == id })?.at }
        guard let seconds else { return geometry.horizontal }
        let x = seconds / total * geometry.contentWidth
        let end = span.map { ($0.start + $0.duration) / total * geometry.contentWidth } ?? (x + 16)
        let right = end - x + 16 <= geometry.laneViewport.width ? end + 8 : x + 32
        return min(
            geometry.horizontalMaximum, max(0, min(geometry.horizontal, x - 8), right - geometry.laneViewport.width))
    }
    public func index(atX x: Double, y: Double, layout: Layout) -> String? {
        guard x.isFinite, y.isFinite, layout.rowsViewport.contains(x, y) else { return nil }
        return layout.rows.first(where: { $0.height > 0 && $0.box.contains(x, y) }).map { entries[$0.index].span.id }
    }
    private static func seconds(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(1))) + "s" }
    private static func money(_ n: Double) -> String {
        n.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))
    }
    public func rowSummary(_ id: String) -> String {
        guard let i = indices[id] else { return "" }
        let s = entries[i].span
        let v = presentation(s)
        return s.name + (s.meta.isEmpty ? "" : ", " + s.meta) + ", " + v.status.rawValue + ". Start "
            + Self.seconds(s.start) + ", " + Self.seconds(v.elapsed)
            + (v.status == .running ? " so far" : " of " + Self.seconds(s.duration)) + ", " + Self.money(s.cost)
            + ", \(s.tokens) tokens." + (v.status == .failed ? " " + (s.error ?? UIStrings.Status.failed) : "")
    }
    public var summary: String {
        let s = statistics
        let detail =
            selected.map { rowSummary($0) } ?? selectedAnnotation.flatMap { id in
                annotations.first(where: { $0.id == id }).map {
                    $0.label + " at " + Self.seconds($0.at) + ". " + $0.detail
                }
            } ?? ""
        return title + ". " + outcomeLabel + ". " + Self.seconds(s.duration) + ", " + Self.money(s.cost)
            + ", \(s.tokens) tokens, \(s.llmCalls) LLM calls, \(s.toolCalls) tool calls, \(s.errors) errors, \(s.cancelled) cancelled. "
            + detail
    }

    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, at time: Double = 0, scroll: Double = 0, horizontal: Double = 0,
        progress: [String: Double] = [:], focused: String? = nil, reducedMotion: Bool = false,
        visibleIn hostViewport: Rect? = nil, into list: inout List
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let visible = hostViewport.map { rect.clipped(to: $0) } ?? rect
        guard visible.width > 0, visible.height > 0 else { return }
        func isVisible(_ box: Rect) -> Bool { box.y + box.height > visible.y && box.y < visible.y + visible.height }
        let geometry = layout(in: rect, scroll: scroll, horizontal: horizontal, progress: progress)
        let viewport = geometry.rowsViewport
        let lane = geometry.laneViewport
        let stats = statistics
        let slowest = slowestToolID
        let visibleLane = lane.clipped(to: visible)
        let visibleRows = geometry.rows.filter {
            $0.opacity > 0 && $0.box.y + $0.height > viewport.y && $0.box.y < viewport.y + viewport.height
                && isVisible($0.box)
        }
        func x(_ value: Double) -> Double { lane.x + value / total * geometry.contentWidth - geometry.horizontal }
        func tone(_ s: UITraceSpan, _ v: Presentation) -> Ink {
            v.status == .failed
                ? .danger
                : (v.status == .cancelled
                    ? .muted : (s.kind == .llm ? .accent : (s.kind == .tool ? .syntaxNumber : .muted)))
        }
        list.commands.append(.clip(visible))
        list.commands.append(.rounded(rect, 8, .panel))
        list.commands.append(.roundedStroke(rect.inset(0.5), 8, 1, .line))
        if isVisible(geometry.titleRect) {
            let badgeWidth = min(184, max(68, rect.width * 0.35))
            let titleWidth = max(0, rect.width - badgeWidth - 24)
            list.text(title, rect.x + 12, rect.y + 7, titleWidth, size: 13)
            list.text(subtitle, rect.x + 12, rect.y + 23, titleWidth, size: 9, ink: .muted)
            let badge = Rect(rect.x + rect.width - badgeWidth - 8, rect.y + 9, badgeWidth, 24)
            let outcomeInk: Ink =
                finished
                ? (stats.errors > 0 || endOutcome == .failed ? .danger : (endOutcome == .cancelled ? .muted : .success))
                : .accent
            list.commands.append(.rounded(badge, 12, outcomeInk.opacity(0.12)))
            list.commands.append(.centerText(badge, outcomeLabel, 10, outcomeInk, false))
        }
        if isVisible(geometry.statsRect) {
            let values = [
                ("Duration", Self.seconds(stats.duration)), ("Cost", Self.money(stats.cost)),
                ("Tokens", String(stats.tokens)), ("LLM calls", String(stats.llmCalls)),
                ("Tool calls", String(stats.toolCalls)),
                ("Errors", String(stats.errors) + (stats.cancelled > 0 ? " · \(stats.cancelled) cancelled" : "")),
            ]
            let columns = rect.width < 660 ? 3 : 6
            let cellWidth = rect.width / Double(columns)
            let cellHeight = geometry.statsRect.height / Double(columns == 3 ? 2 : 1)
            for (i, pair) in values.enumerated() {
                let cell = Rect(
                    rect.x + Double(i % columns) * cellWidth, geometry.statsRect.y + Double(i / columns) * cellHeight,
                    cellWidth, cellHeight)
                list.commands.append(.clip(cell))
                list.text(pair.0, cell.x + 10, cell.y + 5, max(0, cell.width - 20), size: 9, ink: .muted)
                list.text(
                    pair.1, cell.x + 10, cell.y + 20, max(0, cell.width - 20), size: 14,
                    ink: i == 5 && stats.errors > 0 ? .danger : .text)
                list.commands.append(.unclip)
                list.commands.append(.line(cell.x, cell.y, cell.x + cell.width, cell.y, 0.5, .line))
                if i % columns > 0 {
                    list.commands.append(.line(cell.x, cell.y, cell.x, cell.y + cell.height, 0.5, .line))
                }
            }
        }
        if isVisible(geometry.axisRect) {
            list.text(
                "Span", rect.x + 12, geometry.axisRect.y + 9, max(0, geometry.labelWidth - 24), size: 10, ink: .muted)
            list.commands.append(.clip(Rect(lane.x, geometry.axisRect.y, lane.width, geometry.axisRect.height)))
            for tick in geometry.ticks {
                list.commands.append(
                    .centerText(
                        Rect(x(tick) - 20, geometry.axisRect.y + 9, 40, 16), Self.seconds(tick), 9, .muted, false))
            }
            list.commands.append(.unclip)
        }
        let group = ControlRegion<List.Action>(
            viewport, .choose, id + ".rows",
            accessibility: .init(
                label: summary,
                help:
                    "Up and Down inspect spans. Right expands or enters a group; Left collapses or goes to its parent. Home and End jump; Enter toggles a group. Escape clears inspection.",
                role: .group))
        if viewport.width > 0, viewport.height > 0, isVisible(viewport) { list.hits.append(group) }
        if entries.isEmpty {
            list.text("No spans", rect.x + 12, viewport.y + 12, max(0, viewport.width - 24), size: 11, ink: .muted)
        }
        if focused == id + ".rows" { list.commands.append(.roundedStroke(viewport.inset(1), 5, 1.5, .accent)) }
        var chain = Set<String>()
        var parent = selected.flatMap { indices[$0] }
        while let i = parent {
            chain.insert(entries[i].span.id)
            parent = entries[i].parent
        }
        list.commands.append(.clip(lane))
        for tick in geometry.ticks {
            list.commands.append(.line(x(tick), lane.y, x(tick), lane.y + lane.height, 0.5, .line))
        }
        let byIndex = Dictionary(uniqueKeysWithValues: geometry.rows.map { ($0.index, $0) })
        for row in geometry.rows {
            let entry = entries[row.index]
            let span = entry.span
            if let parent = entry.parent, let owner = byIndex[parent], clock >= span.start {
                let startY = owner.box.y + owner.height / 2 + 7
                let endY = row.box.y + row.height / 2
                guard max(startY, endY) >= visibleLane.y, min(startY, endY) <= visibleLane.y + visibleLane.height else {
                    continue
                }
                let px = x(span.start) - 6
                let ink: Ink = chain.contains(span.id) ? .accent : .muted.opacity(0.45)
                list.commands.append(.line(px, startY, px, endY, 1, ink))
                list.commands.append(.line(px, endY, px + 6, endY, 1, ink))
            }
        }
        for row in visibleRows {
            let span = entries[row.index].span
            let v = row.presentation
            let ink = tone(span, v)
            let opacity = row.opacity * (v.status == .cancelled ? 0.45 : 1)
            let bar = row.bar
            list.commands.append(.clip(Rect(lane.x, row.box.y, lane.width, row.height)))
            if selected == span.id {
                list.fill(Rect(lane.x, row.box.y, lane.width, row.height), .selected.opacity(0.45 * row.opacity))
            }
            if v.status != .waiting {
                list.commands.append(.rounded(bar, 4, ink.opacity((span.kind == .agent ? 0.16 : 0.72) * opacity)))
                if span.kind == .agent {
                    list.commands.append(.roundedStroke(bar.inset(0.5), 4, 1, ink.opacity(0.5 * opacity)))
                }
                if v.status == .cancelled {
                    list.commands.append(.clipRounded(bar, 4))
                    for xx in stride(from: bar.x - 14, to: bar.x + bar.width, by: 7) {
                        list.commands.append(
                            .line(xx, bar.y + bar.height, xx + 14, bar.y, 1, .panel.opacity(0.7 * opacity)))
                    }
                    list.commands.append(.unclip)
                }
                if v.status == .running {
                    let end = Rect(max(bar.x, bar.x + bar.width - 10), bar.y, min(10, bar.width), bar.height)
                    list.commands.append(.rounded(end, 4, ink.opacity(0.25 * opacity)))
                }
                let detail =
                    v.status == .failed
                    ? "Failed after " + Self.seconds(span.duration) + (span.error.map { " · " + $0 } ?? "")
                    : Self.seconds(v.elapsed) + (span.cost > 0 ? " · " + Self.money(span.cost * v.fraction) : "")
                        + (v.status == .cancelled ? " · Cancelled" : "")
                        + (v.status == .complete && span.id == slowest ? " · Slowest" : "")
                list.text(
                    detail, bar.x + bar.width + 8, row.box.y + row.height / 2 - 7,
                    max(0, lane.x + lane.width - bar.x - bar.width - 12), size: 10,
                    ink: v.status == .failed ? .danger : .muted)
            }
            list.commands.append(.unclip)
        }
        if geometry.playheadX >= lane.x, geometry.playheadX <= lane.x + lane.width {
            list.commands.append(
                .line(geometry.playheadX, lane.y, geometry.playheadX, lane.y + lane.height, 1.5, .accent.opacity(0.8)))
        }
        list.commands.append(.unclip)
        list.commands.append(.clip(Rect(rect.x, viewport.y, geometry.labelWidth, viewport.height)))
        for row in visibleRows {
            let entry = entries[row.index]
            let span = entry.span
            let group = entry.end > row.index + 1
            let indent = min(Double(entry.depth) * (rect.width < 640 ? 12 : 22), max(0, geometry.labelWidth - 92))
            let left = rect.x + 9 + indent
            let ink = tone(span, row.presentation)
            list.commands.append(.clip(row.label))
            if selected == span.id {
                list.fill(row.label, .selected.opacity(0.65 * row.opacity))
            } else if entry.depth == 0 {
                list.fill(row.label, .raised.opacity(0.55 * row.opacity))
            }
            if entry.depth > 0 {
                for depth in 0..<min(entry.depth, 8) {
                    let gx = rect.x + 17 + Double(depth) * (rect.width < 640 ? 12 : 22)
                    if gx < left {
                        list.commands.append(
                            .line(gx, row.box.y, gx, row.box.y + row.height, 1, .line.opacity(row.opacity)))
                    }
                }
            }
            if group {
                let p = progress[span.id] ?? (closed.contains(span.id) ? 0 : 1)
                list.commands.append(
                    .rotatedIcon(
                        Rect(left, row.box.y + row.height / 2 - 6, 12, 12), .chevronRight, .muted.opacity(row.opacity),
                        min(1, max(0, p)) * Double.pi / 2))
            }
            let textX = left + 20
            if rect.width >= 640 {
                list.commands.append(
                    .icon(
                        Rect(textX, row.box.y + row.height / 2 - 7, 14, 14),
                        span.icon ?? (span.kind == .agent ? .agent : (span.kind == .llm ? .star : .code)),
                        ink.opacity(row.opacity)))
            }
            let nameX = textX + (rect.width >= 640 ? 22 : 0)
            let right = rect.x + geometry.labelWidth - 12
            list.text(
                span.name, nameX, row.box.y + row.height / 2 - 13, max(0, right - nameX), size: 11,
                ink: (row.presentation.status == .failed ? Ink.danger : .text).opacity(row.opacity))
            list.text(
                span.meta, nameX, row.box.y + row.height / 2 + 3, max(0, right - nameX), size: 9,
                ink: .muted.opacity(row.opacity))
            if row.presentation.status == .running, span.kind != .agent {
                let angle = playing && !reducedMotion && time.isFinite ? time * 5 : 0
                list.commands.append(
                    .arc(
                        Rect(right - 8, row.box.y + row.height / 2 - 4, 8, 8), angle, angle + 4.4, 1,
                        .accent.opacity(row.opacity)))
            }
            list.commands.append(.unclip)
            if row.opacity == 1, viewport.contains(row.box) {
                list.hits.append(
                    ControlRegion(row.box, .choose, id + ".row." + span.id, accessibility: .init(hidden: true)))
                if group {
                    list.hits.append(
                        ControlRegion(
                            Rect(left, row.box.y, 20, row.height).clipped(to: row.label), .choose,
                            id + ".toggle." + span.id, accessibility: .init(hidden: true)))
                }
            }
        }
        list.commands.append(.unclip)
        if !annotations.isEmpty, geometry.annotationRect.height > 0 {
            if isVisible(geometry.annotationRect) {
                list.text(
                    "Events", rect.x + 12, geometry.annotationRect.y + 9, max(0, geometry.labelWidth - 24), size: 10,
                    ink: .muted)
                let events = ControlRegion<List.Action>(
                    geometry.annotationRect, .choose, id + ".events",
                    accessibility: .init(
                        label: selectedAnnotation.flatMap { aid in
                            annotations.first(where: { $0.id == aid }).map {
                                $0.label + " at " + Self.seconds($0.at) + ". " + $0.detail
                            }
                        } ?? "Trace events, \(annotations.count) annotations",
                        help:
                            "Arrow keys inspect annotations; Home and End jump to the ends; Escape clears inspection.",
                        role: .group))
                list.hits.append(events)
                list.commands.append(.clip(geometry.annotationRect))
                for event in geometry.events where event.rect.width > 0 && event.rect.height > 0 {
                    let a = annotations[event.index]
                    let selected = selectedAnnotation == a.id
                    let opacity = selected || clock >= a.at ? 1.0 : 0.55
                    if event.flag {
                        list.commands.append(.rounded(event.rect, 4, a.ink.opacity(selected ? 0.3 : 0.13)))
                        list.text(
                            a.label, event.rect.x + 6, event.rect.y + 5, max(0, event.rect.width - 12), size: 10,
                            ink: .text.opacity(opacity))
                        list.fill(
                            Rect(
                                event.flipped ? event.rect.x + event.rect.width - 2 : event.rect.x, event.rect.y, 2,
                                event.rect.height), a.ink.opacity(opacity))
                    } else {
                        list.commands.append(
                            .ellipse(
                                Rect(
                                    event.x - 3, geometry.annotationRect.y + geometry.annotationRect.height - 10, 6, 6),
                                a.ink.opacity(opacity)))
                    }
                    list.hits.append(
                        ControlRegion(event.rect, .choose, id + ".event." + a.id, accessibility: .init(hidden: true)))
                }
                list.commands.append(.unclip)
                if focused == id + ".events" {
                    list.commands.append(.roundedStroke(geometry.annotationRect.inset(1), 4, 1.5, .accent))
                }
            }
            if visibleLane.height > 0, visibleLane.width > 0 {
                list.commands.append(.clip(lane))
                let firstDash = lane.y + floor((visibleLane.y - lane.y) / 7) * 7
                for event in geometry.events
                where event.x >= visibleLane.x - 1 && event.x <= visibleLane.x + visibleLane.width + 1 {
                    let a = annotations[event.index]
                    let chosen = selectedAnnotation == a.id
                    let opacity = chosen ? 1.0 : (clock >= a.at ? 0.7 : 0.3)
                    for y in stride(from: firstDash, to: visibleLane.y + visibleLane.height, by: 7) {
                        list.commands.append(
                            .line(
                                event.x, y, event.x, min(y + (chosen ? 7 : 4), lane.y + lane.height), chosen ? 1.5 : 1,
                                a.ink.opacity(opacity)))
                    }
                }
                list.commands.append(.unclip)
            }
        }
        if geometry.verticalMaximum > 0, viewport.height > 0 {
            let h = max(24, viewport.height * viewport.height / geometry.contentHeight)
            let y = viewport.y + (viewport.height - h) * geometry.scroll / geometry.verticalMaximum
            list.commands.append(.rounded(Rect(rect.x + rect.width - 4, y, 3, h), 1.5, .muted.opacity(0.4)))
        }
        var tooltip: (String, String, String)?
        if let selected, let i = indices[selected] {
            let s = entries[i].span
            let v = presentation(s)
            if v.status != .waiting {
                tooltip = (
                    s.name + (s.meta.isEmpty ? "" : " · " + s.meta),
                    "Start " + Self.seconds(s.start) + " · " + Self.seconds(v.elapsed)
                        + (v.status == .running ? " so far" : " · " + v.status.rawValue),
                    "\(s.tokens) tokens · " + Self.money(s.cost)
                        + (v.status == .failed ? " · " + (s.error ?? UIStrings.Status.failed) : "")
                )
            }
        }
        if let selectedAnnotation, let a = annotations.first(where: { $0.id == selectedAnnotation }) {
            tooltip = (a.label, "At " + Self.seconds(a.at), a.detail)
        }
        if let tip = tooltip {
            let width = min(390, max(0, rect.width - 16))
            let height = min(72, max(0, rect.height - 16))
            let box = Rect(rect.x + rect.width - width - 8, rect.y + rect.height - height - 8, width, height)
            list.commands.append(.rounded(box, 7, .raised))
            list.commands.append(.roundedStroke(box.inset(0.5), 7, 1, .line))
            list.text(tip.0, box.x + 9, box.y + 7, max(0, width - 18), size: 11)
            list.text(tip.1, box.x + 9, box.y + 27, max(0, width - 18), size: 10, ink: .muted)
            list.text(tip.2, box.x + 9, box.y + 46, max(0, width - 18), size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
