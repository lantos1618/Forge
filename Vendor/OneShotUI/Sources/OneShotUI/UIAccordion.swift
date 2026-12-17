import Foundation

public struct UIAccordionItem: Sendable, Equatable {
    public let id, title, content: String
    public let enabled: Bool
    public init(_ id: String, _ title: String, _ content: String, enabled: Bool = true) {
        self.id = id
        self.title = title
        self.content = content
        self.enabled = enabled
    }
}

/// Semantic state is independent of animated height. Closing immediately removes
/// a panel from accessibility, even while its last visual frame is fading away.
public struct UIAccordionState: Sendable {
    public enum Mode: Sendable, Equatable {
        case single(collapsible: Bool)
        case multiple
    }
    public let items: [UIAccordionItem]
    public private(set) var mode: Mode
    public private(set) var open: Set<String> = []
    public var disabled = false
    public init(
        _ items: [UIAccordionItem], mode: Mode = .single(collapsible: true), open: Set<String> = [],
        disabled: Bool = false
    ) {
        var seen = Set<String>()
        self.items = items.filter { seen.insert($0.id).inserted }
        self.mode = mode
        self.disabled = disabled
        setOpen(open)
    }
    public mutating func setOpen(_ values: Set<String>) {
        let valid = items.filter { values.contains($0.id) }.map(\.id)
        open = Set(mode == .multiple ? valid : Array(valid.prefix(1)))
    }
    public mutating func setMode(_ mode: Mode) {
        self.mode = mode
        setOpen(open)
    }
    @discardableResult public mutating func toggle(_ id: String) -> Bool {
        guard !disabled, items.contains(where: { $0.id == id && $0.enabled }) else { return false }
        if open.contains(id) {
            guard mode != .single(collapsible: false) else { return false }
            open.remove(id)
            return true
        }
        if mode != .multiple { open.removeAll() }
        open.insert(id)
        return true
    }
    public enum Navigation: Sendable { case previous, next, first, last }
    public func focus(from id: String?, toward direction: Navigation) -> String? {
        let enabled = disabled ? [] : items.filter(\.enabled).map(\.id)
        guard !enabled.isEmpty else { return nil }
        if direction == .first { return enabled.first }
        if direction == .last { return enabled.last }
        guard let id, let current = enabled.firstIndex(of: id) else {
            return direction == .previous ? enabled.last : enabled.first
        }
        return enabled[(current + (direction == .previous ? enabled.count - 1 : 1)) % enabled.count]
    }
}

public struct UIAccordionLayout: Sendable {
    public struct Row: Sendable {
        public let item: UIAccordionItem
        public let header, panel: Rect
        public let lines: [String]
        public let progress: Double
    }
    public let rows: [Row]
    public let height: Double
    public init(_ state: UIAccordionState, in rect: Rect, positions: [String: Double] = [:]) {
        var rows: [Row] = []
        var y = rect.y
        for item in state.items {
            let target = state.open.contains(item.id) ? 1.0 : 0.0
            let sample = positions[item.id] ?? target
            let progress = min(1, max(0, sample.isFinite ? sample : target))
            let lines = TextTypography.wrap(
                item.content, width: max(1, rect.width - 20), size: 12)
            let header = Rect(rect.x, y, rect.width, 36)
            let panel = Rect(rect.x, y + 36, rect.width, (Double(lines.count) * 16 + 8) * progress)
            rows.append(
                Row(item: item, header: header, panel: panel, lines: lines, progress: progress))
            y = panel.y + panel.height
        }
        self.rows = rows
        height = y - rect.y
    }
}

public enum UIAccordion {
    public static let motionStyle = ControlSpring.Style(response: 0.32, damping: 0.9)
    public static func focusID(_ owner: String, _ item: String) -> String {
        "accordion:" + owner + ":" + item
    }
    public static func draw<List: ControlDrawing>(
        _ state: UIAccordionState, id: String, in rect: Rect, positions: [String: Double] = [:],
        focused: String? = nil, toggleAction: List.Action, into list: inout List
    ) {
        let layout = UIAccordionLayout(state, in: rect, positions: positions)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        for row in layout.rows {
            let enabled = !state.disabled && row.item.enabled
            let open = state.open.contains(row.item.id)
            let key = focusID(id, row.item.id)
            if focused == key {
                list.commands.append(.roundedStroke(row.header.inset(1), 5, 2, .accent))
            }
            list.text(
                row.item.title, row.header.x + 10, row.header.y + 9, max(0, row.header.width - 40),
                size: 12, ink: enabled ? .text : .muted)
            list.commands.append(
                .rotatedIcon(
                    Rect(row.header.x + row.header.width - 24, row.header.y + 11, 14, 14),
                    .chevronDown, .muted, row.progress * Double.pi))
            if enabled, rect.contains(row.header) {
                var hit = ControlRegion<List.Action>(
                    row.header, toggleAction, row.item.id, accessibility: .init(label: row.item.title))
                hit.keyboardID = key
                hit.accessibility.expanded = open
                list.hits.append(hit)
            } else if !enabled, rect.contains(row.header) {
                list.hits.append(
                    List.statusRegion(
                        row.header, "Unavailable",
                        accessibilityLabel: row.item.title))
            }
            if row.progress > 0 {
                list.commands.append(.clip(row.panel))
                for (index, line) in row.lines.enumerated() {
                    list.text(
                        line, row.panel.x + 10, row.panel.y + 4 + Double(index) * 16,
                        max(0, row.panel.width - 20), size: 12, ink: Ink.muted.opacity(row.progress)
                    )
                }
                list.commands.append(.unclip)
                if open, row.progress >= 0.999, rect.contains(row.panel) {
                    list.hits.append(
                        List.statusRegion(
                            row.panel, row.item.content,
                            accessibilityLabel: row.item.title))
                }
            }
            let bottom = row.panel.y + row.panel.height
            list.commands.append(.line(rect.x, bottom, rect.x + rect.width, bottom, 0.75, .line))
        }
    }
}
