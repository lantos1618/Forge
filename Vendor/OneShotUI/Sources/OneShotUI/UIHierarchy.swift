import CoreText
import Foundation

public struct UIHierarchyNode: Sendable {
    public let id: String
    public var label, detail: String
    public var children: [UIHierarchyNode]?
    public var value: String?
    public var valueInk: Ink
    public var closing: String?
    public var path: String?
    public init(
        _ id: String, _ label: String, detail: String = "", children: [UIHierarchyNode]? = nil, value: String? = nil,
        valueInk: Ink = .muted, closing: String? = nil, path: String? = nil
    ) {
        self.id = id
        self.label = label
        self.detail = detail
        self.children = children
        self.value = value
        self.valueInk = valueInk
        self.closing = closing
        self.path = path
    }
}
public struct UIHierarchyDocument: Sendable {
    public struct Entry: Sendable {
        public let id, label, detail: String
        public let parent: Int?, depth, position, siblings: Int
        public let folder: Bool
        public let value: String?, closing: String?, path: String?
        public let ink: Ink
        public fileprivate(set) var end: Int
    }
    public let entries: [Entry]
    public let indices: [String: Int]
    public init(_ roots: [UIHierarchyNode]) {
        enum Work {
            case node(UIHierarchyNode, Int?, Int, Int, Int)
            case end(Int)
        }
        var stack = roots.enumerated().reversed().map { Work.node($0.element, nil, 0, $0.offset + 1, roots.count) }
        var result: [Entry] = []
        var lookup: [String: Int] = [:]
        while let next = stack.popLast() {
            switch next {
            case .end(let index): result[index].end = result.count
            case .node(let node, let parent, let depth, let position, let siblings):
                guard lookup[node.id] == nil, result.count < 50_000, depth < 128 else { continue }
                let index = result.count
                lookup[node.id] = index
                result.append(
                    Entry(
                        id: node.id, label: node.label,
                        detail: node.detail.isEmpty
                            ? node.children.map { "\($0.count) \($0.count==1 ? "item":"items")" } ?? "" : node.detail,
                        parent: parent, depth: depth, position: position, siblings: siblings,
                        folder: node.children != nil, value: node.value, closing: node.closing, path: node.path,
                        ink: node.valueInk, end: index + 1))
                stack.append(.end(index))
                if let children = node.children {
                    for (i, child) in children.enumerated().reversed() {
                        stack.append(.node(child, index, depth + 1, i + 1, children.count))
                    }
                }
            }
        }
        entries = result
        indices = lookup
    }
    public func ancestors(_ index: Int) -> [Int] {
        var result: [Int] = []
        var parent = entries[index].parent
        while let p = parent {
            result.append(p)
            parent = entries[p].parent
        }
        return result
    }
}
public enum UIHierarchyKey: Sendable, Equatable { case up, down, left, right, home, end, pageUp, pageDown, activate }
public enum UIHierarchyAction: Sendable, Equatable {
    case none
    case open(String)
}
public struct UIHierarchyState: Sendable {
    public let document: UIHierarchyDocument
    public private(set) var expanded: Set<String>
    public private(set) var selected: String?
    public private(set) var names: [String: String] = [:]
    public private(set) var query = ""
    public private(set) var matches: Set<String> = []
    private var included: Set<String>?
    public init(_ document: UIHierarchyDocument, expanded: Set<String> = []) {
        self.document = document
        self.expanded = expanded
        selected = document.entries.first?.id
    }
    public func label(_ entry: UIHierarchyDocument.Entry) -> String { names[entry.id] ?? entry.label }
    public var visible: [Int] {
        var result: [Int] = []
        var i = 0
        while i < document.entries.count {
            let entry = document.entries[i]
            if included == nil || included!.contains(entry.id) { result.append(i) }
            if entry.folder, !expanded.contains(entry.id) { i = entry.end } else { i += 1 }
        }
        return result
    }
    public mutating func select(_ id: String) { if document.indices[id] != nil { selected = id } }
    public mutating func toggle(_ id: String) {
        guard let i = document.indices[id], document.entries[i].folder else { return }
        if expanded.remove(id) == nil {
            expanded.insert(id)
        } else if let selected, let s = document.indices[selected], s > i, s < document.entries[i].end {
            self.selected = id
        }
    }
    public mutating func expandAll(_ expand: Bool) {
        expanded = expand ? Set(document.entries.filter(\.folder).map(\.id)) : []
        if !expand { selected = document.entries.first?.id }
    }
    @discardableResult public mutating func rename(_ id: String, to name: String) -> Bool {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let index = document.indices[id], text != label(document.entries[index]) else {
            return false
        }
        names[id] = text
        let filter = included != nil
        if !query.isEmpty { search(query, filter: filter) }
        return true
    }

