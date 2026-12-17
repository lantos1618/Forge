import Foundation

/// Curated native emoji picker. Search strings belong to a genuine host editor;
/// this controller never creates a field, timer, window, clipboard or network task.
public struct UIEmojiPicker: Sendable {
    public enum Grid: String, Sendable, Equatable { case recent, main }
    public enum Focus: Sendable, Equatable {
        case category(Int)
        case search
        case cell(Grid, Int)
    }
    public enum Key: Sendable, Equatable { case left, right, up, down, home, end, enter, space, escape, tab }
    public enum Effect: Sendable, Equatable {
        case focus(Focus)
        case pick(String)
        case close
    }
    public struct Cell: Sendable { public let emoji, name: String, index: Int, rect: Rect }
    public struct Layout: Sendable {
        public let bounds, search, editor, recentLabel, recentGrid, status, mainGrid: Rect
        public let categories: [Rect], recent, main: [Cell], statusLines: [String]
        public let maximumScroll: Double
    }
    public private(set) var category = 0, query = "", recent: [String], results: [String]
    public private(set) var focused: Focus?, announcement = ""
    private(set) var mainScroll = 0.0, layoutRevision = 0, lastTime = 0.0
    private(set) var visible = false, reducedMotion = false
    public private(set) var isComposing = false
    private var recentStop = 0, mainStop = 0, revision = 0, preparedRevision = -1, preparedWidth = -1.0,
        preparedHeight = -1.0, coarse = false
    private var cached: Layout?, indicator = ControlSpring(0, style: .init(response: 0.4, damping: 0.8))
    public init(recent: [String] = []) {
        self.recent = recent
        results = UIEmojiCatalog.categories[0].emoji
    }
    public var term: String { UIEmojiCatalog.trimmed(query).lowercased() }
    public var showsRecent: Bool { !recent.isEmpty && term.isEmpty }
    public var status: String {
        term.isEmpty
            ? UIEmojiCatalog.categories[category].name
            : (results.isEmpty
                ? "No emoji found for “\(UIEmojiCatalog.trimmed(query))”"
                : "\(results.count) " + (results.count == 1 ? "result" : "results"))
    }
    public var focusOrder: [Focus] {
        var order: [Focus] = [.category(category), .search]
        if showsRecent { order.append(.cell(.recent, min(recentStop, recent.count - 1))) }
        if !results.isEmpty { order.append(.cell(.main, min(mainStop, results.count - 1))) }
        return order
    }
    public var isAnimating: Bool { visible && !reducedMotion && term.isEmpty && indicator.isAnimating }
    public var nextDeadline: Double? { nil }
    public var contentHeight: Double { cached?.bounds.height ?? 0 }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible || reducedMotion || !term.isEmpty {
            indicator.retarget(Double(category), at: now, reducedMotion: true)
        } else {
            indicator.advance(to: now)
        }
    }
    private mutating func refresh() {
        results =
            term.isEmpty
            ? UIEmojiCatalog.categories[category].emoji
            : UIEmojiCatalog.all.filter { UIEmojiCatalog.matches($0, term: term) }
        announcement = status
        revision += 1
    }
    /// Marked search text is retained exactly; results can follow the draft,
    /// while IME commands remain with the real field editor.
    public mutating func updateQuery(_ text: String, isComposing: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.isComposing = isComposing
        guard !query.utf16.elementsEqual(text.utf16) else { return }
        query = text
        refresh()
        if !term.isEmpty { indicator.retarget(Double(category), at: now, reducedMotion: true) }
    }
    public mutating func synchronize(recent: [String]) {
        guard self.recent != recent else { return }
        self.recent = recent
        revision += 1
    }
    @discardableResult public mutating func selectCategory(_ index: Int, at now: Double) -> Effect? {
        guard accepts(now), UIEmojiCatalog.categories.indices.contains(index), !isComposing else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        category = index
        query = ""
        refresh()
        indicator.retarget(Double(index), at: now, reducedMotion: !visible || reducedMotion)
        focused = .category(index)
        return .focus(.category(index))
    }
    public func emoji(at focus: Focus) -> String? {
        guard case .cell(let grid, let index) = focus else { return nil }
        let values = grid == .recent ? (showsRecent ? recent : []) : results
        return values.indices.contains(index) ? values[index] : nil
    }
    public mutating func blur() { focused = nil }
    public func focus(for value: String, id: String = "forms.emoji.picker") -> Focus? {
        if value == id + ".search" { return .search }
        if value == id + ".categories" { return .category(category) }
        if value == id + ".recent", showsRecent { return .cell(.recent, min(recentStop, recent.count - 1)) }
        if value == id + ".grid", !results.isEmpty { return .cell(.main, min(mainStop, results.count - 1)) }
        for (prefix, grid) in [(".recent.", Grid.recent), (".main.", Grid.main)] {
            if value.hasPrefix(id + prefix), let index = Int(value.dropFirst((id + prefix).count)) {
                let target = Focus.cell(grid, index)
                return emoji(at: target) == nil ? nil : target
            }
        }
        if value.hasPrefix(id + ".category."), let index = Int(value.dropFirst((id + ".category.").count)),
            UIEmojiCatalog.categories.indices.contains(index)
        {
            return .category(index)
        }
        return nil
    }
    public static func id(for focus: Focus, id: String = "forms.emoji.picker") -> String {
        switch focus {
        case .search: return id + ".search"
        case .category(let index): return id + ".category.\(index)"
        case .cell(let grid, let index): return id + "." + grid.rawValue + ".\(index)"
        }
    }
    @discardableResult public mutating func focus(_ target: Focus, at now: Double) -> Effect? {
        guard accepts(now) else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch target {
        case .category(let index): guard UIEmojiCatalog.categories.indices.contains(index) else { return nil }
        case .search: break
        case .cell(let grid, let index):
            guard emoji(at: target) != nil else { return nil }
            if grid == .recent {
                recentStop = index
            } else {
                mainStop = index
                revealMain(index)
            }
        }
        focused = target
        return .focus(target)
    }
    @discardableResult public mutating func activate(_ target: Focus, at now: Double) -> Effect? {
        guard accepts(now), !isComposing else { return nil }
        if case .category(let index) = target { return selectCategory(index, at: now) }
        guard let emoji = emoji(at: target) else { return nil }
        _ = focus(target, at: now)
        return .pick(emoji)
    }
    /// Row edges stop (no wrap). Recent's last row and main's first row are
    /// linked vertically in the same column, exactly as the source gridKeys.
    @discardableResult public mutating func key(
        _ key: Key, from target: Focus, at now: Double, isComposing: Bool = false
    ) -> Effect? {
        guard accepts(now), !isComposing, !self.isComposing else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if key == .escape { return .close }
        if key == .tab { return nil }
        switch target {
        case .search: return nil  // Search editing/arrows/Enter are native text commands.
        case .category(let index):
            if key == .enter || key == .space { return selectCategory(index, at: now) }
            let next: Int
            switch key {
            case .left: next = (category + UIEmojiCatalog.categories.count - 1) % UIEmojiCatalog.categories.count
            case .right: next = (category + 1) % UIEmojiCatalog.categories.count
            case .home: next = 0
            case .end: next = UIEmojiCatalog.categories.count - 1
            default: return nil
            }
            return selectCategory(next, at: now)
        case .cell(let grid, let index):
            guard emoji(at: target) != nil else { return nil }
            if key == .enter || key == .space { return activate(target, at: now) }
            let count = grid == .recent ? recent.count : results.count
            let column = index % 8
            let row = index - column
            let next: Int
            if grid == .recent, key == .down, index + 8 >= count, !results.isEmpty {
                return focus(.cell(.main, min(column, results.count - 1)), at: now)
            }
            if grid == .main, key == .up, index < 8, showsRecent {
                let last = recent.count - 1
                return focus(.cell(.recent, min(last - last % 8 + column, last)), at: now)
            }
            switch key {
            case .left: next = column == 0 ? index : index - 1
            case .right: next = column == 7 ? index : index + 1
            case .up: next = index - 8
            case .down: next = index + 8
            case .home: next = row
            case .end: next = min(count - 1, row + 7)
            default: return nil
            }
            return focus(.cell(grid, next >= 0 && next < count ? next : index), at: now)
        }
    }
    public mutating func prepare(width: Double, viewportHeight: Double = 800, coarse: Bool = false) {
        guard width.isFinite, width >= 0, viewportHeight.isFinite, viewportHeight >= 0 else { return }
        guard
            cached == nil || width != preparedWidth || viewportHeight != preparedHeight || coarse != self.coarse
                || revision != preparedRevision
        else { return }
        preparedWidth = width
        preparedHeight = viewportHeight
        preparedRevision = revision
        self.coarse = coarse
        let tabHeight = coarse ? 36.0 : 30
        let cellHeight = coarse ? 40.0 : 32
        let tabWidth = max(0, (width - 20) / 5)
        let cellWidth = max(0, (width - 30) / 8)
        let tabs = (0..<5).map { Rect(6 + Double($0) * (tabWidth + 2), 6, tabWidth, tabHeight) }
        let search = Rect(8, tabHeight + 21, max(0, width - 16), 30)
        var y = search.y + search.height
        var recentLabel = Rect(0, 0, 0, 0)
        var recentGrid = Rect(0, 0, 0, 0)
        var recentCells: [Cell] = []
        func cells(_ values: [String], y: Double) -> [Cell] {
            values.enumerated().map { index, emoji in
                Cell(
                    emoji: emoji, name: UIEmojiCatalog.name(emoji), index: index,
                    rect: Rect(
                        8 + Double(index % 8) * (cellWidth + 2), y + Double(index / 8) * (cellHeight + 2), cellWidth,
                        cellHeight))
            }
        }
        if showsRecent {
            recentLabel = Rect(10, y + 6, max(0, width - 20), 16)
            let top = recentLabel.y + 16 + 4
            let rows = ceil(Double(recent.count) / 8)
            recentGrid = Rect(8, top, max(0, width - 16), max(0, rows * cellHeight + max(0, rows - 1) * 2))
            recentCells = cells(recent, y: top)
            y = recentGrid.y + recentGrid.height
        }
        let lines = TextTypography.chunks(status, width: max(1, width - 20), size: 11, mono: false).map(\.text)
        let statusRect = Rect(10, y + 6, max(0, width - 20), Double(max(1, lines.count)) * 16)
        let rows = ceil(Double(results.count) / 8)
        let natural = 16 + rows * cellHeight + max(0, rows - 1) * 2
        let cap = coarse ? min(240, viewportHeight * 0.4) : 200
        let main = Rect(0, statusRect.y + statusRect.height, width, min(natural, max(16, cap)))
        cached = Layout(
            bounds: Rect(0, 0, width, main.y + main.height), search: search,
            editor: Rect(search.x + 12, search.y + 5, max(0, search.width - 24), 20), recentLabel: recentLabel,
            recentGrid: recentGrid, status: statusRect, mainGrid: main, categories: tabs, recent: recentCells,
            main: cells(results, y: main.y + 8), statusLines: lines, maximumScroll: max(0, natural - main.height))
        mainScroll = min(mainScroll, max(0, natural - main.height))
        layoutRevision += 1
        if case .cell(.main, let index)? = focused { revealMain(index) }
    }
    private mutating func revealMain(_ index: Int) {
        guard let g = cached, g.main.indices.contains(index) else { return }
        let r = g.main[index].rect
        if r.y < g.mainGrid.y + mainScroll { mainScroll = r.y - g.mainGrid.y }
        if r.y + r.height > g.mainGrid.y + g.mainGrid.height + mainScroll {
            mainScroll = r.y + r.height - g.mainGrid.y - g.mainGrid.height
        }
        mainScroll = min(g.maximumScroll, max(0, mainScroll))
    }
    /// Source main grid is overscroll-contain: when it overflows, the host
    /// consumes wheel events over it even at a clamped boundary.
    @discardableResult public mutating func scrollMain(by delta: Double) -> Bool {
        guard delta.isFinite, let g = cached, g.maximumScroll > 0 else { return false }
        mainScroll = min(g.maximumScroll, max(0, mainScroll + delta))
        return true
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let g = cached, bounds.width == preparedWidth else { return nil }
        func shift(_ r: Rect, scroll: Double = 0) -> Rect {
            Rect(bounds.x + r.x, bounds.y + r.y - scroll, r.width, r.height)
        }
        return Layout(
            bounds: shift(g.bounds), search: shift(g.search), editor: shift(g.editor),
            recentLabel: shift(g.recentLabel), recentGrid: shift(g.recentGrid), status: shift(g.status),
            mainGrid: shift(g.mainGrid), categories: g.categories.map { shift($0) },
            recent: g.recent.map { Cell(emoji: $0.emoji, name: $0.name, index: $0.index, rect: shift($0.rect)) },
            main: g.main.map {
                Cell(emoji: $0.emoji, name: $0.name, index: $0.index, rect: shift($0.rect, scroll: mainScroll))
            }, statusLines: g.statusLines, maximumScroll: g.maximumScroll)
    }
    public func navigationStops(id: String = "emoji.picker") -> [String: String] {
        var stops = [id + ".categories": id + ".category.\(category)"]
        if showsRecent { stops[id + ".recent"] = id + ".recent.\(min(recentStop,recent.count-1))" }
        if !results.isEmpty { stops[id + ".grid"] = id + ".main.\(min(mainStop,results.count-1))" }
        return stops
    }
    public func draw<L: ControlDrawing>(
        id: String = "emoji.picker", in bounds: Rect, nativeSearch: Bool = true, hovered: String? = nil,
        into list: inout L
    ) {
        guard let g = layout(in: bounds), g.bounds.width > 0 else { return }
        let first = list.hits.count
        list.commands.append(.backdrop(g.bounds, 8, 1))
        list.commands.append(.rounded(g.bounds, 8, .panel))
        list.commands.append(.roundedStroke(g.bounds.inset(0.5), 8, 1, .line))
        list.commands.append(.clip(g.bounds))
        func container(_ rect: Rect, _ value: String, _ label: String) {
            var hit = ControlRegion<L.Action>(
                rect, .choose, value, accessibility: .init(label: label, role: .group, only: true))
            if value != id { hit.accessibility.parentID = id }
            list.hits.append(hit)
        }
        container(g.bounds, id, "Emoji")
        container(
            Rect(g.bounds.x, g.bounds.y, g.bounds.width, g.search.y - g.bounds.y - 8), id + ".categories",
            "Emoji categories")
        if term.isEmpty {
            let index = min(4, max(0, indicator.value))
            let w = g.categories[0].width
            list.commands.append(
                .rounded(Rect(g.bounds.x + 6 + index * (w + 2), g.bounds.y + 6, w, g.categories[0].height), 6, .raised))
        }
        for (index, category) in UIEmojiCatalog.categories.enumerated() {
            let r = g.categories[index]
            let value = id + ".category.\(index)"
            let selected = index == self.category && term.isEmpty
            if hovered == value { list.commands.append(.rounded(r, 6, .raised.opacity(0.65))) }
            list.commands.append(.centerText(r, category.icon, 16, .text.opacity(selected ? 1 : 0.55), false))
            if focused == .category(index) { list.commands.append(.roundedStroke(r.inset(1), 6, 1.5, .accent)) }
            let hit = ControlRegion<L.Action>(
                r, .choose, value,
                accessibility: .init(label: category.name, parentID: id + ".categories", role: .tab, checked: selected),
                keyboardID: id + ".categories")
            list.hits.append(hit)
        }
        list.commands.append(.line(g.bounds.x, g.search.y - 8, g.bounds.x + g.bounds.width, g.search.y - 8, 1, .line))
        UIControls.field(in: g.search, state: focused == .search ? .focused : .normal, into: &list)
        if !nativeSearch {
            list.text(
                query.isEmpty ? "Search emoji" : query, g.editor.x, g.editor.y, g.editor.width, size: 13,
                ink: query.isEmpty ? .muted : .text)
        }
        let search = ControlRegion<L.Action>(
            g.search, .choose, id + ".search",
            accessibility: .init(label: "Search emoji", parentID: id, hidden: nativeSearch))
        list.hits.append(search)
        if showsRecent {
            list.text("Recent", g.recentLabel.x, g.recentLabel.y, g.recentLabel.width, size: 11, ink: .muted)
            container(g.recentGrid, id + ".recent", "Recent")
        }
        for (i, line) in g.statusLines.enumerated() {
            list.text(line, g.status.x, g.status.y + Double(i) * 16, g.status.width, size: 11, ink: .muted)
        }
        let status = ControlRegion<L.Action>(
            g.status, .choose, id + ".status",
            accessibility: .init(label: self.status, parentID: id, role: .staticText, only: true))
        list.hits.append(status)
        container(g.mainGrid, id + ".grid", term.isEmpty ? UIEmojiCatalog.categories[category].name : "Results")
        func cells(_ cells: [Cell], grid: Grid, clip: Rect) {
            list.commands.append(.clip(clip))
            for cell in cells {
                let value = id + "." + grid.rawValue + ".\(cell.index)"
                let r = cell.rect
                let shown = r.y + r.height > clip.y && r.y < clip.y + clip.height
                if shown {
                    if focused == .cell(grid, cell.index) || hovered == value {
                        list.commands.append(.rounded(r, 6, .raised))
                    }
                    list.commands.append(.centerText(r, cell.emoji, coarse ? 22 : 19, .text, false))
                }
                var target = r.clipped(to: clip)
                target.x = min(clip.x + clip.width, max(clip.x, target.x))
                target.y = min(clip.y + clip.height, max(clip.y, target.y))
                var hit = ControlRegion<L.Action>(
                    shown ? target : Rect(clip.x, clip.y, 0, 0), .choose, value,
                    accessibility: .init(label: cell.name, role: .button),
                    keyboardID: id + (grid == .recent ? ".recent" : ".grid"))
                hit.accessibility.parentID = hit.keyboardID
                if !shown { hit.accessibility.only = true }
                list.hits.append(hit)
            }
            list.commands.append(.unclip)
        }
        if showsRecent { cells(g.recent, grid: .recent, clip: g.recentGrid) }
        cells(g.main, grid: .main, clip: g.mainGrid)
        list.commands.append(.unclip)
        for i in first..<list.hits.count {
            if list.hits[i].rect.width > 0 { list.hits[i].rect = list.hits[i].rect.clipped(to: g.bounds) }
        }
    }
}
