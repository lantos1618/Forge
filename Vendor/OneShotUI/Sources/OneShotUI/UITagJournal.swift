import Foundation

/// Chronological, clipped journal with shared tag linkage and optional host-owned edit/delete actions.
public struct UITagJournal: Sendable {
    public struct Options: Sendable, Equatable {
        public var groupByHour = false, height: Double?, maxHeight = 320.0, selection = true, edit = false,
            delete = false
        public var label = "Journal", empty = "Nothing logged yet"
        public var coarse = false
        public init() {}
    }
    public struct Row: Sendable {
        public var tag: UITimeTag?, hour: Double?, y, height: Double
        public init(tag: UITimeTag? = nil, hour: Double? = nil, y: Double, height: Double) {
            self.tag = tag
            self.hour = hour
            self.y = y
            self.height = height
        }
    }
    public struct Layout: Sendable {
        public var rows: [Row], viewport: Rect, contentHeight, maxScroll: Double
        public var visibleIndices: Range<Int>
    }
    public var tags: [UITimeTag] {
        didSet {
            cachedRows = nil
            cachedTags = nil
            cachedKinds = nil
        }
    }
    public var kinds: [UITimeTagKind] { didSet { cachedKinds = nil } }
    public var options: Options {
        didSet {
            if options.groupByHour != oldValue.groupByHour || options.coarse != oldValue.coarse { cachedRows = nil }
        }
    }
    private var cachedRows: [Row]?, cachedTags: [UITimeTag]?, cachedKinds: [UITimeTagKind]?
    private(set) var rowPreparationCount: UInt64 = 0
    private(set) var scroll = 0.0
    public private(set) var focusedID: String?
    private(set) var highlightMotion = UITimelineHighlightMotion()
    public var isAnimating: Bool { highlightMotion.isAnimating }
    public var nextDeadline: Double? { highlightMotion.nextDeadline }
    private var observedActive: String?, hasObserved = false
    public init(tags: [UITimeTag], kinds: [UITimeTagKind] = [], options: Options = .init()) {
        self.tags = tags
        self.kinds = kinds
        self.options = options
    }
    /// Prepare once after data/grouping/coarse changes. Scrolling, linkage and
    /// repeated painting reuse these arrays and only search the visible window.
    public mutating func prepare() {
        if cachedTags == nil { cachedTags = UITimelineSupport.sorted(tags) }
        if cachedKinds == nil { cachedKinds = UITimelineSupport.kinds(kinds, tags: tags) }
        if cachedRows == nil {
            cachedRows = makeRows()
            rowPreparationCount &+= 1
        }
    }
    public mutating func advance(
        link: UITimelineLink, at now: Double, visible: Bool = true, reducedMotion: Bool = false
    ) {
        highlightMotion.advance(activeID: link.activeID, at: now, visible: visible, reducedMotion: reducedMotion)
    }
    private var sortedTags: [UITimeTag] { cachedTags ?? UITimelineSupport.sorted(tags) }
    public func rows() -> [Row] { cachedRows ?? makeRows() }
    private func makeRows() -> [Row] {
        var out: [Row] = []
        var y = 0.0
        var hour: Double?
        for t in sortedTags {
            if options.groupByHour {
                let h =
                    Calendar.current.dateInterval(of: .hour, for: Date(timeIntervalSince1970: t.at))?.start
                    .timeIntervalSince1970 ?? floor(t.at / 3600) * 3600
                if hour != h {
                    out.append(Row(hour: h, y: y, height: 28))
                    y += 28
                    hour = h
                }
            }
            let h = options.coarse ? 40.0 : 36.0
            out.append(Row(tag: t, y: y, height: h))
            y += h
        }
        return out
    }
    public func layout(in rect: Rect) -> Layout {
        let rows = rows()
        let content = rows.last.map { $0.y + $0.height } ?? 0
        let desired = options.height ?? min(max(0, options.maxHeight), max(80, content + 2))
        let h = min(max(0, rect.height), max(0, desired.isFinite ? desired : 0))
        let viewport = Rect(rect.x, rect.y, max(0, rect.width), h)
        let maxScroll = max(0, content - h)
        let offset = min(maxScroll, max(0, scroll))
        func lower(_ value: Double, byEnd: Bool) -> Int {
            var lo = 0
            var hi = rows.count
            while lo < hi {
                let mid = (lo + hi) / 2
                let bound = rows[mid].y + (byEnd ? rows[mid].height : 0)
                if bound < value || (byEnd && bound == value) { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }
        let first = lower(offset, byEnd: true)
        let last = lower(offset + h, byEnd: false)
        return Layout(
            rows: rows, viewport: viewport, contentHeight: content, maxScroll: maxScroll,
            visibleIndices: first..<max(first, last))
    }
    @discardableResult public mutating func scroll(by delta: Double, in rect: Rect, link: inout UITimelineLink)
        -> Double
    {
        guard delta.isFinite else { return delta }
        prepare()
        let g = layout(in: rect)
        let old = min(g.maxScroll, max(0, scroll))
        scroll = min(g.maxScroll, max(0, old + delta))
        link.guardHover()
        return delta - (scroll - old)
    }
    /// Follow external changes once. This leaves the host's focused control and pointer position untouched.
    public mutating func synchronize(in rect: Rect, link: inout UITimelineLink) {
        prepare()
        let g = layout(in: rect)
        scroll = min(g.maxScroll, max(0, scroll))
        if !hasObserved || observedActive != link.activeID { followActive(in: rect, link: &link) }
        observedActive = link.activeID
        hasObserved = true
    }
    public mutating func followActive(in rect: Rect, link: inout UITimelineLink) {
        prepare()
        let g = layout(in: rect)
        guard let row = g.rows.first(where: { $0.tag?.id == link.activeID && $0.tag != nil }) else { return }
        let old = scroll
        if row.y < scroll {
            scroll = row.y
        } else if row.y + row.height > scroll + g.viewport.height {
            scroll = row.y + row.height - g.viewport.height
        }
        scroll = min(g.maxScroll, max(0, scroll))
        if old != scroll { link.guardHover() }
    }
    @discardableResult public mutating func key(_ key: UITimelineLink.Key, in rect: Rect, link: inout UITimelineLink)
        -> UITimelineLink.Effect
    {
        // Left/right do not move in the source journal; up/down are chronological.
        if key == .left || key == .right { return .none }
        prepare()
        let effect = link.navigate(
            key, rows: [sortedTags.map(UITimelineSupport.mark)], selectable: options.selection, from: focusedID,
            verticalRows: false)
        if key != .escape { focusedID = link.activeID }
        followActive(in: rect, link: &link)
        observedActive = link.activeID
        hasObserved = true
        return effect
    }
    public mutating func focus(_ id: String, link: inout UITimelineLink) {
        guard tags.contains(where: { $0.id == id }) else { return }
        focusedID = id
        link.activate(id, via: .focus)
        link.guardHover()
    }
    @discardableResult public mutating func action(_ value: String, link: inout UITimelineLink) -> UITimelineLink.Effect
    {
        let prefix: String
        if value.hasPrefix("edit.") {
            prefix = "edit."
        } else if value.hasPrefix("delete.") {
            prefix = "delete."
        } else if value.hasPrefix("tag.") {
            prefix = "tag."
        } else {
            return .none
        }
        let id = String(value.dropFirst(prefix.count))
        guard tags.contains(where: { $0.id == id }) else { return .none }
        if prefix == "edit." { return options.edit ? .edit(id) : .none }
        if prefix == "delete." { return options.delete ? .deleted(id) : .none }
        focusedID = id
        return link.select(id, enabled: options.selection)
    }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, link: UITimelineLink, focused: String? = nil, into list: inout L
    ) {
        guard UITimelineSupport.valid(rect) else { return }
        let g = layout(in: rect)
        let offset = min(g.maxScroll, max(0, scroll))
        let resolved = cachedKinds ?? UITimelineSupport.kinds(kinds, tags: tags)
        let keep = link.activeID ?? focusedID ?? sortedTags.first?.id
        UITimelineSupport.group(
            id, label: options.label + ". \(tags.count) tags", active: link.activeID, in: g.viewport, focused: focused,
            into: &list)
        list.commands.append(.clip(g.viewport))
        if tags.isEmpty {
            list.text(options.empty, rect.x + 8, rect.y + 20, max(0, rect.width - 16), size: 12, ink: .muted)
        }
        for i in g.visibleIndices {
            let row = g.rows[i]
            let y = rect.y + row.y - offset
            guard let t = row.tag else {
                list.text(
                    UITimelineSupport.time(row.hour!), rect.x + 8, y + 8, max(0, rect.width - 16), size: 11, ink: .muted
                )
                continue
            }
            let r = Rect(rect.x, y, rect.width, row.height)
            let buttonCount = (options.edit ? 1 : 0) + (options.delete ? 1 : 0)
            let buttonWidth = options.coarse ? 44.0 : 28.0
            let actionsWidth = Double(buttonCount) * buttonWidth
            let contentWidth = max(0, r.width - actionsWidth)
            let highlight = highlightMotion.progress(for: t.id, activeID: link.activeID)
            if highlight > 0 { list.commands.append(.rounded(r, 6, .raised.opacity(highlight))) }
            list.text(
                UITimelineSupport.time(t.at), r.x + 6, y + 9, min(66, max(0, contentWidth - 12)), size: 11, ink: .muted)
            UITimelineSupport.glyph(t, kinds: resolved, in: Rect(r.x + 70, y + 9, 18, 18), into: &list)
            list.text(
                t.label + (t.end.map { " · " + UITimelineSupport.duration($0 - t.at) } ?? ""), r.x + 94, y + 2,
                max(0, contentWidth - 100), size: 11)
            list.text(t.detail, r.x + 94, y + 18, max(0, contentWidth - 100), size: 10, ink: .muted)
            UITimelineSupport.hit(
                [t], id: id, in: Rect(r.x, r.y, contentWidth, r.height), clip: g.viewport, coarse: options.coarse,
                active: keep, into: &list)
            var index = 0
            for (enabled, prefix, icon) in [(options.edit, "edit.", "✎"), (options.delete, "delete.", "×")]
            where enabled {
                let box = Rect(r.x + contentWidth + Double(index) * buttonWidth, y, buttonWidth, row.height)
                let target = box.clipped(to: g.viewport)
                let value = id + "." + prefix + t.id
                list.commands.append(.centerText(box, icon, 15, prefix == "edit." ? .muted : .danger, false))
                if target.width > 0, target.height > 0 {
                    let hit = ControlRegion<L.Action>(
                        target, .choose, value,
                        accessibility: .init(
                            label: (prefix == "edit." ? "Edit " : "Delete ") + UITimelineSupport.describe([t]),
                            role: .button, hidden: t.id != keep), keyboardID: value)
                    list.hits.append(hit)
                }
                index += 1
            }
        }
        list.commands.append(.unclip)
    }
}
