import Foundation

public struct UIScrollNavigationItem: Sendable, Equatable {
    public let id: String
    public var label: String
    public var target: Int
    public init(_ id: String, _ label: String, target: Int) {
        self.id = id
        self.label = label
        self.target = target
    }
}

public struct UIScrollNavigationGroup: Sendable, Equatable {
    public let id: String
    public var label: String
    public var items: [UIScrollNavigationItem]
    public init(_ id: String, _ label: String, items: [UIScrollNavigationItem]) {
        self.id = id
        self.label = label
        self.items = items
    }
}

/// `top` uses the host's scrolling document coordinates.
public struct UIScrollNavigationAnchor: Sendable, Equatable {
    public var target: Int
    public var top: Double
    public init(target: Int, top: Double) {
        self.target = target
        self.top = top
    }
}

public struct UIScrollNavigationSelection: Sendable, Equatable {
    public let groupID, itemID: String
    public let target: Int
    public init(groupID: String, itemID: String, target: Int) {
        self.groupID = groupID
        self.itemID = itemID
        self.target = target
    }
}

/// Pure layout and drawing. The host supplies expansion progress and animates the
/// selection position, so reduced motion and the host's frame clock stay unified.
public enum UIScrollNavigation {
    public struct Row: Sendable, Equatable {
        public let groupID: String
        public let itemID: String?
        public let label: String
        public let target: Int?
        public let y, height, opacity: Double
        public var isGroup: Bool { itemID == nil }
    }

    public static func selection(for target: Int, in groups: [UIScrollNavigationGroup]) -> UIScrollNavigationSelection?
    {
        for group in groups {
            if let item = group.items.first(where: { $0.target == target }) {
                return .init(groupID: group.id, itemID: item.id, target: target)
            }
        }
        return nil
    }

    /// The first destination sharing a document row wins while scrolling. At the
    /// end, the final destination wins so the last item can always become active.
    public static func activeSelection(
        _ groups: [UIScrollNavigationGroup], anchors: [UIScrollNavigationAnchor], scroll: Double, topInset: Double = 0,
        atEnd: Bool = false
    ) -> UIScrollNavigationSelection? {
        let destinations = Dictionary(
            groups.flatMap { group in
                group.items.map {
                    ($0.target, UIScrollNavigationSelection(groupID: group.id, itemID: $0.id, target: $0.target))
                }
            }, uniquingKeysWith: { first, _ in first })
        let valid = anchors.filter { $0.top.isFinite && destinations[$0.target] != nil }
        guard let first = valid.min(by: { $0.top < $1.top }) else { return nil }
        if atEnd,
            let last = valid.enumerated().max(by: { a, b in
                a.element.top == b.element.top ? a.offset < b.offset : a.element.top < b.element.top
            })?.element
        {
            return destinations[last.target]
        }
        let position = (scroll.isFinite ? scroll : 0) + (topInset.isFinite ? topInset : 0)
        var active = first
        for anchor in valid where anchor.top <= position && (active.top > position || anchor.top > active.top) {
            active = anchor
        }
        return destinations[active.target]
    }

    public static func groupID(for selected: String?, in groups: [UIScrollNavigationGroup]) -> String? {
        guard let selected else { return nil }
        return groups.first(where: { $0.items.contains(where: { $0.id == selected }) })?.id
    }

    /// Group headers remain visible; child rows share the group's expansion.
    /// Progress defaults to one for the active group and zero for other groups.
    public static func rows(_ groups: [UIScrollNavigationGroup], selected: String?, progress: [String: Double] = [:])
        -> [Row]
    {
        let active = groupID(for: selected, in: groups)
        var result: [Row] = []
        var y = 0.0
        for (index, group) in groups.enumerated() {
            if index > 0 { y += 6 }
            result.append(
                Row(
                    groupID: group.id, itemID: nil, label: group.label, target: group.items.first?.target, y: y,
                    height: 34, opacity: 1))
            y += 34
            let supplied = progress[group.id] ?? (group.id == active ? 1 : 0)
            let p = supplied.isFinite ? min(1, max(0, supplied)) : 0
            guard p > 0 else { continue }
            for item in group.items {
                result.append(
                    Row(
                        groupID: group.id, itemID: item.id, label: item.label, target: item.target, y: y,
                        height: 30 * p, opacity: p))
                y += 30 * p
            }
        }
        return result
    }

    public static func height(_ groups: [UIScrollNavigationGroup], selected: String?, progress: [String: Double] = [:])
        -> Double
    {
        rows(groups, selected: selected, progress: progress).last.map { $0.y + $0.height } ?? 0
    }

    public static func selectionY(
        _ groups: [UIScrollNavigationGroup], selected: String?, progress: [String: Double] = [:]
    ) -> Double? {
        guard let selected else { return nil }
        return rows(groups, selected: selected, progress: progress).first(where: { $0.itemID == selected })?.y
    }

