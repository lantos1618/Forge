import Foundation

public struct UIMenuItem: Sendable {
    public enum Kind: Sendable {
        case action
        case checkbox(Bool)
        case radio(group: String, selected: Bool)
        case separator, label
    }
    public let id, title: String
    public var kind: Kind
    public var enabled: Bool
    public var danger: Bool
    public var shortcut: String?
    public var children: [UIMenuItem]
    public var closeOnSelect: Bool
    public init(
        _ id: String, _ title: String, kind: Kind = .action, enabled: Bool = true, danger: Bool = false,
        shortcut: String? = nil, children: [UIMenuItem] = [], closeOnSelect: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.enabled = enabled
        self.danger = danger
        self.shortcut = shortcut
        self.children = children
        switch kind {
        case .checkbox, .radio: self.closeOnSelect = closeOnSelect ?? false
        default: self.closeOnSelect = closeOnSelect ?? true
        }
    }
    public var navigable: Bool {
        if !enabled { return false }
        switch kind {
        case .separator, .label: return false
        default: return true
        }
    }
    public var checked: Bool? {
        switch kind {
        case .checkbox(let on): on
        case .radio(_, let on): on
        default: nil
        }
    }
    public var height: Double {
        switch kind {
        case .separator: 9
        case .label: 24
        default: 32
        }
    }
}
public struct UIMenuSelection: Sendable {
    public let id: String
    public let closesMenu: Bool
}

