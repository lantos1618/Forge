import Foundation

extension UIDataGridView {
    struct Surface: Sendable { var rect: Rect, ink: Ink, radius: Double = 6 }
    mutating func add(
        _ control: Control, _ rect: Rect, _ title: String, selected: Bool = false, enabled: Bool = true,
        role: ControlRegion<ControlAction>.AccessibilityRole = .button, tint: Ink? = nil
    ) {
        buttons.append(
            .init(
                control: control, rect: rect, title: title, selected: selected, enabled: enabled, role: role, tint: tint
            ))
        controls[id(for: control)] = control
    }
    mutating func addField(
        _ control: Control, _ rect: Rect, _ text: String, kind: Field.Kind, placeholder: String = "",
        error: String? = nil, selectAll: Bool = false
    ) {
        let value = id(for: control)
        if fieldGenerations[value] == nil {
            fieldSequence &+= 1
            fieldGenerations[value] = fieldSequence
        }
        fields.append(
            .init(
                id: value, rect: rect, text: compositionDraft[value] ?? text, placeholder: placeholder, error: error,
                kind: kind, selectAll: selectAll, generation: fieldGenerations[value]!))
        fieldControls[value] = control
        controls[value] = control
    }
    func condition(_ id: String) -> UIDataGrid.Condition? {
        model.filter.children.flatMap(\.conditions).first { $0.id == id }
    }
    func group(_ id: String, in root: UIDataGrid.FilterGroup? = nil) -> UIDataGrid.FilterGroup? {
        let root = root ?? model.filter
        if root.id == id { return root }
        for child in root.children { if case .group(let g) = child, let result = group(id, in: g) { return result } }
        return nil
    }
    mutating func buildChrome(in rect: Rect) {
        buttons = []
        labels = []
        fields = []
        fieldControls = [:]
        controls = [:]
        surfaces = []
        filterGroupRects = [:]
        blockRects = [:]
        let h = coarse ? 36.0 : 28.0
        let gap = 6.0
        let w = max(0, rect.width - 16)
        let x = rect.x + 8
        let start = rect.y + 8
        var y = start
        var cx = x
        for mode in FilterMode.allCases {
            let width = mode == .bricks ? 60.0 : mode == .text ? 50 : 64
            add(
                .init(.filterMode, value: mode.rawValue), Rect(cx, y, width, h), mode.rawValue.capitalized,
                selected: filterMode == mode, role: .radio)
            cx += width + 2
        }
        let count =
            model.server
            ? "\(model.projection.total) rows" : "\(model.projection.rows.count) of \(model.rows.count) rows"
        if rect.width >= 600 {
            labels.append(.init(rect: Rect(cx + 8, y, max(0, rect.x + rect.width - cx - 16), h), text: count))
        }
        y += h + 8
        switch filterMode {
        case .bricks:
            let flat = model.filter.children.allSatisfy {
                if case .condition = $0 { return true }
                return false
            }
            if flat {
                cx = x
                var lineHeight = h
                for (i, node) in model.filter.children.enumerated() {
                    guard case .condition(let c) = node else { continue }
                    let cw = min(w, 300.0 + (i == 0 ? 0 : 42))
                    if cx > x, cx + cw > rect.x + rect.width - 8 {
                        cx = x
                        y += lineHeight + gap
                        lineHeight = h
                    }
                    if i == 0 {
                        labels.append(.init(rect: Rect(cx, y, 34, h), text: "Where"))
                        cx += 34
                    } else {
                        add(.init(.filterJoin, nodeID: model.filter.id), Rect(cx, y, 42, h), model.filter.join.rawValue)
                        cx += 46
                    }
                    let end = min(rect.x + rect.width - 8, cx + min(258, w - (i == 0 ? 34 : 46)))
                    conditionControls(c, in: Rect(cx, y, max(0, end - cx), h), block: false)
                    cx = end + gap
                }
                if cx + 80 > rect.x + rect.width - 8 {
                    cx = x
                    y += h + gap
                }
                add(.init(.filterAdd, value: "condition"), Rect(cx, y, min(80, w), h), "+ Filter")
                y += h + 8
            } else {
                let text =
                    "This filter uses nested groups: "
                    + UIDataGridFilter.serialize(model.filter, columns: model.columns)
                let lines = UIFeedbackText.lines(text, width: max(1, w), size: 12)
                for line in lines {
                    labels.append(.init(rect: Rect(x, y, w, 18), text: line))
                    y += 18
                }
                add(.init(.filterBlocks), Rect(x, y, min(116, w), h), "Edit in Blocks")
                add(.init(.filterFlatten), Rect(x + min(122, w), y, max(0, min(72, w - 122)), h), "Flatten")
                y += h + 8
            }
        case .text:
            let value = filterDraft ?? UIDataGridFilter.serialize(model.filter, columns: model.columns)
            addField(
                .init(.filterValue, nodeID: "__query"), Rect(x, y, w, coarse ? 40 : 30), value, kind: .filterQuery,
                placeholder: "status is Active and mrr > 500", error: filterError)
            y += (coarse ? 40 : 30) + 4
            let status =
                filterError
                ?? (value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "No filter · showing everything" : "✓ Valid query")
            for line in UIFeedbackText.lines(status, width: max(1, w), size: 11) {
                labels.append(
                    .init(rect: Rect(x, y, w, 16), text: line, ink: filterError == nil ? .success : .danger, size: 11))
                y += 16
            }
            cx = x
            for col in model.columns {
                let cw = min(w, UIFeedbackText.width(col.label.lowercased(), size: 11) + 16)
                if cx > x, cx + cw > rect.x + rect.width - 8 {
                    cx = x
                    y += (coarse ? 32 : 24) + 4
                }
                add(
                    .init(.filterField, nodeID: "__query", column: col.key), Rect(cx, y, cw, coarse ? 32 : 24),
                    col.label.lowercased())
                cx += cw + 4
            }
            y += (coarse ? 32 : 24) + 8
        case .blocks:
            let side = measuredViewportWidth >= 768 && w >= 400
            var paletteY = y
            var c = x
            for (i, value) in ["condition", "AND", "OR"].enumerated() {
                let title = ["where … is …", "all of", "any of"][i]
                let pw = side ? 170.0 : min(110, max(0, (w - 12) / 3))
                add(
                    .init(.filterAdd, value: value), Rect(c, paletteY, pw, h + 4), title,
                    tint: value == "OR" ? .syntaxString : value == "AND" ? .syntaxNumber : .accent)
                if side { paletteY += h + 12 } else { c += pw + 6 }
            }
            if !side { y += h + 16 }
            let bx = side ? x + 182 : x
            let bw = side ? max(0, w - 182) : w
            y = blockGroup(model.filter, x: bx, y: y, width: bw, root: true)
            if side { y = max(y, paletteY) }
            let help = "Drag ⠿ to reorder or drop a block inside a group to nest it. Text and Bricks stay in sync."
            for line in UIFeedbackText.lines(help, width: max(1, w), size: 11) {
                labels.append(.init(rect: Rect(x, y, w, 16), text: line, size: 11))
                y += 16
            }
            y += 8
        }
        if rect.width < 600 {
            labels.append(.init(rect: Rect(x, y, w, 18), text: count, size: 11))
            y += 22
        }
        let filterBottom = y
        surfaces.insert(
            .init(rect: Rect(rect.x, rect.y, rect.width, max(0, filterBottom - rect.y)), ink: .raised), at: 0)
        let searchHeight = coarse ? 40.0 : 28.0
        let searchWidth = min(380, w)
        let queryWidth = max(0, searchWidth - 104)
        labels.append(.init(rect: Rect(x, y, 24, searchHeight), text: "rg", size: 11, mono: true))
        addField(
            .init(.search), Rect(x + 28, y, queryWidth, searchHeight), model.searchDraft, kind: .search,
            placeholder: "search every cell, regex ok: north|quill",
            error: model.projection.searchError.isEmpty ? nil : model.projection.searchError)
        for (i, pair) in [(Kind.searchCase, "Aa"), (.searchWord, "\\b"), (.searchRegex, ".*")].enumerated() {
            let selected = i == 0 ? model.searchFlags.cs : i == 1 ? model.searchFlags.w : model.searchFlags.rx
            add(
                .init(pair.0), Rect(x + 28 + queryWidth + Double(i) * 24, y, 24, searchHeight), pair.1,
                selected: selected)
        }
        var actionX = x + searchWidth + 8
        if rect.width < 720 {
            y += searchHeight + 8
            actionX = x
        }
        let groupWidth = model.server || model.groupable.isEmpty ? 0.0 : 140
        if groupWidth > 0 {
            add(
                .init(.groupBy), Rect(actionX, y, groupWidth, searchHeight),
                "Group by: " + (model.column(model.groupBy)?.label ?? "None"))
            actionX += groupWidth + 8
        }
        if !model.groupBy.isEmpty, !model.server {
            add(
                .init(.groupsToggle), Rect(actionX, y, 102, searchHeight),
                allGroupsClosed ? UIStrings.Action.expandAll : "Collapse all")
            actionX += 110
        }
        if actionX + 82 > rect.x + rect.width - 8 {
            actionX = x
            y += searchHeight + 8
        }
        add(.init(.columns), Rect(actionX, y, min(82, w), searchHeight), "Columns")
        y += searchHeight + 8
        var status = model.loading ? UIStrings.Status.loading : ""
        if !model.projection.searchError.isEmpty {
            status = model.projection.searchError
        } else if !model.searchQuery.isEmpty {
            status =
                "\(model.projection.hits) matches"
                + (model.server ? " on this page" : " in \(model.projection.rows.count) rows")
            if model.projection.truncatedAt > 0 {
                status +=
                    " · search too slow, showing the first \(model.projection.truncatedAt) of \(model.projection.searchedRows) rows"
            }
        }
        if !status.isEmpty {
            for line in UIFeedbackText.lines(status, width: max(1, w), size: 11) {
                labels.append(
                    .init(
                        rect: Rect(x, y, w, 16), text: line,
                        ink: model.projection.searchError.isEmpty ? .muted : .danger, size: 11))
                y += 16
            }
            y += 4
        }
        if let error = model.error {
            for line in UIFeedbackText.lines(error, width: max(1, w - 64), size: 12) {
                labels.append(.init(rect: Rect(x, y, max(0, w - 64), 18), text: line, ink: .danger))
                y += 18
            }
            if model.canRetry {
                add(.init(.retry), Rect(rect.x + rect.width - 64, y - 28, 56, 28), UIStrings.Action.retry)
            }
            y += 8
        }
        chromeEnd = y - rect.y
        add(
            .init(.jumpRows), Rect(rect.x + max(0, rect.width - 112), rect.y + 4, min(108, rect.width), 28),
            "Jump to rows")
    }
    mutating func conditionControls(_ c: UIDataGrid.Condition, in rect: Rect, block: Bool) {
        let grip = block ? 22.0 : 0
        let delete = coarse ? 32.0 : 24
        let remaining = max(0, rect.width - grip - delete)
        let field = min(88, remaining * 0.35)
        let op = min(70, remaining * 0.30)
        let value = max(0, remaining - field - op)
        if block { add(.init(.filterGrip, nodeID: c.id), Rect(rect.x, rect.y, grip, rect.height), "⠿") }
        var x = rect.x + grip
        add(
            .init(.filterField, nodeID: c.id), Rect(x, rect.y, field, rect.height),
            model.column(c.field)?.label ?? c.field)
        x += field
        add(.init(.filterOperator, nodeID: c.id), Rect(x, rect.y, op, rect.height), c.op)
        x += op
        if model.column(c.field)?.options != nil, c.op != "contains" {
            add(.init(.filterValue, nodeID: c.id), Rect(x, rect.y, value, rect.height), c.value)
        } else {
            let invalid =
                model.column(c.field)?.kind == .number
                && !c.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && UIDataGrid.numeric(c.value) == nil
            addField(
                .init(.filterValue, nodeID: c.id), Rect(x, rect.y, value, rect.height), c.value, kind: .filterValue,
                placeholder: "value", error: invalid ? "Not a number: this filter is ignored" : nil)
        }
        add(.init(.filterRemove, nodeID: c.id), Rect(rect.x + rect.width - delete, rect.y, delete, rect.height), "×")
    }
    mutating func blockGroup(_ group: UIDataGrid.FilterGroup, x: Double, y: Double, width: Double, root: Bool) -> Double
    {
        let h = coarse ? 40.0 : 32.0
        let start = y
        let color: Ink = group.join == .and ? .syntaxNumber : .syntaxString
        var cy = y + h + 8
        add(
            .init(.filterJoin, nodeID: group.id), Rect(x + (root ? 8 : 28), y + 2, min(72, max(0, width - 48)), h - 4),
            group.join == .and ? "all of" : "any of", tint: color)
        if !root {
            add(.init(.filterGrip, nodeID: group.id), Rect(x, y, 24, h), "⠿")
            add(.init(.filterRemove, nodeID: group.id), Rect(x + max(0, width - 28), y + 2, min(26, width), h - 4), "×")
        }
        if group.children.isEmpty {
            labels.append(.init(rect: Rect(x + 22, cy, max(0, width - 30), 24), text: "Drop blocks here", size: 11))
            cy += 32
        }
        for node in group.children {
            switch node {
            case .condition(let c):
                let rect = Rect(x + 14, cy, max(0, width - 22), coarse ? 40 : 32)
                surfaces.append(.init(rect: rect, ink: .accent.opacity(0.16)))
                conditionControls(c, in: rect, block: true)
                blockRects[c.id] = rect
                let bodyControl = Control(.filterGrip, nodeID: c.id, value: "body")
                controls[id(for: bodyControl)] = bodyControl
                cy += rect.height + 10
            case .group(let g):
                let end = blockGroup(g, x: x + 14, y: cy, width: max(0, width - 22), root: false)
                blockRects[g.id] = Rect(x + 14, cy, max(0, width - 22), end - cy)
                let bodyControl = Control(.filterGrip, nodeID: g.id, value: "body")
                controls[id(for: bodyControl)] = bodyControl
                cy = end + 8
            }
        }
        cy += 12
        let rect = Rect(x, start, width, max(0, cy - start))
        filterGroupRects[group.id] = Rect(x + 14, start + h, max(0, width - 14), max(0, cy - start - h))
        surfaces.insert(.init(rect: rect, ink: color.opacity(0.12)), at: 0)
        return cy
    }
    var allGroupsClosed: Bool {
        let groups = model.projection.displayRows.compactMap { row -> UIDataGrid.GroupSummary? in
            if case .group(let g) = row { return g }
            return nil
        }
        return !groups.isEmpty && groups.allSatisfy(\.closed)
    }
    func selectionHeight(width: Double) -> Double {
        guard model.selectedCount > 0 else { return 0 }
        let h = coarse ? 36.0 : 28.0
        let w = max(1, width - 20)
        let label = (model.selection.mode == .exclude ? "All " : "") + "\(model.selectedCount) selected"
        var widths = [UIFeedbackText.width(label, size: 13)]
        if model.selection.mode == .include, model.pageSelection == .all,
            model.projection.total > model.projection.pageRows.count
        {
            widths.append(min(w, 146))
        }
        widths += [50, 60]
        if model.canDelete { widths.append(60) }
        var rows = 1
        var x = 0.0
        for width in widths {
            if x > 0, x + width > w {
                rows += 1
                x = 0
            }
            x += width + 6
        }
        return 10 + max(coarse ? 52 : 44, Double(rows) * (h + 4) + 8)
    }
    mutating func buildFooter() {
        var y = gridRect.y + gridRect.height
        if model.paged {
            let h = coarse ? 80.0 : 48.0
            pagerRect = Rect(bounds.x, y, bounds.width, h)
            let size = coarse ? 36.0 : 28.0
            let x = bounds.x + 8
            add(.init(.pageSize), Rect(x, y + 6, min(108, bounds.width - 16), size), "Rows: \(model.pageSize)")
            let right = bounds.x + bounds.width - 8
            let py = y + (coarse ? 42 : 6)
            add(.init(.previousPage), Rect(right - 56, py, 26, size), "‹", enabled: model.projection.page > 0)
            add(
                .init(.nextPage), Rect(right - 26, py, 26, size), "›",
                enabled: model.projection.page + 1 < model.projection.pageCount)
            labels.append(
                .init(
                    rect: Rect(x + (coarse ? 0 : 116), py, max(0, bounds.width - (coarse ? 80 : 204)), size),
                    text: "Page \(model.projection.page+1) of \(model.projection.pageCount)", size: 11))
            y += h
        } else {
            pagerRect = nil
        }
        if model.selectedCount > 0 {
            let h = selectionHeight(width: bounds.width)
            let item = coarse ? 36.0 : 28.0
            let label = (model.selection.mode == .exclude ? "All " : "") + "\(model.selectedCount) selected"
            let labelWidth = min(max(1, bounds.width - 20), UIFeedbackText.width(label, size: 13))
            selectionRect = Rect(bounds.x, y + 10, bounds.width, h - 10)
            labels.append(.init(rect: Rect(bounds.x + 10, y + 16, labelWidth, item), text: label, ink: .onPrimary))
            var x = bounds.x + 10 + labelWidth + 6
            var by = y + 14
            if model.selection.mode == .include, model.pageSelection == .all,
                model.projection.total > model.projection.pageRows.count
            {
                let width = min(146, max(1, bounds.width - 20))
                if x + width > bounds.x + bounds.width - 10 {
                    x = bounds.x + 10
                    by += item + 4
                }
                add(.init(.selectAll), Rect(x, by, width, item), "Select all \(model.projection.total)")
                x += width + 6
            }
            for (kind, title, width) in [
                (Kind.clearSelection, UIStrings.Action.clear, 50.0), (.export, "Export", 60), (.delete, "Delete", 60),
            ] where kind != .delete || model.canDelete {
                if x + width > bounds.x + bounds.width - 10 {
                    x = bounds.x + 10
                    by += item + 4
                }
                add(.init(kind), Rect(x, by, width, item), title)
                x += width + 6
            }
        } else {
            selectionRect = nil
        }
    }
    mutating func placePopup() {
        guard var p = popup else { return }
        let anchor = buttons.first { $0.control == p.anchor }?.rect ?? Rect(bounds.x, bounds.y, 1, 1)
        let width = min(300, max(0, viewport.width - 16))
        let rowHeight = coarse ? 36.0 : 28.0
        let height = min(max(0, viewport.height - 16), 40 + Double(p.rowCount) * rowHeight)
        let x = min(max(viewport.x + 8, anchor.x), max(viewport.x + 8, viewport.x + viewport.width - width - 8))
        let below = anchor.y + anchor.height + 4
        let y = below + height <= viewport.y + viewport.height - 8 ? below : max(viewport.y + 8, anchor.y - height - 4)
        p.rect = Rect(x, y, width, height)
        p.offset = min(max(0, p.offset), max(0, Double(p.rowCount) * rowHeight - max(0, height - 40)))
        for i in p.items.indices {
            if p.anchor.kind == .columns, i < p.items.count - 1 {
                let row = i / 5
                let col = i % 5
                let title = max(0, width - 8 - 112)
                p.items[i].rect = Rect(
                    x + 4 + (col == 0 ? 0 : title + Double(col - 1) * 28), y + 36 + Double(row) * rowHeight - p.offset,
                    col == 0 ? title : 28, rowHeight)
            } else {
                let row = p.anchor.kind == .columns ? p.rowCount - 1 : i
                p.items[i].rect = Rect(x + 4, y + 36 + Double(row) * rowHeight - p.offset, max(0, width - 8), rowHeight)
            }
            controls[id(for: p.items[i].control)] = p.items[i].control
        }
        popup = p
    }
}
