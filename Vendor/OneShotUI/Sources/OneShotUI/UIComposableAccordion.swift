import Foundation

/// A caller-owned panel value. Panels may contain any drawing commands and native
/// control regions. All measurement and content generation happens in prepare,
/// never in the accordion's warm draw path. Use value state (or copy-on-write
/// storage) when copies of an accordion must remain independent.
public protocol UIComposableAccordionPanel: Sendable {
    mutating func mount()
    mutating func unmount()
    mutating func measure(width: Double, coarse: Bool) -> Double
    mutating func prepare(_ context: UIComposableAccordionPanelContext) -> DrawingList<ControlAction>
    mutating func activate(_ value: String, at time: Double) -> Bool
    mutating func key(
        _ key: String, focused: String, at time: Double, modifiers: UICompositeModifiers, isEditing: Bool,
        isComposing: Bool
    ) -> Bool
}
extension UIComposableAccordionPanel {
    public mutating func mount() {}
    public mutating func unmount() {}
    public mutating func activate(_ value: String, at time: Double) -> Bool { false }
    public mutating func key(
        _ key: String, focused: String, at time: Double, modifiers: UICompositeModifiers, isEditing: Bool,
        isComposing: Bool
    ) -> Bool {
        guard !isEditing, !isComposing, !modifiers.reservesNavigation,
            key == .enter || key == .space || key == .spaceName
        else { return false }
        return activate(focused, at: time)
    }
}
public struct UIComposableAccordionPanelContext: Sendable {
    /// Bounds are panel-local; returned commands and regions use these coordinates.
    public let id: String, bounds: Rect, at: Double, focused: String?, coarse: Bool, reducedMotion: Bool, enabled: Bool
    public init(
        id: String, bounds: Rect, at: Double, focused: String?, coarse: Bool, reducedMotion: Bool, enabled: Bool
    ) {
        self.id = id
        self.bounds = bounds
        self.at = at
        self.focused = focused
        self.coarse = coarse
        self.reducedMotion = reducedMotion
        self.enabled = enabled
    }
}

