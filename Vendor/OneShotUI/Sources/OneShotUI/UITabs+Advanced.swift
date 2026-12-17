import Foundation

public enum UIAdvancedTabIcon: Sendable {
    case profile, billing
    case icon(IconName)
}
extension UITabs {
    /// A scrolling strip with roving focus, disabled tabs, accessories and edge fades.
    public static func drawAdvanced<List: ControlDrawing>(
        _ tabs: [UITab], navigation: UITabNavigation, layout: UITabStripLayout, id: String,
        label: String, parentID: String? = nil, icons: [String: UIAdvancedTabIcon] = [:],
        hoveredID: String? = nil, focusedID: String? = nil, into list: inout List
    ) {
        guard layout.frame.width > 0, layout.frame.height > 0 else { return }
        var group = ControlRegion<List.Action>(
            layout.frame, .choose, id + ".list",
            accessibility: .init(
                label: label,
                role: .group))
        group.accessibility.only = true
        group.accessibility.parentID = parentID
        group.accessibility.help =
            (layout.vertical ? "Vertical" : "Horizontal") + " tab list. "
            + (layout.vertical ? "Up and Down" : "Left and Right")
            + " move; Home and End jump; Enter or Space activate."
        list.hits.append(group)
        let position = navigation.indicatorRect.map { layout.vertical ? $0.y : $0.x }
        let first = list.hits.count
        drawStrip(
            tabs, selectedID: navigation.selectedID, layout: layout, selectionPosition: position,
            hoveredID: hoveredID, focusedID: focusedID, selectAction: .choose, closeAction: .reset,
            overflowAction: .toggle, overflowValue: id + ".overflow", navigation: navigation, icons: icons,
            into: &list)
        var visibleTabs: [String: ControlRegion<List.Action>] = [:]
        var accessories: [ControlRegion<List.Action>] = []
        for var hit in list.hits[first...] {
            if hit.accessibility.role == .tab {
                visibleTabs[hit.value] = hit
                continue
            }
            if hit.accessibility.role != .popup {
                hit.accessibility.enabled = !navigation.disabled.contains(hit.value)
                hit.value = id + ".close." + hit.value
            }
            hit.keyboardID = hit.value
            hit.accessibility.parentID = id + ".list"
            accessories.append(hit)
        }
        list.hits.removeSubrange(first...)
        // Accessibility follows source order even when only a middle subset
        // of triggers is painted and participates in pointer hit testing.
        for (index, tab) in tabs.enumerated() {
            if var hit = visibleTabs[tab.id] {
                hit.value = id + ".tab." + tab.id
                hit.keyboardID = hit.value
                hit.accessibility.parentID = id + ".list"
                hit.accessibility.enabled = !navigation.disabled.contains(tab.id)
                hit.accessibility.help =
                    (tab.id == navigation.tabStopID ? "Tab stop. " : "")
                    + (navigation.activation == .manual
                        ? "Manual activation: arrows move focus; Enter or Space selects."
                        : "Arrows move focus and selection.")
                list.hits.append(hit)
            } else {
                var hit = ControlRegion<List.Action>(
                    Rect(layout.viewport.x, layout.viewport.y, 0, 0), .choose,
                    id + ".tab." + tab.id,
                    accessibility: .init(
                        label: "Open " + tab.title + ", tab \(index+1) of \(tabs.count)"
                            + (tab.id == navigation.selectedID ? ", selected" : ""),
                        role: .tab, checked: tab.id == navigation.selectedID))
                hit.keyboardID = hit.value
                hit.accessibility.parentID = id + ".list"
                hit.accessibility.only = true
                hit.accessibility.enabled = !navigation.disabled.contains(tab.id)
                hit.accessibility.help =
                    "Outside the visible scroll region. Activating reveals this tab."
                list.hits.append(hit)
            }
        }
        list.hits.append(contentsOf: accessories)
        if layout.compact { return }
        list.commands.append(.clip(layout.viewport))
        for i in layout.visibleRange where tabs.indices.contains(i) {
            let tab = tabs[i]
            guard let icon = icons[tab.id] else { continue }
            let row = layout.row(i)
            let rect = Rect(row.x + 10, row.y + (row.height - 14) / 2, 14, 14)
            let ink: Ink = navigation.disabled.contains(tab.id) ? .muted.opacity(0.5) : .muted
            switch icon {
            case .icon(let name): list.commands.append(.icon(rect, name, ink))
            case .billing:
                list.commands.append(.roundedStroke(Rect(rect.x, rect.y + 2, 14, 10), 2, 1.2, ink))
                list.commands.append(
                    .line(rect.x + 1, rect.y + 5, rect.x + 13, rect.y + 5, 1.2, ink))
            case .profile:
                list.commands.append(
                    .arc(Rect(rect.x + 4, rect.y, 6, 6), 0, 2 * Double.pi, 1.2, ink))
                list.commands.append(
                    .arc(Rect(rect.x + 1, rect.y + 7, 12, 11), Double.pi, 2 * Double.pi, 1.2, ink))
            }
        }
        list.commands.append(.unclip)
        if !layout.vertical {
            list.commands.append(
                .line(
                    layout.viewport.x, layout.viewport.y + layout.viewport.height - 0.5,
                    layout.viewport.x + layout.viewport.width,
                    layout.viewport.y + layout.viewport.height - 0.5, 1, .line))
            let fadeWidth = min(20, layout.viewport.width / 2)
            for step in 0..<16 {
                let f = Double(step) / 16
                let alpha = (1 - f) * 0.97
                let w = fadeWidth / 16 + 0.2
                if navigation.leadingFade > 0 {
                    list.commands.append(
                        .fill(
                            Rect(
                                layout.viewport.x + fadeWidth * f, layout.viewport.y, w,
                                layout.viewport.height),
                            .panel.opacity(alpha * navigation.leadingFade)))
                }
                if navigation.trailingFade > 0 {
                    list.commands.append(
                        .fill(
                            Rect(
                                layout.viewport.x + layout.viewport.width - fadeWidth * f - w,
                                layout.viewport.y, w, layout.viewport.height),
                            .panel.opacity(alpha * navigation.trailingFade)))
                }
            }
        } else {
            list.commands.append(
                .line(
                    layout.viewport.x + layout.viewport.width, layout.viewport.y,
                    layout.viewport.x + layout.viewport.width,
                    layout.viewport.y + layout.viewport.height, 1, .line))
        }
    }
}
