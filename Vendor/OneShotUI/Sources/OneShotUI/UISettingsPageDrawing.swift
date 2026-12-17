import Foundation

public enum UISettingsPageDrawing {
    public static func draw<List: ControlDrawing>(
        _ model: UISettingsPage, layout: UISettingsPage.Layout, motion: UISettingsPageMotion, id: String = "settings",
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil, available: Bool = true,
        into list: inout List
    ) {
        let bounds = layout.bounds
        list.commands.append(.rounded(bounds, 12, .panel))
        list.commands.append(.roundedStroke(bounds.inset(0.5), 12, 1, .line))
        list.commands.append(.clip(bounds.inset(1)))
        list.fill(layout.nav, .raised.opacity(0.35))
        list.commands.append(.clip(layout.nav))
        if let pill = motion.indicator {
            list.commands.append(.rounded(pill, 6, .panel))
            list.commands.append(.roundedStroke(pill.inset(0.5), 6, 1, .line))
        }
        for item in layout.navItems {
            let section = model.sections[item.index]
            let value = id + ".nav." + section.id
            list.commands.append(
                .icon(
                    Rect(item.rect.x + 10, item.rect.y + 9.5, 15, 15), section.icon,
                    item.index == model.activeIndex ? .text : .muted))
            list.text(
                section.label, item.rect.x + 35, item.rect.y + 7, max(0, item.rect.width - 45), size: 13,
                ink: item.index == model.activeIndex ? .text : .muted)
            if focused == value { UIControls.focus(item.rect, state: .focused, into: &list) }
            if available, item.visible.width > 0, item.visible.height > 0 {
                let hit = ControlRegion<List.Action>(
                    item.visible, .choose, value,
                    accessibility: .init(
                        label: section.label, role: .tab, checked: item.index == model.activeIndex,
                        orientation: layout.horizontal ? .horizontal : .vertical, controlsID: id + ".panel"))
                list.hits.append(hit)
            }
        }
        list.commands.append(.unclip)
        if layout.horizontal {
            let fade = 16.0
            if layout.scrollOffset > 0 {
                for i in 0..<8 {
                    list.fill(
                        Rect(layout.nav.x + Double(i) * 2, layout.nav.y, 2, layout.nav.height),
                        .panel.opacity((1 - Double(i) / 8) * 0.8))
                }
            }
            if layout.scrollOffset + layout.nav.width < layout.navContentWidth {
                for i in 0..<8 {
                    list.fill(
                        Rect(
                            layout.nav.x + layout.nav.width - fade + Double(i) * 2, layout.nav.y, 2, layout.nav.height),
                        .panel.opacity(Double(i) / 8 * 0.8))
                }
            }
            list.commands.append(
                .line(
                    bounds.x, layout.nav.y + layout.nav.height, bounds.x + bounds.width,
                    layout.nav.y + layout.nav.height, 1, .line))
        } else {
            list.commands.append(
                .line(
                    layout.nav.x + layout.nav.width, bounds.y, layout.nav.x + layout.nav.width,
                    bounds.y + bounds.height, 1, .line))
        }
        // The local command layer applies one opacity to text and controls. Hit
        // regions use the same translated rectangles, then clip to the panel.
        var panel = DrawingList<List.Action>(width: layout.panel.width, height: layout.panel.height)
        let dx = motion.panelX
        let dy = motion.panelY
        func moved(_ r: Rect) -> Rect { Rect(r.x - layout.panel.x + dx, r.y - layout.panel.y + dy, r.width, r.height) }
        let heading = moved(layout.heading)
        panel.commands.append(
            .styledText(heading, [.init(model.activeSection?.label ?? "", .text, style: .init(bold: true))], 16, false))
        for (index, line) in UISettingsPage.lines(
            model.activeSection?.description ?? "", width: layout.description.width, size: 13
        ).enumerated() {
            panel.text(
                line, layout.description.x - layout.panel.x + dx,
                layout.description.y - layout.panel.y + dy + Double(index) * 19, layout.description.width, size: 13,
                ink: .muted)
        }
        if let rect = layout.failure {
            let r = moved(rect)
            panel.commands.append(.rounded(r, 6, .danger.opacity(0.1)))
            for (i, line) in layout.failureLines.enumerated() {
                panel.text(line, r.x + 12, r.y + 8 + Double(i) * 19, max(0, r.width - 24), size: 13, ink: .danger)
            }
            let alert = ControlRegion<List.Action>(
                r, .choose, id + ".error",
                accessibility: .init(label: model.failure?.text, role: .staticText, only: true))
            panel.hits.append(alert)
        }
        for (index, item) in layout.rows.enumerated() {
            let r = moved(item.rect)
            let label = moved(item.label)
            let control = moved(item.control)
            let value = id + ".row." + item.row.id
            let state: UIControlStateAlias = focused == value ? .focused : hovered == value ? .hovered : .normal
            for (i, line) in item.labelLines.enumerated() {
                panel.commands.append(
                    .styledText(
                        Rect(label.x, label.y + Double(i) * 19, label.width, 19),
                        [.init(line, .text, style: .init(bold: true))], 13, false))
            }
            for (i, line) in item.detailLines.enumerated() {
                panel.text(
                    line, label.x, label.y + Double(item.labelLines.count) * 19 + 2 + Double(i) * 18, label.width,
                    size: 12, ink: .muted)
            }
            switch item.row.kind {
            case .toggle:
                UIControls.toggle(
                    "", on: model.value(item.row.id)?.bool ?? false, in: Rect(r.x, r.y, r.width, r.height),
                    state: state, value: value, into: &panel)
                if let last = panel.hits.indices.last {
                    panel.hits[last].accessibility.label = item.row.label
                    panel.hits[last].accessibility.help = item.row.description
                    panel.hits[last].accessibility.role = .checkbox
                    panel.hits[last].accessibility.checked = model.value(item.row.id)?.bool ?? false
                }
            case .text(let placeholder):
                UIControls.field(in: control, state: state, invalid: model.failure?.rowID == item.row.id, into: &panel)
                if !nativeInputs.contains(value) {
                    let text = model.value(item.row.id)?.string ?? ""
                    panel.text(
                        text.isEmpty ? placeholder : text, control.x + 12, control.y + (control.height - 20) / 2,
                        max(0, control.width - 24), size: 13, ink: text.isEmpty ? .muted : .text)
                }
                let hit = ControlRegion<List.Action>(
                    control, .choose, value,
                    accessibility: .init(label: item.row.label, role: .group, hidden: nativeInputs.contains(value)))
                panel.hits.append(hit)
            case .select(let options):
                let current = model.value(item.row.id)?.string ?? ""
                UIControls.select(
                    options.first { $0.value == current }?.label ?? current, in: control, state: state, value: value,
                    accessibilityLabel: item.row.label, into: &panel)
            case .action(let title):
                UIControls.button(
                    title, in: control, state: state, action: .choose, value: value,
                    accessibilityLabel: title + ", " + item.row.label, into: &panel)
            }
            if index < layout.rows.count - 1 {
                panel.commands.append(.line(r.x, r.y + r.height, r.x + r.width, r.y + r.height, 1, .line))
            }
        }
        // Panel-local cached commands share the native field entry transform.
        list.commands.append(.clip(layout.panel))
        list.commands.append(
            .layer(
                .init(
                    id: id + ".panel",
                    revision: revision(
                        model, layout: layout, motion: motion, focused: focused, hovered: hovered,
                        nativeInputs: nativeInputs), width: max(1, layout.panel.width),
                    height: max(1, layout.panel.height), in: layout.panel, opacity: motion.panelOpacity,
                    commands: panel.commands)))
        if available {
            for var hit in panel.hits {
                hit.rect = Rect(
                    hit.rect.x + layout.panel.x, hit.rect.y + layout.panel.y, hit.rect.width, hit.rect.height
                ).clipped(to: layout.panel)
                if hit.rect.width > 0, hit.rect.height > 0 { list.hits.append(hit) }
            }
        }
        list.commands.append(.unclip)
        if motion.savedOpacity > 0 {
            list.commands.append(
                .rightText(
                    Rect(layout.panel.x + layout.panel.width - 110, layout.heading.y + 4 + motion.savedY, 86, 20),
                    "Saved ✓", 12, .success.opacity(motion.savedOpacity), false))
        }
        list.commands.append(.unclip)
    }
    private typealias UIControlStateAlias = UIControls.State
    private static func revision(
        _ model: UISettingsPage, layout: UISettingsPage.Layout, motion: UISettingsPageMotion, focused: String?,
        hovered: String?, nativeInputs: Set<String>
    ) -> UInt64 {
        var h = Hasher()
        h.combine(model.activeSection?.id)
        h.combine(model.activeSection?.label)
        h.combine(model.activeSection?.description)
        h.combine(model.failure?.text)
        h.combine(layout.panel.x)
        h.combine(layout.panel.y)
        h.combine(layout.panel.width)
        h.combine(layout.panel.height)
        h.combine(motion.panelX)
        h.combine(motion.panelY)
        h.combine(focused)
        h.combine(hovered)
        h.combine(nativeInputs)
        for row in model.activeSection?.rows ?? [] {
            h.combine(row.id)
            h.combine(row.label)
            h.combine(row.description)
            h.combine(String(describing: row.kind))
            h.combine(model.value(row.id)?.string)
            h.combine(model.value(row.id)?.bool)
        }
        return UInt64(bitPattern: Int64(h.finalize()))
    }
}
