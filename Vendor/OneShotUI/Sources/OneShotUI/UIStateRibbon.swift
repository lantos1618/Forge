import Foundation

/// State strip with independent pin and span rows. All kinds and time ranges are caller supplied.
public struct UIStateRibbon: Sendable {
    public enum Size: Sendable, Equatable { case regular, compact }
    public struct Options: Sendable, Equatable {
        public var size: Size = .regular, minPx = 4.0, axis = true, legend = true, selection = true
        public var label = "States over time"
        public init() {}
    }
    public struct Layout: Sendable {
        public var pins: [[UITimeTags.Mark]], states, bars: [UITimeTags.Mark], pinHeight, stripHeight, barHeight, axisY,
            legendY, height: Double
    }
    public struct Total: Sendable { public var kind: UITimeTagKind, seconds: Double }
    public var states: [UITimeTag] { didSet { prepared = nil } }
    public var pins: [UITimeTag] { didSet { prepared = nil } }
    public var bars: [UITimeTag] { didSet { prepared = nil } }
    public var kinds: [UITimeTagKind] { didSet { prepared = nil } }
    public var options: Options { didSet { if options != oldValue { prepared = nil } } }
    private struct Prepared: Sendable {
        var width: Double, layout: Layout, kinds: [UITimeTagKind], totals: [Total],
            legend: [(Total, Double, Double, Double)]
    }
    private var prepared: Prepared?
    private(set) var preparationCount: UInt64 = 0, lastTime = 0.0
    public private(set) var start, end: Double
    private(set) var motion = UITagGlyphMotion(), visible = false, reducedMotion = false
    private(set) var highlightMotion = UITimelineHighlightMotion()
    public private(set) var focusedID: String?
    public var isAnimating: Bool { visible && !reducedMotion && (motion.isAnimating || highlightMotion.isAnimating) }
    public var nextDeadline: Double? { highlightMotion.nextDeadline }
    public init(
        states: [UITimeTag], pins: [UITimeTag] = [], bars: [UITimeTag] = [], kinds: [UITimeTagKind] = [], start: Double,
        end: Double, options: Options = .init()
    ) {
        self.states = states
        self.pins = pins
        self.bars = bars
        self.kinds = kinds
        let r = UITimelineSupport.range(start, end)
        self.start = r.0
        self.end = r.1
        self.options = options
    }
    public var resolvedKinds: [UITimeTagKind] {
        prepared?.kinds ?? UITimelineSupport.kinds(kinds, tags: UITimelineSupport.sorted(states + pins + bars))
    }
    public func totals() -> [Total] {
        if let prepared { return prepared.totals }
        let r = UITimelineSupport.range(start, end)
        let segments = UITimeTags.ribbon(UITimelineSupport.sorted(states), start: r.0, end: r.1, width: 0)
        return resolvedKinds.compactMap { k in
            let seconds = segments.filter { $0.tags[0].kind == k.id }.reduce(0) { $0 + $1.to - $1.from }
            return seconds > 0 ? Total(kind: k, seconds: seconds) : nil
        }
    }
    private func legendRows(width: Double) -> [(Total, Double, Double, Double)] {
        if let prepared, prepared.width == width { return prepared.legend }
        var x = 0.0
        var y = 0.0
        var out: [(Total, Double, Double, Double)] = []
        for total in totals() {
            let label = total.kind.label + " " + UITimelineSupport.duration(total.seconds)
            let w = min(max(0, width), UIFeedbackText.width(label, size: 10) + 14)
            if x > 0 && x + w > width {
                x = 0
                y += 18
            }
            out.append((total, x, y, w))
            x += w + 10
        }
        return out
    }
    public func layout(width: Double) -> Layout {
        if let prepared, prepared.width == width { return prepared.layout }
        return makeLayout(width: width)
    }
    private func makeLayout(width: Double) -> Layout {
        let r = UITimelineSupport.range(start, end)
        let width = width.isFinite ? max(0, width) : 0
        let compact = options.size == .compact
        let size = compact ? 14.0 : 18.0
        let stack = compact ? 1 : 2
        let sorted = UITimelineSupport.sorted(pins)
        let points = UITimeTags.layout(
            sorted, start: r.0, end: r.1, width: width, style: .rug, maxStack: stack, size: size, minGap: 10)
        var rows = Array(repeating: [UITimeTags.Mark](), count: stack)
        for p in points.points where !p.hidden {
            let members = [p.tag] + p.more.compactMap { id in sorted.first { $0.id == id } }
            rows[p.row].append(
                .init(tags: members, from: p.tag.at, to: members.map(\.at).max() ?? p.tag.at, x: p.x, width: size))
        }
        let ph = sorted.isEmpty ? 0 : Double(stack) * (size + 6) + 4
        let sh = compact ? 16.0 : 28.0
        let bh = bars.isEmpty ? 0 : (compact ? 6.0 : 8.0)
        let ay = ph + sh + (bh > 0 ? 6 + bh : 0) + 2
        let ly = ay + (options.axis ? 22 : 2)
        let barMarks = UITimelineSupport.sorted(bars).compactMap { t -> UITimeTags.Mark? in
            let from = max(r.0, t.at)
            let to = min(r.1, t.end ?? t.at)
            guard to > from else { return nil }
            return .init(
                tags: [t], from: from, to: to, x: UITimeTags.x(from, start: r.0, end: r.1, width: width),
                width: max(6, (to - from) / (r.1 - r.0) * width))
        }
        let legendHeight = options.legend ? (legendRows(width: width).last.map { $0.2 + 18 } ?? 0) : 0
        return Layout(
            pins: rows,
            states: UITimeTags.ribbon(
                UITimelineSupport.sorted(states), start: r.0, end: r.1, width: width,
                minPx: options.minPx.isFinite ? max(0, options.minPx) : 4), bars: barMarks, pinHeight: ph,
            stripHeight: sh, barHeight: bh, axisY: ay, legendY: ly, height: ly + legendHeight)
    }
    /// Advance only while visible. Hidden/reduced frames settle immediately, so there are no background clocks.
    public mutating func prepare(
        width: Double, link: UITimelineLink, at now: Double, visible: Bool, reducedMotion: Bool = false
    ) {
        guard width.isFinite, width >= 0, now.isFinite, now >= lastTime else { return }
        lastTime = now
        if prepared?.width != width {
            let kinds = resolvedKinds
            let totals = totals()
            let legend = legendRows(width: width)
            let layout = makeLayout(width: width)
            prepared = .init(width: width, layout: layout, kinds: kinds, totals: totals, legend: legend)
            preparationCount &+= 1
        }
        self.visible = visible
        self.reducedMotion = reducedMotion
        let g = layout(width: width)
        let size = options.size == .compact ? 14.0 : 18.0
        var targets: [String: UITagGlyphMotion.Frame] = [:]
        for (row, marks) in g.pins.enumerated() {
            for m in marks {
                let active = m.tags.contains { $0.id == link.activeID }
                targets[m.id] = .init(
                    x: m.x, y: g.pinHeight - size / 2 - 4 - Double(row) * (size + 6), scale: active ? 1.12 : 1,
                    halo: active ? 1 : 0)
            }
        }
        motion.prepare(targets, at: now, snap: !visible || reducedMotion)
        let active = g.states.first { $0.tags.contains { $0.id == link.activeID } }?.id
        highlightMotion.advance(activeID: active, at: now, visible: visible, reducedMotion: reducedMotion)
    }
    public mutating func focus(_ id: String, link: inout UITimelineLink) {
        guard (states + pins + bars).contains(where: { $0.id == id }) else { return }
        focusedID = id
        link.activate(id, via: .focus)
        link.guardHover()
    }
    @discardableResult public mutating func key(_ key: UITimelineLink.Key, width: Double, link: inout UITimelineLink)
        -> UITimelineLink.Effect
    {
        let g = layout(width: width)
        let effect = link.navigate(
            key, rows: [g.pins.flatMap { $0 }.sorted { $0.from < $1.from }, g.states, g.bars],
            selectable: options.selection, from: focusedID)
        if key != .escape { focusedID = link.activeID }
        return effect
    }
    @discardableResult public mutating func action(_ value: String, link: inout UITimelineLink) -> UITimelineLink.Effect
    {
        if value.hasPrefix("inspect.tag.") {
            let id = String(value.dropFirst(12))
            if (states + pins + bars).contains(where: { $0.id == id }) {
                focusedID = id
                link.activate(id, via: .tap)
            }
            return .none
        }
        guard value.hasPrefix("tag.") else { return .none }
        let id = String(value.dropFirst(4))
        guard (states + pins + bars).contains(where: { $0.id == id }) else { return .none }
        focusedID = id
        return link.select(id, enabled: options.selection)
    }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, link: UITimelineLink, focused: String? = nil, coarse: Bool = false,
        into list: inout L
    ) {
        guard UITimelineSupport.valid(rect) else { return }
        let g = layout(width: rect.width)
        let resolved = resolvedKinds
        let size = options.size == .compact ? 14.0 : 18.0
        let activeState = g.states.first { $0.tags.contains { $0.id == link.activeID } }?.id
        UITimelineSupport.group(
            id, label: options.label, active: link.activeID, in: rect, focused: focused, into: &list)
        list.commands.append(.clip(rect))
        for (row, marks) in g.pins.enumerated() {
            for m in marks {
                let frame = motion.offset(m.id)
                let scale = frame?.scale ?? 1
                let x = rect.x + m.x + (frame?.x ?? 0)
                let y = rect.y + g.pinHeight - size / 2 - 4 - Double(row) * (size + 6) + (frame?.y ?? 0)
                let box = Rect(x - size * scale / 2, y - size * scale / 2, size * scale, size * scale)
                UITimelineSupport.glyph(
                    m.tags[0], kinds: resolved, in: box, more: m.tags.count - 1,
                    halo: frame?.halo ?? (m.tags.contains { $0.id == link.activeID } ? 1 : 0), into: &list)
                list.commands.append(.line(x, y + size / 2, x, rect.y + g.pinHeight, 1, .line))
                UITimelineSupport.hit(
                    m.tags, id: m.tags.count > 1 ? id + ".inspect" : id, in: box, clip: rect, coarse: coarse,
                    active: link.activeID, into: &list)
            }
        }
        for m in g.states {
            let dominant = m.tags.max { ($0.end ?? m.to) - $0.at < ($1.end ?? m.to) - $1.at }!
            let ink = UITimelineSupport.kind(dominant, resolved).ink
            let box = Rect(rect.x + m.x, rect.y + g.pinHeight, m.width, g.stripHeight)
            list.commands.append(.fill(box, ink))
            if m.mixed {
                list.commands.append(.clip(box))
                var x = box.x - box.height
                while x < box.x + box.width {
                    list.commands.append(.line(x, box.y + box.height, x + box.height, box.y, 3, .panel.opacity(0.35)))
                    x += 6
                }
                list.commands.append(.unclip)
            }
            let highlight = highlightMotion.progress(for: m.id, activeID: activeState)
            if highlight > 0 { list.commands.append(.roundedStroke(box.inset(1), 2, 2, .text.opacity(highlight))) }
            UITimelineSupport.hit(
                m.tags, id: m.tags.count > 1 ? id + ".inspect" : id, in: box, clip: rect, coarse: coarse,
                active: link.activeID, into: &list)
        }
        for m in g.bars {
            let box = Rect(rect.x + m.x, rect.y + g.pinHeight + g.stripHeight + 6, m.width, g.barHeight)
            list.commands.append(.rounded(box, 3, UITimelineSupport.kind(m.tags[0], resolved).ink))
            UITimelineSupport.hit(
                m.tags, id: id, in: box, clip: rect, coarse: coarse, active: link.activeID, into: &list)
        }
        if options.axis {
            UITimelineSupport.axis(
                start: start, end: end, in: Rect(rect.x, rect.y + g.axisY, rect.width, 20), into: &list)
        }
        if options.legend {
            for (total, x, y, w) in legendRows(width: rect.width) {
                list.text(
                    total.kind.label + " " + UITimelineSupport.duration(total.seconds), rect.x + x,
                    rect.y + g.legendY + y, w, size: 10, ink: total.kind.ink)
            }
        }
        list.commands.append(.unclip)
        if let mark = (g.pins.flatMap { $0 } + g.states + g.bars).first(where: {
            $0.tags.contains { $0.id == link.activeID }
        }) {
            UITimelineSupport.tip(mark.tags, in: rect, into: &list)
        }
    }
}