public struct UIMenuState: Sendable {
    public private(set) var items: [UIMenuItem]
    /// One highlighted index for each visible menu, starting with the root.
    public private(set) var selection: [Int]
    private var search = "", searchAt = 0.0
    public init(_ items: [UIMenuItem]) {
        self.items = items
        selection = [items.firstIndex(where: \.navigable) ?? -1]
    }
    public func items(at level: Int) -> [UIMenuItem] {
        var nodes = items
        for depth in 0..<max(0, level) {
            guard selection.indices.contains(depth), nodes.indices.contains(selection[depth]) else { return [] }
            nodes = nodes[selection[depth]].children
        }
        return nodes
    }
    public mutating func highlight(_ index: Int, level: Int) {
        let nodes = items(at: level)
        guard selection.indices.contains(level), nodes.indices.contains(index), nodes[index].navigable else { return }
        if selection[level] != index { selection = Array(selection.prefix(level)) + [index] }
    }
    public mutating func move(_ delta: Int, last: Bool? = nil) {
        let depth = selection.count - 1
        let nodes = items(at: depth)
        let allowed = nodes.indices.filter { nodes[$0].navigable }
        guard !allowed.isEmpty else { return }
        let current = allowed.firstIndex(of: selection[depth]) ?? 0
        selection[depth] =
            last.map { $0 ? allowed.last! : allowed[0] }
            ?? allowed[(current + delta % allowed.count + allowed.count) % allowed.count]
    }
    @discardableResult public mutating func openSubmenu() -> Bool {
        let nodes = items(at: selection.count - 1)
        guard let selected = selection.last, nodes.indices.contains(selected), nodes[selected].navigable,
            !nodes[selected].children.isEmpty
        else { return false }
        selection.append(nodes[selected].children.firstIndex(where: \.navigable) ?? -1)
        search = ""
        return true
    }
    @discardableResult public mutating func closeSubmenu() -> Bool {
        guard selection.count > 1 else { return false }
        selection.removeLast()
        search = ""
        return true
    }
    public mutating func type(_ text: String, at time: Double) {
        guard !text.isEmpty, time.isFinite else { return }
        let key = text.folding(
            options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        search = time - searchAt > 0.7 ? key : search + key
        searchAt = time
        let repeated = Set(search).count == 1
        let query = repeated ? String(search.prefix(1)) : search
        let nodes = items(at: selection.count - 1)
        let start = max(0, (selection.last ?? 0) + (repeated ? 1 : 0))
        for offset in nodes.indices {
            let index = (start + offset) % nodes.count
            if nodes[index].navigable,
                nodes[index].title.folding(
                    options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")
                ).hasPrefix(query)
            {
                selection[selection.count - 1] = index
                return
            }
        }
    }
    public mutating func activate() -> UIMenuSelection? {
        let depth = selection.count - 1
        let nodes = items(at: depth)
        guard let index = selection.last, nodes.indices.contains(index), nodes[index].navigable else { return nil }
        let item = nodes[index]
        if !item.children.isEmpty {
            _ = openSubmenu()
            return nil
        }
        let parents = Array(selection.dropLast())
        func edit(_ list: inout [UIMenuItem], _ path: ArraySlice<Int>) {
            if let first = path.first {
                edit(&list[first].children, path.dropFirst())
                return
            }
            switch list[index].kind {
            case .checkbox(let on): list[index].kind = .checkbox(!on)
            case .radio(let group, _):
                for i in list.indices {
                    if case .radio(let g, _) = list[i].kind, g == group {
                        list[i].kind = .radio(group: group, selected: i == index)
                    }
                }
            default: break
            }
        }
        edit(&items, parents[...])
        return UIMenuSelection(id: item.id, closesMenu: item.closeOnSelect)
    }
}

public struct UIMenuPanelLayout: Sendable {
    public let rect: Rect
    public let rows: [Rect]
    public let scrollOffset: Double
    public let maximumScrollOffset: Double
    public init(
        items: [UIMenuItem], selected: Int, at point: Rect, viewport: Rect, width: Double = 236, submenu: Bool = false,
        rightToLeft: Bool = false, minimumRowHeight: Double = 32, scrollOffset: Double? = nil,
        revealSelection: Bool = false
    ) {
        let rowHeight: (UIMenuItem) -> Double = { item in
            item.navigable ? max(item.height, minimumRowHeight) : item.height
        }
        let area = viewport.inset(8)
        let w = min(width, area.width)
        let total = items.reduce(8) { $0 + rowHeight($1) }
        let h = min(total, area.height)
        var x = point.x
        var y = point.y
        if submenu {
            let right = point.x + point.width + 4
            let left = point.x - w - 4
            if rightToLeft ? left >= area.x : right + w <= area.x + area.width {
                x = rightToLeft ? left : right
            } else if rightToLeft ? right + w <= area.x + area.width : left >= area.x {
                x = rightToLeft ? right : left
            } else {
                x = point.x + 24
                y = point.y + point.height
            }
        } else if rightToLeft || x + w > area.x + area.width {
            x -= w
        }
        x = min(max(area.x, x), area.x + area.width - w)
        y = min(max(area.y, y), area.y + area.height - h)
        rect = Rect(x, y, w, h)
        maximumScrollOffset = max(0, total - h)
        let requested = scrollOffset ?? 0
        var offset = min(maximumScrollOffset, max(0, requested.isFinite ? requested : 0))
        if scrollOffset == nil || revealSelection, items.indices.contains(selected) {
            let selectedTop = items.prefix(selected).reduce(4) { $0 + rowHeight($1) }
            let selectedBottom = selectedTop + rowHeight(items[selected])
            if selectedTop < offset + 4 {
                offset = selectedTop - 4
            } else if selectedBottom > offset + h - 4 {
                offset = selectedBottom + 4 - h
            }
        }
        self.scrollOffset = min(maximumScrollOffset, max(0, offset))
        var top = y + 4 - self.scrollOffset
        rows = items.map { item in
            defer { top += rowHeight(item) }
            return Rect(x + 4, top, w - 8, rowHeight(item))
        }
    }
}
public enum UIContextMenu {
    public static func draw<List: ControlDrawing>(
        _ items: [UIMenuItem], selected: Int, layout: UIMenuPanelLayout, id: String = "menu", expandedIndex: Int? = nil,
        into list: inout List
    ) {
        let r = layout.rect
        list.commands.append(.backdrop(r, 10, 1))
        list.commands.append(.rounded(r, 10, .panel))
        list.commands.append(.roundedStroke(r.inset(0.5), 10, 1, .line))
        list.commands.append(.clip(r.inset(3)))
        for (index, item) in items.enumerated() {
            let box = layout.rows[index]
            guard box.y + box.height > r.y, box.y < r.y + r.height else { continue }
            if case .separator = item.kind {
                list.commands.append(.line(box.x + 8, box.y + 4, box.x + box.width - 8, box.y + 4, 1, .line))
                continue
            }
            if case .label = item.kind {
                list.text(item.title, box.x + 8, box.y + 5, box.width - 16, size: 11, ink: .muted)
                continue
            }
            if index == selected { list.commands.append(.rounded(box.inset(1), 6, .selected)) }
            let centerOffset = (box.height - 32) / 2
            let ink: Ink = item.enabled ? (item.danger ? .danger : .text) : .muted.opacity(0.5)
            if item.checked == true {
                if case .radio = item.kind {
                    list.commands.append(.ellipse(Rect(box.x + 10, box.y + centerOffset + 13, 6, 6), ink))
                } else {
                    list.commands.append(.icon(Rect(box.x + 6, box.y + centerOffset + 9, 14, 14), .check, ink))
                }
            }
            let trailing = item.children.isEmpty ? (item.shortcut == nil ? 8 : 68) : 24
            list.text(
                item.title, box.x + 28, box.y + centerOffset + 7, max(0, box.width - 28 - Double(trailing)), size: 12,
                ink: ink)
            if let shortcut = item.shortcut {
                list.commands.append(
                    .rightText(
                        Rect(box.x + box.width - 64, box.y + centerOffset + 8, 56, 20), shortcut, 11, .muted, true))
            }
            if !item.children.isEmpty {
                list.commands.append(
                    .icon(Rect(box.x + box.width - 20, box.y + centerOffset + 10, 12, 12), .chevronRight, .muted))
            }
            if item.navigable, box.y >= r.y + 3, box.y + box.height <= r.y + r.height - 3 {
                let hit = ControlRegion<List.Action>(
                    box, .choose, id + ".\(index)",
                    accessibility: .init(
                        label: item.title, role: .menuItem, checked: item.checked,
                        expanded: item.children.isEmpty ? nil : index == expandedIndex))
                list.hits.append(hit)
            }
        }
        list.commands.append(.unclip)
    }
}
