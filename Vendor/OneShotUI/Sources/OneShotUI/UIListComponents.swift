import Foundation

/// Shared row geometry for virtual lists, tables and keyboard reveal.
public struct UIListLayout: Sendable {
    public let viewport: Rect
    public let rowHeight: Double
    public let count: Int
    public let scroll: Double
    public init(in viewport: Rect, count: Int, rowHeight: Double = 32, scroll: Double = 0) {
        self.viewport = viewport
        self.count = max(0, count)
        self.rowHeight = max(1, rowHeight)
        self.scroll = min(
            max(0, scroll.isFinite ? scroll : 0),
            max(0, Double(max(0, count)) * self.rowHeight - viewport.height))
    }
    public var visibleRange: Range<Int> {
        guard viewport.height > 0 else { return 0..<0 }
        let first = min(count, max(0, Int(scroll / rowHeight)))
        return first..<min(count, Int(ceil((scroll + viewport.height) / rowHeight)))
    }
    public func row(_ index: Int, position: Double? = nil) -> Rect {
        Rect(
            viewport.x, viewport.y + (position ?? Double(index) * rowHeight) - scroll,
            viewport.width, rowHeight)
    }
    public func revealing(_ index: Int) -> Double {
        let top = Double(min(max(0, index), max(0, count - 1))) * rowHeight
        return min(
            max(0, Double(count) * rowHeight - viewport.height),
            max(0, min(scroll, top), top + rowHeight - viewport.height))
    }
}

/// Only the caller's visible and moving IDs are retained. Scroll remains direct;
/// changes to the logical order spring from their currently displayed position.
public struct UIListMotion: Sendable {
    private var springs: [String: ControlSpring] = [:]
    public var trackedIDs: Set<String> { Set(springs.keys) }
    public var movingIDs: Set<String> { Set(springs.filter { $0.value.isAnimating }.keys) }
    public var isAnimating: Bool { springs.values.contains(where: \.isAnimating) }
    public init() {}
    public mutating func positions(
        for targets: [String: Double], at time: Double, reducedMotion: Bool = false,
        snap: Bool = false
    ) -> [String: Double] {
        var next: [String: ControlSpring] = [:]
        var positions: [String: Double] = [:]
        for (id, target) in targets where target.isFinite {
            var spring = springs[id] ?? ControlSpring(target, time: time, style: .gentle)
            spring.retarget(target, at: time, reducedMotion: reducedMotion || snap)
            next[id] = spring
            positions[id] = spring.value
        }
        springs = next
        return positions
    }
}

extension UIControls {
    public static func scrollIndicator<List: ControlDrawing>(
        in viewport: Rect, contentHeight: Double, scroll: Double, into list: inout List
    ) {
        guard viewport.width >= 4, viewport.height > 0, contentHeight.isFinite,
            contentHeight > viewport.height
        else { return }
        let height = min(
            viewport.height, max(18, viewport.height * viewport.height / contentHeight))
        let maximum = contentHeight - viewport.height
        let offset = min(maximum, max(0, scroll.isFinite ? scroll : 0))
        let y = viewport.y + (viewport.height - height) * offset / maximum
        list.commands.append(
            .rounded(Rect(viewport.x + viewport.width - 4, y, 2, height), 1, .muted.opacity(0.4)))
    }
    /// Background only: contents and hit targets keep the same row geometry.
    public static func listRow<List: ControlDrawing>(
        in rect: Rect, selected: Bool = false, hovered: Bool = false, focused: Bool = false,
        into list: inout List
    ) {
        list.drawRowHighlight(in: rect, selected: selected, hovered: hovered, focused: focused)
    }

    public static func emptyState<List: ControlDrawing>(
        _ title: String, detail: String, icon: IconName = .search, in rect: Rect,
        actionTitle: String? = nil, action: List.Action? = nil, value: String = "",
        focused: Bool = false, into list: inout List
    ) {
        UIContentState.draw(
            title, detail: detail, icon: icon, in: rect,
            action: actionTitle.flatMap { title in
                action.map { UIContentState.Action(title, $0, value: value) }
            }, focused: focused, into: &list)
    }
}

public struct UITableColumn: Sendable {
    public let id, title: String
    public let weight: Double
    public let trailing, monospaced, sortable: Bool
    public init(
        _ id: String, _ title: String, weight: Double = 1, trailing: Bool = false,
        monospaced: Bool = false, sortable: Bool = false
    ) {
        self.id = id
        self.title = title
        self.weight = max(0.01, weight)
        self.trailing = trailing
        self.monospaced = monospaced
        self.sortable = sortable
    }
}
public struct UITableRow: Sendable {
    public let id: String
    public let cells: [String]
    public init(_ id: String, _ cells: [String]) {
        self.id = id
        self.cells = cells
    }
}