/// Native Accordion.Root / Item / Trigger / Content from OneShot UI v0.13.
/// Semantic visibility follows `open` immediately, independently of exit motion.
/// Non-forced content remains mounted through exit, then receives `unmount`;
/// force-mounted content keeps its caller-owned state while hidden.
public struct UIComposableAccordion<Panel: UIComposableAccordionPanel>: Sendable {
    public enum Mode: Sendable, Equatable {
        case single(collapsible: Bool)
        case multiple
    }
    public struct Item: Sendable {
        public let value, title: String, badge: String?, disabled: Bool, forceMount: Bool
        public internal(set) var content: Panel
        public init(
            value: String, title: String, badge: String? = nil, disabled: Bool = false, forceMount: Bool = false,
            content: Panel
        ) {
            self.value = value
            self.title = title
            self.badge = badge
            self.disabled = disabled
            self.forceMount = forceMount
            self.content = content
        }
    }
    public enum Effect: Sendable, Equatable {
        case valueChanged([String])
        case focus(id: String)
        case invalidateFocus(id: String)
        case announcement(String)
    }
    public struct Row: Sendable, Equatable {
        public let value: String, trigger, panel, clip: Rect, progress, opacity, chevronProgress: Double
    }
    public struct Layout: Sendable, Equatable { public let bounds: Rect, rows: [Row] }
    public let mode: Mode, isControlled: Bool
    public private(set) var items: [Item], open: [String], disabled: Bool, focusedID: String?
    private(set) var layout: Layout?, lastTime = 0.0, visible = false
    public private(set) var mounted: Set<String> = []
    public var height: Double { layout?.bounds.height ?? measuredHeight }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (!transitions.isEmpty || !opacityTransitions.isEmpty || !chevronTransitions.isEmpty
                || !sizeTransitions.isEmpty)
    }
    public var nextDeadline: Double? { isAnimating ? lastTime + preferredFrameInterval : nil }
    public var preferredFrameInterval: Double { 1 / (coarse ? 30 : 60) }
    private struct Transition: Sendable {
        let from, to, start, duration: Double, curve: UIComposableAccordionMotion.Curve
        func sample(_ time: Double) -> Double {
            from + (to - from) * UIComposableAccordionMotion.sample((time - start) / duration, curve: curve)
        }
    }
    private var transitions: [String: Transition] = [:], positions: [String: Double] = [:], panelHeights: [Double] = [],
        titleLines: [[String]] = [], triggerHeights: [Double] = [], buffers: [DrawingList<ControlAction>] = []
    private var opacityTransitions: [String: Transition] = [:], chevronTransitions: [String: Transition] = [:],
        sizeTransitions: [String: Transition] = [:]
    private var opacities: [String: Double] = [:], chevrons: [String: Double] = [:],
        shownPanelHeights: [String: Double] = [:]
    private var panelCommands: [[DrawCommand]] = []
    // Exact canonical command identity is independent of the tile's pose and
    // group opacity. Data has value/COW semantics, so copied models stay isolated.
    private var commandSnapshots: [Data?] = [], rasterRevisions: [UInt64] = []
    private var effects: [Effect] = [], prefix = "data.accordion.parts", measuredWidth = -1.0, measuredHeight = 0.0,
        coarse = false, reducedMotion = false, available = false, disposed = false, prepared = false
    private var bounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    public init(
        items: [Item], mode: Mode = .single(collapsible: false), defaultValue: [String] = [], value: [String]? = nil,
        disabled: Bool = false
    ) {
        var seen = Set<String>()
        self.items = items.filter { !$0.value.isEmpty && seen.insert($0.value).inserted }
        self.mode = mode
        isControlled = value != nil
        self.disabled = disabled
        let values = value ?? defaultValue
        let known = Set(self.items.map(\.value))
        var unique = Set<String>()
        let valid = values.filter { known.contains($0) && unique.insert($0).inserted }
        open = mode == .multiple ? valid : Array(valid.prefix(1))
        for item in self.items {
            let p = open.contains(item.value) ? 1.0 : 0.0
            positions[item.value] = p
            opacities[item.value] = p
            chevrons[item.value] = p
        }
        buffers = self.items.map { _ in .init(width: 0, height: 0) }
        panelCommands = self.items.map { _ in [] }
        commandSnapshots = Array(repeating: nil, count: self.items.count)
        rasterRevisions = Array(repeating: 0, count: self.items.count)
    }
    public func triggerID(_ value: String) -> String { prefix + ".trigger." + value }
    public func panelID(_ value: String) -> String { prefix + ".panel." + value }
    private func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    private func normalized(_ values: [String]) -> [String] {
        let known = Set(items.map(\.value))
        var unique = Set<String>()
        let valid = values.filter { known.contains($0) && unique.insert($0).inserted }
        return mode == .multiple ? valid : Array(valid.prefix(1))
    }
    private mutating func syncMounts() {
        for i in items.indices {
            let value = items[i].value
            let should = items[i].forceMount || open.contains(value) || transitions[value] != nil
            if should, !mounted.contains(value) {
                items[i].content.mount()
                mounted.insert(value)
            } else if !should, mounted.remove(value) != nil {
                items[i].content.unmount()
                buffers[i] = .init(width: 0, height: 0)
                shownPanelHeights[value] = nil
                sizeTransitions[value] = nil
                panelCommands[i] = []
                commandSnapshots[i] = nil
            }
        }
    }
    private mutating func sample(at time: Double) {
        for (value, motion) in transitions {
            positions[value] = max(0, motion.sample(time))
            if time >= motion.start + motion.duration {
                positions[value] = motion.to
                transitions[value] = nil
            }
        }
        for (value, motion) in opacityTransitions {
            opacities[value] = min(1, max(0, motion.sample(time)))
            if time >= motion.start + motion.duration {
                opacities[value] = motion.to
                opacityTransitions[value] = nil
            }
        }
        for (value, motion) in chevronTransitions {
            chevrons[value] = motion.sample(time)
            if time >= motion.start + motion.duration {
                chevrons[value] = motion.to
                chevronTransitions[value] = nil
            }
        }
        for (value, motion) in sizeTransitions {
            shownPanelHeights[value] = max(0, motion.sample(time))
            if time >= motion.start + motion.duration {
                shownPanelHeights[value] = motion.to
                sizeTransitions[value] = nil
            }
        }
        // Native reduced-motion and hidden lifecycle settle all movement, retain
        // forced children, and require no decorative wake-ups.
        if reducedMotion || !available {
            for (i, item) in items.enumerated() {
                let p = open.contains(item.value) ? 1.0 : 0.0
                positions[item.value] = p
                opacities[item.value] = p
                chevrons[item.value] = p
                if panelHeights.indices.contains(i) { shownPanelHeights[item.value] = panelHeights[i] }
            }
            transitions.removeAll()
            opacityTransitions.removeAll()
            chevronTransitions.removeAll()
            sizeTransitions.removeAll()
        }
        syncMounts()
    }
    private mutating func apply(_ values: [String], at time: Double) {
        let next = normalized(values)
        let previous = open
        guard next != previous else { return }
        sample(at: time)
        open = next
        for item in items where previous.contains(item.value) != next.contains(item.value) {
            let target = next.contains(item.value) ? 1.0 : 0.0
            if reducedMotion || !available {
                positions[item.value] = target
                opacities[item.value] = target
                chevrons[item.value] = target
                transitions[item.value] = nil
                opacityTransitions[item.value] = nil
                chevronTransitions[item.value] = nil
            } else {
                let duration = item.forceMount ? 0.3 : 0.32
                let curve: UIComposableAccordionMotion.Curve = item.forceMount ? .easeOut : .springSoft
                transitions[item.value] = .init(
                    from: positions[item.value] ?? (1 - target), to: target, start: time, duration: duration,
                    curve: curve)
                opacityTransitions[item.value] = .init(
                    from: opacities[item.value] ?? (1 - target), to: target, start: time, duration: duration,
                    curve: item.forceMount ? .ease : .springSoft)
                chevronTransitions[item.value] = .init(
                    from: chevrons[item.value] ?? (1 - target), to: target, start: time, duration: 0.2,
                    curve: .standardTransition)
            }
            if target == 0 { invalidatePanelFocus(item.value) }
        }
        syncMounts()
        refresh()
    }
    private mutating func invalidatePanelFocus(_ value: String) {
        let ids = Set(
            buffers[items.firstIndex { $0.value == value }!].hits.flatMap {
                [$0.value] + ($0.keyboardID.map { [$0] } ?? [])
            })
        effects.removeAll {
            if case .focus(let id) = $0 { return ids.contains(id) }
            return false
        }
        if let focusedID, ids.contains(focusedID) {
            effects.append(.invalidateFocus(id: focusedID))
            self.focusedID = nil
        }
    }
    /// Controlled updates change presentation only after the host supplies them.
    @discardableResult public mutating func setValue(_ values: [String], at time: Double) -> Bool {
        guard accepts(time), isControlled else { return false }
        lastTime = time
        apply(values, at: time)
        return true
    }
    public mutating func setDisabled(_ disabled: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        self.disabled = disabled
        if disabled {
            let triggers = Set(items.map { triggerID($0.value) })
            effects.removeAll {
                if case .focus(let id) = $0 { return triggers.contains(id) }
                return false
            }
            if let focusedID, triggers.contains(focusedID) {
                effects.append(.invalidateFocus(id: focusedID))
                self.focusedID = nil
            }
        }
        refresh()
    }
    /// Mutate arbitrary caller-owned panel state without replacing panel identity.
    @discardableResult public mutating func updateContent(
        _ value: String, at time: Double, _ update: (inout Panel) -> Void
    ) -> Bool {
        guard accepts(time), let i = items.firstIndex(where: { $0.value == value }) else { return false }
        lastTime = time
        update(&items[i].content)
        refresh()
        return true
    }
    @discardableResult public mutating func toggle(_ value: String, at time: Double) -> Bool {
        guard accepts(time), !disabled, let item = items.first(where: { $0.value == value }), !item.disabled else {
            return false
        }
        lastTime = time
        var next = open
        if next.contains(value) {
            guard mode != .single(collapsible: false) else { return false }
            next.removeAll { $0 == value }
        } else {
            if mode != .multiple { next = [] }
            next.append(value)
        }
        effects.append(.valueChanged(next))
        if !isControlled { apply(next, at: time) }
        return true
    }
    @discardableResult public mutating func measure(width: Double, at time: Double, coarse: Bool = false) -> Double {
        guard accepts(time), width.isFinite, width >= 0, width <= 16384 else { return height }
        lastTime = time
        sample(at: time)
        if measuredWidth != width || self.coarse != coarse {
            measuredWidth = width
            self.coarse = coarse
            titleLines = items.map {
                TextTypography.chunks(
                    $0.title, width: max(1, width - 42 - ($0.badge == nil ? 0 : 42)), size: coarse ? 14 : 13,
                    mono: false
                ).map(\.text)
            }
            triggerHeights = titleLines.map { max(coarse ? 44 : 42, Double(max(1, $0.count)) * 20 + 24) }
        }
        var nextHeights: [Double] = []
        for i in items.indices {
            let value = items[i].value
            guard mounted.contains(value) else {
                nextHeights.append(0)
                continue
            }
            let measured = items[i].content.measure(width: width, coarse: coarse)
            let next = measured.isFinite ? min(1_000_000, max(0, measured)) + 12 : 12
            let previous = panelHeights.indices.contains(i) ? panelHeights[i] : 0
            if previous != next {
                if prepared, available, !reducedMotion, !items[i].forceMount, open.contains(value), previous > 0,
                    shownPanelHeights[value] != nil
                {
                    sizeTransitions[value] = .init(
                        from: shownPanelHeights[value] ?? previous, to: next, start: time, duration: 0.32,
                        curve: .springSoft)
                } else {
                    shownPanelHeights[value] = next
                    sizeTransitions[value] = nil
                }
            }
            if shownPanelHeights[value] == nil { shownPanelHeights[value] = next }
            nextHeights.append(next)
        }
        panelHeights = nextHeights
        measuredHeight = items.indices.reduce(0) {
            $0 + triggerHeights[$1] + (shownPanelHeights[items[$1].value] ?? panelHeights[$1])
                * (positions[items[$1].value] ?? 0) + 1
        }
        return measuredHeight
    }
    public mutating func prepare(
        id: String = "data.accordion.parts", in bounds: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false, focused: String? = nil
    ) {
        guard accepts(time), Self.valid(bounds), Self.valid(viewport), bounds.width <= 16384 else { return }
        prefix = id
        self.bounds = bounds
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        prepared = true
        if let focused { self.focusedID = focused }
        _ = measure(width: bounds.width, at: time, coarse: coarse)
        refresh()
        if !visible {
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
            if let focusedID {
                effects.append(.invalidateFocus(id: focusedID))
                self.focusedID = nil
            }
        }
    }
    private mutating func refresh() {
        guard prepared else { return }
        _ = measure(width: bounds.width, at: lastTime, coarse: coarse)
        var y = bounds.y
        var rows: [Row] = []
        // Encode at preparation time to compare command bytes without hashing collisions or warm-draw work.
        let rasterEncoder = JSONEncoder()
        rasterEncoder.outputFormatting = [.sortedKeys]
        for i in items.indices {
            let value = items[i].value
            let trigger = Rect(bounds.x, y, bounds.width, triggerHeights[i])
            let panel = Rect(bounds.x, y + trigger.height, bounds.width, panelHeights[i])
            let progress = positions[value] ?? 0
            let clip = Rect(panel.x, panel.y, panel.width, (shownPanelHeights[value] ?? panel.height) * progress)
            let opacity = opacities[value] ?? (open.contains(value) ? 1 : 0)
            rows.append(
                .init(
                    value: value, trigger: trigger, panel: panel, clip: clip, progress: progress, opacity: opacity,
                    chevronProgress: chevrons[value] ?? (open.contains(value) ? 1 : 0)))
            y = clip.y + clip.height + 1
            if mounted.contains(value) {
                let context = UIComposableAccordionPanelContext(
                    id: panelID(value), bounds: Rect(0, 0, panel.width, max(0, panel.height - 12)), at: lastTime,
                    focused: focusedID, coarse: coarse, reducedMotion: reducedMotion, enabled: true)
                buffers[i] = items[i].content.prepare(context)
                if let snapshot = try? rasterEncoder.encode(buffers[i].commands) {
                    if commandSnapshots[i] != snapshot {
                        commandSnapshots[i] = snapshot
                        rasterRevisions[i] &+= 1
                    }
                } else {
                    // Invalid/non-encodable command numbers cannot reuse an old
                    // raster. Preserve conservative invalidation on this path.
                    commandSnapshots[i] = nil
                    rasterRevisions[i] &+= 1
                }
                panelCommands[i] = UIComposableAccordionCommands.tiles(
                    buffers[i].commands, id: panelID(value), revision: rasterRevisions[i],
                    in: Rect(panel.x, panel.y, panel.width, max(0, panel.height - 12)),
                    visible: clip.clipped(to: viewport), opacity: opacity)
            }
        }
        layout = .init(bounds: Rect(bounds.x, bounds.y, bounds.width, y - bounds.y), rows: rows)
        let clip = layout!.bounds.clipped(to: viewport)
        visible = available && clip.width > 0 && clip.height > 0
    }
    private static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite) && r.width >= 0
            && r.height >= 0
    }
    private func interactive(_ id: String) -> Bool {
        guard visible, let layout else { return false }
        for (i, row) in layout.rows.enumerated() {
            if !disabled, !items[i].disabled, id == triggerID(row.value),
                Self.nonempty(row.trigger.clipped(to: viewport))
            {
                return true
            }
            if open.contains(row.value),
                buffers[i].hits.contains(where: {
                    ($0.keyboardID == id || $0.value == id) && $0.acceptsInput
                        && Self.nonempty(
                            Self.translated($0.rect, by: row.panel).clipped(to: row.clip).clipped(to: viewport))
                })
            {
                return true
            }
        }
        return false
    }
    private static func translated(_ r: Rect, by origin: Rect) -> Rect {
        Rect(r.x + origin.x, r.y + origin.y, r.width, r.height)
    }
    private static func nonempty(_ r: Rect) -> Bool { r.width > 0 && r.height > 0 }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), interactive(value), let layout else { return false }
        lastTime = time
        for (i, row) in layout.rows.enumerated() {
            if value == triggerID(row.value) { return toggle(row.value, at: time) }
            if open.contains(row.value), buffers[i].hits.contains(where: { $0.value == value && $0.acceptsInput }) {
                let handled = items[i].content.activate(value, at: time)
                refresh()
                return handled
            }
        }
        return false
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), let focused, interactive(focused) else { return false }
        lastTime = time
        if let i = items.firstIndex(where: { triggerID($0.value) == focused }) {
            guard !isEditing, !isComposing, !modifiers.reservesNavigation else { return false }
            if key == .enter || key == .space || key == .spaceName { return toggle(items[i].value, at: time) }
            let enabled = items.filter { !$0.disabled }.map { triggerID($0.value) }
            let direction: UICompositeKey
            switch key {
            case .arrowUp, "Up": direction = .up
            case .arrowDown, "Down": direction = .down
            case .home: direction = .home
            case .end: direction = .end
            default: return false
            }
            if let target = UIRovingToolbar.destination(
                direction, items: enabled.map { .init($0) }, focused: focused, orientation: .vertical)
            {
                effects.append(.focus(id: target))
                return true
            }
            return false
        }
        for i in items.indices
        where open.contains(items[i].value)
            && buffers[i].hits.contains(where: { ($0.keyboardID ?? $0.value) == focused })
        {
            let handled = items[i].content.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing, isComposing: isComposing)
            refresh()
            return handled
        }
        return false
    }
    /// Emits a request. Only `focus` acknowledges an actual native focus move.
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), interactive(id) else { return false }
        lastTime = time
        effects.append(.focus(id: id))
        return true
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        focusedID = id.flatMap { interactive($0) ? $0 : nil }
        refresh()
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        effects.removeAll()
        if let focusedID { effects.append(.invalidateFocus(id: focusedID)) }
        focusedID = nil
        for i in items.indices where mounted.contains(items[i].value) { items[i].content.unmount() }
        mounted.removeAll()
        transitions.removeAll()
        opacityTransitions.removeAll()
        chevronTransitions.removeAll()
        sizeTransitions.removeAll()
        panelCommands = []
        commandSnapshots = []
        rasterRevisions = []
        visible = false
        available = false
        disposed = true
        layout = nil
        buffers = []
    }
}

