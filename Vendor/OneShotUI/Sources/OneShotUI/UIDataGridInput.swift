import Foundation

extension UIDataGridView {
    func defaultField() -> String {
        model.columns.dropFirst().first { $0.kind != .number && $0.options == nil }?.key ?? model.columns.first?.key
            ?? ""
    }
    mutating func newID() -> String {
        localSequence += 1
        return id + ".filter." + String(localSequence)
    }
    mutating func popupOptions(_ anchor: Control, title: String, values: [(String, String)], selected: String) {
        let items = values.map { value, label in
            Button(
                control: .init(anchor.kind, nodeID: anchor.nodeID, column: anchor.column, value: value, choice: true),
                rect: Rect(0, 0, 0, 0), title: label, selected: value == selected)
        }
        popup = .init(anchor: anchor, title: title, items: items, rect: Rect(0, 0, 0, 0))
        refresh()
        if let item = popup?.items.first(where: { $0.selected }) ?? popup?.items.first { focus(item.control) }
    }
    mutating func openColumns(_ anchor: Control) {
        var items: [Button] = []
        for column in model.arrangedColumns {
            let hidden = model.hiddenColumns.contains(column.key)
            let pin = model.pin(for: column.key)
            let zone = model.arrangedColumns.filter { model.pin(for: $0.key) == pin }
            let index = zone.firstIndex { $0.key == column.key } ?? 0
            items.append(
                .init(
                    control: .init(.columnShow, column: column.key), rect: Rect(0, 0, 0, 0), title: column.label,
                    selected: !hidden, enabled: hidden || model.visibleColumns.count > 1, role: .checkbox))
            items.append(
                .init(
                    control: .init(.columnPinLeft, column: column.key), rect: Rect(0, 0, 0, 0), title: "←",
                    selected: pin == .left))
            items.append(
                .init(
                    control: .init(.columnPinRight, column: column.key), rect: Rect(0, 0, 0, 0), title: "→",
                    selected: pin == .right))
            items.append(
                .init(
                    control: .init(.columnEarlier, column: column.key), rect: Rect(0, 0, 0, 0), title: "↑",
                    enabled: index > 0))
            items.append(
                .init(
                    control: .init(.columnLater, column: column.key), rect: Rect(0, 0, 0, 0), title: "↓",
                    enabled: index + 1 < zone.count))
        }
        items.append(.init(control: .init(.columnsReset), rect: Rect(0, 0, 0, 0), title: "Reset columns"))
        popup = .init(anchor: anchor, title: "Columns", items: items, rect: Rect(0, 0, 0, 0))
        refresh()
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        lastTime = time
        if value == id + ".selectPage" {
            model.selectPage(model.pageSelection != .all)
            refresh()
            return true
        }
        guard let control = control(for: value) else { return false }
        return activate(control, at: time)
    }
    @discardableResult public mutating func activate(_ control: Control, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        lastTime = time
        if let button = buttons.first(where: { $0.control == control }), !button.enabled { return false }
        switch control.kind {
        case .cell:
            guard let row = control.row else { return false }
            cursor = (row, control.column)
            focus(control)
        case .pageCheckbox: model.selectPage(model.pageSelection != .all)
        case .rowCheckbox:
            guard let row = control.row else { return false }
            model.toggleRow(row, on: !model.isSelected(row))
        case .header: model.cycleSort(control.column)
        case .resize, .filterGrip: return false
        case .filterMode:
            guard let mode = FilterMode(rawValue: control.value) else { return false }
            filterMode = mode
            filterDraft = nil
            filterError = nil
            popup = nil
        case .filterBlocks:
            filterMode = .blocks
            filterDraft = nil
            filterError = nil
        case .filterFlatten:
            model.setFilter(UIDataGridFilter.flatten(model.filter))
            filterDraft = nil
            filterError = nil
        case .filterJoin:
            guard let group = group(control.nodeID) else { return false }
            model.setFilter(UIDataGridFilter.setJoin(model.filter, id: group.id, join: group.join == .and ? .or : .and))
            filterDraft = nil
        case .filterRemove:
            model.setFilter(UIDataGridFilter.remove(model.filter, id: control.nodeID))
            filterDraft = nil
        case .filterAdd:
            let node: UIDataGrid.FilterNode
            let newID = newID()
            let field = defaultField()
            if control.value == "condition" {
                node = .condition(UIDataGridFilter.defaultCondition(field: field, columns: model.columns, id: newID))
            } else {
                let join: UIDataGrid.Join = control.value == "OR" ? .or : .and
                let optionField = model.columns.first { $0.options != nil }?.key ?? field
                node = .group(
                    .init(
                        id: newID, join: join,
                        children: [
                            .condition(
                                UIDataGridFilter.defaultCondition(
                                    field: optionField, columns: model.columns, id: self.newID()))
                        ]))
            }
            var root = model.filter
            root.children.append(node)
            model.setFilter(root)
            filterDraft = nil
            refresh()
            if case .condition(let c) = node { focus(.init(.filterValue, nodeID: c.id)) }
            return true
        case .filterField:
            if control.nodeID == "__query" {
                let field = model.column(control.column)
                let token =
                    (field?.label.contains(" ") == true ? control.column : field?.label.lowercased() ?? control.column)
                let old = (filterDraft ?? UIDataGridFilter.serialize(model.filter, columns: model.columns))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let suffix =
                    old.isEmpty
                    ? "" : (old.lowercased().hasSuffix("and") || old.lowercased().hasSuffix("or") ? " " : " and ")
                applyFilterText(old + suffix + token + " ")
                refresh()
                focus(.init(.filterValue, nodeID: "__query"))
                return true
            }
            guard let c = condition(control.nodeID) else { return false }
            if control.choice {
                model.setFilter(
                    UIDataGridFilter.updateCondition(
                        model.filter, id: c.id, field: control.value, columns: model.columns))
                popup = nil
                filterDraft = nil
            } else {
                popupOptions(
                    control, title: "Field", values: model.columns.map { ($0.key, $0.label) }, selected: c.field)
                return true
            }
        case .filterOperator:
            guard let c = condition(control.nodeID), let column = model.column(c.field) else { return false }
            if control.choice {
                model.setFilter(
                    UIDataGridFilter.updateCondition(model.filter, id: c.id, op: control.value, columns: model.columns))
                popup = nil
                filterDraft = nil
            } else {
                popupOptions(
                    control, title: "Operator", values: UIDataGridFilter.operators(for: column).map { ($0, $0) },
                    selected: c.op)
                return true
            }
        case .filterValue:
            if fields.contains(where: { $0.id == id(for: control) }) {
                focus(control)
                return true
            }
            guard let c = condition(control.nodeID) else { return false }
            if control.choice {
                model.setFilter(
                    UIDataGridFilter.updateCondition(
                        model.filter, id: c.id, value: control.value, columns: model.columns))
                popup = nil
                filterDraft = nil
            } else {
                popupOptions(
                    control, title: "Value", values: (model.column(c.field)?.options ?? []).map { ($0, $0) },
                    selected: c.value)
                return true
            }
        case .search:
            focus(control)
            return true
        case .searchCase, .searchWord, .searchRegex:
            var flags = model.searchFlags
            if control.kind == .searchCase {
                flags.cs.toggle()
            } else if control.kind == .searchWord {
                flags.w.toggle()
            } else {
                flags.rx.toggle()
            }
            model.setSearchFlags(flags)
        case .groupBy:
            if control.choice {
                model.setGroupBy(control.value)
                verticalScroll = 0
                popup = nil
            } else {
                popupOptions(
                    control, title: "Group by",
                    values: [("", "None")] + model.groupable.map { ($0, model.column($0)?.label ?? $0) },
                    selected: model.groupBy)
                return true
            }
        case .groupToggle: model.toggleGroup(control.value)
        case .groupCheckbox:
            guard
                let group = model.projection.displayRows.compactMap({ row -> UIDataGrid.GroupSummary? in
                    if case .group(let g) = row, g.value == control.value { return g }
                    return nil
                }).first
            else { return false }
            model.selectGroup(control.value, on: !group.rows.allSatisfy { model.isSelected($0.key) })
        case .groupsToggle:
            let closed = allGroupsClosed
            for row in model.projection.displayRows {
                if case .group(let g) = row, g.closed == closed { model.toggleGroup(g.value) }
            }
        case .columns: if popup?.anchor.kind == .columns { popup = nil } else { openColumns(control) }
        case .columnShow:
            _ = model.setHidden(control.column, hidden: !model.hiddenColumns.contains(control.column))
            openColumns(.init(.columns))
        case .columnPinLeft:
            model.setPin(control.column, side: model.pin(for: control.column) == .left ? nil : .left)
            openColumns(.init(.columns))
        case .columnPinRight:
            model.setPin(control.column, side: model.pin(for: control.column) == .right ? nil : .right)
            openColumns(.init(.columns))
        case .columnEarlier, .columnLater:
            _ = model.moveColumn(control.column, step: control.kind == .columnEarlier ? -1 : 1, shown: false)
            openColumns(.init(.columns))
        case .columnsReset:
            model.resetColumns()
            openColumns(.init(.columns))
            pending.append(.announce("Columns reset"))
        case .pageSize:
            if control.choice, let size = Int(control.value) {
                model.setPageSize(size)
                verticalScroll = 0
                popup = nil
            } else {
                popupOptions(
                    control, title: "Rows per page", values: model.pageSizes.map { (String($0), String($0)) },
                    selected: String(model.pageSize))
                return true
            }
        case .previousPage:
            model.setPage(max(0, model.projection.page - 1))
            verticalScroll = 0
        case .nextPage:
            model.setPage(min(model.projection.pageCount - 1, model.projection.page + 1))
            verticalScroll = 0
        case .clearSelection: model.clearSelection()
        case .selectAll: model.selectAll()
        case .export: model.requestExport()
        case .delete: model.deleteSelected()
        case .retry: model.requestRetry()
        case .jumpRows:
            jumpToRows()
            return true
        }
        refresh()
        return true
    }
    mutating func applyFilterText(_ text: String) {
        filterDraft = text
        switch UIDataGridFilter.parse(text, columns: model.columns, rootID: model.filter.id) {
        case .success(let root):
            filterError = nil
            model.setFilter(root)
            verticalScroll = 0
        case .failure(let error): filterError = error.message
        }
    }
    @discardableResult public mutating func updateField(
        id value: String, text: String, at time: Double, isComposing: Bool = false, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(time), visible, let field = field(value), generation == nil || generation == field.generation,
            let control = fieldControls[value]
        else { return false }
        lastTime = time
        if isComposing {
            compositionDraft[value] = text
            return true
        }
        compositionDraft.removeValue(forKey: value)
        switch field.kind {
        case .search: _ = model.setSearchDraft(text, at: time)
        case .filterQuery: applyFilterText(text)
        case .filterValue:
            model.setFilter(
                UIDataGridFilter.updateCondition(model.filter, id: control.nodeID, value: text, columns: model.columns))
            filterDraft = nil
            verticalScroll = 0
        case .cell:
            guard editor?.row == control.row, editor?.column == control.column else { return false }
            editor?.text = text
            editor?.error = nil
        }
        refresh()
        return true
    }
    @discardableResult public mutating func commitField(id value: String, at time: Double, generation: UInt64? = nil)
        -> Bool
    {
        guard accepts(time), let field = field(value), generation == nil || generation == field.generation else {
            return false
        }
        lastTime = time
        if field.kind == .cell {
            guard let current = editor else { return false }
            switch model.commitEdit(row: current.row, column: current.column, text: current.text) {
            case .rejected(let reason):
                editor?.error = reason
                pending.append(.announce(reason))
                refresh()
                return false
            case .accepted:
                editor = nil
                flashCell = (current.row, current.column, time)
                refresh()
                focus(.init(.cell, row: current.row, column: current.column))
                return true
            case .missing, .notEditable:
                editor = nil
                refresh()
                return false
            }
        }
        if field.kind == .filterQuery, filterError != nil { return false }
        return true
    }
    @discardableResult public mutating func cancelField(id value: String, at time: Double, generation: UInt64? = nil)
        -> Bool
    {
        guard accepts(time), let field = field(value), generation == nil || generation == field.generation else {
            return false
        }
        lastTime = time
        compositionDraft.removeValue(forKey: value)
        if field.kind == .cell, let current = editor {
            editor = nil
            refresh()
            focus(.init(.cell, row: current.row, column: current.column))
            return true
        }
        if field.kind == .search { _ = model.clearSearch(at: time) }
        refresh()
        return true
    }
    @discardableResult public mutating func beginEdit(row: UIDataGrid.Key, column: String, at time: Double) -> Bool {
        guard accepts(time), visible, model.column(column)?.canEdit == true,
            let text = model.rawEditText(row: row, column: column)
        else { return false }
        lastTime = time
        cursor = (row, column)
        editor = .init(row: row, column: column, text: text, error: nil)
        activeCell = nil
        refresh()
        focus(.init(.cell, row: row, column: column), selectAll: true)
        return true
    }
    mutating func jumpToRows() {
        guard let key = cursor?.row ?? model.projection.navigationKeys.first,
            let column = cursor?.column ?? model.visibleColumns.first?.key
        else { return }
        revealCell(row: key, column: column)
    }
    mutating func revealCell(row: UIDataGrid.Key, column: String) {
        cursor = (row, column)
        if let index = rowMap[row], let layout,
            let offset = UIDataGridLayout.reveal(row: index, column: column, in: layout)
        {
            horizontalScroll = offset.horizontal
            verticalScroll = offset.vertical
        }
        refresh()
        focus(.init(.cell, row: row, column: column))
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false, caretAtStart: Bool = false, caretAtEnd: Bool = false
    ) -> Bool {
        guard accepts(time), visible, !isComposing else { return false }
        lastTime = time
        let value = focused ?? focusedID
        let control = value.flatMap { self.control(for: $0) }
        let shift = modifiers.contains(.shift)
        let mod = !modifiers.intersection([.command, .control]).isEmpty
        if let popup {
            if key == .escape {
                self.popup = nil
                refresh()
                focus(popup.anchor)
                return true
            }
            if [UIKey.arrowDown, .arrowUp, .home, .end].contains { key == $0 } {
                let enabled = popup.items.filter(\.enabled)
                guard !enabled.isEmpty else { return true }
                let current = enabled.firstIndex { self.id(for: $0.control) == value } ?? 0
                let index =
                    key == .home
                    ? 0
                    : key == .end
                        ? enabled.count - 1 : (current + (key == .arrowDown ? 1 : enabled.count - 1)) % enabled.count
                focus(enabled[index].control)
                return true
            }
            if key == .enter || key == .space {
                guard let control else { return true }
                return activate(control, at: time)
            }
        }
        if let value, let field = field(value), isEditing {
            if key == .escape { return cancelField(id: value, at: time) }
            if key == .enter, field.kind == .cell { return commitField(id: value, at: time) }
            if field.kind == .search, key == .arrowDown, !modifiers.contains(.option) {
                jumpToRows()
                return true
            }
            let toolbar = field.kind == .filterValue || field.kind == .filterQuery
            if !toolbar || !(key == .arrowLeft && caretAtStart || key == .arrowRight && caretAtEnd) { return false }
        }
        guard let control else { return false }
        if control.kind == .header, mod, shift, key == .arrowLeft || key == .arrowRight {
            _ = model.moveColumn(control.column, step: key == .arrowLeft ? -1 : 1)
            refresh()
            focus(control)
            return true
        }
        if control.kind == .cell, let row = control.row {
            let nav = model.projection.navigationKeys
            let cols = model.visibleColumns
            guard !nav.isEmpty, !cols.isEmpty else { return false }
            var ri = navigationMap[row] ?? 0
            var ci = cols.firstIndex { $0.key == control.column } ?? 0
            let page = max(1, Int((layout?.rowsViewport.height ?? 0) / actualRowHeight) - 1)
            switch key {
            case .arrowDown: ri += 1
            case .arrowUp: ri -= 1
            case .arrowLeft: ci -= 1
            case .arrowRight: ci += 1
            case .home:
                ci = 0
                if mod { ri = 0 }
            case .end:
                ci = cols.count - 1
                if mod { ri = nav.count - 1 }
            case .pageDown: ri += page
            case .pageUp: ri -= page
            case .enter, "F2": return beginEdit(row: row, column: control.column, at: time)
            case .space:
                model.toggleRow(row, on: !model.isSelected(row), shift: shift)
                refresh()
                return true
            default: return false
            }
            revealCell(row: nav[min(nav.count - 1, max(0, ri))], column: cols[min(cols.count - 1, max(0, ci))].key)
            return true
        }
        if control.kind.rawValue.hasPrefix("filter"), !modifiers.reservesNavigation,
            [UIKey.arrowLeft, .arrowRight, .home, .end].contains { key == $0 }
        {
            let ids = toolbarIDs
            let at = ids.firstIndex(of: value ?? "") ?? 0
            guard !ids.isEmpty else { return false }
            let index =
                key == .home
                ? 0 : key == .end ? ids.count - 1 : (at + (key == .arrowRight ? 1 : ids.count - 1)) % ids.count
            if let c = self.control(for: ids[index]) { focus(c) }
            return true
        }
        if key == .enter || key == .space { return activate(control, at: time) }
        return false
    }
    var toolbarIDs: [String] {
        buttons.filter { $0.control.kind.rawValue.hasPrefix("filter") && $0.enabled }.map { id(for: $0.control) }
            + fields.filter { $0.kind == .filterValue || $0.kind == .filterQuery }.map(\.id)
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, x: Double, y: Double, touch: Bool = false, clickCount: Int = 1,
        modifiers: UICompositeModifiers = [], at time: Double
    ) -> Bool {
        guard accepts(time), visible, x.isFinite, y.isFinite, viewport.contains(x, y), let control = control(for: value)
        else { return false }
        lastTime = time
        if popup != nil, !overlayPanels.contains(where: { $0.contains(x, y) }) {
            popup = nil
            refresh()
        }
        switch control.kind {
        case .resize:
            pointer = .resize(
                control.column, x, model.widths[control.column] ?? model.column(control.column)?.width ?? 120)
        case .header:
            if touch {
                pointer = .click(control, x, y, touch, clickCount, modifiers)
            } else {
                pointer = .header(control.column, x, y, false)
                headerDrop = nil
            }
        case .filterGrip:
            pointer = .block(control.nodeID, x, y, !touch || control.value != "body", time, touch)
            blockDragging = false
        default: pointer = .click(control, x, y, touch, clickCount, modifiers)
        }
        pending.append(.capture(true))
        return true
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), visible, x.isFinite, y.isFinite, let pointer else { return false }
        lastTime = time
        switch pointer {
        case .click(let control, let sx, let sy, let touch, let count, let mods):
            if touch, hypot(x - sx, y - sy) > 8 {
                cancelPointer(at: time)
            } else {
                self.pointer = .click(control, sx, sy, touch, count, mods)
            }
        case .resize(let column, let sx, let width):
            _ = model.resizeColumn(column, width: max(60, width + x - sx))
            refresh()
        case .header(let column, let sx, let sy, let dragging):
            let started = dragging || abs(x - sx) >= 6
            self.pointer = .header(column, sx, sy, started)
            if started, let layout {
                let columns = layout.columns.filter { model.pin(for: $0.key) == model.pin(for: column) }
                let hit = columns.first { x < $0.rect.x + $0.rect.width / 2 } ?? columns.last
                if let hit { headerDrop = (hit.key, x >= hit.rect.x + hit.rect.width / 2) }
            }
        case .block(let node, let sx, let sy, let armed, let began, let touch):
            if !armed {
                if hypot(x - sx, y - sy) > 8 { cancelPointer(at: time) }
                return true
            }
            guard blockDragging || hypot(x - sx, y - sy) >= 5 else { return true }
            if !blockDragging { captureGhost(node: node, x: sx, y: sy) }
            blockDragging = true
            self.pointer = .block(node, sx, sy, true, began, touch)
            dragPoint = (x, y)
            edgeDeadline = time + 1.0 / 60
            let target = filterGroupRects.filter { $0.value.contains(x, y) }.min {
                $0.value.width * $0.value.height < $1.value.width * $1.value.height
            }
            if let target, let group = group(target.key) {
                let index =
                    group.children.firstIndex { child in
                        guard let rect = blockRects[child.id] else { return false }
                        return y < rect.y + rect.height / 2
                    } ?? group.children.count
                if let moved = UIDataGridFilter.move(root: model.filter, node: node, into: target.key, index: index),
                    moved != model.filter
                {
                    model.setFilter(moved)
                    refresh()
                }
            }
        }
        return true
    }
    @discardableResult public mutating func pointerUp(x: Double, y: Double, at time: Double, cancelled: Bool = false)
        -> Bool
    {
        guard accepts(time), x.isFinite, y.isFinite, let pointer else { return false }
        lastTime = time
        self.pointer = nil
        pending.append(.capture(false))
        defer {
            headerDrop = nil
            blockDragging = false
            dragPoint = nil
        }
        if case .resize(let column, _, let width) = pointer, let final = model.widths[column], final != width {
            pending.append(.model(.columnResized(column, final)))
        }
        guard !cancelled, visible else {
            ghost = nil
            landing = nil
            edgeDeadline = nil
            return true
        }
        switch pointer {
        case .click(let control, let sx, let sy, let touch, let count, let mods):
            guard hypot(x - sx, y - sy) < (touch ? 9 : 6) else { return true }
            if control.kind == .cell, let row = control.row {
                cursor = (row, control.column)
                if count >= 2 || touch && activeCell?.row == row && activeCell?.column == control.column {
                    _ = beginEdit(row: row, column: control.column, at: time)
                } else if touch, model.column(control.column)?.canEdit == true {
                    activeCell = (row, control.column)
                    refresh()
                    focus(control)
                } else {
                    focus(control)
                }
            } else if control.kind == .rowCheckbox, let row = control.row {
                model.toggleRow(row, on: !model.isSelected(row), shift: mods.contains(.shift))
                refresh()
            } else {
                _ = activate(control, at: time)
            }
        case .header(let column, _, _, let dragging):
            if dragging, let target = headerDrop {
                model.moveColumnTo(column, target: target.0, after: target.1)
                refresh()
            } else {
                _ = activate(.init(.header, column: column), at: time)
            }
        case .resize: collect()
        case .block:
            if blockDragging, let ghost, let target = blockRects[ghost.node] {
                landing = (ghostDestination ?? ghost.rect, target, time)
            } else {
                ghost = nil
            }
            edgeDeadline = nil
        }
        return true
    }
    public mutating func dismissOverlays(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        popup = nil
        refresh()
    }
    public mutating func dispose(at time: Double) {
        guard accepts(time) else { return }
        cancelPointer(at: time)
        popup = nil
        editor = nil
        pendingFocusID = nil
        focusedID = nil
        fields = []
        fieldControls = [:]
        fieldGenerations = [:]
        compositionDraft = [:]
        available = false
        visible = false
        model.cancelPendingExport()
    }
}
