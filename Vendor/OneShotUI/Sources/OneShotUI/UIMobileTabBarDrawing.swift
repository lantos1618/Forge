import Foundation

extension UIMobileTabBar {
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        let g = layout(in: rect)
        guard g.bounds.width > 0, g.bounds.height > 0 else { return }
        let firstHit = list.hits.count
        list.commands.append(.backdrop(g.bounds, 0, 12))
        list.fill(g.bounds, .panel.opacity(0.92))
        list.commands.append(.line(g.bounds.x, g.bounds.y, g.bounds.x + g.bounds.width, g.bounds.y, 1, .line))
        let group = ControlRegion<L.Action>(
            g.bounds, .choose, id, accessibility: .init(label: "Tabs", role: .group, only: true))
        list.hits.append(group)
        if let indicator = g.indicator { list.commands.append(.rounded(indicator, 2, .accent)) }
        for (index, item) in items.enumerated() {
            let cell = g.tabs[index]
            let target = tabID(item.value, id: id)
            let selected = item.value == value
            guard cell.width > 0, cell.height > 0 else { continue }
            let ink: Ink = selected ? .accent : (hovered == target ? .text.opacity(0.75) : .muted)
            let icon = Rect(
                cell.x + (cell.width - 20) / 2, cell.y + (cell.height - 37) / 2 + iconOffset(for: item.value), 20, 20)
            list.commands.append(.clip(cell))
            if let shape = item.icon { Self.drawIcon(shape, in: icon, ink: ink, into: &list) }
            list.commands.append(
                .centerText(
                    Rect(cell.x + 1, cell.y + (cell.height - 37) / 2 + 24, max(0, cell.width - 2), 14), item.label, 11,
                    ink, false))
            if let badge = badge(for: item.value) {
                let side = 18 * badge.scale
                let badgeWidth = max(18, Double(String(badge.count).count) * 7 + 8) * badge.scale
                let box = Rect(icon.x + 13 + (18 - badgeWidth) / 2, icon.y - 8 + (18 - side) / 2, badgeWidth, side)
                if side > 0 {
                    list.commands.append(.rounded(box, side / 2, .danger))
                    list.commands.append(.roundedStroke(box.inset(1), max(0, side / 2 - 1), 2, .panel))
                    list.commands.append(.centerText(box, String(badge.count), 11 * badge.scale, .panel, false))
                }
            }
            if focused == target { UIControls.focus(cell.inset(2), state: .focused, into: &list) }
            list.commands.append(.unclip)
            var hit = ControlRegion<L.Action>(
                cell, .choose, target,
                accessibility: .init(
                    label: item.label + (item.count > 0 ? ", \(item.count) new" : ""), parentID: id, role: .button,
                    enabled: true), keyboardID: target)
            // ControlRegion has no aria-current transport field. Native value
            // description exposes the exact current-page meaning without
            // changing these ordinary buttons into a roving tab widget.
            hit.accessibility.valueDescription = selected ? "Current page" : nil
            list.hits.append(hit)
        }
        if let action = g.action, action.width > 0, action.height > 0 {
            let target = actionID(id: id)
            list.commands.append(.ellipse(Rect(action.x, action.y + 6, 44, 44), Ink(0, 0, 0, 0.12)))
            list.commands.append(.ellipse(action, .accent))
            let side = 20 * actionScale
            let icon = Rect(action.x + (44 - side) / 2, action.y + (44 - side) / 2, side, side)
            list.commands.append(.rotatedIcon(icon, actionIcon, .onPrimary, actionRotation))
            if focused == target { UIControls.focus(action, state: .focused, into: &list) }
            let hit = ControlRegion<L.Action>(
                action, .choose, target,
                accessibility: .init(label: actionLabel, parentID: id, role: .button, enabled: true), keyboardID: target
            )
            list.hits.append(hit)
        }
        if !visible { list.hits.removeSubrange(firstHit..<list.hits.count) }
    }
    public static func drawIcon<L: ControlDrawing>(_ icon: Icon, in rect: Rect, ink: Ink, into list: inout L) {
        func line(_ x: Double, _ y: Double, _ xx: Double, _ yy: Double) {
            list.commands.append(
                .line(
                    rect.x + x * rect.width / 24, rect.y + y * rect.height / 24, rect.x + xx * rect.width / 24,
                    rect.y + yy * rect.height / 24, 1.7, ink))
        }
        switch icon {
        case .system(let icon): list.commands.append(.icon(rect, icon, ink))
        case .home:
            line(3, 10, 12, 3)
            line(12, 3, 21, 10)
            line(5, 9, 5, 21)
            line(5, 21, 9, 21)
            line(9, 21, 9, 14)
            line(9, 14, 15, 14)
            line(15, 14, 15, 21)
            line(15, 21, 19, 21)
            line(19, 21, 19, 9)
        case .inbox:
            line(3, 14, 7, 4)
            line(7, 4, 17, 4)
            line(17, 4, 21, 14)
            line(3, 14, 8, 14)
            line(8, 14, 10, 17)
            line(10, 17, 14, 17)
            line(14, 17, 16, 14)
            line(16, 14, 21, 14)
            line(3, 14, 3, 20)
            line(3, 20, 21, 20)
            line(21, 20, 21, 14)
        }
    }
}