    /// Keeps the current offset when the selection is already visible. Pass the
    /// same progress as drawing to reveal correctly during an expansion.
    public static func reveal(
        _ selected: String?, in groups: [UIScrollNavigationGroup], height: Double, scroll: Double,
        progress: [String: Double] = [:], padding: Double = 8
    ) -> Double {
        let layout = rows(groups, selected: selected, progress: progress)
        let viewport = height.isFinite ? max(0, height) : 0
        let total = layout.last.map { $0.y + $0.height } ?? 0
        let maximum = max(0, total - viewport)
        let offset = scroll.isFinite ? min(maximum, max(0, scroll)) : 0
        guard let selected, let row = layout.first(where: { $0.itemID == selected }) else { return offset }
        let margin = padding.isFinite ? min(max(0, padding), max(0, (viewport - row.height) / 2)) : 0
        if row.y - margin < offset { return max(0, row.y - margin) }
        if row.y + row.height + margin > offset + viewport {
            return min(maximum, max(0, row.y + row.height + margin - viewport))
        }
        return offset
    }

    public static func target(for value: String, in groups: [UIScrollNavigationGroup], id: String) -> Int? {
        for group in groups {
            if value == id + ".group." + group.id { return group.items.first?.target }
            if let item = group.items.first(where: { value == id + ".item." + $0.id }) { return item.target }
        }
        return nil
    }

    /// `selectionY` is an optional animated Y in list content coordinates.
    public static func draw<List: ControlDrawing>(
        _ groups: [UIScrollNavigationGroup], id: String, in rect: Rect, selected: String?, scroll: Double = 0,
        progress: [String: Double] = [:], selectionY: Double? = nil, focused: String? = nil, into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let layout = rows(groups, selected: selected, progress: progress)
        let total = layout.last.map { $0.y + $0.height } ?? 0
        let offset = scroll.isFinite ? min(max(0, scroll), max(0, total - rect.height)) : 0
        let active = groupID(for: selected, in: groups)
        let tree = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: "Component navigation", help: "Choose a section or component to scroll to its example.",
                role: .tree))
        list.hits.append(tree)
        list.commands.append(.clip(rect))
        if let selected, let row = layout.first(where: { $0.itemID == selected }), row.opacity > 0 {
            let proposed = selectionY ?? row.y
            let y = proposed.isFinite ? proposed : row.y
            let highlight = Rect(rect.x + 24, rect.y + y - offset, max(0, rect.width - 28), 30)
            list.commands.append(.rounded(highlight, 6, .selected.opacity(row.opacity)))
            list.commands.append(.rounded(Rect(rect.x + 15, highlight.y + 8, 2, 14), 1, .accent.opacity(row.opacity)))
        }
        for row in layout where row.height > 0.01 && row.y + row.height > offset && row.y < offset + rect.height {
            let box = Rect(rect.x, rect.y + row.y - offset, rect.width, row.height)
            let clip = box.clipped(to: rect)
            let key = id + (row.isGroup ? ".group." + row.groupID : ".item." + (row.itemID ?? ""))
            let isSelected = row.itemID == selected && !row.isGroup
            list.commands.append(.clip(box))
            if row.isGroup {
                let supplied = progress[row.groupID] ?? (row.groupID == active ? 1 : 0)
                let p = supplied.isFinite ? min(1, max(0, supplied)) : 0
                if p > 0 { list.commands.append(.rounded(box.inset(1), 6, .raised.opacity(p))) }
                list.commands.append(
                    .rotatedIcon(Rect(box.x + 3, box.y + 12, 10, 10), .chevronRight, .muted, p * Double.pi / 2))
                list.text(
                    row.label, box.x + 22, box.y + 8, max(0, box.width - 48), size: 13,
                    ink: row.groupID == active ? .text : .muted)
                let count = groups.first(where: { $0.id == row.groupID })?.items.count ?? 0
                list.commands.append(
                    .rightText(Rect(box.x + box.width - 26, box.y + 9, 18, 18), String(count), 10, .muted, false))
            } else {
                list.commands.append(
                    .line(box.x + 16, box.y, box.x + 16, box.y + row.height, 1, .line.opacity(row.opacity)))
                list.text(
                    row.label, box.x + 34 + 5 * (1 - row.opacity), box.y + 7, max(0, box.width - 42), size: 12,
                    ink: (isSelected ? Ink.text : .muted).opacity(row.opacity))
            }
            if focused == key {
                list.commands.append(.roundedStroke(box.inset(1), 6, 1.5, .accent.opacity(row.opacity)))
            }
            list.commands.append(.unclip)
            guard row.opacity == 1, clip.width > 0, clip.height > 0, rect.contains(box), row.target != nil else {
                continue
            }
            var hit = ControlRegion<List.Action>(
                clip, .choose, key,
                accessibility: .init(
                    label: row.label, parentID: id, level: row.isGroup ? 0 : 1, role: .row,
                    checked: row.isGroup ? row.groupID == active : isSelected))
            if row.isGroup { hit.accessibility.expanded = row.groupID == active }
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
    }
}