extension UIComposableAccordion {
    /// Draw is a pure replay of prepared content. It never invokes panel callbacks.
    public func draw<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        guard visible, !disposed, let layout else { return }
        let focus = focused ?? focusedID
        let outer = layout.bounds.clipped(to: viewport)
        list.commands.append(.clip(outer))
        for (i, row) in layout.rows.enumerated() {
            let item = items[i]
            let id = triggerID(row.value)
            let enabled = !disabled && !item.disabled
            let on = open.contains(row.value)
            if enabled, hovered == id { list.commands.append(.rounded(row.trigger, 6, .raised)) }
            if enabled, focus == id { list.commands.append(.roundedStroke(row.trigger.inset(1), 6, 2, .accent)) }
            for (j, line) in titleLines[i].enumerated() {
                list.commands.append(
                    .styledText(
                        Rect(
                            row.trigger.x + 6, row.trigger.y + 12 + Double(j) * 20,
                            max(0, row.trigger.width - 42 - (item.badge == nil ? 0 : 42)), 20),
                        [.init(line, enabled ? .text : .muted, style: .init(bold: true))], coarse ? 14 : 13, false))
            }
            if let badge = item.badge {
                UIControls.badge(
                    badge,
                    in: Rect(
                        row.trigger.x + max(0, row.trigger.width - 72), row.trigger.y + (row.trigger.height - 18) / 2,
                        min(38, row.trigger.width), 18), into: &list)
            }
            list.commands.append(
                .rotatedIcon(
                    Rect(
                        row.trigger.x + max(0, row.trigger.width - 22), row.trigger.y + (row.trigger.height - 14) / 2,
                        min(14, row.trigger.width), 14), .chevronDown, .muted, row.chevronProgress * Double.pi))
            let triggerClip = row.trigger.clipped(to: outer)
            if Self.nonempty(triggerClip) {
                let hit = ControlRegion<L.Action>(
                    triggerClip, .choose, id,
                    accessibility: .init(
                        label: item.title + (item.badge.map { ", " + $0 } ?? ""), role: .button, enabled: enabled,
                        only: !enabled, controlsID: panelID(row.value), expanded: on), keyboardID: id)
                list.hits.append(hit)
            }
            let panelClip = row.clip.clipped(to: outer)
            if mounted.contains(row.value), Self.nonempty(panelClip) {
                list.commands.append(.clip(panelClip))
                list.commands.append(contentsOf: panelCommands[i])
                list.commands.append(.unclip)
                if on {
                    let region = ControlRegion<L.Action>(
                        panelClip, .choose, panelID(row.value),
                        accessibility: .init(label: item.title, parentID: id, role: .group, only: true))
                    list.hits.append(region)
                    for original in buffers[i].hits {
                        var hit = original.replacingAction(original.action.translated(to: L.Action.self))
                        hit.rect = Self.translated(hit.rect, by: row.panel).clipped(to: panelClip)
                        guard Self.nonempty(hit.rect) else { continue }
                        hit.accessibility.parentID = hit.accessibility.parentID ?? panelID(row.value)
                        list.hits.append(hit)
                    }
                }
            }
            list.commands.append(
                .line(
                    row.trigger.x, row.clip.y + row.clip.height, row.trigger.x + row.trigger.width,
                    row.clip.y + row.clip.height, 1, .line))
        }
        list.commands.append(.unclip)
    }
}
