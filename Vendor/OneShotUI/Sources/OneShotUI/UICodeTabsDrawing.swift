import Foundation

extension UICodeTabs {
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        let g = layout(in: rect)
        guard g.bounds.width > 0, g.bounds.height > 0, let selected = selectedIndex else { return }
        let first = list.hits.count
        list.commands.append(.clipRounded(g.bounds, 8))
        list.commands.append(.rounded(g.bounds, 8, .raised.opacity(0.45)))
        list.fill(g.header, .panel)
        list.commands.append(
            .line(
                g.header.x, g.header.y + g.header.height, g.header.x + g.header.width, g.header.y + g.header.height, 1,
                .line))
        let tablist = ControlRegion<L.Action>(
            g.tabsViewport, .choose, id + ".tablist",
            accessibility: .init(
                label: "Example language", role: .group, only: true,
                activeDescendantID: tabID(tabs[selected].label, id: id)))
        list.hits.append(tablist)
        list.commands.append(.clip(g.tabsViewport))
        for (index, tab) in tabs.enumerated() where g.tabs.indices.contains(index) {
            let trigger = g.tabs[index]
            let hit = trigger.clipped(to: g.tabsViewport)
            let target = tabID(tab.label, id: id)
            let visible = hit.width > 0 && hit.height > 0
            if visible, hovered == target { list.fill(trigger, .text.opacity(0.035)) }
            if visible {
                list.commands.append(.centerText(trigger, tab.label, 12, index == selected ? .text : .muted, false))
            }
            if visible, focused == target { UIControls.focus(trigger.inset(2), state: .focused, into: &list) }
            let region = ControlRegion<L.Action>(
                visible ? hit : g.tabsViewport, .choose, target,
                accessibility: .init(
                    label: tab.label, parentID: id + ".tablist", role: .tab, checked: index == selected, only: !visible,
                    controlsID: id + ".panel", positionInSet: index + 1, setSize: tabs.count), keyboardID: target)
            list.hits.append(region)
        }
        if let indicator = navigation.indicatorRect {
            list.fill(
                Rect(
                    g.tabsViewport.x + indicator.x - navigation.scrollOffset, g.header.y + g.header.height - 2,
                    indicator.width, 2), .text)
        }
        list.commands.append(.unclip)
        // Source ScrollEdges overlays communicate overflow without reserving a
        // chooser button or shrinking the authored tab labels.
        let fadeWidth = min(16, g.tabsViewport.width / 2)
        if navigation.leadingFade > 0, fadeWidth > 0 {
            list.commands.append(
                .linearGradient(
                    Rect(g.tabsViewport.x, g.tabsViewport.y, fadeWidth, g.tabsViewport.height), .init(0, 0),
                    .init(1, 0), [.init(0, .panel.opacity(navigation.leadingFade)), .init(1, .panel.opacity(0))]))
        }
        if navigation.trailingFade > 0, fadeWidth > 0 {
            list.commands.append(
                .linearGradient(
                    Rect(
                        g.tabsViewport.x + g.tabsViewport.width - fadeWidth, g.tabsViewport.y, fadeWidth,
                        g.tabsViewport.height), .init(0, 0), .init(1, 0),
                    [.init(0, .panel.opacity(0)), .init(1, .panel.opacity(navigation.trailingFade))]))
        }
        let copyID = id + ".copy"
        let label =
            feedback == .copied
            ? UIStrings.Status.copied : (feedback == .failed ? UIStrings.Status.copyFailed : UIStrings.Action.copy)
        let state: UIControls.State = focused == copyID ? .focused : (hovered == copyID ? .hovered : .normal)
        UIControls.button(
            "", in: g.copy, variant: .ghost, state: state, action: .choose, value: copyID, accessibilityLabel: label,
            into: &list)
        if let i = list.hits.indices.last, list.hits[i].value == copyID {
            list.hits[i].accessibility.busy = pendingCopy != nil
            list.hits[i].keyboardID = copyID
        }
        list.commands.append(.clip(g.copy))
        let ink: Ink = feedback == .copied ? .success : (feedback == .failed ? .danger : .muted)
        let icon: IconName = feedback == .copied ? .check : (feedback == .failed ? .warning : .copy)
        let size = 14 * feedbackScale
        let iconX = g.compact ? g.copy.x + g.copy.width / 2 : g.copy.x + 15
        list.commands.append(
            .icon(Rect(iconX - size / 2, g.copy.y + (g.copy.height - size) / 2, size, size), icon, ink))
        if !g.compact {
            list.text(
                label, g.copy.x + 28, g.copy.y + (g.copy.height - 19) / 2, max(0, g.copy.width - 32), size: 12, ink: ink
            )
        }
        list.commands.append(.unclip)
        let viewport = g.code
        if viewport.width > 0, viewport.height > 0 {
            let rows = prepared[selected].rows
            let offsetX = min(g.maximumCodeScrollX, max(0, scrollX))
            let offsetY = min(g.maximumCodeScrollY, max(0, scrollY))
            let scrolls = g.maximumCodeScrollX > 1 || g.maximumCodeScrollY > 1
            let panel = ControlRegion<L.Action>(
                viewport, .choose, id + ".panel",
                accessibility: .init(label: tabs[selected].label, parentID: id, role: .group, only: true))
            list.hits.append(panel)
            var code = ControlRegion<L.Action>(
                viewport, .choose, id + ".code",
                accessibility: .init(
                    label: tabs[selected].label + " example" + (scrolls ? ", scrolls" : "") + "\n"
                        + tabs[selected].code, parentID: id + ".panel", role: scrolls ? .group : .staticText,
                    only: !scrolls), keyboardID: id + ".code")
            if scrolls {
                code.accessibility.help = "Scroll to read the code. Arrow keys scroll in the indicated direction."
            }
            list.hits.append(code)
            list.commands.append(.clip(viewport))
            let lo = min(
                rows.count, max(0, Int(min(Double(rows.count), floor(max(0, offsetY - 10 - panelY) / Self.lineHeight))))
            )
            let hi = min(
                rows.count,
                max(
                    lo,
                    Int(min(Double(rows.count), ceil((offsetY + viewport.height + abs(panelY)) / Self.lineHeight))) + 1)
            )
            if lo < hi {
                for index in lo..<hi {
                    let row = rows[index]
                    let y = viewport.y + 10 + Double(index) * Self.lineHeight - offsetY + panelY
                    list.commands.append(
                        .rightText(
                            Rect(viewport.x - offsetX, y, 30, Self.lineHeight), String(index + 1), 12,
                            .muted.opacity(panelOpacity), true))
                    list.commands.append(
                        .styledText(
                            Rect(
                                viewport.x + 46 - offsetX, y, max(row.width + 1, max(0, viewport.width - 58)),
                                Self.lineHeight),
                            row.runs.map { .init($0.text, $0.ink.opacity(panelOpacity), style: $0.style) }, 12, true))
                }
            }
            if focused == id + ".code", scrolls { UIControls.focus(viewport.inset(2), state: .focused, into: &list) }
            list.commands.append(.unclip)
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.bounds.inset(0.5), 8, 1, .line))
        UIFeedbackText.clipHits(from: first, to: g.bounds, into: &list)
    }
}
