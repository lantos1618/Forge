import Foundation

/// Native owner for composed links and an optional link menu. Router effects are
/// local requests, native navigation/copy effects are delegated to the host.
public struct UILinkButtonGroup: Sendable {
    public struct Layout: Sendable {
        public let bounds: Rect, buttons: [Rect], trigger: Rect, status: Rect, statusLines: [String]
    }
    public let links, menuLinks: [UILinkButton]
    public private(set) var routeMessage = "", open = false, menu: UIMenuState
    private(set) var layoutRevision = 0, lastTime = 0.0, visible = false, reducedMotion = false
    private var width = -1.0, coarse = false, layout: Layout?, displayed = false, flightAt: Double?, flightFrom = 0.0,
        alpha = 0.0
    public init(links: [UILinkButton], menuLinks: [UILinkButton] = []) {
        self.links = links
        self.menuLinks = menuLinks
        menu = UIMenuState(
            menuLinks.map {
                UIMenuItem(
                    $0.id, $0.label.accessibilityLabel, enabled: $0.enabled && !$0.loading && $0.destination != nil)
            })
    }
    public var announcement: String { routeMessage }
    public var statusText: String {
        routeMessage.isEmpty ? "Real links: open in a new tab, copy the address, middle-click." : routeMessage
    }
    public var isAnimating: Bool { visible && !reducedMotion && flightAt != nil }
    public var nextDeadline: Double? { nil }
    public var menuOpacity: Double { alpha }
    public var menuMounted: Bool { displayed }
    @discardableResult public mutating func activate(
        _ id: String, at now: Double, activation: UILinkActivation = .primary, modifiers: UICompositeModifiers = [],
        childPreventedDefault: Bool = false
    ) -> UILinkEffect? {
        guard now.isFinite, now >= lastTime else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard let link = (links + menuLinks).first(where: { $0.id == id }),
            !menuLinks.contains(where: { $0.id == id }) || open,
            let effect = link.activate(activation, modifiers: modifiers, childPreventedDefault: childPreventedDefault)
        else { return nil }
        if case .route(let href) = effect {
            routeMessage = "Navigated to \(href) without a page load"
            layout = nil
        }
        // A router child prevents default. Slot then skips MenuItem's close
        // handler. Native/modified clicks leave default intact and close it.
        else if menuLinks.contains(where: { $0.id == id }), activation != .copyAddress {
            setOpen(false, at: now)
        }
        return effect
    }
    public mutating func setOpen(_ next: Bool, at now: Double) {
        guard now.isFinite, now >= lastTime, open != next, !next || !menuLinks.isEmpty else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        open = next
        if next {
            displayed = true
            menu = UIMenuState(
                menuLinks.map {
                    UIMenuItem(
                        $0.id, $0.label.accessibilityLabel, enabled: $0.enabled && !$0.loading && $0.destination != nil)
                })
        }
        flightFrom = alpha
        flightAt = visible && !reducedMotion ? now : nil
        if flightAt == nil {
            alpha = next ? 1 : 0
            displayed = next
        }
    }
    /// Escape restores trigger focus, while Tab closes and leaves the menu.
    /// Return value is a navigation effect only; host decides responder movement.
    @discardableResult public mutating func key(
        _ key: UICompositeKey, at now: Double, modifiers: UICompositeModifiers = []
    ) -> UILinkEffect? {
        guard now.isFinite, now >= lastTime else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if modifiers.reservesNavigation {
            if open, key == .enter, let index = menu.selection.first, menuLinks.indices.contains(index) {
                return activate(menuLinks[index].id, at: now, activation: .enter, modifiers: modifiers)
            }
            return nil
        }
        if !open {
            if [.up, .down, .enter, .space].contains(key) { setOpen(true, at: now) }
            return nil
        }
        switch key {
        case .escape, .tab: setOpen(false, at: now)
        case .up: menu.move(-1)
        case .down: menu.move(1)
        case .home: menu.move(0, last: false)
        case .end: menu.move(0, last: true)
        case .enter:
            if let index = menu.selection.first, menuLinks.indices.contains(index) {
                return activate(menuLinks[index].id, at: now, activation: .enter, modifiers: modifiers)
            }
        default: break  // Space does not activate a real anchor.
        }
        return nil
    }
    public mutating func focusMenu(_ id: String) {
        guard open, let index = menuLinks.firstIndex(where: { $0.id == id }) else { return }
        menu.highlight(index, level: 0)
    }
    public mutating func hoverMenu(_ id: String) { focusMenu(id) }
    public mutating func type(_ text: String, at now: Double) {
        guard open, now.isFinite, now >= lastTime else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        menu.type(text, at: now)
    }
    public mutating func outside(at now: Double) { setOpen(false, at: now) }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        guard let began = flightAt else { return }
        let p = !visible || reducedMotion ? 1 : min(1, max(0, (now - began) / (open ? 0.3 : 0.12)))
        alpha = flightFrom + ((open ? 1.0 : 0) - flightFrom) * (1 - pow(1 - p, 3))
        if p == 1 {
            flightAt = nil
            displayed = open
        }
    }
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        guard self.width != width || self.coarse != coarse || layout == nil else { return }
        self.width = width
        self.coarse = coarse
        let h = coarse ? 40.0 : 36
        var x = 0.0
        var y = 0.0
        var buttons: [Rect] = []
        func frame(_ w: Double) -> Rect {
            if x > 0, x + w > width {
                x = 0
                y += h + 8
            }
            let r = Rect(x, y, min(width, w), h)
            x += w + 8
            return r
        }
        for link in links {
            buttons.append(
                frame(
                    link.label.text.isEmpty
                        ? h : UIToolbarDrawing.width(link.label.text) + 24 + (link.label.icon == nil ? 0 : 20)))
        }
        let trigger = menuLinks.isEmpty ? Rect(0, 0, 0, 0) : frame(UIToolbarDrawing.width("Go to") + 48)
        let statusY = y + h + 10
        let lines = TextTypography.chunks(statusText, width: max(1, width), size: 12, mono: false).map(\.text)
        let statusHeight = Double(max(1, lines.count)) * 18
        layout = Layout(
            bounds: Rect(0, 0, width, statusY + statusHeight), buttons: buttons, trigger: trigger,
            status: Rect(0, statusY, width, statusHeight), statusLines: lines)
        layoutRevision += 1
    }
    public var contentHeight: Double { layout?.bounds.height ?? 0 }
    public func geometry(in bounds: Rect) -> Layout? {
        guard let g = layout, bounds.width == width else { return nil }
        func shift(_ r: Rect) -> Rect { Rect(bounds.x + r.x, bounds.y + r.y, r.width, r.height) }
        return Layout(
            bounds: shift(g.bounds), buttons: g.buttons.map(shift), trigger: shift(g.trigger), status: shift(g.status),
            statusLines: g.statusLines)
    }
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, viewport: Rect, focused: String? = nil, hovered: String? = nil,
        presses: [String: Double] = [:], hovers: [String: Double] = [:], includeMenu: Bool = true, into list: inout L
    ) {
        guard let g = geometry(in: bounds) else { return }
        for (index, link) in links.enumerated() {
            link.draw(
                in: g.buttons[index], focused: focused == link.id, hovered: hovered == link.id,
                pressProgress: presses[link.id], hoverProgress: hovers[link.id], into: &list)
        }
        if !menuLinks.isEmpty {
            let begin = list.hits.count
            UIControls.button(
                "Go to", in: g.trigger, variant: .ghost, state: focused == id + ".menu" ? .focused : .normal,
                icon: .chevronDown, action: .choose, value: id + ".menu", into: &list)
            if list.hits.count > begin {
                list.hits[begin].accessibility.role = .popup
                list.hits[begin].accessibility.expanded = open
                list.hits[begin].accessibility.help =
                    "Link menu. Up or Down opens; Escape closes and returns here; Tab leaves."
            }
        }
        for (i, line) in g.statusLines.enumerated() {
            list.text(line, g.status.x, g.status.y + Double(i) * 18, g.status.width, size: 12, ink: .muted)
        }
        let status = ControlRegion<L.Action>(
            g.status, .choose, id + ".status", accessibility: .init(label: statusText, role: .staticText, only: true))
        list.hits.append(status)
        if includeMenu { drawMenu(id: id, in: bounds, viewport: viewport, into: &list) }
    }
    /// Call after the card pass when embedding in a gallery, so the menu draws
    /// above later cards and is constrained by the actual readable viewport.
    public func drawMenu<L: ControlDrawing>(id: String, in bounds: Rect, viewport: Rect, into list: inout L) {
        guard displayed, let g = geometry(in: bounds) else { return }
        let anchor = Rect(g.trigger.x, g.trigger.y + g.trigger.height + 4 - 4 * (1 - alpha), 0, 0)
        let panel = UIMenuPanelLayout(
            items: menu.items, selected: menu.selection.first ?? 0, at: anchor, viewport: viewport, width: 180,
            minimumRowHeight: coarse ? 40 : 32)
        var menuList = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
        UIContextMenu.draw(
            menu.items, selected: menu.selection.first ?? 0, layout: panel, id: id + ".item", into: &menuList)
        for (index, link) in menuLinks.enumerated() where !link.enabled || link.loading || link.destination == nil {
            let disabled = ControlRegion<L.Action>(
                panel.rows[index], .choose, link.id,
                accessibility: .init(
                    label: link.label.accessibilityLabel, role: .menuItem, url: link.destination, enabled: false,
                    only: true))
            menuList.hits.append(disabled)
        }
        let center = UIChartVertex(panel.rect.x + panel.rect.width / 2, panel.rect.y)
        let scale = 0.97 + 0.03 * alpha
        func rect(_ r: Rect) -> Rect {
            Rect(
                center.x + (r.x - center.x) * scale, center.y + (r.y - center.y) * scale, r.width * scale,
                r.height * scale)
        }
        list.commands += menuList.commands.map {
            $0.mapRects(
                rect, point: { .init(center.x + ($0.x - center.x) * scale, center.y + ($0.y - center.y) * scale) },
                length: { $0 * scale }
            ).opacity(alpha)
        }
        if open {
            for var hit in menuList.hits {
                hit.rect = rect(hit.rect)
                if let index = Int(hit.value.split(separator: ".").last ?? ""), menuLinks.indices.contains(index) {
                    hit.value = menuLinks[index].id
                    hit.accessibility.url = menuLinks[index].destination
                    hit.accessibility.help = menuLinks[index].accessibilityHelp
                }
                list.hits.append(hit)
            }
        }
    }
}
