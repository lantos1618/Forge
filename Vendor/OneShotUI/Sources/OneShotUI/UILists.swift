import Foundation

public struct UIListItem: Sendable, Equatable {
    public let id: String
    public var title: String
    public var done: Bool
    public var insertedAt: Double?
    public init(_ id: String, _ title: String, done: Bool = false, insertedAt: Double? = nil) {
        self.id = id
        self.title = title
        self.done = done
        self.insertedAt = insertedAt
    }
}
public struct UIListRemoval: Sendable {
    public let item: UIListItem
    public let index: Int
    public let began: Double
    public let position: Double
}
public struct UIListState: Sendable {
    public private(set) var items: [UIListItem]
    public private(set) var removals: [UIListRemoval] = []
    public init(_ items: [UIListItem]) {
        var ids = Set<String>()
        self.items = items.filter { ids.insert($0.id).inserted }
    }
    @discardableResult public mutating func add(_ title: String, id: String = UUID().uuidString, at time: Double? = nil)
        -> Bool
    {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !items.contains(where: { $0.id == id }) else { return false }
        items.append(UIListItem(id, text, insertedAt: time))
        return true
    }
    @discardableResult public mutating func toggle(_ id: String) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].done.toggle()
        return true
    }
    @discardableResult public mutating func remove(_ id: String, at time: Double, position: Double? = nil) -> Bool {
        guard time.isFinite, let index = items.firstIndex(where: { $0.id == id }) else { return false }
        advance(at: time)
        removals.append(
            UIListRemoval(
                item: items.remove(at: index), index: index, began: time, position: position ?? Double(index) * 38))
        return true
    }
    public mutating func advance(at time: Double) { removals.removeAll { time - $0.began >= 0.15 } }
    @discardableResult public mutating func move(_ id: String, to destination: Int) -> Bool {
        guard let old = items.firstIndex(where: { $0.id == id }) else { return false }
        let target = min(items.count - 1, max(0, destination))
        guard old != target else { return false }
        let item = items.remove(at: old)
        items.insert(item, at: target)
        return true
    }
    public var contentHeight: Double { max(0, Double(items.count) * 38 - 6) }
    public func scroll(_ value: Double, height: Double) -> Double { min(max(0, value), max(0, contentHeight - height)) }
}
public struct UITaskListLayout: Sendable {
    public let rows, field, editor, add: Rect
    public init(in rect: Rect) {
        rows = Rect(rect.x, rect.y, rect.width, max(0, rect.height - 44))
        field = Rect(rect.x, rect.y + rect.height - 32, max(0, rect.width - 74), 32)
        editor = Rect(field.x + 10, field.y + 7, max(0, field.width - 20), 18)
        add = Rect(rect.x + rect.width - 64, field.y, 64, 32)
    }
}
private enum ListDrawing {
    static func append<List: ControlDrawing>(
        _ row: DrawingList<List.Action>, opacity: Double, interactive: Bool, into list: inout List
    ) {
        list.commands += row.commands.map { $0.opacity(opacity) }
        if interactive { list.hits += row.hits }
    }
}
public enum UITaskList {
    public static func errorOffset(at time: Double, began: Double?, reduceMotion: Bool) -> Double {
        let elapsed = began.map { time - $0 } ?? 1
        return !reduceMotion && elapsed >= 0 && elapsed < 0.35
            ? 4 * sin(elapsed / 0.35 * 6 * Double.pi) * (1 - elapsed / 0.35) : 0
    }
    public static func draw<List: ControlDrawing>(
        _ state: UIListState, id: String, draft: String, in rect: Rect, scroll: Double = 0,
        positions: [String: Double] = [:], checks: [String: Double] = [:], focused: String? = nil,
        nativeEditor: Bool = false, at time: Double = 0, errorAt: Double? = nil, reduceMotion: Bool = false,
        into list: inout List
    ) {
        let layout = UITaskListLayout(in: rect)
        let offset = state.scroll(scroll, height: layout.rows.height)
        list.commands.append(.clip(layout.rows))
        func row(_ item: UIListItem, index: Int, removal: UIListRemoval? = nil) {
            let age = item.insertedAt.map { max(0, time - $0) } ?? 1
            var entry = ControlSpring(0, time: 0, style: .init(response: 0.4, damping: 0.75))
            entry.retarget(1, at: 0)
            entry.advance(to: age)
            let p = reduceMotion || item.insertedAt == nil ? 1 : min(1, max(0, entry.value))
            let exit = removal.map { reduceMotion ? 1 : min(1, max(0, (time - $0.began) / 0.15)) } ?? 0
            guard exit < 1 else { return }
            let y =
                layout.rows.y + (removal == nil ? positions[item.id] ?? Double(index) * 38 : removal!.position) - offset
                - 8 * (1 - p)
            let scale = 0.98 + 0.02 * p
            let box = Rect(
                layout.rows.x + 24 * exit + layout.rows.width * (1 - scale) / 2, y, layout.rows.width * scale, 32)
            guard box.y + box.height > layout.rows.y, box.y < layout.rows.y + layout.rows.height else { return }
            var buffer = DrawingList<List.Action>(width: rect.width, height: rect.height)
            buffer.commands.append(.rounded(box, 7, .panel))
            buffer.commands.append(.roundedStroke(box.inset(0.5), 7, 1, .line))
            UIControls.checkbox(
                item.title, checked: item.done, in: Rect(box.x + 8, box.y, box.width - 44, 32),
                state: focused == id + ".toggle." + item.id ? .focused : .normal, position: checks[item.id],
                value: id + ".toggle." + item.id, into: &buffer)
            if item.done {
                buffer.commands.append(
                    .line(
                        box.x + 36, box.y + 16, box.x + 36 + min(box.width - 80, Double(item.title.count) * 6.1),
                        box.y + 16, 1, .muted))
            }
            UIControls.button(
                "", in: Rect(box.x + box.width - 34, box.y, 32, 32), variant: .ghost,
                state: focused == id + ".remove." + item.id ? .focused : .normal, icon: .close, action: .choose,
                value: id + ".remove." + item.id, accessibilityLabel: UIStrings.Accessibility.remove(item.title),
                into: &buffer)
            buffer.hits = buffer.hits.filter { layout.rows.contains($0.rect) }
            ListDrawing.append(buffer, opacity: p * (1 - exit), interactive: removal == nil, into: &list)
        }
        for (index, item) in state.items.enumerated() { row(item, index: index) }
        for removal in state.removals { row(removal.item, index: removal.index, removal: removal) }
        list.commands.append(.unclip)
        let shake = errorOffset(at: time, began: errorAt, reduceMotion: reduceMotion)
        let field = Rect(layout.field.x + shake, layout.field.y, layout.field.width, layout.field.height)
        UIControls.field(
            in: field, state: focused == id + ".input" ? .focused : .normal,
            invalid: errorAt != nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, into: &list)
        if !nativeEditor {
            list.text(
                draft.isEmpty ? "New task…" : draft, layout.editor.x, layout.editor.y, layout.editor.width, size: 13,
                ink: draft.isEmpty ? .muted : .text)
        }
        list.hits.append(ControlRegion(layout.field, .choose, id + ".input", accessibility: .init(label: "New task")))
        UIControls.button(
            "Add", in: layout.add, variant: .primary, state: focused == id + ".add" ? .focused : .normal,
            action: .choose, value: id + ".add", into: &list)
    }
}
public enum UISortableList {
    public static func draw<List: ControlDrawing>(
        _ items: [UIListItem], id: String, in rect: Rect, positions: [String: Double] = [:], focused: String? = nil,
        dragging: String? = nil, dragY: Double? = nil, lifted: String? = nil, into list: inout List
    ) {
        list.commands.append(.clip(rect))
        func row(_ item: UIListItem, index: Int, overlay: Bool = false) {
            let y =
                rect.y
                + (overlay
                    ? dragY ?? Double(index) * 38
                    : (dragging == item.id ? Double(index) * 38 : positions[item.id] ?? Double(index) * 38))
            let box = Rect(rect.x, y, rect.width, 32)
            guard box.y + 32 > rect.y, box.y < rect.y + rect.height else { return }
            list.commands.append(.rounded(box, 7, overlay ? .raised : .panel))
            list.commands.append(
                .roundedStroke(
                    box.inset(0.5), 7, overlay || lifted == item.id || focused == id + "." + item.id ? 2 : 1,
                    overlay || lifted == item.id || focused == id + "." + item.id ? .accent : .line))
            if dragging == item.id, !overlay { return }
            list.commands.append(.centerText(Rect(box.x + 6, box.y + 3, 20, 26), "⠿", 18, .muted, false))
            list.text(item.title, box.x + 34, box.y + 7, max(0, box.width - 76), size: 13)
            list.commands.append(
                .rightText(Rect(box.x + box.width - 38, box.y + 8, 30, 20), "#\(index+1)", 11, .muted, true))
            if !overlay, rect.contains(box) {
                let hit = ControlRegion<List.Action>(
                    box, .choose, id + "." + item.id,
                    accessibility: .init(
                        label: item.title + ", position \(index+1) of \(items.count)",
                        help: "Option-Up or Option-Down moves this item. Drag its handle to reorder."))
                list.hits.append(hit)
            }
        }
        for (index, item) in items.enumerated() { row(item, index: index) }
        if let dragging, let index = items.firstIndex(where: { $0.id == dragging }) {
            row(items[index], index: index, overlay: true)
        }
        list.commands.append(.unclip)
    }
}
