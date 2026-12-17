import Foundation

extension UIDataGridView {
    mutating func buildRows() {
        preparedRows = []
        controls[id + ".selectPage"] = .init(.pageCheckbox)
        guard let layout else {
            preparedRowCount = 0
            return
        }
        for column in layout.columns {
            let title = model.column(column.key)?.label ?? column.key
            let control = Control(.header, column: column.key)
            let resize = Control(.resize, column: column.key)
            controls[id(for: control)] = control
            controls[id(for: resize)] = resize
            _ = title
        }
        rebuildGroupCache()
        rowMotion.beginFrame(at: lastTime, reducedMotion: reducedMotion || !visible)
        sortMotion.beginFrame(at: lastTime, reducedMotion: reducedMotion || !visible)
        sortAngles = [:]
        for col in model.visibleColumns {
            sortAngles[col.key] = sortMotion.value(
                model.sort?.key == col.key && model.sort?.dir == -1 ? Double.pi : 0, for: col.key,
                style: .init(response: 0.2, damping: 0.99))
        }
        sortMotion.endFrame()
        var nextMetrics: [String: CachedCell] = [:]
        let display = model.projection.displayRows
        for index in layout.preparedRows {
            guard display.indices.contains(index), let rect = layout.rowRect(index) else { continue }
            switch display[index] {
            case .group(let group):
                let toggle = Control(.groupToggle, value: group.value)
                let check = Control(.groupCheckbox, value: group.value)
                controls[id(for: toggle)] = toggle
                controls[id(for: check)] = check
                let summary = groupSummaries[group.value] ?? ""
                preparedRows.append(
                    .init(
                        rect: rect, displayIndex: index, key: nil, selected: groupSelected[group.value] ?? false,
                        cells: [], group: group, summary: summary))
            case .row(let row):
                let animatedY = rowMotion.value(
                    prefix.starts[index], for: id(for: .init(.rowCheckbox, row: row.key)),
                    style: .init(response: 0.12, damping: 0.45), snap: virtualRows)
                let dy = animatedY - prefix.starts[index]
                let drawRect = Rect(rect.x, rect.y + dy, rect.width, rect.height)
                let selected = model.isSelected(row.key)
                let check = Control(.rowCheckbox, row: row.key)
                controls[id(for: check)] = check
                var cells: [Cell] = []
                for column in layout.columns {
                    guard let source = model.column(column.key),
                        let cellRect = layout.cellRect(row: index, column: column.key),
                        let originalClip = layout.cellClip(row: index, column: column.key), originalClip.width > 0
                    else { continue }
                    let movedRect = Rect(cellRect.x, cellRect.y + dy, cellRect.width, cellRect.height)
                    let clip = Rect(originalClip.x, movedRect.y, originalClip.width, movedRect.height).clipped(
                        to: layout.rowsViewport)
                    let control = Control(.cell, row: row.key, column: column.key)
                    let text = model.cellText(row, source)
                    let editing = editor?.row == row.key && editor?.column == column.key
                    controls[id(for: control)] = control
                    let marks = model.projection.marks[row.key]?[column.key] ?? []
                    let metricKey = id(for: control)
                    let size = source.presentation == .statusBadge ? 11.0 : 12.0
                    let metric: CachedCell
                    if let cached = cellMetrics[metricKey], cached.text == text, cached.matches == marks {
                        metric = cached
                    } else {
                        let ns = text as NSString
                        let markWidths = marks.compactMap { match -> (Double, Double)? in
                            guard match.location >= 0, match.length > 0, match.location + match.length <= ns.length
                            else { return nil }
                            return (
                                UIFeedbackText.width(ns.substring(to: match.location), size: size),
                                UIFeedbackText.width(
                                    ns.substring(with: NSRange(location: match.location, length: match.length)),
                                    size: size)
                            )
                        }
                        metric = .init(
                            text: text, matches: marks, runs: Self.marked(text, matches: marks),
                            width: UIFeedbackText.width(text, size: size), markWidths: markWidths)
                        cellMetricBuildCount &+= 1
                    }
                    nextMetrics[metricKey] = metric
                    let badge: Ink? =
                        source.presentation == .statusBadge
                        ? (text == "Active"
                            ? .success : text == "Trial" ? .accent : text == "Churned" ? .danger : .warning) : nil
                    let flash =
                        flashCell.flatMap {
                            $0.row == row.key && $0.column == column.key ? max(0, 1 - (lastTime - $0.at) / 0.8) : nil
                        } ?? 0
                    let textX =
                        badge != nil
                        ? movedRect.x + 10 + (max(0, min(movedRect.width - 20, 80)) - metric.width) / 2
                        : source.kind == .number ? movedRect.x + movedRect.width - 10 - metric.width : movedRect.x + 10
                    let highlights = metric.markWidths.map {
                        Rect(textX + $0.0 - 1, movedRect.y + (movedRect.height - 16) / 2, $0.1 + 2, 16).clipped(
                            to: clip)
                    }
                    cells.append(
                        .init(
                            control: control, rect: movedRect, clip: clip, text: text, runs: metric.runs,
                            numeric: source.kind == .number, badge: badge, selected: selected, editing: editing,
                            active: activeCell?.row == row.key && activeCell?.column == column.key, flash: flash,
                            textWidth: metric.width, highlightRects: highlights))
                    if editing, let editor, clip.width > 0, clip.height > 0 {
                        addField(
                            control, movedRect.inset(1).clipped(to: clip), editor.text, kind: .cell,
                            error: editor.error, selectAll: true)
                    }
                }
                preparedRows.append(
                    .init(
                        rect: drawRect, displayIndex: index, key: row.key, selected: selected, cells: cells, group: nil,
                        label: row.label))
            }
        }
        cellMetrics = nextMetrics
        rowMotion.endFrame()
        let live = Set(fields.map(\.id))
        fieldGenerations = fieldGenerations.filter { live.contains($0.key) }
        compositionDraft = compositionDraft.filter { live.contains($0.key) }
        preparedRowCount = preparedRows.count
    }
    static func marked(_ text: String, matches: [UIDataGrid.Match]) -> [StyledTextRun] {
        let source = text as NSString
        var result: [StyledTextRun] = []
        var at = 0
        for match in matches where match.length > 0 {
            let start = max(at, min(source.length, match.location))
            let end = min(source.length, max(start, match.location + match.length))
            guard end > start else { continue }
            if start > at {
                result.append(.init(source.substring(with: NSRange(location: at, length: start - at)), .text))
            }
            result.append(.init(source.substring(with: NSRange(location: start, length: end - start)), .text))
            at = end
        }
        if at < source.length { result.append(.init(source.substring(from: at), .text)) }
        return result.isEmpty ? [.init(text, .text)] : result
    }
}

