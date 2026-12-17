import Foundation

/// Arbitrary event kinds on aligned time tracks. Point marks cluster; spans remain separate pills.
public struct UISwimlanes: Sendable {
    public enum Order: Sendable, Equatable { case kinds, count }
    public enum Labels: Sendable, Equatable { case auto, always, icon }
    public struct Options: Sendable, Equatable {
        public var order: Order = .kinds, labels: Labels = .auto
        public var hideEmpty = false, axis = true, selection = true
        public var maxLanes = 8, mergePx = 6.0
        /// Match a chart's plot gutters explicitly; nil uses the label column and 16px right gutter.
        public var leftInset: Double?, rightInset: Double?
        public var label = "Tags by kind"
        public init() {}
    }
    public struct Lane: Sendable {
        public var kind: UITimeTagKind, tags: [UITimeTag], marks: [UITimeTags.Mark], labelLines: [String]
    }
    public struct Layout: Sendable {
        public var lanes: [Lane], plot, viewport, axis: Rect, contentHeight, maxScroll: Double
    }
    public var tags: [UITimeTag] { didSet { prepared = nil } }
    public var kinds: [UITimeTagKind] { didSet { prepared = nil } }
    public var options: Options { didSet { if options != oldValue { prepared = nil } } }
    private struct Prepared: Sendable { var width, height: Double, layout: Layout }
    private var prepared: Prepared?
    private(set) var preparationCount: UInt64 = 0
    public private(set) var start, end: Double
    private(set) var scroll = 0.0
    public private(set) var focusedID: String?
    private(set) var highlightMotion = UITimelineHighlightMotion()
    public var isAnimating: Bool { highlightMotion.isAnimating }
    public var nextDeadline: Double? { highlightMotion.nextDeadline }
    public init(tags: [UITimeTag], kinds: [UITimeTagKind] = [], start: Double, end: Double, options: Options = .init())
    {
        self.tags = tags
        self.kinds = kinds
        let range = UITimelineSupport.range(start, end)
        self.start = range.0
        self.end = range.1
        self.options = options
    }
    public mutating func prepare(in rect: Rect) {
        guard rect.width.isFinite, rect.height.isFinite, rect.width >= 0, rect.height >= 0 else { return }
        if let prepared, prepared.width == rect.width, prepared.height == rect.height { return }
        prepared = .init(
            width: rect.width, height: rect.height, layout: makeLayout(in: Rect(0, 0, rect.width, rect.height)))
        preparationCount &+= 1
    }
    public func layout(in rect: Rect) -> Layout {
        let local: Layout
        if let prepared, prepared.width == rect.width, prepared.height == rect.height {
            local = prepared.layout
        } else {
            local = makeLayout(in: Rect(0, 0, rect.width, rect.height))
        }
        func moved(_ r: Rect) -> Rect { Rect(rect.x + r.x, rect.y + r.y, r.width, r.height) }
        return .init(
            lanes: local.lanes, plot: moved(local.plot), viewport: moved(local.viewport), axis: moved(local.axis),
            contentHeight: local.contentHeight, maxScroll: local.maxScroll)
    }
    private func activeMark(_ activeID: String?, in layout: Layout) -> String? {
        guard let activeID else { return nil }
        return layout.lanes.lazy.flatMap(\.marks).first { $0.tags.contains { $0.id == activeID } }?.id
    }
    public mutating func advance(
        in rect: Rect, link: UITimelineLink, at now: Double, visible: Bool = true, reducedMotion: Bool = false
    ) {
        guard now.isFinite, highlightMotion.lastTime.map({ now >= $0 }) ?? true else { return }
        prepare(in: rect)
        highlightMotion.advance(
            activeID: activeMark(link.activeID, in: layout(in: rect)), at: now,
            visible: visible && UITimelineSupport.valid(rect), reducedMotion: reducedMotion)
    }
    private func makeLayout(in rect: Rect) -> Layout {
        let range = UITimelineSupport.range(start, end)
        let sorted = UITimelineSupport.sorted(tags)
        let resolved = UITimelineSupport.kinds(kinds, tags: sorted)
        var lanes = resolved.enumerated().map { index, k in (index, k, sorted.filter { $0.kind == k.id }) }
        if options.order == .count { lanes.sort { $0.2.count == $1.2.count ? $0.0 < $1.0 : $0.2.count > $1.2.count } }
        if options.hideEmpty { lanes.removeAll { $0.2.isEmpty } }
        let labelWidth =
            options.labels == .icon || (options.labels == .auto && rect.width < 480)
            ? 30.0 : (rect.width < 480 ? 84 : 112)
        let left = min(max(0, rect.width), max(0, options.leftInset ?? labelWidth))
        let right = min(max(0, rect.width - left), max(0, options.rightInset ?? 16))
        let content = Double(lanes.count) * 26 + 4
        let available = max(0, rect.height - (options.axis ? 20 : 0))
        let h = min(available, min(content, Double(max(1, options.maxLanes)) * 26 + 4))
        let viewport = Rect(rect.x, rect.y, max(0, rect.width), h)
        let plot = Rect(rect.x + left, rect.y, max(0, rect.width - left - right), h)
        let rows = lanes.map { _, k, ts -> Lane in
            let points = UITimeTags.clusters(
                ts.filter { $0.end == nil }, start: range.0, end: range.1, width: plot.width,
                gap: options.mergePx.isFinite ? max(0, options.mergePx) : 6)
            let spans = ts.filter { $0.end != nil }.map { t -> UITimeTags.Mark in
                let from = min(range.1, max(range.0, t.at))
                let to = min(range.1, max(from, t.end!))
                return .init(
                    tags: [t], from: from, to: to,
                    x: UITimeTags.x(from, start: range.0, end: range.1, width: plot.width),
                    width: max(8, (to - from) / (range.1 - range.0) * plot.width))
            }
            let showName = options.labels == .always || (options.labels == .auto && rect.width >= 480)
            let lines =
                showName
                ? TextTypography.chunks(
                    k.label, width: max(1, left - 26), size: rect.width < 480 ? 10 : 11, mono: false
                ).map(\.text) : []
            return Lane(
                kind: k, tags: ts,
                marks: (points + spans).enumerated().sorted {
                    $0.element.from == $1.element.from ? $0.offset < $1.offset : $0.element.from < $1.element.from
                }.map(\.element), labelLines: lines)
        }
        return Layout(
            lanes: rows, plot: plot, viewport: viewport, axis: Rect(plot.x, rect.y + h, plot.width, 20),
            contentHeight: content, maxScroll: max(0, content - h))
    }
    /// Returns the exact delta left for an enclosing scroller at either boundary.
    @discardableResult public mutating func scroll(by delta: Double, in rect: Rect, link: inout UITimelineLink)
        -> Double
    {
        guard delta.isFinite else { return delta }
        prepare(in: rect)
        let maxScroll = layout(in: rect).maxScroll
        let old = min(maxScroll, max(0, scroll))
        scroll = min(maxScroll, max(0, old + delta))
        link.guardHover()
        return delta - (scroll - old)
    }
    public mutating func followActive(in rect: Rect, link: inout UITimelineLink) {
        prepare(in: rect)
        let g = layout(in: rect)
        scroll = min(g.maxScroll, max(0, scroll))
        guard let i = g.lanes.firstIndex(where: { $0.tags.contains { $0.id == link.activeID } }) else { return }
        let top = Double(i) * 26
        let bottom = top + 26
        let old = scroll
        if top < scroll {
            scroll = top
        } else if bottom > scroll + g.viewport.height {
            scroll = bottom - g.viewport.height
        }
        scroll = min(g.maxScroll, max(0, scroll))
        if old != scroll { link.guardHover() }
    }
    public mutating func focus(_ id: String, link: inout UITimelineLink) {
        guard tags.contains(where: { $0.id == id }) else { return }
        focusedID = id
        link.activate(id, via: .focus)
        link.guardHover()
    }
    @discardableResult public mutating func key(_ key: UITimelineLink.Key, in rect: Rect, link: inout UITimelineLink)
        -> UITimelineLink.Effect
    {
        prepare(in: rect)
        let effect = link.navigate(
            key, rows: layout(in: rect).lanes.map(\.marks), selectable: options.selection, from: focusedID)
        if key != .escape { focusedID = link.activeID }
        followActive(in: rect, link: &link)
        return effect
    }
    @discardableResult public mutating func action(_ value: String, link: inout UITimelineLink) -> UITimelineLink.Effect
    {
        if value.hasPrefix("inspect.tag.") {
            let id = String(value.dropFirst(12))
            if tags.contains(where: { $0.id == id }) {
                focusedID = id
                link.activate(id, via: .tap)
            }
            return .none
        }
        guard value.hasPrefix("tag.") else { return .none }
        let id = String(value.dropFirst(4))
        guard let tag = tags.first(where: { $0.id == id }) else { return .none }
        // A merged count activates its first member; selection is only meaningful for a singleton.
        focusedID = tag.id
        return link.select(tag.id, enabled: options.selection)
    }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, link: UITimelineLink, focused: String? = nil, coarse: Bool = false,
        into list: inout L
    ) {
        guard UITimelineSupport.valid(rect) else { return }
        let g = layout(in: rect)
        let offset = min(g.maxScroll, max(0, scroll))
        let activeMarkID = activeMark(link.activeID, in: g)
        UITimelineSupport.group(
            id,
            label: options.label + ". \(tags.count) tags from " + UITimelineSupport.time(start) + " to "
                + UITimelineSupport.time(end), active: link.activeID, in: g.viewport, focused: focused, into: &list)
        list.commands.append(.clip(g.viewport))
        let ticks = UITimelineSupport.ticks(start: start, end: end, width: g.plot.width)
        for (i, lane) in g.lanes.enumerated() {
            let y = rect.y + Double(i) * 26 + 2 - offset
            let track = Rect(g.plot.x, y, g.plot.width, 22)
            guard y + 26 > g.viewport.y, y < g.viewport.y + g.viewport.height else { continue }
            let showName = options.labels == .always || (options.labels == .auto && rect.width >= 480)
            list.text(lane.kind.glyph, rect.x, y + 4, min(18, max(0, g.plot.x - rect.x)), size: 13, ink: lane.kind.ink)
            if showName {
                let width = max(0, g.plot.x - rect.x - 26)
                let narrow = rect.width < 480
                let lines = lane.labelLines
                for (line, text) in lines.prefix(narrow ? 2 : 1).enumerated() {
                    list.text(
                        text, rect.x + 20, y + (narrow && lines.count > 1 ? 1 : 4) + Double(line) * 11, width,
                        size: narrow ? 10 : 11, ink: .muted)
                }
            }
            list.commands.append(.rounded(track, 11, .raised.opacity(0.65)))
            for tick in ticks {
                let x = g.plot.x + UITimeTags.x(tick, start: start, end: end, width: g.plot.width)
                list.commands.append(.line(x, y, x, y + 22, 1, .line.opacity(0.4)))
            }
            if lane.tags.isEmpty {
                list.text("None", track.x + 8, y + 4, max(0, track.width - 16), size: 11, ink: .muted)
            }
            for m in lane.marks {
                let x = g.plot.x + m.x
                let lit = m.tags.contains { $0.id == link.activeID }
                let box: Rect
                if m.tags[0].end != nil {
                    box = Rect(x, y + 6, m.width, 10)
                    list.commands.append(.rounded(box, 5, lane.kind.ink.opacity(lit ? 0.85 : 0.6)))
                } else if m.tags.count > 1 {
                    box = Rect(x - m.width / 2, y + 3, m.width, 16)
                    list.commands.append(.rounded(box, 8, .panel))
                    list.commands.append(.roundedStroke(box, 8, 1.5, lane.kind.ink))
                    list.commands.append(.centerText(box, "\(m.tags.count)", 10, .text, false))
                } else {
                    box = Rect(x - 5, y + 6, 10, 10)
                    list.commands.append(.ellipse(box, lane.kind.ink))
                }
                let highlight = highlightMotion.progress(for: m.id, activeID: activeMarkID)
                if highlight > 0 {
                    list.commands.append(.roundedStroke(box.inset(-2), 5, 2, lane.kind.ink.opacity(highlight)))
                }
                UITimelineSupport.hit(
                    m.tags, id: m.tags.count > 1 ? id + ".inspect" : id, in: box, clip: g.viewport, coarse: coarse,
                    active: link.activeID, into: &list)
            }
        }
        list.commands.append(.unclip)
        if options.axis { UITimelineSupport.axis(start: start, end: end, in: g.axis, into: &list) }
        if let mark = g.lanes.flatMap(\.marks).first(where: { $0.tags.contains { $0.id == link.activeID } }) {
            UITimelineSupport.tip(mark.tags, in: rect, into: &list)
        }
    }
}
