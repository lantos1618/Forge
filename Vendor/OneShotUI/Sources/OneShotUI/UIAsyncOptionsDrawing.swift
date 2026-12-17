import Foundation

public enum UIAsyncOptionsDrawing {
    private static let loadingCaptionWidth = UIFeedbackText.width(UIStrings.Status.loading, size: 13)
    private static let retryCaptionWidth = UIFeedbackText.width(UIStrings.Action.retry, size: 12) + 24
    public struct InputPresentation: Sendable {
        public let editor, hit: Rect
        public let fontSize: Double
    }
    private static func inputRegion(_ model: UIAsyncOptions, layout: UIAsyncOptionsLayout, in rect: Rect) -> Rect {
        let input = layout.input
        let reserve = model.mode == .single && model.busy ? 20.0 : 0.0
        return Rect(rect.x + input.x, rect.y + input.y, max(0, input.width - reserve), input.height)
    }
    private static func editorRegion(_ model: UIAsyncOptions, layout: UIAsyncOptionsLayout, input: Rect) -> Rect {
        let inset = model.mode == .multiple ? 4.0 : 0.0
        let height = min(input.height, layout.inputFontSize * 1.6)
        return Rect(input.x + inset, input.y + (input.height - height) / 2, max(0, input.width - 2 * inset), height)
    }
    /// Real native editors and command-only text share the exact displayed
    /// spring transform, font size and loading-spinner exclusion geometry.
    public static func inputPresentation(_ model: UIAsyncOptions, layout: UIAsyncOptionsLayout, in rect: Rect)
        -> InputPresentation
    {
        let input = inputRegion(model, layout: layout, in: rect)
        let editor = editorRegion(model, layout: layout, input: input)
        let s = model.fieldScale
        func r(_ a: Rect) -> Rect {
            Rect(
                rect.x + rect.width / 2 + (a.x - rect.x - rect.width / 2) * s,
                rect.y + rect.height / 2 + (a.y - rect.y - rect.height / 2) * s, a.width * s, a.height * s)
        }
        return .init(editor: r(editor), hit: r(input), fontSize: layout.inputFontSize * s)
    }
    public struct PopupGeometry: Sendable {
        public let panel, content: Rect
        public let headerHeight: Double
        public var requiredPageReveal: Double
    }
    /// The authored popup never flips above the field. The owner applies the
    /// returned page reveal once on opening, then supplies the translated anchor.
    public static func popupGeometry(_ model: UIAsyncOptions, anchor: Rect, viewport: Rect) -> PopupGeometry {
        let limit = model.mode == .single ? 220.0 : 256.0
        let header = headerHeight(model)
        let empty = model.list.isEmpty
        let desired =
            empty
            ? (model.status == .error && !model.short
                ? max(84, model.statusHeight + 62) : max(50, model.statusHeight + 24))
            : model.contentHeight + header + 8
        let h = min(max(0, viewport.height - 16), min(limit, desired))
        let w = min(max(0, anchor.width), max(0, viewport.width - 16))
        let x = min(max(viewport.x + 8, anchor.x), max(viewport.x + 8, viewport.x + viewport.width - 8 - w))
        let y = anchor.y + anchor.height + 6
        let panel = Rect(x, y, w, h)
        let content = Rect(x + 4, y + 4 + header, max(0, w - 8), max(0, h - 8 - header))
        let bottom = viewport.y + viewport.height - 8
        return .init(
            panel: panel, content: content, headerHeight: header,
            requiredPageReveal: max(0, panel.y + panel.height - bottom))
    }
    public static func listViewportHeight(_ model: UIAsyncOptions, viewportHeight: Double) -> Double {
        max(0, min(model.mode == .single ? 220 : 256, max(0, viewportHeight - 16)) - 8 - headerHeight(model))
    }
    private static func headerHeight(_ model: UIAsyncOptions) -> Double {
        guard !model.list.isEmpty else { return 0 }
        if model.status == .error { return max(72, model.statusHeight + 50) }
        if model.busy, !model.list.contains(where: { $0.value != UIAsyncOptions.createValue }) { return 34 }
        return 0
    }
    public static func drawField<L: ControlDrawing>(
        _ model: UIAsyncOptions, layout: UIAsyncOptionsLayout, id: String, in rect: Rect, label: String,
        placeholder: String, focused: String? = nil, hovered: String? = nil, nativeInput: Bool = false,
        into list: inout L
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        var body = DrawingList<L.Action>(width: rect.width, height: rect.height)
        let state: UIControlState = controlState(model, focused: focused == id + ".input")
        let shell = ControlRegion<L.Action>(
            rect, .choose, id + ".focus", accessibility: .init(label: label, enabled: !model.disabled, hidden: true))
        body.hits.append(shell)
        if model.readOnly { body.commands.append(.rounded(rect, 6, .raised)) }
        UIControls.field(in: rect, state: state, invalid: model.invalid, fillsBackground: !model.readOnly, into: &body)
        if model.mode == .single {
            if model.draft == nil, let value = model.selection.first, let leading = model.option(of: value)?.leading {
                body.text(leading, rect.x + 12, rect.y + (rect.height - 20) / 2, 18, size: 13)
            } else {
                body.commands.append(.icon(Rect(rect.x + 12, rect.y + (rect.height - 14) / 2, 14, 14), .search, .muted))
            }
        }
        for chip in layout.chips {
            let local = layout.rect(chip)
            let r = Rect(rect.x + local.x, rect.y + local.y, local.width, local.height)
            let opacity = layout.opacity(chip)
            var part = DrawingList<L.Action>(width: rect.width, height: rect.height)
            part.commands.append(.rounded(r, 5, model.locked ? .panel : .raised))
            if model.locked { part.commands.append(.roundedStroke(r.inset(0.5), 5, 1, .line)) }
            var x = r.x + 8
            if let dot = chip.dot {
                part.commands.append(.ellipse(Rect(x, r.y + 8, 8, 8), dot))
                x += 14
            }
            part.text(chip.title, x, r.y + 3, max(0, r.x + r.width - (model.locked ? 8 : 24) - x), size: 12)
            if !model.locked, chip.exited == nil {
                let value = id + ".remove." + chip.value
                let button = Rect(r.x + r.width - 22, r.y, 22, r.height)
                part.commands.append(.icon(button.inset(5), .close, hovered == value ? .text : .muted))
                if focused == value { part.commands.append(.roundedStroke(button.inset(1), 3, 1.5, .accent)) }
                let target =
                    layout.coarse
                    ? Rect(button.x + (button.width - 32) / 2, button.y + (button.height - 32) / 2, 32, 32) : button
                let hit = ControlRegion<L.Action>(
                    target, .choose, value,
                    accessibility: .init(label: UIStrings.Accessibility.remove(chip.title), role: .button),
                    keyboardID: value)
                part.hits.append(hit)
            }
            UIFeedbackDrawing.append(
                part, scale: layout.scale(chip), anchor: .init(r.x + r.width / 2, r.y + r.height / 2), opacity: opacity,
                interactive: chip.exited == nil, clip: rect, into: &body)
        }
        let input = inputRegion(model, layout: layout, in: rect)
        let editor = editorRegion(model, layout: layout, input: input)
        if !nativeInput {
            body.text(
                model.text.isEmpty && model.selection.isEmpty ? placeholder : model.text, editor.x, editor.y,
                editor.width, size: layout.inputFontSize, ink: model.text.isEmpty ? .muted : .text)
        }
        if model.mode == .multiple || model.busy {
            let icon = Rect(rect.x + rect.width - 26, rect.y + (rect.height - 13) / 2, 13, 13)
            if model.busy {
                spinner(in: icon, at: model.lastTime, reduced: model.reducedMotion, into: &body)
            } else {
                body.commands.append(.icon(icon, .search, .muted))
            }
        }
        var hit = ControlRegion<L.Action>(
            input, .choose, id + ".input", accessibility: .init(label: label, role: .combobox, hidden: nativeInput))
        hit.keyboardID = hit.value
        hit.accessibility.enabled = !model.disabled
        hit.accessibility.expanded = model.open
        hit.accessibility.controlsID = id + ".list"
        hit.accessibility.activeDescendantID =
            model.open && model.list.indices.contains(model.active) ? id + ".option.\(model.active)" : nil
        hit.accessibility.busy = model.busy
        hit.accessibility.help =
            (model.readOnly ? UIStrings.Accessibility.readOnly + " " : "")
            + "Editable search. Up and Down move through results. Enter chooses. Escape closes. Home and End move the text caret."
        body.hits.append(hit)
        UIFeedbackDrawing.append(
            body, scale: model.fieldScale, anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2),
            clip: rect.inset(-2), into: &list)
    }
    public static func drawPopup<L: ControlDrawing>(
        _ model: UIAsyncOptions, id: String, label: String, geometry g: PopupGeometry, viewport: Rect,
        focused: String? = nil, into list: inout L
    ) {
        guard model.mounted, g.panel.width > 0, g.panel.height > 0 else { return }
        var popup = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
        popup.commands.append(.backdrop(g.panel, 8, 1))
        popup.commands.append(.rounded(g.panel, 8, .panel))
        popup.commands.append(.roundedStroke(g.panel.inset(0.5), 8, 1, .line))
        popup.commands.append(.clip(g.panel))
        let group = ControlRegion<L.Action>(
            g.content, .choose, id + ".list",
            accessibility: .init(
                label: label, role: .listbox, only: true, busy: model.busy, multiselectable: model.mode == .multiple))
        popup.hits.append(group)
        let failed = model.status == .error && !model.short
        if model.list.isEmpty || g.headerHeight > 0 {
            let y = g.panel.y + 12
            let lines = model.statusLines.isEmpty ? [model.statusMessage] : model.statusLines
            for (index, line) in lines.enumerated() {
                popup.commands.append(
                    .centerText(
                        Rect(g.panel.x + 8, y + Double(index) * 20, max(0, g.panel.width - 16), 22), line, 13,
                        failed ? .danger : .muted, false))
            }
            if model.busy, !model.short {
                spinner(
                    in: Rect(g.panel.x + g.panel.width / 2 - loadingCaptionWidth / 2 - 20, y + 4, 13, 13),
                    at: model.lastTime, reduced: model.reducedMotion, into: &popup)
            }
            if failed {
                let w = min(max(0, g.panel.width - 24), retryCaptionWidth)
                let r = Rect(g.panel.x + (g.panel.width - w) / 2, y + model.statusHeight + 6, w, 26)
                UIControls.button(
                    UIStrings.Action.retry, in: r, state: focused == id + ".retry" ? .focused : .normal,
                    action: .choose, value: id + ".retry", into: &popup)
            }
        }
        popup.commands.append(.clip(g.content))
        let metrics = model.listGeometry
        var currentGroup: String?
        for group in metrics.groups {
            let y = g.content.y + group.y - model.scrollOffset
            if y + 28 > g.content.y, y < g.content.y + g.content.height {
                popup.text(
                    group.title.uppercased(), g.content.x + 8, y + 8, max(0, g.content.width - 16), size: 11,
                    ink: .muted)
            }
        }
        for index in model.renderedIndices() where metrics.rows.indices.contains(index) {
            let option = model.list[index]
            if model.list.count <= 100, let title = option.group {
                if index == 0 || title != model.list[index - 1].group {
                    currentGroup = id + ".group.\(index)"
                    let groupHit = ControlRegion<L.Action>(
                        Rect(g.content.x, g.content.y, 0, 0), .choose, currentGroup!,
                        accessibility: .init(label: title, parentID: id + ".list", role: .group, only: true))
                    popup.hits.append(groupHit)
                }
            } else {
                currentGroup = nil
            }
            let choice = model.list[index]
            let top = g.content.y + metrics.rows[index] - model.scrollOffset
            let row = Rect(g.content.x, top, g.content.width, metrics.rowHeight)
            let visible = row.clipped(to: g.content)
            let isVisible = visible.width > 0 && visible.height > 0
            if isVisible {
                let motion = model.rowPresentation(index)
                var rendered = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
                if index == model.active { rendered.commands.append(.rounded(row, 5, .raised)) }
                UIChoiceMenu.drawRow(
                    choice, in: row, indicator: model.mode == .multiple ? .checkbox : .check,
                    selectionProgress: model.selectionProgress(choice.value),
                    query: model.mode == .single ? model.draft ?? "" : model.query,
                    checkboxLeading: model.mode == .multiple, inlineDetailTitleWidth: model.inlineTitleWidth(at: index),
                    into: &rendered)
                UIFeedbackDrawing.append(rendered, dy: motion.y, opacity: motion.opacity, clip: g.content, into: &popup)
            }
            // Non-virtual lists retain every option's metadata. Virtual lists
            // export visible+overscan+active, matching source useVirtual.keep.
            let hit = ControlRegion<L.Action>(
                isVisible ? visible : Rect(g.content.x, g.content.y, 0, 0), .choose, id + ".option.\(index)",
                accessibility: .init(
                    label: choice.title + (choice.group.map { ", " + $0 } ?? "")
                        + (choice.detail.isEmpty ? "" : ", " + choice.detail), parentID: currentGroup ?? id + ".list",
                    role: .option, checked: choice.selected, enabled: choice.enabled, only: !isVisible,
                    positionInSet: index + 1, setSize: model.list.count))
            popup.hits.append(hit)
        }
        popup.commands.append(.unclip)
        popup.commands.append(.unclip)
        let first = list.hits.count
        UIFeedbackDrawing.append(
            popup, dy: model.panelY, scale: model.panelScale, anchor: .init(g.panel.x + g.panel.width / 2, g.panel.y),
            opacity: model.panelOpacity, interactive: model.open, clip: viewport, into: &list)
        if model.open {
            for i in first..<list.hits.count where list.hits[i].accessibility.only == true {
                list.hits[i].accessibility.hidden = false
            }
        }
    }
    private typealias UIControlState = UIControls.State
    private static func controlState(_ model: UIAsyncOptions, focused: Bool) -> UIControlState {
        model.disabled ? .disabled : (focused ? .focused : .normal)
    }
    private static func spinner<L: ControlDrawing>(in rect: Rect, at now: Double, reduced: Bool, into list: inout L) {
        list.commands.append(
            reduced ? .icon(rect, .spinner, .muted) : .rotatedIcon(rect, .spinner, .muted, now * 2 * Double.pi / 0.8))
    }
}