/// Drawing consumes prepared strings, geometry and hits. It never filters,
/// formats dates, shapes text, resolves native focus or mutates the model.
public enum UIDataGridDrawing {
    public static func draw<L: ControlDrawing>(
        _ view: UIDataGridView, focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        guard UIDataGridLayout.valid(view.bounds), let layout = view.layout else { return }
        let visible = view.bounds.clipped(to: view.viewport)
        guard visible.width > 0, visible.height > 0 else { return }
        list.commands.append(.clip(visible))
        defer { list.commands.append(.unclip) }
        for surface in view.surfaces { list.commands.append(.rounded(surface.rect, surface.radius, surface.ink)) }
        list.commands.append(
            .roundedStroke(Rect(view.bounds.x, view.bounds.y, view.bounds.width, max(0, view.chromeEnd)), 6, 1, .line))
        for (node, rect) in view.blockRects {
            let c = UIDataGridView.Control(.filterGrip, nodeID: node, value: "body")
            if view.available {
                list.hits.append(
                    .init(
                        rect.clipped(to: visible), .choose, view.id(for: c),
                        accessibility: .init(label: "Move filter block", hidden: true)))
            }
        }
        for label in view.labels {
            list.text(
                label.text, label.rect.x, label.rect.y + max(0, (label.rect.height - label.size * 1.4) / 2),
                label.rect.width, size: label.size, ink: label.ink, mono: label.mono)
        }
        if let selection = view.selectionRect { list.commands.append(.rounded(selection, 6, .text)) }
        if let selection = view.selectionRect {
            for label in view.labels where selection.contains(label.rect) {
                list.text(label.text, label.rect.x, label.rect.y, label.rect.width, size: label.size, ink: .onPrimary)
            }
        }
        for button in view.buttons {
            let key = view.id(for: button.control)
            if button.control.kind == .jumpRows, focused != key { continue }
            buttonDraw(button, view: view, focused: focused, hovered: hovered, into: &list)
        }
        for field in view.fields where field.kind != .cell {
            fieldDraw(field, view: view, focused: focused, nativeInputs: nativeInputs, into: &list)
        }
        let tableStart = list.commands.count
        list.commands.append(.rounded(layout.grid, 6, .panel))
        list.commands.append(.clip(layout.rowsViewport))
        let alpha = 1.0
        for row in view.preparedRows {
            let clip = row.rect.clipped(to: layout.rowsViewport)
            guard clip.height > 0 else { continue }
            if let group = row.group {
                list.commands.append(.fill(row.rect, .raised))
                checkbox(
                    Rect(layout.grid.x, row.rect.y, 40, row.rect.height), checked: row.selected, mixed: false,
                    id: view.id(for: .init(.groupCheckbox, value: group.value)), label: "Select group " + group.value,
                    enabled: view.available, into: &list)
                let key = view.id(for: .init(.groupToggle, value: group.value))
                let box = Rect(layout.grid.x + 40, row.rect.y, max(0, layout.grid.width - 40), row.rect.height)
                list.commands.append(
                    .icon(Rect(box.x + 8, box.y + 12, 11, 11), group.closed ? .chevronRight : .chevronDown, .muted))
                list.text(group.value, box.x + 26, box.y + 9, max(0, box.width - 36), size: 12, ink: .text)
                list.commands.append(
                    .rightText(
                        Rect(box.x + max(0, box.width * 0.45), box.y + 10, max(0, box.width * 0.55 - 10), 16),
                        "\(group.rows.count) rows · " + row.summary, 10, .muted, true))
                if focused == key { list.commands.append(.roundedStroke(box.inset(1), 4, 1.5, .accent)) }
                let hit = ControlRegion<L.Action>(
                    box.clipped(to: layout.rowsViewport), .choose, key,
                    accessibility: .init(
                        label: group.value + ", \(group.rows.count) rows", parentID: view.id, role: .row,
                        expanded: !group.closed))
                list.hits.append(hit)
            } else {
                // Middle columns paint first; sticky columns and the checkbox
                // cover them just as source z-index zones do.
                for cell in row.cells.sorted(by: { a, b in
                    let ap = layout.columns.first { $0.key == a.control.column }?.pin != nil
                    let bp = layout.columns.first { $0.key == b.control.column }?.pin != nil
                    return !ap && bp
                }) {
                    list.commands.append(.clip(cell.clip))
                    list.commands.append(.fill(cell.rect, (cell.selected ? Ink.selected : .panel).opacity(alpha)))
                    if cell.flash > 0 { list.commands.append(.fill(cell.rect, .accent.opacity(cell.flash * 0.18))) }
                    let key = view.id(for: cell.control)
                    let box = cell.rect
                    if cell.editing, let field = view.fields.first(where: { $0.id == key }) {
                        fieldDraw(field, view: view, focused: focused, nativeInputs: nativeInputs, into: &list)
                    } else {
                        if let badge = cell.badge {
                            let badgeRect = Rect(
                                box.x + 10, box.y + (box.height - 22) / 2, max(0, min(box.width - 20, 80)), 22)
                            list.commands.append(.rounded(badgeRect, 5, badge.opacity(0.13)))
                            for highlight in cell.highlightRects {
                                list.commands.append(.rounded(highlight, 2, .warning.opacity(0.35)))
                            }
                            list.commands.append(.centerText(badgeRect, cell.text, 11, badge, false))
                        } else if cell.numeric {
                            for highlight in cell.highlightRects {
                                list.commands.append(.rounded(highlight, 2, .warning.opacity(0.35)))
                            }
                            list.commands.append(
                                .rightText(
                                    Rect(box.x + 10, box.y + (box.height - 18) / 2, max(0, box.width - 20), 18),
                                    cell.text, 12, .text.opacity(alpha), true))
                        } else {
                            for highlight in cell.highlightRects {
                                list.commands.append(.rounded(highlight, 2, .warning.opacity(0.35)))
                            }
                            list.commands.append(
                                .styledText(
                                    Rect(box.x + 10, box.y + (box.height - 18) / 2, max(0, box.width - 20), 18),
                                    cell.runs, 12, false))
                        }
                        if cell.active {
                            list.commands.append(.roundedStroke(box.inset(1), 2, 1, .accent))
                            list.commands.append(
                                .icon(
                                    Rect(box.x + box.width - 26, box.y + (box.height - 16) / 2, 16, 16), .edit, .accent)
                            )
                        }
                    }
                    if focused == key { list.commands.append(.roundedStroke(box.inset(1), 2, 2, .accent)) }
                    list.commands.append(
                        .line(box.x, box.y + box.height, box.x + box.width, box.y + box.height, 1, .line))
                    list.commands.append(.unclip)
                    if view.available, cell.clip.height > 0 {
                        let hit = ControlRegion<L.Action>(
                            cell.clip, .choose, key,
                            accessibility: .init(
                                label: cell.text, parentID: view.id, role: .row, positionInSet: row.displayIndex + 2,
                                setSize: view.model.projection.total + 1))
                        list.hits.append(hit)
                    }
                }
                if let key = row.key {
                    list.commands.append(
                        .fill(
                            Rect(layout.grid.x, row.rect.y, min(40, layout.grid.width), row.rect.height),
                            row.selected ? .selected : .panel))
                    checkbox(
                        Rect(layout.grid.x, row.rect.y, min(40, layout.grid.width), row.rect.height),
                        checked: row.selected, mixed: false, id: view.id(for: .init(.rowCheckbox, row: key)),
                        label: "Select " + (row.label.isEmpty ? key.description : row.label), enabled: view.available,
                        into: &list)
                }
            }
        }
        for bone in view.skeletons {
            list.commands.append(.rounded(bone, 4, .raised))
            if !view.reducedMotion {
                let shift = (view.shimmerProgress * 2 - 1) * bone.width
                list.commands.append(.clipRounded(bone, 4))
                list.commands.append(
                    .linearGradient(
                        Rect(bone.x + shift, bone.y, bone.width, bone.height), .init(0, 0), .init(1, 0),
                        [.init(0, .panel.opacity(0)), .init(0.5, .panel.opacity(0.7)), .init(1, .panel.opacity(0))]))
                list.commands.append(.unclip)
            }
        }
        if view.preparedRows.isEmpty && view.skeletons.isEmpty {
            let text =
                view.model.loading
                ? UIStrings.Status.loading
                : view.model.error != nil
                    ? "Couldn’t load rows" : view.model.server ? "No rows" : "No rows match these filters"
            list.commands.append(.centerText(layout.rowsViewport, text, 13, .muted, false))
        }
        list.commands.append(.unclip)
        list.commands.append(.clip(layout.header))
        list.commands.append(.fill(layout.header, .raised))
        for c in layout.columns.sorted(by: { $0.pin == nil && $1.pin != nil }) where c.clip.width > 0 {
            list.commands.append(.clip(c.clip))
            list.commands.append(.fill(c.rect, .raised))
            let title = view.model.column(c.key)?.label ?? c.key
            let key = view.id(for: .init(.header, column: c.key))
            list.text(
                title, c.rect.x + 10, c.rect.y + (c.rect.height - 16) / 2, max(0, c.rect.width - 22), size: 11,
                ink: .muted)
            if view.model.sort?.key == c.key {
                list.commands.append(
                    .rotatedIcon(
                        Rect(c.rect.x + c.width - 22, c.rect.y + (c.rect.height - 11) / 2, 11, 11), .chevronRight,
                        .accent, (view.sortAngles[c.key] ?? 0) - Double.pi / 2))
            }
            if focused == key { list.commands.append(.roundedStroke(c.rect.inset(1), 2, 1.5, .accent)) }
            list.commands.append(
                .line(
                    c.rect.x + c.width - 4, c.rect.y + 9, c.rect.x + c.width - 4, c.rect.y + c.rect.height - 9, 1, .line
                ))
            list.commands.append(.unclip)
            if view.available {
                list.hits.append(.init(c.clip, .choose, key, accessibility: .init(label: title)))
                let r = Rect(c.rect.x + c.width - (view.coarse ? 16 : 7), c.rect.y, view.coarse ? 16 : 7, c.rect.height)
                    .clipped(to: c.clip)
                if r.width > 0 {
                    list.hits.append(
                        .init(
                            r, .choose, view.id(for: .init(.resize, column: c.key)),
                            accessibility: .init(label: "Resize " + title)))
                }
            }
        }
        list.commands.append(.fill(layout.checkboxHeader, .raised))
        checkbox(
            layout.checkboxHeader, checked: view.model.pageSelection == .all, mixed: view.model.pageSelection == .some,
            id: view.id + ".selectPage", label: UIStrings.Action.selectAll, enabled: view.available, into: &list)
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(layout.grid.inset(0.5), 6, 1, .line))
        if layout.maximumX > 0, layout.offsetX < layout.maximumX - 2 {
            list.commands.append(
                .line(
                    layout.grid.x + layout.grid.width - 2, layout.grid.y + layout.rowHeight,
                    layout.grid.x + layout.grid.width - 2, layout.grid.y + layout.grid.height, 2, .line))
        }
        if view.model.loading && !view.model.infinite && !view.preparedRows.isEmpty {
            var table = DrawingList<L.Action>(width: layout.grid.width, height: layout.grid.height)
            table.commands = Array(list.commands[tableStart...])
            list.commands.removeSubrange(tableStart...)
            var local = DrawingList<L.Action>(width: layout.grid.width, height: layout.grid.height)
            UIFeedbackDrawing.append(
                table, dx: -layout.grid.x, dy: -layout.grid.y, interactive: false,
                clip: Rect(0, 0, layout.grid.width, layout.grid.height), into: &local)
            let revision = fingerprint(local.commands)
            list.commands.append(
                .layer(
                    .init(
                        id: view.id + ".loading-table", revision: revision, width: layout.grid.width,
                        height: layout.grid.height, in: layout.grid, opacity: 0.6, commands: local.commands)))
        }
        if let indicator = view.headerDropIndicator { list.commands.append(.fill(indicator, .accent)) }
        let grid = ControlRegion<L.Action>(
            layout.grid, .choose, view.id,
            accessibility: .init(
                label: "Data grid, \(view.model.projection.total) rows", role: .group, only: true,
                busy: view.model.loading, multiselectable: true))
        list.hits.append(grid)
    }
    static func fingerprint(_ commands: [DrawCommand]) -> UInt64 {
        var value = UIContentFingerprint("data-grid-drawing.v1")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(commands) { value.append(data) }
        return value.value
    }
    static func fieldDraw<L: ControlDrawing>(
        _ field: UIDataGridView.Field, view: UIDataGridView, focused: String?, nativeInputs: Set<String>,
        into list: inout L
    ) {
        UIControls.field(
            in: field.rect, state: focused == field.id ? .focused : .normal, invalid: field.error != nil, into: &list)
        if !nativeInputs.contains(field.id) {
            list.text(
                field.text.isEmpty ? field.placeholder : field.text, field.rect.x + 8,
                field.rect.y + (field.rect.height - 18) / 2, max(0, field.rect.width - 16), size: 12,
                ink: field.text.isEmpty ? .muted : .text, mono: field.kind != .cell)
        }
        if view.available {
            let hit = ControlRegion<L.Action>(
                field.rect, .choose, field.id,
                accessibility: .init(
                    label: field.error ?? (field.text.isEmpty ? field.placeholder : field.text), role: .combobox),
                keyboardID: field.id)
            list.hits.append(hit)
        }
    }
    static func buttonDraw<L: ControlDrawing>(
        _ button: UIDataGridView.Button, view: UIDataGridView, focused: String?, hovered: String?, into list: inout L
    ) {
        let key = view.id(for: button.control)
        let enabled = button.enabled && view.available
        let state: UIControls.State =
            !enabled ? .disabled : focused == key ? .focused : hovered == key ? .hovered : .normal
        if let selection = view.selectionRect, selection.contains(button.rect) {
            list.commands.append(.roundedStroke(button.rect.inset(1), 5, 1, .onPrimary.opacity(0.3)))
            list.commands.append(.centerText(button.rect, button.title, 12, .onPrimary, false))
            if enabled { list.hits.append(.init(button.rect, .choose, key, accessibility: .init(label: button.title))) }
            if focused == key { list.commands.append(.roundedStroke(button.rect.inset(2), 4, 1.5, .onPrimary)) }
            return
        }
        switch button.control.kind {
        case .columnShow:
            let r = button.rect
            UIControls.checkbox(
                button.title, checked: button.selected, in: Rect(r.x + 6, r.y, max(0, r.width - 6), r.height),
                state: state, action: enabled ? .choose : nil, value: key, into: &list)
        case .columnPinLeft, .columnPinRight, .columnEarlier, .columnLater:
            let kind = button.control.kind
            let label = view.model.column(button.control.column)?.label ?? button.control.column
            let pin = kind == .columnPinLeft || kind == .columnPinRight
            let title =
                kind == .columnPinLeft
                ? "Pin " + label + " left"
                : kind == .columnPinRight
                    ? "Pin " + label + " right"
                    : kind == .columnEarlier ? "Move " + label + " left" : "Move " + label + " right"
            let rotation =
                kind == .columnPinLeft
                ? -Double.pi / 2 : kind == .columnPinRight ? Double.pi / 2 : kind == .columnEarlier ? Double.pi : 0
            UIControls.button(
                "", in: button.rect, variant: .ghost, state: state, icon: pin ? .pin : .arrowDown,
                iconRotation: rotation, action: enabled ? .choose : nil, value: key, accessibilityLabel: title,
                into: &list)
            if button.selected { list.commands.append(.rounded(button.rect.inset(3), 4, .accent.opacity(0.12))) }
        case .searchCase, .searchWord, .searchRegex:
            let title =
                button.control.kind == .searchCase
                ? "Match case" : button.control.kind == .searchWord ? "Whole words" : "Regular expression"
            // The generic text button reserves24px of padding, consuming this
            // entire compact flag target. Keep its shared chrome but draw the
            // short label within the full target instead.
            UIControls.button(
                "", in: button.rect, variant: button.selected ? .primary : .ghost, state: state,
                action: enabled ? .choose : nil, value: key, accessibilityLabel: title, into: &list)
            list.commands.append(
                .centerText(
                    button.rect, button.title, 10, enabled ? (button.selected ? .onPrimary : .text) : .muted, true))
        default:
            UIControls.button(
                button.title, in: button.rect, variant: button.selected ? .primary : .ghost, state: state,
                action: enabled ? .choose : nil, value: key, into: &list)
        }
        if let tint = button.tint { list.commands.append(.roundedStroke(button.rect.inset(1), 5, 1, tint)) }
        if let index = list.hits.indices.last, list.hits[index].value == key {
            list.hits[index].accessibility.role = button.role
            if button.role == .radio || button.role == .checkbox {
                list.hits[index].accessibility.checked = button.selected
            }
        }
    }
    static func checkbox<L: ControlDrawing>(
        _ rect: Rect, checked: Bool, mixed: Bool, id: String, label: String, enabled: Bool, into list: inout L
    ) {
        let box = Rect(rect.x + (rect.width - 14) / 2, rect.y + (rect.height - 14) / 2, 14, 14)
        list.commands.append(.rounded(box, 3, checked || mixed ? .accent : .panel))
        list.commands.append(.roundedStroke(box, 3, 1, .line))
        if checked { list.commands.append(.icon(box.inset(2), .check, .onPrimary)) }
        if mixed { list.commands.append(.line(box.x + 3, box.y + 7, box.x + 11, box.y + 7, 1.5, .onPrimary)) }
        if enabled {
            list.hits.append(
                .init(rect, .choose, id, accessibility: .init(label: label, role: .checkbox, checked: checked)))
        }
    }
    public static func drawOverlays<L: ControlDrawing>(
        _ view: UIDataGridView, viewport: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout L
    ) {
        guard view.visible else { return }
        if let ghost = view.ghost, let destination = view.ghostDestination {
            list.commands.append(
                .layer(
                    .init(
                        id: view.id + ".filter-drag", revision: ghost.revision, width: ghost.rect.width,
                        height: ghost.rect.height, in: destination,
                        rotation: view.reducedMotion || view.landing != nil ? 0 : Double.pi / 120, opacity: 0.97,
                        commands: ghost.commands)))
        }
        guard let popup = view.popup else { return }
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        list.commands.append(.backdrop(popup.rect, 7, 1))
        list.commands.append(.rounded(popup.rect, 7, .panel))
        list.commands.append(.roundedStroke(popup.rect, 7, 1, .line))
        list.text(
            popup.title, popup.rect.x + 10, popup.rect.y + 10, max(0, popup.rect.width - 20), size: 12, ink: .text)
        let clip = Rect(popup.rect.x, popup.rect.y + 34, popup.rect.width, max(0, popup.rect.height - 38))
        list.commands.append(.clip(clip))
        for button in popup.items where button.rect.clipped(to: clip).height > 0 {
            let start = list.hits.count
            buttonDraw(button, view: view, focused: focused, hovered: hovered, into: &list)
            for i in start..<list.hits.count { list.hits[i].rect = list.hits[i].rect.clipped(to: clip) }
        }
        list.commands.append(.unclip)
    }
}

extension UIDataGridView {
    public func draw<L: ControlDrawing>(
        focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [], into list: inout L
    ) { UIDataGridDrawing.draw(self, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list) }
    public func drawOverlays<L: ControlDrawing>(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        UIDataGridDrawing.drawOverlays(
            self, viewport: viewport, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list)
    }
}
