import Foundation

/// One roving Tab stop spans buttons, toggles, all nested group items and links.
/// Arrow navigation never changes selection inside a toolbar.
public struct UIToolbar: Sendable {
    public struct Item: Sendable {
        public enum Kind: Sendable {
            case button, toggle
            case toggleItem(group: String, value: String)
            case link(UILinkButton)
            case separator
        }
        public var id: String, label: UIToolbarLabel, kind: Kind, enabled: Bool
        public init(_ id: String, _ label: UIToolbarLabel, kind: Kind = .button, enabled: Bool = true) {
            self.id = id
            self.label = label
            self.kind = kind
            self.enabled = enabled
        }
    }
    public enum Effect: Sendable, Equatable {
        case action(String)
        case toggle(String, Bool)
        case group(String, [String])
        case link(UILinkEffect)
    }
    public struct Cell: Sendable { public let id: String, rect: Rect }
    public let label: String, orientation: UICompositeOrientation, loop: Bool
    public private(set) var items: [Item], groups: [String: UIToggleGroup]
    private(set) var pressed: Set<String>
    public private(set) var focused: String?
    private(set) var layoutRevision = 0
    private var activeIndex = 0, hovered: String?, pressing: String?, motion = UIToolbarCellMotion()
    private var preparedWidth = -1.0, preparedCoarse = false, frames: [Rect] = [], height = 0.0
    public init(
        _ label: String, items: [Item], groups: [String: UIToggleGroup] = [:], pressed: Set<String> = [],
        orientation: UICompositeOrientation = .horizontal, loop: Bool = true
    ) {
        self.label = label
        self.items = items
        self.groups = groups
        self.pressed = pressed
        self.orientation = orientation
        self.loop = loop
        for item in items { motion.set(isSelected(item) ? 1 : 0, key: item.id + ".selected", at: 0) }
    }
    private func isEnabled(_ item: Item) -> Bool {
        guard item.enabled else { return false }
        switch item.kind {
        case .separator: return false
        case .toggleItem(let group, let value):
            return groups[group].map { $0.enabled && $0.items.contains { $0.id == value && $0.enabled } } ?? false
        case .link(let link): return link.enabled && !link.loading && link.destination != nil
        default: return true
        }
    }
    private func isSelected(_ item: Item) -> Bool {
        switch item.kind {
        case .toggle: return pressed.contains(item.id)
        case .toggleItem(let g, let v): return groups[g]?.values.contains(v) ?? false
        default: return false
        }
    }
    private var enabledItems: [Item] { items.filter(isEnabled) }
    public var tabStop: String? {
        let enabled = enabledItems
        return enabled.isEmpty ? nil : enabled[min(activeIndex, enabled.count - 1)].id
    }
    public var isAnimating: Bool { motion.isAnimating }
    public var nextDeadline: Double? { nil }
    public var contentHeight: Double { height }
    public func cells(in rect: Rect) -> [Cell] {
        guard rect.width == preparedWidth, frames.count == items.count else { return [] }
        return zip(items, frames).map {
            Cell(id: $0.0.id, rect: Rect(rect.x + $0.1.x, rect.y + $0.1.y, $0.1.width, $0.1.height))
        }
    }
    public mutating func focus(_ id: String) {
        guard let index = enabledItems.firstIndex(where: { $0.id == id }) else { return }
        focused = id
        activeIndex = index
    }
    public mutating func configure(items: [Item], groups: [String: UIToggleGroup], pressed: Set<String>, at now: Double)
    {
        guard now.isFinite, now >= motion.now else { return }
        self.items = items
        self.groups = groups
        self.pressed = pressed
        focused = tabStop
        preparedWidth = -1
        refresh(at: now)
    }
    public mutating func hover(_ id: String?, at now: Double) {
        guard now.isFinite, now >= motion.now else { return }
        hovered = id
        refresh(at: now)
    }
    public mutating func press(_ id: String?, at now: Double) {
        guard now.isFinite, now >= motion.now else { return }
        pressing = id
        refresh(at: now)
    }
    private mutating func refresh(at now: Double) {
        for item in items {
            motion.set(isSelected(item) ? 1 : 0, key: item.id + ".selected", at: now)
            motion.set(hovered == item.id ? 1 : 0, key: item.id + ".hover", at: now, initial: 0)
            motion.set(pressing == item.id ? 1 : 0, key: item.id + ".press", at: now, initial: 0)
        }
    }
    @discardableResult public mutating func activate(
        _ id: String, at now: Double, activation: UILinkActivation = .primary, modifiers: UICompositeModifiers = [],
        childPreventedDefault: Bool = false
    ) -> Effect? {
        guard now.isFinite, now >= motion.now, !childPreventedDefault, let item = items.first(where: { $0.id == id }),
            isEnabled(item)
        else { return nil }
        focus(id)
        let effect: Effect?
        switch item.kind {
        case .button: effect = .action(id)
        case .toggle:
            if pressed.contains(id) { pressed.remove(id) } else { pressed.insert(id) }
            effect = .toggle(id, pressed.contains(id))
        case .toggleItem(let name, let value):
            effect = groups[name]?.activate(value, at: now).map { .group(name, $0.values) }
        case .link(let link): effect = link.activate(activation, modifiers: modifiers).map(Effect.link)
        case .separator: effect = nil
        }
        refresh(at: now)
        return effect
    }
    @discardableResult public mutating func key(
        _ key: UICompositeKey, at now: Double, modifiers: UICompositeModifiers = [], editing: Bool = false
    ) -> Effect? {
        guard !editing, now.isFinite, now >= motion.now else { return nil }
        motion.advance(at: now, visible: motion.visible, reduced: motion.reduced)
        if key == .enter || key == .space {
            return (focused ?? tabStop).flatMap {
                activate($0, at: now, activation: key == .space ? .space : .enter, modifiers: modifiers)
            }
        }
        guard !modifiers.reservesNavigation else { return nil }
        if let id = UIRovingToolbar.destination(
            key, items: enabledItems.map { .init($0.id) }, focused: focused, orientation: orientation, loop: loop,
            modifiers: modifiers)
        {
            focus(id)
        }
        return nil
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        motion.advance(at: now, visible: visible, reduced: reducedMotion)
    }
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0, width != preparedWidth || coarse != preparedCoarse else { return }
        preparedWidth = width
        preparedCoarse = coarse
        let side = coarse ? 32.0 : 28.0
        let available = max(0, width - 8)
        frames = Array(repeating: Rect(0, 0, 0, 0), count: items.count)
        var x = 4.0
        var y = 4.0
        var index = 0
        var rowHeight = side
        while index < items.count {
            var end = index + 1
            if case .toggleItem(let group, _) = items[index].kind {
                while end < items.count {
                    if case .toggleItem(let next, _) = items[end].kind, next == group { end += 1 } else { break }
                }
            }
            let widths = (index..<end).map { i -> Double in
                if case .separator = items[i].kind { return 5 }
                if items[i].label.text.isEmpty { return side }
                return max(
                    side, UIToolbarDrawing.width(items[i].label.text) + 24 + (items[i].label.icon == nil ? 0 : 20))
            }
            let chunk = widths.reduce(0, +) + Double(max(0, widths.count - 1)) * 4
            if orientation == .horizontal, x > 4, x + chunk > width - 4 {
                x = 4
                y += rowHeight + 4
                rowHeight = side
            }
            if orientation == .vertical, x > 4 {
                x = 4
                y += rowHeight + 4
                rowHeight = side
            }
            for (offset, i) in (index..<end).enumerated() {
                let separator: Bool
                if case .separator = items[i].kind { separator = true } else { separator = false }
                let w = orientation == .vertical && separator ? min(20, available) : min(available, widths[offset])
                let h = orientation == .vertical && separator ? 5 : side
                frames[i] = Rect(x, y, w, h)
                x += w + 4
                rowHeight = max(rowHeight, h)
            }
            index = end
        }
        height = items.isEmpty ? 8 : y + rowHeight + 4
        layoutRevision += 1
    }
    public func draw<L: ControlDrawing>(id: String, in bounds: Rect, focused: Bool = false, into list: inout L) {
        guard preparedWidth == bounds.width, frames.count == items.count else { return }
        list.commands.append(.clip(bounds))
        list.commands.append(.rounded(Rect(bounds.x, bounds.y, bounds.width, height), 8, .panel))
        list.commands.append(.roundedStroke(Rect(bounds.x, bounds.y, bounds.width, height).inset(0.5), 8, 1, .line))
        let first = list.hits.count
        let container = ControlRegion<L.Action>(
            bounds, .choose, id, accessibility: .init(label: label, role: .toolbar, only: true))
        list.hits.append(container)
        var groupNames: [String] = []
        for item in items {
            if case .toggleItem(let name, _) = item.kind, !groupNames.contains(name) { groupNames.append(name) }
        }
        for name in groupNames {
            guard let group = groups[name] else { continue }
            let child = ControlRegion<L.Action>(
                bounds, .choose, id + ".group." + name,
                accessibility: .init(
                    label: group.label, parentID: id, role: group.single ? .radioGroup : .group, enabled: group.enabled,
                    only: true))
            list.hits.append(child)
        }
        for (i, item) in items.enumerated() {
            let cell = frames[i]
            let r = Rect(bounds.x + cell.x, bounds.y + cell.y, cell.width, cell.height)
            if case .separator = item.kind {
                if orientation == .horizontal {
                    list.commands.append(
                        .line(r.x + r.width / 2, r.y + 4, r.x + r.width / 2, r.y + r.height - 4, 1, .line))
                } else {
                    list.commands.append(.line(r.x, r.y + 2, r.x + r.width, r.y + 2, 1, .line))
                }
                continue
            }
            let begin = list.hits.count
            let value = id + "." + item.id
            UIToolbarDrawing.cell(
                item.label, in: r, selected: motion.value(item.id + ".selected", fallback: isSelected(item) ? 1 : 0),
                hover: motion.value(item.id + ".hover", fallback: 0),
                press: motion.value(item.id + ".press", fallback: 0),
                focused: focused && item.id == (self.focused ?? tabStop), enabled: isEnabled(item), id: value,
                into: &list)
            if list.hits.count == begin {
                let disabled = ControlRegion<L.Action>(
                    r, .choose, value,
                    accessibility: .init(label: item.label.accessibilityLabel, enabled: false, only: true))
                list.hits.append(disabled)
            }
            if list.hits.count > begin {
                list.hits[begin].keyboardID = id
                list.hits[begin].accessibility.parentID = id
                list.hits[begin].accessibility.help = label + ", toolbar. Arrows move focus; Space or Enter activates."
                switch item.kind {
                case .toggle:
                    list.hits[begin].accessibility.role = .toggleButton
                    list.hits[begin].accessibility.pressed = isSelected(item)
                case .toggleItem(let g, _):
                    list.hits[begin].accessibility.parentID = id + ".group." + g
                    list.hits[begin].accessibility.role = groups[g]?.single == true ? .radio : .toggleButton
                    if groups[g]?.single == true {
                        list.hits[begin].accessibility.checked = isSelected(item)
                    } else {
                        list.hits[begin].accessibility.pressed = isSelected(item)
                    }
                    list.hits[begin].accessibility.help = label + ", " + (groups[g]?.label ?? "") + ", toggle button"
                case .link(let link):
                    list.hits[begin].accessibility.role = .link
                    list.hits[begin].accessibility.url = link.destination
                    list.hits[begin].accessibility.help = link.accessibilityHelp
                default: break
                }
            }
        }
        for i in first..<list.hits.count {
            list.hits[i].rect = UIToolbarDrawing.clipped(list.hits[i].rect, to: bounds)
            if list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0 {
                list.hits[i].accessibility.hidden = true
            }
        }
        list.commands.append(.unclip)
    }
}
