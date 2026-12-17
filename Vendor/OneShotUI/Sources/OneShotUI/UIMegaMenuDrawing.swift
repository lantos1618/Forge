import Foundation

extension UIMegaMenu {
    public func draw<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        guard visible, bounds.width > 0, bounds.height > 0 else { return }
        let focused = focused ?? self.focused
        let hovered = hovered ?? self.hovered
        let first = list.hits.count
        let container = ControlRegion<L.Action>(
            bounds, .choose, id, accessibility: .init(label: "Main navigation", role: .group, only: true))
        list.hits.append(container)
        list.commands.append(.clipRounded(bounds, 10))
        list.commands.append(.rounded(bounds, 10, .background))
        let header = Rect(bounds.x, bounds.y, bounds.width, 56)
        let children = Rect(bounds.x, bounds.y + 56, bounds.width, max(0, bounds.height - 56))
        if !underlay.isEmpty {
            list.commands.append(.clip(children))
            appendLayer(
                underlay, key: "underlay", width: bounds.width, height: max(1, bounds.height - 56),
                destination: children, opacity: 1, into: &list)
            list.commands.append(.unclip)
        }
        list.commands.append(.fill(header, .panel))
        list.commands.append(.line(header.x, header.y + 56, header.x + header.width, header.y + 56, 1, .line))
        if viewport.width >= 640 {
            if let brand {
                appendLayer(
                    brand.commands, key: "brand", width: brand.width, height: 36,
                    destination: Rect(bounds.x + 16, bounds.y + 10, brand.width, 36), opacity: 1, into: &list)
            }
            if let actions {
                appendLayer(
                    actions.commands, key: "actions", width: actions.width, height: 36,
                    destination: Rect(bounds.x + bounds.width - 16 - actions.width, bounds.y + 10, actions.width, 36),
                    opacity: 1, into: &list)
            }
            for key in orderedActionIDs {
                guard let rect = rect(for: .action(key)) else { continue }
                let hit = ControlRegion<L.Action>(
                    rect, .choose, id(for: .action(key)), accessibility: .init(label: key, parentID: id, role: .button))
                list.hits.append(hit)
                if focused == hit.value { UIControls.focus(rect, state: .focused, into: &list) }
            }
        }
        list.commands.append(.clip(navRect))
        for (index, item) in items.enumerated() where topRects.indices.contains(index) {
            let rect = topRects[index]
            let value = id(for: .top(index))
            let selected = current == index
            let selection = min(1, max(0, topMotion[item.id + ".selected"]?.value ?? (selected ? 1 : 0)))
            let hover = min(1, max(0, topMotion[item.id + ".hover"]?.value ?? (hovered == value ? 1 : 0)))
            let foreground = max(selection, hover)
            if selection > 0 || hover > 0 {
                list.commands.append(.rounded(rect, 7, .raised.opacity(max(selection, hover * 0.5))))
            }
            if focused == value { UIControls.focus(rect.inset(1), state: .focused, into: &list) }
            let labelRect = Rect(
                rect.x + 12, rect.y + (rect.height - 20) / 2, max(0, rect.width - 24 - (item.panel == nil ? 0 : 16)), 20
            )
            list.commands.append(.text(labelRect, item.label, 13, .muted, false))
            if foreground > 0 {
                list.commands.append(.text(labelRect, item.label, 13, .text.opacity(foreground), false))
            }
            if item.panel != nil {
                list.commands.append(
                    .rotatedIcon(
                        Rect(rect.x + rect.width - 24, rect.y + (rect.height - 12) / 2, 12, 12), .chevronDown,
                        .muted.opacity(0.6), selection * .pi))
            }
            let clipped = rect.clipped(to: navRect)
            guard clipped.width > 0, clipped.height > 0 else { continue }
            var hit = ControlRegion<L.Action>(
                clipped, .choose, value,
                accessibility: .init(
                    label: item.label, parentID: id, role: item.panel == nil ? .link : .button,
                    controlsID: item.panel == nil ? nil : id + ".panel", expanded: item.panel == nil ? nil : selected))
            if let href = item.href {
                hit.accessibility.url = UILinkButton(value, .init(item.label), href: href).destination
            }
            if item.panel == nil { hit.accessibility.enabled = hit.accessibility.url != nil }
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        if let shown, let prepared = content[shown], panelRect.width > 0, panelRect.height > 0 {
            let alpha = opacity
            let scale = 0.98 + 0.02 * alpha
            let drop = -4 * (1 - alpha)
            let present = Rect(
                panelRect.x + panelRect.width * (1 - scale) / 2, panelRect.y + drop, panelRect.width * scale,
                panelRect.height * scale)
            list.commands.append(
                .rounded(Rect(present.x, present.y + 3, present.width, present.height), 10, .text.opacity(0.08 * alpha))
            )
            list.commands.append(.backdrop(present, 10, alpha))
            list.commands.append(.rounded(present, 10, .panel.opacity(alpha)))
            list.commands.append(.roundedStroke(present.inset(0.5), 10, 1, .line.opacity(alpha)))
            list.commands.append(.clipRounded(present, 10))
            if current != nil {
                let region = ControlRegion<L.Action>(
                    present, .choose, id + ".panel",
                    accessibility: .init(label: items[current!].label, parentID: id, role: .group, only: true))
                list.hits.append(region)
                for link in prepared.links {
                    let value = id(for: .link(shown, link.id))
                    let rect = Rect(
                        panelRect.x + 16 + slide + link.rect.x, panelRect.y + 16 + link.rect.y - panelScroll,
                        link.rect.width, link.rect.height)
                    if focused == value || hovered == value {
                        list.commands.append(.rounded(rect, 7, .raised.opacity(alpha)))
                        if focused == value { UIControls.focus(rect.inset(1), state: .focused, into: &list) }
                    }
                    let clipped = rect.clipped(to: present)
                    guard clipped.width > 0, clipped.height > 0 else { continue }
                    var hit = ControlRegion<L.Action>(
                        clipped, .choose, value,
                        accessibility: .init(
                            label: link.label, parentID: id + ".panel", role: .link,
                            url: UILinkButton(value, .init(link.label), href: link.href).destination))
                    hit.accessibility.enabled = hit.accessibility.url != nil
                    list.hits.append(hit)
                }
            }
            if let outgoing, let old = content[outgoing.index] {
                let t = min(1, max(0, (lastTime - outgoing.at) / 0.2))
                let offset = -direction * 40 * UIFeedbackCurve.soft.value(t)
                appendPanel(
                    old, index: outgoing.index, shift: outgoing.offset + offset, opacity: alpha * (1 - t), into: &list)
            }
            appendPanel(prepared, index: shown, shift: slide, opacity: alpha, into: &list)
            list.commands.append(.unclip)
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(bounds.inset(0.5), 10, 1, .line))
        UIFeedbackText.clipHits(from: first, to: bounds.clipped(to: viewport), into: &list)
    }
    private func appendPanel<L: ControlDrawing>(
        _ content: Content, index: Int, shift: Double, opacity: Double, into list: inout L
    ) {
        guard content.width > 0, content.height > 0, opacity > 0 else { return }
        let layer = UIDrawingLayer(
            id: id + ".panel.content." + items[index].id, revision: contentRevisions[index] ?? 0, width: content.width,
            height: content.height,
            in: Rect(panelRect.x + 16 + shift, panelRect.y + 16 - panelScroll, content.width, content.height),
            opacity: opacity, commands: content.commands)
        list.commands.append(.layer(layer))
    }
    private func appendLayer<L: ControlDrawing>(
        _ commands: [DrawCommand], key: String, width: Double, height: Double, destination: Rect, opacity: Double,
        into list: inout L
    ) {
        guard width > 0, height > 0, destination.width > 0, destination.height > 0 else { return }
        // Payload identity is prepared only when caller-owned chrome changes.
        let revision = chromeRevision(for: key)
        list.commands.append(
            .layer(
                .init(
                    id: id + "." + key, revision: revision, width: width, height: height, in: destination,
                    opacity: opacity, commands: commands)))
    }
    private func chromeRevision(for key: String) -> UInt64 { chromeRevisions[key] ?? 0 }
}
