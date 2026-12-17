import Foundation

extension UIOrgChart {
    public func draw<L: ControlDrawing>(
        id: String = "orgchart", in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let p = prepared, let g = layout(in: bounds), bounds.width > 0 else { return }
        let first = list.hits.count
        list.commands.append(.clip(g.bounds))
        if p.coarse {
            let right = g.fitButton?.x ?? g.expandAll.x
            list.text(
                "Drag to pan · tap a count to fold a team", g.controls.x, g.controls.y + 7,
                max(0, right - g.controls.x - 8), size: 12, ink: .muted)
        }
        if let fitRect = g.fitButton {
            let value = self.id(for: .fit, id: id)
            UIControls.button(
                fit ? "Actual size" : "Fit to width", in: fitRect,
                state: focused == value ? .focused : hovered == value ? .hovered : .normal, action: .choose,
                value: value, into: &list)
            if let i = list.hits.indices.last {
                list.hits[i].accessibility.role = .toggleButton
                list.hits[i].accessibility.pressed = !fit
                list.hits[i].keyboardID = value
            }
        }
        let expandValue = self.id(for: .expandAll, id: id)
        UIControls.button(
            UIStrings.Action.expandAll, in: g.expandAll,
            state: !canExpandAll
                ? .disabled : focused == expandValue ? .focused : hovered == expandValue ? .hovered : .normal,
            action: .choose, value: expandValue, into: &list)
        if let i = list.hits.indices.last {
            list.hits[i].accessibility.enabled = canExpandAll
            list.hits[i].keyboardID = expandValue
        }
        list.commands.append(.rounded(g.canvas, 12, .background))
        list.commands.append(.clipRounded(g.viewport, 11))
        list.commands.append(
            .marks(
                p.dots.map { .init($0.x + g.viewport.x, $0.y + g.viewport.y, $0.size, opacity: $0.opacity) }, .circle,
                .line))
        let origin = UIChartVertex(g.viewport.x - scrollX, g.viewport.y - scrollY)
        let s = g.scale
        func point(_ a: UIChartVertex) -> UIChartVertex { .init(origin.x + a.x * s, origin.y + a.y * s) }
        let progress = connectorProgress
        if progress > 0 {
            for edge in p.connectors {
                let end = edge.length * progress
                for i in 1..<edge.points.count where edge.lengths[i - 1] < end {
                    let a = point(edge.points[i - 1])
                    let b = point(edge.points[i])
                    let span = edge.lengths[i] - edge.lengths[i - 1]
                    let t = span > 0 ? min(1, max(0, (end - edge.lengths[i - 1]) / span)) : 1
                    list.commands.append(.line(a.x, a.y, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, 1.5 * s, .line))
                }
            }
        }
        func node(_ i: Int) {
            let entry = entries[i]
            let label = p.labels[i]
            let key = entry.node.id
            let r = g.nodes[key]!
            let shown = p.placements[i].shown
            let opacity = poses.indices.contains(i) ? min(1, max(0, poses[i].opacity.value)) : (shown ? 1.0 : 0)
            let value = self.id(for: .node(key), id: id)
            let closed = self.closed.contains(key)
            let badge = g.badges[key]
            // Canonical glyph sizes never vary with an animated chart scale.
            // Include the badge/focus overflow below the54-unit source card.
            let destination = Rect(r.x, r.y, r.width, 74 * s)
            let intersection = destination.clipped(to: g.viewport)
            if opacity > 0, intersection.width > 0, intersection.height > 0 {
                var local = DrawingList<L.Action>(width: 170, height: 74)
                let card = Rect(0, 0, 170, 54)
                let avatar = Rect(12, 11, 32, 32)
                local.commands.append(.rounded(Rect(0, 1, 170, 54), 8, Ink(0, 0, 0, 0.05)))
                local.commands.append(.rounded(card, 8, .panel))
                local.commands.append(.roundedStroke(card.inset(0.5), 8, 1, .line))
                local.commands.append(.ellipse(avatar, .panel))
                local.commands.append(.ellipse(avatar, label.avatar.opacity(0.14)))
                local.commands.append(.centerText(avatar, label.initials, 12, label.avatar, false))
                local.commands.append(
                    .styledText(
                        Rect(54, 10, 104, 20.8), [StyledTextRun(label.name, .text, style: TextStyle(bold: true))], 13,
                        false))
                local.text(label.role, 54, 27, 104, size: 11, ink: .muted)
                if badge != nil {
                    let h = p.coarse ? 32.0 : 22
                    let localBadge = Rect(85 - label.badgeWidth / 2, 54 - h / 2, label.badgeWidth, h)
                    local.commands.append(.rounded(localBadge, h / 2, closed ? .text : .panel))
                    local.commands.append(
                        .roundedStroke(
                            localBadge.inset(0.5), h / 2, 1, closed ? .text : hovered == value ? .muted : .line))
                    if focused == value {
                        local.commands.append(.roundedStroke(localBadge.inset(-2), h / 2 + 2, 2, .accent))
                    }
                    let font = p.coarse ? 12.0 : 11
                    let textHeight = font * 1.6
                    local.commands.append(
                        .styledText(
                            Rect(
                                85 - label.badgeTextWidth / 2, localBadge.y + (h - textHeight) / 2,
                                label.badgeTextWidth, textHeight),
                            [
                                StyledTextRun(
                                    label.badge, closed ? .onPrimary : .muted, style: TextStyle(bold: true, code: true))
                            ], font, false))
                }
                let bits =
                    (p.coarse ? 4 : 0) + (closed ? 8 : 0) + (focused == value ? 2 : 0) + (hovered == value ? 1 : 0)
                let revision = UIContentFingerprint.mixed(
                    contentSeed, UInt64(max(0, metricRevision)) &* 16 &+ UInt64(bits))
                list.commands.append(
                    .layer(
                        UIDrawingLayer(
                            id: id + ".card." + key, revision: revision, width: 170, height: 74, in: destination,
                            opacity: opacity, commands: local.commands)))
            }
            let group = ControlRegion<L.Action>(
                r.clipped(to: g.viewport), .choose, id + ".group." + key,
                accessibility: .init(
                    label: entry.node.name + ", " + entry.node.role,
                    parentID: entry.parent.map { id + ".group." + entries[$0].node.id } ?? id + ".canvas", role: .group,
                    only: true, hidden: !shown))
            list.hits.append(group)
            guard let badge else { return }
            let visibleBadge = badge.clipped(to: g.viewport)
            var hit = ControlRegion<L.Action>(
                visibleBadge, .choose, value,
                accessibility: .init(
                    label: label.badgeLabel, parentID: id + ".group." + key, role: .button, enabled: shown,
                    expanded: !closed, hidden: !shown), keyboardID: value)
            if !shown || visibleBadge.width <= 0 || visibleBadge.height <= 0 { hit.accessibility.only = true }
            list.hits.append(hit)
        }
        // Source hidden nodes retain mounted motion but paint beneath shown ones.
        for i in entries.indices where !p.placements[i].shown { node(i) }
        for i in entries.indices where p.placements[i].shown { node(i) }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.canvas.inset(0.5), 12, 1, .line))
        let fadeWidth = min(20, g.viewport.width)
        if leftFade.value > 0 {
            list.commands.append(
                .linearGradient(
                    Rect(g.viewport.x, g.viewport.y, fadeWidth, g.viewport.height), .init(0, 0), .init(1, 0),
                    [.init(0, .background.opacity(leftFade.value)), .init(1, .background.opacity(0))]))
        }
        if rightFade.value > 0 {
            list.commands.append(
                .linearGradient(
                    Rect(g.viewport.x + g.viewport.width - fadeWidth, g.viewport.y, fadeWidth, g.viewport.height),
                    .init(0, 0), .init(1, 0),
                    [.init(0, .background.opacity(0)), .init(1, .background.opacity(rightFade.value))]))
        }
        if p.coarse, !touched, scrollX < p.maxX - 2 {
            let w = min(112, g.viewport.width)
            let r = Rect(g.viewport.x + g.viewport.width - w - 8, g.viewport.y + g.viewport.height - 30, w, 24)
            list.commands.append(.rounded(r, 12, .text.opacity(0.86)))
            list.commands.append(.centerText(r, "Swipe to pan ›", 11, .panel, false))
        }
        let surface = ControlRegion<L.Action>(
            g.viewport, .choose, id + ".canvas",
            accessibility: .init(
                label: "Organisation chart", help: "Organisation chart; drag to pan or tap a count to fold a team",
                role: .group))
        list.hits.insert(surface, at: first)
        list.commands.append(.unclip)
        // Keep virtual offscreen buttons in raw AX transport; pointer hits are
        // clipped above, and navigationCandidates restores their reveal anchors.
    }
}
