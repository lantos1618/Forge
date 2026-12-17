import Foundation

/// Pinned navigation.tsx:325–505. Content providers prepare native commands and
/// link geometry; the model never opens URLs, manages OS focus or starts timers.
public struct UIMegaMenu: Sendable {
    public enum Selection: Sendable, Equatable {
        case index(Int)
        case label(String)
    }
    public struct Controlled: Sendable {
        public var value: Selection?
        public init(_ value: Selection?) { self.value = value }
    }
    public struct Link: Sendable {
        public var id, label, href: String, rect: Rect
        public init(id: String, label: String, href: String, rect: Rect) {
            self.id = id
            self.label = label
            self.href = href
            self.rect = rect
        }
    }
    public struct Content: Sendable {
        public var width, height: Double, commands: [DrawCommand], links: [Link]
        public init(width: Double, height: Double, commands: [DrawCommand] = [], links: [Link] = []) {
            self.width = width
            self.height = height
            self.commands = commands
            self.links = links
        }
    }
    public struct Panel: Sendable {
        public var revision: UInt64, preferredWidth: Double
        public var measure: @Sendable (Double, Double, Bool) -> Content
        public init(
            revision: UInt64 = 0, preferredWidth: Double, measure: @escaping @Sendable (Double, Double, Bool) -> Content
        ) {
            self.revision = revision
            self.preferredWidth = preferredWidth
            self.measure = measure
        }
    }
    public struct Item: Sendable {
        public var id, label: String, href: String?, panel: Panel?
        public init(id: String, label: String, href: String? = nil, panel: Panel? = nil) {
            self.id = id
            self.label = label
            self.href = href
            self.panel = panel
        }
    }
    public struct Chrome: Sendable {
        public var width: Double, commands: [DrawCommand]
        public init(width: Double, commands: [DrawCommand]) {
            self.width = width
            self.commands = commands
        }
    }
    public enum Control: Sendable, Hashable {
        case top(Int)
        case link(Int, String)
        case action(String)
    }
    public enum Effect: Sendable {
        case openChanged(String?)
        case focus(String)
        case reveal(Rect)
        case link(UILinkEffect)
        case action(String)
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
        public init(
            consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
            remainderHorizontal: Double = 0
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public let id: String
    public var items: [Item]
    public var brand: Chrome? { didSet { chromeGeneration &+= 1 } }
    public var actions: Chrome? { didSet { chromeGeneration &+= 1 } }
    public var underlay: [DrawCommand] = [] { didSet { chromeGeneration &+= 1 } }
    public var actionRegions: [String: Rect] = [:], emitActions = false
    /// Caller DOM/reading order. Unlisted custom regions follow prepared geometry.
    public var actionOrder: [String] = []
    public internal(set) var current: Int?, shown: Int?
    var lastTime = 0.0, available = false, visible = false, reducedMotion = false, coarse = false
    public internal(set) var focused: String?, pendingFocus: String?
    var topScroll = 0.0, panelScroll = 0.0, metricRevision = 0
    var bounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), topRects: [Rect] = [], navRect = Rect(0, 0, 0, 0),
        panelRect = Rect(0, 0, 0, 0), panelTarget = Rect(0, 0, 0, 0)
    var topWidths: [Double] = [], topMetricKey = "", topTotal = 0.0, hovered: String?, hoverZone: String?,
        suppressOpenForFocus: String?, chromeGeneration: UInt64 = 0, preparedChromeGeneration: UInt64?,
        chromeRevisions: [String: UInt64] = [:]
    var topMotion: [String: UIFeedbackValue] = [:]
    var controlled: Bool, closeDelay: Double, openedAt = 0.0, closeAt: Double?, dropAt: Double?, alphaFrom = 1.0,
        alphaTarget = 1.0, alphaAt = 0.0, alphaDuration = 0.0, rectFrom = Rect(0, 0, 0, 0), rectAt = 0.0, morph = false,
        slideAt = 0.0, direction = 1.0, outgoing: (index: Int, at: Double, offset: Double)?,
        content: [Int: Content] = [:], contentKeys: [Int: String] = [:], contentRevisions: [Int: UInt64] = [:],
        pendingEntry: (Int, Bool)?, pending: [Effect] = [], lastWidth = 0.0, viewportWidth = 0.0, disposed = false
    public init(
        items: [Item], defaultOpen: Selection? = nil, open: Controlled? = nil, closeDelay: Double = 0.160,
        id: String = "navigation.mega"
    ) {
        self.items = items
        self.id = id
        controlled = open != nil
        self.closeDelay = closeDelay.isFinite ? max(0, closeDelay) : 0.160
        let selection = open?.value ?? (open == nil ? defaultOpen : nil)
        current = Self.resolve(selection, items: items)
        shown = current
        alphaFrom = current == nil ? 0 : 1
        alphaTarget = alphaFrom
    }
    static func resolve(_ value: Selection?, items: [Item]) -> Int? {
        guard let value else { return nil }
        let index: Int
        switch value {
        case .index(let i): index = i
        case .label(let name): index = items.firstIndex { $0.label == name } ?? -1
        }
        return items.indices.contains(index) && items[index].panel != nil ? index : nil
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime && !disposed }
    public func id(for control: Control) -> String {
        switch control {
        case .top(let i): return id + ".top." + String(i)
        case .link(let i, let key): return id + ".link." + String(i) + "." + key
        case .action(let key): return id + ".action." + key
        }
    }
    public func control(for value: String) -> Control? {
        for i in items.indices {
            if value == id(for: .top(i)) { return .top(i) }
            for link in content[i]?.links ?? [] { if value == id(for: .link(i, link.id)) { return .link(i, link.id) } }
        }
        for key in actionRegions.keys where value == id(for: .action(key)) { return .action(key) }
        return nil
    }
    public var opacity: Double {
        guard alphaDuration > 0 else { return alphaTarget }
        let t = min(1, max(0, (lastTime - alphaAt) / alphaDuration))
        let p = alphaTarget > alphaFrom ? UIFeedbackCurve.spring.value(t) : UIFeedbackCurve.ease.value(t)
        return min(1, max(0, alphaFrom + (alphaTarget - alphaFrom) * p))
    }
    public var slide: Double {
        morph && current != nil
            ? direction * 40 * (1 - UIFeedbackCurve.soft.value(min(1, max(0, (lastTime - slideAt) / 0.350)))) : 0
    }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (lastTime < alphaAt + alphaDuration || morph && lastTime < rectAt + 0.4
                || lastTime < slideAt + 0.35 && morph || outgoing != nil
                || topMotion.values.contains { $0.isAnimating })
    }
    public var nextDeadline: Double? {
        guard !disposed else { return nil }
        return [closeAt, dropAt, outgoing.map { $0.at + 0.2 }].compactMap { $0 }.min()
    }
    public var overlayPanels: [Rect] { shown == nil ? [] : [panelRect] }
    public var height: Double { 420 }
    public var isControlled: Bool { controlled }
    public mutating func takeEffects() -> [Effect] {
        let result = pending
        pending.removeAll(keepingCapacity: true)
        return result
    }
    mutating func change(_ next: Int?, at time: Double) {
        guard next != current else { return }
        let old = current
        let present = opacity
        if let old, next != nil { outgoing = (old, time, slide) }
        current = next
        panelScroll = 0
        direction = (old != nil && next != nil && next! < old!) ? -1 : 1
        if pendingEntry?.0 != next { pendingEntry = nil }
        if let pendingFocus, case .link(let index, _) = control(for: pendingFocus), index != next {
            self.pendingFocus = nil
            pending.removeAll {
                if case .focus(let value) = $0 { return value == pendingFocus }
                if case .reveal = $0 { return true }
                return false
            }
        }
        morph = old != nil && next != nil
        rectFrom = panelRect
        rectAt = time
        slideAt = time
        if next != nil {
            shown = next
            dropAt = nil
        } else {
            dropAt = time + 0.150
            pendingEntry = nil
        }
        if (old == nil) != (next == nil) {
            alphaFrom = present
            alphaTarget = next == nil ? 0 : 1
            alphaAt = time
            alphaDuration = next == nil ? 0.150 : 0.300
        }
    }
    mutating func propose(_ next: Int?, at time: Double) {
        guard next != current else { return }
        pending.append(.openChanged(next.map { items[$0].label }))
        if !controlled { change(next, at: time) }
    }
    public mutating func synchronize(open: Selection?, at time: Double) {
        guard accepts(time), controlled else { return }
        lastTime = time
        change(Self.resolve(open, items: items), at: time)
        refresh()
    }
    public mutating func open(_ index: Int, at time: Double) {
        guard accepts(time), items.indices.contains(index), items[index].panel != nil else { return }
        lastTime = time
        closeAt = nil
        if index != current {
            openedAt = time
            propose(index, at: time)
        }
        refresh()
    }
    public mutating func close(at time: Double, immediately: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        closeAt = nil
        if immediately { propose(nil, at: time) } else { closeAt = time + closeDelay }
        refresh()
    }
    public mutating func hover(_ value: String?, at time: Double, mouse: Bool = true, insidePanel: Bool = false) {
        guard accepts(time), visible, mouse else { return }
        lastTime = time
        hovered = value
        let zone = insidePanel ? ".panel" : value ?? ".outside"
        let changed = zone != hoverZone
        hoverZone = zone
        guard changed else {
            refresh()
            return
        }
        if insidePanel {
            closeAt = nil
            refresh()
            return
        }
        if let value, case .top(let index) = control(for: value), items[index].panel != nil {
            open(index, at: time)
        } else if current != nil {
            close(at: time)
        } else {
            refresh()
        }
    }
    public mutating func blur(outside: Bool, at time: Double) {
        guard outside else { return }
        close(at: time, immediately: true)
        focused = nil
    }
    public mutating func outside(at time: Double, escape: Bool = false, focusInside: Bool = false) {
        guard accepts(time) else { return }
        let trigger = current
        close(at: time, immediately: true)
        if escape, focusInside, let trigger {
            suppressOpenForFocus = id(for: .top(trigger))
            requestFocus(.top(trigger))
        }
    }
    public mutating func acknowledgeFocus(id value: String, at time: Double) -> Bool {
        guard accepts(time), visible, let control = control(for: value) else { return false }
        if case .link(let index, _) = control, index != current { return false }
        if case .action = control, viewport.width < 640 { return false }
        lastTime = time
        focused = value
        if pendingFocus == value { pendingFocus = nil }
        let suppress = suppressOpenForFocus == value
        suppressOpenForFocus = nil
        switch control {
        case .top(let i):
            revealTop(i)
            if !suppress { if items[i].panel != nil { open(i, at: time) } else { close(at: time, immediately: true) } }
        case .link: break
        case .action: break
        }
        refresh()
        return true
    }
    mutating func requestFocus(_ control: Control) {
        if case .link(let i, let key) = control, let rect = content[i]?.links.first(where: { $0.id == key })?.rect {
            let top = rect.y + 16
            let bottom = top + rect.height
            let room = max(0, panelTarget.height)
            if top < panelScroll {
                panelScroll = top
            } else if bottom > panelScroll + room {
                panelScroll = max(0, min(top, bottom - room))
            }
            panelScroll = min(max(0, panelContentHeight - room), max(0, panelScroll))
        }
        if case .top(let i) = control {
            revealTop(i)
            refresh()
        }
        let value = id(for: control)
        pendingFocus = value
        pending.append(.focus(value))
        if let rect = rect(for: control) { pending.append(.reveal(rect)) }
    }
    public func rect(for control: Control) -> Rect? {
        switch control {
        case .top(let i): return topRects.indices.contains(i) ? topRects[i].clipped(to: navRect) : nil
        case .link(let i, let key):
            guard let link = content[i]?.links.first(where: { $0.id == key }) else { return nil }
            return Rect(
                panelRect.x + 16 + slide + link.rect.x, panelRect.y + 16 + link.rect.y - panelScroll, link.rect.width,
                link.rect.height)
        case .action(let key):
            return actionRegions[key].map {
                Rect(
                    bounds.x + bounds.width - 16 - (actions?.width ?? 0) + $0.x, bounds.y + 10 + $0.y, $0.width,
                    $0.height)
            }
        }
    }
    @discardableResult public mutating func activate(
        _ value: String, at time: Double, activation: UILinkActivation = .primary, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(time), visible, let control = control(for: value) else { return false }
        lastTime = time
        switch control {
        case .top(let i):
            if items[i].panel != nil {
                if current != i {
                    open(i, at: time)
                } else if time > openedAt + 0.350 {
                    close(at: time, immediately: true)
                }
            } else if let href = items[i].href {
                if case .space = activation { return false }
                emitLink(value, label: items[i].label, href: href, activation: activation, modifiers: modifiers)
            }
        case .link(let i, let key):
            guard current == i, let link = content[i]?.links.first(where: { $0.id == key }) else { return false }
            if case .space = activation { return false }
            emitLink(value, label: link.label, href: link.href, activation: activation, modifiers: modifiers)
        case .action(let key): if emitActions { pending.append(.action(key)) }
        }
        return true
    }
    mutating func emitLink(
        _ id: String, label: String, href: String, activation: UILinkActivation, modifiers: UICompositeModifiers
    ) {
        let button = UILinkButton(id, .init(label), href: href, behavior: href.hasPrefix("#") ? .router : .native)
        if let effect = button.activate(activation, modifiers: modifiers) { pending.append(.link(effect)) }
    }
    mutating func refresh() {
        if bounds.width > 0 {
            prepare(
                in: bounds, viewport: viewport, at: lastTime, available: available, reducedMotion: reducedMotion,
                coarse: coarse)
        }
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        disposed = true
        closeAt = nil
        dropAt = nil
        outgoing = nil
        pendingEntry = nil
        pendingFocus = nil
        pending = []
        visible = false
        available = false
    }
}
