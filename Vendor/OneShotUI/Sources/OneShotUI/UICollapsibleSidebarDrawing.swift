import Foundation

extension UICollapsibleSidebar {
    /// The content callback can render any native controls for the presented
    /// page. During wait-mode exit it receives the old item, then the new item.
    /// Its bounds, opacity and vertical translation are supplied in Panel.
    public func draw<L: ControlDrawing>(
        id: String = "nav.sidebar", focused: String? = nil, hovered: String? = nil, into list: inout L,
        content: (Panel, inout L) -> Void = { _, _ in }
    ) {
        guard visible, !disposed, let g = layout, let panel else { return }
        let focus = focused ?? focusedID
        let hover = hovered ?? hoveredID
        let p = g.labelOpacity
        list.commands.append(.clipRounded(g.frame, 10))
        list.fill(g.frame, .background)
        let contentHitStart = list.hits.count
        list.commands.append(.clip(g.main))
        content(panel, &list)
        list.commands.append(.unclip)
        let appendedHits = Array(list.hits[contentHitStart...])
        list.hits.removeSubrange(contentHitStart..<list.hits.count)
        if panelPhase != .exiting {
            let clip = g.main.clipped(to: viewport)
            for var hit in appendedHits {
                hit.rect = hit.rect.clipped(to: clip)
                if hit.rect.width > 0, hit.rect.height > 0 { list.hits.append(hit) }
            }
        }
        if g.shieldOpacity > 0 { list.fill(g.frame, Ink(0, 0, 0, 0.25 * g.shieldOpacity)) }
        if g.overlay {
            let shield = ControlRegion<L.Action>(
                g.frame.clipped(to: viewport), .choose, id + ".outside",
                accessibility: .init(label: "Close sidebar", role: .button, hidden: true))
            list.hits.append(shield)
        }
        if g.overlay {
            list.commands.append(
                .linearGradient(
                    Rect(g.sidebar.x + g.sidebar.width, g.sidebar.y, 12, g.sidebar.height), .init(0, 0), .init(1, 0),
                    [.init(0, Ink(0, 0, 0, 0.15)), .init(1, Ink(0, 0, 0, 0))]))
        }
        list.commands.append(.clip(g.sidebar))
        list.fill(g.sidebar, .panel)
        list.commands.append(
            .line(
                g.sidebar.x + g.sidebar.width - 0.5, g.sidebar.y, g.sidebar.x + g.sidebar.width - 0.5,
                g.sidebar.y + g.sidebar.height, 1, .line))
        let nav = ControlRegion<L.Action>(
            g.sidebar.clipped(to: viewport), .choose, id + ".navigation",
            accessibility: .init(label: title.isEmpty ? "Sidebar" : title + " navigation", role: .group, only: true))
        list.hits.append(nav)
        if !title.isEmpty, p > 0 {
            let logo = Rect(g.sidebar.x + 14, g.sidebar.y + 17, 22 * p, 22)
            list.commands.append(.clipRounded(logo, 6))
            list.commands.append(
                .linearGradient(
                    logo, .init(0, 0), .init(1, 1), [.init(0, .accent.opacity(p)), .init(1, .syntaxNumber.opacity(p))]))
            list.commands.append(.unclip)
            list.commands.append(
                .styledText(
                    Rect(g.sidebar.x + 44, g.sidebar.y + 20, max(0, g.sidebar.width - 98), 23),
                    [.init(title, .text.opacity(p), style: .init(bold: true))], 14, false))
        }
        if hover == id + ".toggle" { list.commands.append(.rounded(g.toggle, 6, .raised)) }
        list.commands.append(.icon(g.toggle.inset(8), .panel, .muted))
        if focus == id + ".toggle" { list.commands.append(.roundedStroke(g.toggle.inset(1), 6, 1.5, .accent)) }
        if g.toggleHit.width > 0, g.toggleHit.height > 0 {
            let toggle = ControlRegion<L.Action>(
                g.toggleHit, .choose, id + ".toggle",
                accessibility: .init(
                    label: collapsed ? "Expand sidebar" : "Collapse sidebar", role: .button, keyShortcuts: hotkey,
                    controlsID: id + ".navigation", expanded: !collapsed), keyboardID: id + ".toggle")
            list.hits.append(toggle)
        }
        if g.rows.contains(where: { $0.item?.value == value }) {
            list.commands.append(.rounded(g.indicator, 6, .raised))
        }
        for row in g.rows {
            let r = row.bounds
            if let heading = row.heading {
                if p > 0 {
                    list.text(heading, r.x + 10, r.y + 10, max(0, r.width - 20), size: 11, ink: .muted.opacity(p))
                }
                let headingHit = r.clipped(to: g.sidebar).clipped(to: viewport)
                if !collapsed, headingHit.width > 0, headingHit.height > 0 {
                    let semantic = ControlRegion<L.Action>(
                        headingHit, .choose, row.id,
                        accessibility: .init(
                            label: heading, parentID: id + ".navigation", role: .staticText, only: true))
                    list.hits.append(semantic)
                }
                continue
            }
            guard let item = row.item else { continue }
            let selected = item.value == value
            let ink: Ink = selected ? .text : .muted
            if hover == row.id, !selected { list.commands.append(.rounded(r, 6, .raised.opacity(0.5))) }
            if focus == row.id { list.commands.append(.roundedStroke(r.inset(1), 6, 1.5, .accent)) }
            Self.drawIcon(item, in: Rect(r.x + 10, r.y + (r.height - 16) / 2, 16, 16), ink: ink, into: &list)
            let labelX = r.x + (item.icon == nil && item.symbol == nil ? 10 : 38)
            let count = item.count ?? 0
            let countWidth = count > 0 ? max(18, UIToolbarDrawing.width(String(count), size: 11) + 12) : 0
            let badgeWidth = count == 0 ? item.badge.map { UIToolbarDrawing.width($0, size: 11) + 12 } ?? 0 : 0
            list.text(
                item.label, labelX, r.y + (r.height - 20.8) / 2,
                max(
                    0,
                    r.x + r.width - 10 - labelX - max(countWidth, badgeWidth)
                        - (max(countWidth, badgeWidth) > 0 ? 6 : 0)), size: 13, ink: ink.opacity(p))
            if count > 0 {
                let badge = Rect(r.x + r.width - 10 - countWidth, r.y + (r.height - 18) / 2, countWidth, 18)
                list.commands.append(.rounded(badge, 9, .accent.opacity(p)))
                list.commands.append(.centerText(badge, String(count), 11, .onPrimary.opacity(p), true))
                if collapsed { list.commands.append(.ellipse(Rect(r.x + 26, r.y + 6, 6, 6), .accent)) }
            } else if count == 0, let badge = item.badge, !collapsed {
                let box = Rect(r.x + r.width - 10 - badgeWidth, r.y + (r.height - 18) / 2, badgeWidth, 18)
                list.commands.append(.rounded(box, 9, .raised))
                list.commands.append(.centerText(box, badge, 11, .muted, false))
            }
            if row.hit.width > 0, row.hit.height > 0 {
                let hit = ControlRegion<L.Action>(
                    row.hit, .choose, row.id,
                    accessibility: .init(
                        label: item.label, parentID: id + ".navigation", role: .button, checked: selected,
                        valueDescription: (selected ? "Current page" : "")
                            + (count > 0 ? (selected ? ", " : "") + "\(count) unread" : "")), keyboardID: row.id)
                list.hits.append(hit)
            }
        }
        if let user, g.footer.height > 0 {
            let r = g.footer
            list.commands.append(.line(r.x, r.y, r.x + r.width, r.y, 1, .line))
            let avatar = Rect(r.x + 2, r.y + 9, 30, 30)
            let initials = user.name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
            list.commands.append(.ellipse(avatar, .selected))
            list.commands.append(.centerText(avatar, initials, 11, .text, false))
            list.commands.append(
                .styledText(
                    Rect(r.x + 40, r.y + 9, max(0, r.width - 40), 18),
                    [.init(user.name, .text.opacity(p), style: .init(bold: true))], 12, false))
            if let detail = user.detail {
                list.text(detail, r.x + 40, r.y + 26, max(0, r.width - 40), size: 11, ink: .muted.opacity(p))
            }
            let semantic = ControlRegion<L.Action>(
                r.clipped(to: viewport), .choose, id + ".user",
                accessibility: .init(
                    label: user.name + (user.detail.map { ", " + $0 } ?? ""), role: .staticText, only: true))
            list.hits.append(semantic)
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.frame.inset(0.5), 10, 1, .line))
        let semanticRect = g.main.clipped(to: viewport)
        if semanticRect.width > 0, semanticRect.height > 0 {
            let section = ControlRegion<L.Action>(
                semanticRect, .choose, id + ".main",
                accessibility: .init(label: current?.label, role: .group, only: true))
            list.hits.append(section)
        }
    }
    /// Source navigation glyphs that have no shared system icon equivalent can
    /// still render through the portable command vocabulary.
    public static func drawIcon<L: ControlDrawing>(_ item: Item, in r: Rect, ink: Ink, into list: inout L) {
        guard let symbol = item.symbol else {
            if let icon = item.icon { list.commands.append(.icon(r, icon, ink)) }
            return
        }
        func line(_ x: Double, _ y: Double, _ a: Double, _ b: Double) -> DrawCommand {
            .line(
                r.x + x * r.width / 16, r.y + y * r.height / 16, r.x + a * r.width / 16, r.y + b * r.height / 16, 1.3,
                ink)
        }
        switch symbol {
        case .home:
            list.commands += [
                line(2, 7, 8, 2), line(8, 2, 14, 7), line(3.5, 6, 3.5, 14), line(12.5, 6, 12.5, 14),
                line(3.5, 14, 6.5, 14), line(9.5, 14, 12.5, 14), line(6.5, 14, 6.5, 10), line(6.5, 10, 9.5, 10),
                line(9.5, 10, 9.5, 14),
            ]
        case .inbox:
            list.commands += [
                line(2, 9, 4, 3), line(4, 3, 12, 3), line(12, 3, 14, 9), line(2, 9, 5.5, 9), line(5.5, 9, 6.5, 11),
                line(6.5, 11, 9.5, 11), line(9.5, 11, 10.5, 9), line(10.5, 9, 14, 9), line(2, 9, 2, 14),
                line(2, 14, 14, 14), line(14, 14, 14, 9),
            ]
        case .users:
            list.commands.append(
                .arc(
                    Rect(r.x + r.width * 0.25, r.y + r.height * 0.1, r.width * 0.36, r.height * 0.36), 0, 2 * Double.pi,
                    1.3, ink))
            list.commands.append(
                .arc(
                    Rect(r.x + r.width * 0.05, r.y + r.height * 0.58, r.width * 0.75, r.height * 0.6), Double.pi,
                    2 * Double.pi, 1.3, ink))
            list.commands += [line(12, 3, 14, 5), line(14, 5, 12, 7), line(12, 10, 15, 13)]
        }
    }
    /// Portal-style tooltip pass, drawn after sibling specimens by the host.
    public func drawOverlays<L: ControlDrawing>(into list: inout L) {
        guard visible, !disposed, let tooltip else { return }
        let r = Rect(
            tooltip.bounds.x + tooltip.offsetX, tooltip.bounds.y + tooltip.offsetY, tooltip.bounds.width,
            tooltip.bounds.height)
        list.commands.append(.rounded(r, 6, .text.opacity(tooltip.opacity)))
        list.commands.append(.centerText(r, tooltip.text, 12, .onPrimary.opacity(tooltip.opacity), false))
    }
}