/// Fixed header, quiet row dividers and one clipped target per logical row.
/// Sorting belongs to the data owner, so numbers never sort as formatted text.
public enum UITable {
    public static func draw<List: ControlDrawing>(
        columns: [UITableColumn], rows: [UITableRow], in rect: Rect, header: Bool = true,
        rowHeight: Double = 36, scroll: Double = 0, selectedID: String? = nil,
        hoveredID: String? = nil,
        focusedID: String? = nil, sortColumn: String? = nil, descending: Bool = false,
        positions: [String: Double] = [:], rowAction: List.Action? = nil,
        sortAction: List.Action = .choose,
        valuePrefix: String = "", into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0, !columns.isEmpty else { return }
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        let headerHeight = header ? min(32, rect.height) : 0
        let body = Rect(
            rect.x, rect.y + headerHeight, rect.width, max(0, rect.height - headerHeight))
        let layout = UIListLayout(in: body, count: rows.count, rowHeight: rowHeight, scroll: scroll)
        let weight = columns.reduce(0) { $0 + $1.weight }
        var cells: [Rect] = []
        var x = rect.x
        for column in columns {
            let width = rect.width * column.weight / weight
            cells.append(Rect(x, rect.y, width, headerHeight))
            x += width
        }
        if header {
            for (i, column) in columns.enumerated() {
                let cell = cells[i]
                let title =
                    column.title
                    + (sortColumn == column.id
                        ? (descending ? " ↓" : " ↑") : (column.sortable ? " ↕" : ""))
                let text = Rect(cell.x + 10, cell.y, max(0, cell.width - 20), cell.height)
                if column.trailing {
                    list.commands.append(
                        .rightText(
                            Rect(text.x, text.y + 8, text.width, 16), title, 10, .muted, false))
                } else {
                    list.commands.append(
                        .text(Rect(text.x, text.y + 8, text.width, 16), title, 10, .muted, false))
                }
                if column.sortable {
                    list.hits.append(
                        ControlRegion<List.Action>(
                            cell, sortAction, valuePrefix + column.id,
                            accessibility: .init(
                                label: "Sort by " + column.title
                                    + (sortColumn == column.id
                                        ? (descending ? ", descending" : ", ascending") : ""))))
                    if focusedID == valuePrefix + column.id {
                        UIControls.focus(cell.inset(4), state: .focused, into: &list)
                    }
                }
            }
            list.commands.append(.line(rect.x, body.y, rect.x + rect.width, body.y, 1, .line))
        }
        list.commands.append(.clip(body))
        let reordering =
            !positions.isEmpty
            && rows.enumerated().contains { index, row in
                positions[row.id].map { abs($0 - Double(index) * rowHeight) > 0.01 } ?? false
            }
        let indices = positions.isEmpty ? Array(layout.visibleRange) : Array(rows.indices)
        for i in indices {
            let row = rows[i]
            let frame = layout.row(i, position: positions[row.id])
            guard frame.y + frame.height > body.y, frame.y < body.y + body.height else { continue }
            if reordering { list.fill(frame, .opaquePanel) }
            UIControls.listRow(
                in: frame.inset(2), selected: row.id == selectedID, hovered: row.id == hoveredID,
                focused: focusedID == valuePrefix + row.id, into: &list)
            list.commands.append(
                .line(
                    frame.x + 10, frame.y + frame.height, frame.x + frame.width - 10,
                    frame.y + frame.height, 0.5, .line.opacity(0.65)))
            for (j, column) in columns.enumerated() where j < row.cells.count {
                let text = Rect(
                    cells[j].x + 10, frame.y + (rowHeight - 18) / 2, max(0, cells[j].width - 20), 18
                )
                if column.trailing {
                    list.commands.append(
                        .rightText(text, row.cells[j], 11, .text, column.monospaced))
                } else {
                    list.commands.append(
                        .text(
                            text, row.cells[j], 11, j == 0 && rowAction == nil ? .muted : .text,
                            column.monospaced))
                }
            }
            let label =
                zip(columns, row.cells).map { $0.title + ": " + $1 }.joined(separator: ", ")
                + (row.id == selectedID ? ", selected" : "")
            let hit = frame.clipped(to: body)
            if let rowAction {
                list.hits.append(
                    ControlRegion<List.Action>(
                        hit, rowAction, valuePrefix + row.id, accessibility: .init(label: label)))
            } else {
                list.hits.append(List.statusRegion(hit, label, accessibilityLabel: label))
            }
        }
        list.commands.append(.unclip)
    }
}
