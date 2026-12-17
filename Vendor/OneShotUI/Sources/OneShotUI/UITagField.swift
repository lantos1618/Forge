import CoreText
import Foundation

public struct UITagCollection: Sendable, Equatable {
    public enum Insertion: Sendable, Equatable { case added, empty, duplicate, tooLong, full }
    public private(set) var values: [String] = []
    public let maximumCount, maximumLength: Int
    public init(_ values: [String] = [], maximumCount: Int = 8, maximumLength: Int = 32) {
        self.maximumCount = max(1, maximumCount)
        self.maximumLength = max(1, maximumLength)
        for value in values { _ = insert(value) }
    }
    @discardableResult public mutating func insert(_ source: String) -> Insertion {
        let value = source.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
        guard !value.isEmpty else { return .empty }
        guard value.count <= maximumLength,
            !value.unicodeScalars.contains(where: {
                $0.value < 32 || (127...159).contains($0.value)
                    || CharacterSet.newlines.contains($0)
            })
        else { return .tooLong }
        guard !values.contains(where: { $0.lowercased() == value.lowercased() }) else {
            return .duplicate
        }
        guard values.count < maximumCount else { return .full }
        values.append(value)
        return .added
    }
    @discardableResult public mutating func remove(_ value: String) -> Bool {
        guard let index = values.firstIndex(of: value) else { return false }
        values.remove(at: index)
        return true
    }
    public mutating func removeLast() { if !values.isEmpty { values.removeLast() } }
}

/// Chips wrap by measured text width. The editor always receives its own
/// remaining line space; a caller uses height to size its containing surface.
public struct UITagFieldLayout: Sendable {
    public let field, editor: Rect
    public let chips: [Rect]
    public init(_ values: [String], in rect: Rect, editable: Bool = true, trailingWidth: Double = 0) {
        let left = rect.x + 8
        let right = rect.x + max(8, rect.width - 8 - trailingWidth)
        let available = max(1, right - left)
        var x = left
        var y = rect.y + 8
        var boxes: [Rect] = []
        for value in values {
            let line = CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun(value, .text)], size: 12))
            let width = min(
                120,
                min(available, max(48, ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 34)))
            if x > left, x + width > right {
                x = left
                y += 36
            }
            boxes.append(Rect(x, y, width, 32))
            x += width + 4
        }
        if editable, x > left, right - x < 80 {
            x = left
            y += 36
        }
        editor = editable ? Rect(x, y, max(1, right - x), 32) : Rect(left, y, 0, 0)
        chips = boxes
        field = Rect(rect.x, rect.y, rect.width, max(48, y - rect.y + 40))
    }
}

