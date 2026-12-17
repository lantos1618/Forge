import Foundation

extension UICollapsibleSidebar {
    public struct Row: Sendable, Equatable {
        public let id: String, item: Item?, heading: String?, bounds, hit: Rect
    }
    public struct Layout: Sendable, Equatable {
        public let frame, sidebar, main, content, toggle, toggleHit, footer, indicator: Rect
        public let rows: [Row], narrow, overlay: Bool, labelOpacity, shieldOpacity: Double
    }
    public struct Tooltip: Sendable, Equatable {
        public let owner, text: String, bounds: Rect, side: UIFloatingSide
        public let opacity, offsetX, offsetY: Double
    }
}

extension UICollapsibleSidebar {
    mutating func rebuild() {
        guard !disposed else { return }
        let sideWidth = min(bounds.width, max(0, widthMotion.value))
        let side = Rect(bounds.x, bounds.y, sideWidth, bounds.height)
        let mainLeft = min(bounds.width, narrow ? 60 : sideWidth)
        let main = Rect(bounds.x + mainLeft, bounds.y, max(0, bounds.width - mainLeft), bounds.height)
        let content = main.inset(16)
        let toggle = Rect(side.x + max(10, side.width - 46), side.y + 12, 32, 32)
        let footerH = user == nil ? 0.0 : 49.0
        let footer = Rect(side.x + 10, side.y + max(0, side.height - 10 - footerH), max(0, side.width - 20), footerH)
        let navClip = Rect(
            side.x, side.y + 58, side.width,
            max(0, (user == nil ? side.y + side.height - 10 : footer.y - 6) - (side.y + 58)))
        var rows: [Row] = []
        var y = side.y + 58
        for (index, entry) in entries.enumerated() {
            switch entry {
            case .heading(let text):
                let box = Rect(side.x + 10, y, max(0, side.width - 20), 29)
                rows.append(
                    Row(
                        id: prefix + ".heading.\(index)", item: nil, heading: text, bounds: box,
                        hit: Rect(box.x, box.y, 0, 0)))
                y += 29
            case .item(let item):
                let box = Rect(side.x + 10, y, max(0, side.width - 20), coarse ? 36 : 32)
                let hit = box.clipped(to: navClip).clipped(to: viewport)
                rows.append(Row(id: prefix + ".item." + item.value, item: item, heading: nil, bounds: box, hit: hit))
                y += box.height + 2
            }
        }
        layout = Layout(
            frame: bounds, sidebar: side, main: main, content: content, toggle: toggle,
            toggleHit: toggle.clipped(to: side).clipped(to: viewport), footer: footer,
            indicator: Rect(side.x + 10, side.y + indicatorMotion.value, max(0, side.width - 20), coarse ? 36 : 32),
            rows: rows, narrow: narrow, overlay: narrow && !collapsed, labelOpacity: min(1, max(0, labelMotion.value)),
            shieldOpacity: shieldMotion.value)
        panel = Panel(item: presented, bounds: content, opacity: panelOpacity, offsetY: panelOffset)
        relayoutTooltip(at: lastTime)
    }
    struct TooltipMotion: Sendable {
        let at, duration, fromAlpha, toAlpha, fromX, fromY, toX, toY: Double, showing: Bool
    }
    mutating func updateTooltip(at time: Double) {
        let owner = [hoveredID, focusedID].compactMap { $0 }.first { candidate in
            guard visible, let g = layout else { return false }
            if candidate == prefix + ".toggle" { return !coarse && g.toggleHit.width > 0 && g.toggleHit.height > 0 }
            return collapsed
                && g.rows.contains(where: {
                    $0.id == candidate && $0.item != nil && $0.hit.width > 0 && $0.hit.height > 0
                })
        }
        guard tooltipOwner != owner else { return }
        if let tip = tooltip { animateTooltip(tip, to: tip, showing: false, at: time) }
        tooltipOwner = owner
        tooltipDue = owner.map { time + ($0 == prefix + ".toggle" ? 0.3 : 0.08) }
    }
    func tooltipGeometry(for owner: String) -> Tooltip? {
        guard visible, let g = layout else { return nil }
        let text: String
        let anchor: Rect
        let wanted: UIFloatingSide
        if owner == prefix + ".toggle" {
            text = (collapsed ? "Expand" : "Collapse") + (hotkey.map { " " + $0 } ?? "")
            anchor = g.toggle
            wanted = collapsed ? .right : .bottom
        } else if let row = g.rows.first(where: { $0.id == owner }), let item = row.item {
            text = item.label
            anchor = row.bounds
            wanted = .right
        } else {
            return nil
        }
        let v = viewport.inset(8)
        let width = min(v.width, max(28, ceil(UIToolbarDrawing.width(text, size: 12)) + 16))
        let height = min(24, v.height)
        let gap = wanted == .bottom ? 6.0 : 8.0
        let vertical = wanted == .bottom || wanted == .top
        let opposite: UIFloatingSide =
            switch wanted {
            case .top: .bottom
            case .bottom: .top
            case .left: .right
            case .right: .left
            }
        func room(_ side: UIFloatingSide) -> Double {
            switch side {
            case .top: anchor.y - v.y
            case .bottom: v.y + v.height - anchor.y - anchor.height
            case .left: anchor.x - v.x
            case .right: v.x + v.width - anchor.x - anchor.width
            }
        }
        let need = (vertical ? height : width) + gap
        let here = need <= room(wanted)
        let there = need <= room(opposite)
        let side = here ? wanted : (there || room(opposite) > room(wanted) ? opposite : wanted)
        let x =
            vertical
            ? min(max(v.x, anchor.x + (anchor.width - width) / 2), v.x + max(0, v.width - width))
            : (side == .right ? anchor.x + anchor.width + gap : anchor.x - gap - width)
        let y =
            vertical
            ? (side == .bottom ? anchor.y + anchor.height + gap : anchor.y - gap - height)
            : min(max(v.y, anchor.y + (anchor.height - height) / 2), v.y + max(0, v.height - height))
        return Tooltip(
            owner: owner, text: text, bounds: Rect(x, y, width, height), side: side, opacity: 0, offsetX: 0, offsetY: 0)
    }
    func tooltipHiddenOffset(_ side: UIFloatingSide) -> (Double, Double) {
        guard !reducedMotion else { return (0, 0) }
        switch side {
        case .right: return (-4, 0)
        case .left: return (4, 0)
        case .bottom: return (0, -3)
        case .top: return (0, 3)
        }
    }
    mutating func animateTooltip(
        _ from: Tooltip, to target: Tooltip, showing: Bool, at time: Double, duration: Double? = nil
    ) {
        let hidden = tooltipHiddenOffset(target.side)
        let x = reducedMotion ? 0 : from.offsetX + (from.bounds.x - target.bounds.x)
        let y = reducedMotion ? 0 : from.offsetY + (from.bounds.y - target.bounds.y)
        tooltip = Tooltip(
            owner: target.owner, text: target.text, bounds: target.bounds, side: target.side, opacity: from.opacity,
            offsetX: x, offsetY: y)
        tooltipMotion = TooltipMotion(
            at: time, duration: duration ?? (reducedMotion ? (showing ? 0.15 : 0.1) : 0.12), fromAlpha: from.opacity,
            toAlpha: showing ? 1 : 0, fromX: x, fromY: y, toX: showing ? 0 : hidden.0, toY: showing ? 0 : hidden.1,
            showing: showing)
    }
    mutating func showTooltip(at time: Double) {
        guard let owner = tooltipOwner, let target = tooltipGeometry(for: owner) else { return }
        let hidden = tooltipHiddenOffset(target.side)
        let from =
            tooltip
            ?? Tooltip(
                owner: target.owner, text: target.text, bounds: target.bounds, side: target.side, opacity: 0,
                offsetX: hidden.0, offsetY: hidden.1)
        animateTooltip(from, to: target, showing: true, at: time)
    }
    mutating func relayoutTooltip(at time: Double) {
        guard let tip = tooltip, let target = tooltipGeometry(for: tip.owner) else { return }
        guard tip.bounds != target.bounds || tip.side != target.side || tip.text != target.text else { return }
        let showing = tooltipMotion?.showing ?? (tooltipOwner == tip.owner)
        let remaining = tooltipMotion.map { max(0.001, $0.at + $0.duration - time) }
        animateTooltip(tip, to: target, showing: showing, at: time, duration: remaining)
    }
    mutating func sampleTooltip(at time: Double) {
        guard let m = tooltipMotion, let tip = tooltip else { return }
        if !visible {
            tooltip = nil
            tooltipMotion = nil
            return
        }
        let p = min(1, max(0, (time - m.at) / m.duration))
        let e = reducedMotion ? p : Self.bezier(p, x1: m.showing ? 0 : 0.4, x2: m.showing ? 0.58 : 1)
        tooltip = Tooltip(
            owner: tip.owner, text: tip.text, bounds: tip.bounds, side: tip.side,
            opacity: m.fromAlpha + (m.toAlpha - m.fromAlpha) * e,
            offsetX: reducedMotion ? 0 : m.fromX + (m.toX - m.fromX) * e,
            offsetY: reducedMotion ? 0 : m.fromY + (m.toY - m.fromY) * e)
        if p >= 1 {
            tooltipMotion = nil
            if !m.showing { tooltip = nil }
        }
    }
}