    public mutating func search(_ text: String, filter: Bool) {
        query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        matches = []
        included = nil
        guard !query.isEmpty else { return }
        for entry in document.entries where label(entry).lowercased().contains(query) { matches.insert(entry.id) }
        if filter {
            var visible = matches
            for id in matches {
                if let i = document.indices[id] {
                    for ancestor in document.ancestors(i) { visible.insert(document.entries[ancestor].id) }
                }
            }
            included = visible
            for id in matches {
                if let i = document.indices[id] {
                    for a in document.ancestors(i) { expanded.insert(document.entries[a].id) }
                }
            }
        } else if let first = document.entries.firstIndex(where: { matches.contains($0.id) }) {
            for ancestor in document.ancestors(first) { expanded.insert(document.entries[ancestor].id) }
        }
        if let first = document.entries.first(where: { matches.contains($0.id) }) { selected = first.id }
    }
    @discardableResult public mutating func move(_ key: UIHierarchyKey, page: Int = 5) -> UIHierarchyAction {
        let rows = visible
        guard !rows.isEmpty else { return .none }
        let current = selected.flatMap { document.indices[$0] }
        let position = current.flatMap { rows.firstIndex(of: $0) } ?? 0
        let index = rows[position]
        let entry = document.entries[index]
        switch key {
        case .up: selected = document.entries[rows[max(0, position - 1)]].id
        case .down: selected = document.entries[rows[min(rows.count - 1, position + 1)]].id
        case .home: selected = document.entries[rows[0]].id
        case .end: selected = document.entries[rows[rows.count - 1]].id
        case .pageUp: selected = document.entries[rows[max(0, position - max(1, page))]].id
        case .pageDown: selected = document.entries[rows[min(rows.count - 1, position + max(1, page))]].id
        case .right:
            if entry.folder {
                if !expanded.contains(entry.id) {
                    expanded.insert(entry.id)
                } else if position + 1 < rows.count, document.entries[rows[position + 1]].depth > entry.depth {
                    selected = document.entries[rows[position + 1]].id
                }
            }
        case .left:
            if entry.folder, expanded.contains(entry.id) {
                toggle(entry.id)
            } else if let parent = entry.parent {
                selected = document.entries[parent].id
            }
        case .activate: if entry.folder { toggle(entry.id) } else { return .open(entry.id) }
        }
        return .none
    }
}
public enum UIHierarchyView {
    public struct Row: Sendable {
        public let index: Int, y, height, opacity: Double
        public let closing: Bool
    }
    public static func rows(_ state: UIHierarchyState, progress: [String: Double] = [:], json: Bool = false) -> [Row] {
        let doc = state.document
        let filtered = state.visible
        let allowed = Set(filtered)
        let height = 32.0
        var result: [Row] = []
        var stack: [(index: Int, weight: Double, open: Double)] = []
        var y = 0.0
        var i = 0
        func close() {
            let owner = stack.removeLast()
            if json, doc.entries[owner.index].closing != nil, owner.open > 0 {
                let weight = owner.weight * owner.open
                result.append(Row(index: owner.index, y: y, height: height * weight, opacity: weight, closing: true))
                y += height * weight
            }
        }
        while i < doc.entries.count {
            let entry = doc.entries[i]
            while let last = stack.last, doc.entries[last.index].depth >= entry.depth { close() }
            if !state.query.isEmpty, !json, !allowed.contains(i) {
                i += 1
                continue
            }
            let weight = stack.last.map { $0.weight * $0.open } ?? 1
            let open = min(1, max(0, progress[entry.id] ?? (state.expanded.contains(entry.id) ? 1 : 0)))
            result.append(Row(index: i, y: y, height: height * weight, opacity: weight, closing: false))
            y += height * weight
            if entry.folder {
                stack.append((i, weight, open))
                if open <= 0 && (state.query.isEmpty || json) {
                    i = entry.end
                    continue
                }
            }
            i += 1
        }
        while !stack.isEmpty { close() }
        return result
    }
    public static func height(_ state: UIHierarchyState, progress: [String: Double] = [:], json: Bool = false) -> Double
    { rows(state, progress: progress, json: json).last.map { $0.y + $0.height } ?? 0 }
    public static func reveal(
        _ id: String?, state: UIHierarchyState, height: Double, scroll: Double, json: Bool = false
    ) -> Double {
        let rows = rows(state, json: json)
        let total = rows.last.map { $0.y + $0.height } ?? 0
        guard let id, let row = rows.first(where: { !$0.closing && state.document.entries[$0.index].id == id }) else {
            return min(max(0, scroll), max(0, total - height))
        }
        return min(max(0, total - height), max(0, min(scroll, row.y), row.y + row.height - height))
    }
    public static func contentWidth(_ state: UIHierarchyState, json: Bool = false) -> Double {
        state.visible.map { index in
            let entry = state.document.entries[index]
            let text = state.label(entry) + ": " + (entry.value ?? "") + (entry.closing ?? "")
            return Double(entry.depth) * 16 + 50
                + ceil(
                    CTLineGetTypographicBounds(
                        CTLineCreateWithAttributedString(
                            TextTypography.attributed([StyledTextRun(text, .text)], size: 12, mono: json)), nil, nil,
                        nil))
        }.max() ?? 0
    }
    public static func draw<List: ControlDrawing>(
        _ state: UIHierarchyState, id: String, in rect: Rect, scroll: Double = 0, progress: [String: Double] = [:],
        json: Bool = false, horizontal: Double = 0, focused: Bool = false, guides: Bool = true, editing: String? = nil,
        into list: inout List
    ) {
        let rows = rows(state, progress: progress, json: json)
        let total = rows.last.map { $0.y + $0.height } ?? 0
        let offset = min(max(0, scroll), max(0, total - rect.height))
        let first = list.hits.count
        let tree = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: json ? "JSON tree" : "Files",
                help:
                    "Arrow keys navigate; Right opens, Left closes, Home and End jump. Enter opens a file or copies a JSON path. F2 renames a file.",
                role: .tree))
        list.hits.append(tree)
        list.commands.append(.clip(rect))
        for row in rows where row.height > 0.01 && row.y + row.height > offset && row.y < offset + rect.height {
            let entry = state.document.entries[row.index]
            let box = Rect(rect.x, rect.y + row.y - offset, rect.width, row.height)
            let indent = min(Double(entry.depth) * 16, max(0, rect.width - 136))
            let x = rect.x + 8 + indent - (json ? max(0, horizontal) : 0)
            let y = box.y
            let p = row.opacity
            list.commands.append(.clip(box))
            if row.closing {
                list.text(
                    entry.closing ?? "", x + 18, y + 8,
                    max(0, rect.width - indent - 30 + (json ? max(0, horizontal) : 0)), size: 12,
                    ink: .muted.opacity(p), mono: true)
                list.commands.append(.unclip)
                continue
            }
            let selected = state.selected == entry.id
            if selected {
                list.commands.append(.rounded(box.inset(1), 5, .selected.opacity(p)))
                if focused { list.commands.append(.roundedStroke(box.inset(1), 5, 1.5, .accent.opacity(p))) }
            }
            if guides, entry.depth > 0 {
                for level in 0..<min(entry.depth, Int(max(0, rect.width - 136) / 16)) {
                    let gx = rect.x + 15 + Double(level) * 16
                    list.commands.append(.line(gx, y, gx, y + row.height, 1, .line.opacity(p)))
                }
                list.commands.append(.line(x - 9, y + 16, x + 2, y + 16, 1, .line.opacity(p)))
            }
            if entry.folder {
                let open = progress[entry.id] ?? (state.expanded.contains(entry.id) ? 1 : 0)
                list.commands.append(
                    .rotatedIcon(
                        Rect(x, y + 10, 12, 12), .chevronRight, .muted.opacity(p), min(1, max(0, open)) * Double.pi / 2)
                )
            }
            if json {
                let label = state.label(entry)
                let quoted = label.isEmpty ? "" : label + ": "
                let labelWidth =
                    label.isEmpty
                    ? 0
                    : ceil(
                        CTLineGetTypographicBounds(
                            CTLineCreateWithAttributedString(
                                TextTypography.attributed([StyledTextRun(quoted, .text)], size: 12, mono: true)), nil,
                            nil, nil))
                if state.matches.contains(entry.id) {
                    list.commands.append(
                        .rounded(
                            Rect(
                                x + 18, y + 5,
                                min(labelWidth, max(0, rect.width - indent - 30 + (json ? max(0, horizontal) : 0))), 22),
                            3, .accent.opacity(0.15 * p)))
                }
                list.text(
                    quoted, x + 18, y + 8,
                    min(labelWidth, max(0, rect.width - indent - 30 + (json ? max(0, horizontal) : 0))), size: 12,
                    ink: .text.opacity(p), mono: true)
                let closed = entry.folder && !state.expanded.contains(entry.id)
                let value = (entry.value ?? "") + (closed ? "…" + (entry.closing ?? "") + " · " + entry.detail : "")
                list.text(
                    value, x + 18 + labelWidth, y + 8,
                    max(0, rect.width - indent - labelWidth - 32 + max(0, horizontal)), size: 12,
                    ink: entry.ink.opacity(p), mono: true)
            } else {
                let icon: IconName = entry.folder ? .folder : (state.label(entry).hasSuffix(".swift") ? .code : .note)
                list.commands.append(
                    .icon(Rect(x + 18, y + 8, 16, 16), icon, (entry.folder ? Ink.accent : .muted).opacity(p)))
                if editing != entry.id {
                    list.text(
                        state.label(entry), x + 40, y + 7, max(0, rect.width - indent - 116), size: 13,
                        ink: .text.opacity(p))
                }
                list.commands.append(
                    .rightText(
                        Rect(rect.x + rect.width - 64, y + 9, 54, 18), entry.detail, 10, .muted.opacity(p), false))
            }
            list.commands.append(.unclip)
            if rect.contains(box), row.opacity >= 0.999 {
                var hit = ControlRegion<List.Action>(
                    box, .choose, id + ".row." + entry.id,
                    accessibility: .init(
                        label: (state.label(entry).isEmpty ? "Root" : state.label(entry))
                            + (entry.value.map { ", " + $0 } ?? "") + ", " + entry.detail
                            + ", level \(entry.depth+1), item \(entry.position) of \(entry.siblings)", parentID: id,
                        level: entry.depth, role: .row, checked: selected))
                if entry.folder { hit.accessibility.expanded = state.expanded.contains(entry.id) }
                list.hits.append(hit)
                if json, entry.folder {
                    let toggle = Rect(x, box.y, 18, 32).clipped(to: rect)
                    if toggle.width > 0 {
                        list.hits.append(
                            ControlRegion(
                                toggle, .choose, id + ".toggle." + entry.id, accessibility: .init(hidden: true)))
                    }
                }
            }
        }
        list.commands.append(.unclip)
        // Parent goes before rows so pointer rows keep dispatch precedence.
        if list.hits.count == first + 1 && state.document.entries.isEmpty {
            list.text("No items", rect.x + 12, rect.y + 12, rect.width - 24, ink: .muted)
        }
    }
}