public enum UITagField {
    @discardableResult public static func draw<List: ControlDrawing>(
        _ tags: UITagCollection, draft: String = "", id: String, in rect: Rect,
        nativeEditor: Bool = false,
        focusedValue: String? = nil, reveals: [String: Double] = [:], editAction: List.Action,
        removeAction: List.Action, into list: inout List
    ) -> UITagFieldLayout {
        let layout = UITagFieldLayout(tags.values, in: rect)
        UIControls.field(
            in: layout.field, state: focusedValue == "taginput:" + id ? .focused : .normal,
            into: &list)
        var edit = ControlRegion<List.Action>(
            layout.editor, editAction, id,
            accessibility: .init(
                label: "Add tag",
                hidden: nativeEditor))
        edit.keyboardID = "taginput:" + id
        list.hits.append(edit)
        drawChips(
            tags.values, layout: layout, id: id, focusedValue: focusedValue, reveals: reveals,
            action: removeAction, into: &list)
        if !nativeEditor {
            list.text(
                draft.isEmpty ? "Add tag" : draft, layout.editor.x, layout.editor.y + 6,
                layout.editor.width, size: 13, ink: draft.isEmpty ? .muted : .text)
        }
        return layout
    }
    static func drawChips<List: ControlDrawing>(
        _ values: [String], ids: [String]? = nil, layout: UITagFieldLayout, id: String,
        focusedValue: String?, reveals: [String: Double] = [:], action: List.Action,
        into list: inout List
    ) {
        for (index, value) in values.enumerated() {
            let identity = ids?[index] ?? value
            let target = layout.chips[index]
            let progress = reveals[identity].flatMap { $0.isFinite ? $0 : nil } ?? 1
            let opacity = min(1, max(0, progress))
            let scale = 0.85 + 0.15 * min(1.1, max(0, progress))
            let box = Rect(
                target.x + target.width * (1 - scale) / 2,
                target.y + target.height * (1 - scale) / 2, target.width * scale,
                target.height * scale)
            list.commands.append(.rounded(box, 6, Ink.raised.opacity(opacity)))
            list.commands.append(
                .centerText(
                    Rect(box.x + 6 * scale, box.y, max(0, box.width - 32 * scale), box.height),
                    value, 12 * scale, .text.opacity(opacity), false))
            list.commands.append(
                .icon(
                    Rect(
                        box.x + box.width - 19 * scale, box.y + (box.height - 10 * scale) / 2,
                        10 * scale, 10 * scale), .close, .muted.opacity(opacity)))
            var remove = ControlRegion<List.Action>(
                Rect(target.x + target.width - 32, target.y, 32, 32), action, identity,
                accessibility: .init(label: "Remove " + value))
            remove.keyboardID = "chip:\(id):\(identity)"
            list.hits.append(remove)
            if focusedValue == remove.keyboardID {
                list.commands.append(.roundedStroke(target.inset(-2), 7, 2, .accent))
            }
        }
    }
}

public struct UIMultiSelectOption: Sendable, Equatable {
    public let id, title: String
    public let enabled: Bool
    public init(_ id: String, _ title: String, enabled: Bool = true) {
        self.id = id
        self.title = title
        self.enabled = enabled
    }
}
public struct UIMultiSelectState: Sendable, Equatable {
    public let options: [UIMultiSelectOption]
    public private(set) var selected: Set<String>
    public init(_ options: [UIMultiSelectOption], selected: Set<String> = []) {
        var seen = Set<String>()
        self.options = options.filter { seen.insert($0.id).inserted }
        self.selected = selected.intersection(self.options.filter(\.enabled).map(\.id))
    }
    @discardableResult public mutating func toggle(_ id: String) -> Bool {
        guard options.contains(where: { $0.id == id && $0.enabled }) else { return false }
        if !selected.insert(id).inserted { selected.remove(id) }
        return true
    }
    public var selectedOptions: [UIMultiSelectOption] {
        options.filter { selected.contains($0.id) }
    }
    public var choices: [UIChoice] {
        options.map {
            UIChoice(title: $0.title, selected: selected.contains($0.id), enabled: $0.enabled)
        }
    }
}
public enum UIMultiSelect {
    @discardableResult public static func draw<List: ControlDrawing>(
        _ state: UIMultiSelectState, id: String, in rect: Rect, focusedValue: String? = nil,
        reveals: [String: Double] = [:], removeAction: List.Action, into list: inout List
    ) -> UITagFieldLayout {
        let choices = state.selectedOptions
        let titles = choices.map(\.title)
        let layout = UITagFieldLayout(titles, in: rect, editable: false, trailingWidth: 28)
        UIControls.field(
            in: layout.field, state: focusedValue == id ? .focused : .normal, into: &list)
        list.commands.append(
            .icon(
                Rect(
                    layout.field.x + layout.field.width - 25,
                    layout.field.y + (layout.field.height - 12) / 2, 12, 12), .chevronDown, .muted))
        list.hits.append(
            ControlRegion<List.Action>(
                layout.field, .choose, id,
                accessibility: .init(
                    label: "Labels, "
                        + (titles.isEmpty ? "None selected" : titles.joined(separator: ", ")),
                    role: .popup)))
        if titles.isEmpty {
            list.text(
                "Choose labels…", rect.x + 12, rect.y + 12, rect.width - 44, size: 12, ink: .muted)
        }
        UITagField.drawChips(
            titles, ids: choices.map(\.id), layout: layout, id: id, focusedValue: focusedValue,
            reveals: reveals, action: removeAction, into: &list)
        return layout
    }
}
