import Foundation

/// Single groups use radio selection; multiple groups expose independent pressed
/// buttons. Inside a toolbar arrows focus only, including in single groups.
public struct UIToggleGroup: Sendable {
    public enum Selection: Sendable {
        case single(deselectable: Bool = false)
        case multiple
    }
    public struct Item: Sendable {
        public var id: String, label: UIToolbarLabel, enabled: Bool
        public init(_ id: String, _ label: UIToolbarLabel, enabled: Bool = true) {
            self.id = id
            self.label = label
            self.enabled = enabled
        }
    }
    public struct Change: Sendable, Equatable { public let values: [String] }
    public let label: String, selection: Selection, orientation: UICompositeOrientation, loop: Bool, outline: Bool,
        iconSize: Bool
    public private(set) var items: [Item], values: [String], focused: String?, enabled: Bool
    private(set) var layoutRevision = 0
    private var preparedWidth = -1.0, preparedCoarse = false, frames: [Rect] = [], extent = Rect(0, 0, 0, 0),
        motion = UIToolbarCellMotion()
    public init(
        _ label: String, items: [Item], selection: Selection, values: [String] = [], enabled: Bool = true,
        orientation: UICompositeOrientation = .horizontal, loop: Bool = true, outline: Bool = false,
        iconSize: Bool = false
    ) {
        self.label = label
        self.items = items
        self.selection = selection
        self.values = values
        self.enabled = enabled
        self.orientation = orientation
        self.loop = loop
        self.outline = outline
        self.iconSize = iconSize
        if case .single = selection { self.values = Array(values.prefix(1)) }
        for item in items { motion.set(self.values.contains(item.id) ? 1 : 0, key: item.id, at: 0) }
    }
    public var single: Bool {
        if case .single = selection { return true }
        return false
    }
    public var tabStop: String? {
        let enabledItems = items.filter { enabled && $0.enabled }
        return enabledItems.first { $0.id == focused }?.id ?? values.first(where: { v in
            enabledItems.contains { $0.id == v }
        }) ?? enabledItems.first?.id
    }
    public var isAnimating: Bool { motion.isAnimating }
    public var nextDeadline: Double? { nil }
    public mutating func synchronize(values: [String], at now: Double) {
        guard now.isFinite, now >= motion.now else { return }
        self.values = single ? Array(values.prefix(1)) : values
        refreshMotion(at: now)
    }
    public mutating func configure(items: [Item], enabled: Bool) {
        self.items = items
        self.enabled = enabled
        preparedWidth = -1
    }
    public mutating func focus(_ id: String) {
        if enabled, items.contains(where: { $0.id == id && $0.enabled }) { focused = id }
    }
    @discardableResult public mutating func activate(_ id: String, at now: Double, childPreventedDefault: Bool = false)
        -> Change?
    {
        guard now.isFinite, now >= motion.now, !childPreventedDefault, enabled,
            items.contains(where: { $0.id == id && $0.enabled })
        else { return nil }
        focus(id)
        if case .single(let deselectable) = selection {
            if values.contains(id) {
                guard deselectable else { return nil }
                values = []
            } else {
                values = [id]
            }
        } else if values.contains(id) {
            values.removeAll { $0 == id }
        } else {
            values.append(id)
        }
        refreshMotion(at: now)
        return Change(values: values)
    }
    @discardableResult public mutating func key(
        _ key: UICompositeKey, at now: Double, inToolbar: Bool = false, modifiers: UICompositeModifiers = []
    ) -> Change? {
        guard now.isFinite, now >= motion.now else { return nil }
        motion.advance(at: now, visible: motion.visible, reduced: motion.reduced)
        if key == .enter || key == .space { return tabStop.flatMap { activate($0, at: now) } }
        guard !modifiers.reservesNavigation, !inToolbar,
            let destination = UIRovingToolbar.destination(
                key, items: items.map { .init($0.id, enabled: enabled && $0.enabled) }, focused: tabStop,
                orientation: orientation, loop: loop, modifiers: modifiers)
        else { return nil }
        focus(destination)
        if single {
            values = [destination]
            refreshMotion(at: now)
            return Change(values: values)
        }
        return nil
    }
    private mutating func refreshMotion(at now: Double) {
        for item in items {
            motion.set(
                values.contains(item.id) ? 1 : 0, key: item.id, at: now, initial: values.contains(item.id) ? 1 : 0)
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        motion.advance(at: now, visible: visible, reduced: reducedMotion)
    }
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        guard width != preparedWidth || coarse != preparedCoarse else { return }
        preparedWidth = width
        preparedCoarse = coarse
        let h = iconSize ? (coarse ? 32.0 : 28) : (coarse ? 32.0 : 30)
        var x = 0.0
        var y = 0.0
        frames = []
        for item in items {
            let w =
                iconSize ? h : max(h, UIToolbarDrawing.width(item.label.text) + 24 + (item.label.icon == nil ? 0 : 20))
            frames.append(Rect(x, y, w, h))
            if orientation == .horizontal { x += w + 4 } else { y += h + 4 }
        }
        extent = Rect(
            0, 0, orientation == .horizontal ? max(0, x - 4) : (frames.map(\.width).max() ?? 0),
            orientation == .horizontal ? h : max(0, y - 4))
        layoutRevision += 1
    }
    public var contentSize: Rect { extent }
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, inToolbar: Bool = false,
        into list: inout L
    ) {
        guard preparedWidth >= 0, frames.count == items.count else { return }
        list.commands.append(.clip(bounds))
        let first = list.hits.count
        let container = ControlRegion<L.Action>(
            bounds, .choose, id,
            accessibility: .init(label: label, role: single ? .radioGroup : .group, enabled: enabled, only: true))
        list.hits.append(container)
        for (index, item) in items.enumerated() {
            let r = Rect(
                bounds.x + frames[index].x, bounds.y + frames[index].y, frames[index].width, frames[index].height)
            let value = id + "." + item.id
            let begin = list.hits.count
            UIToolbarDrawing.cell(
                item.label, in: r, outline: outline,
                selected: motion.value(item.id, fallback: values.contains(item.id) ? 1 : 0),
                hover: hovered == value ? 1 : 0, focused: focused == value, enabled: enabled && item.enabled, id: value,
                into: &list)
            if list.hits.count == begin {
                let disabled = ControlRegion<L.Action>(
                    r, .choose, value,
                    accessibility: .init(label: item.label.accessibilityLabel, enabled: false, only: true))
                list.hits.append(disabled)
            }
            if list.hits.count > begin {
                list.hits[begin].accessibility.role = single ? .radio : .toggleButton
                if single {
                    list.hits[begin].accessibility.checked = values.contains(item.id)
                } else {
                    list.hits[begin].accessibility.pressed = values.contains(item.id)
                }
                list.hits[begin].accessibility.parentID = id
                list.hits[begin].accessibility.help = label + (single ? ", single choice" : ", toggle button")
                if !inToolbar { list.hits[begin].keyboardID = id }
            }
        }
        for index in first..<list.hits.count {
            list.hits[index].rect = UIToolbarDrawing.clipped(list.hits[index].rect, to: bounds)
            if list.hits[index].rect.width <= 0 || list.hits[index].rect.height <= 0 {
                list.hits[index].accessibility.hidden = true
            }
        }
        list.commands.append(.unclip)
    }
}
