import Foundation

extension UIDataGrid {
    mutating func resetForQuery() {
        setPage(0)
        if selection.mode == .exclude { setSelection(.init()) }
    }
    public mutating func setFilter(_ value: FilterGroup) {
        guard value != filter else { return }
        effects.append(.filterChanged(value))
        if !options.controlled.contains(.filter) {
            filter = value
            rebuildProjection()
        }
        resetForQuery()
    }
    public mutating func setSort(_ value: Sort?) {
        guard value != sort else { return }
        effects.append(.sortChanged(value))
        if !options.controlled.contains(.sort) {
            sort = value
            rebuildProjection()
        }
        resetForQuery()
    }
    public mutating func cycleSort(_ key: String) {
        guard column(key) != nil else { return }
        setSort(sort?.key == key ? (sort?.dir == 1 ? .init(key: key, dir: -1) : nil) : .init(key: key, dir: 1))
    }
    public mutating func setSelection(_ value: Selection) {
        guard value != selection else { return }
        effects.append(.selectionChanged(value))
        if !options.controlled.contains(.selection) {
            selection = value
            selectionRevision &+= 1
            refreshPageSelection()
        }
    }
    public mutating func setPage(_ value: Int) {
        let next = max(0, value)
        guard next != page else { return }
        effects.append(.pageChanged(next))
        if !options.controlled.contains(.page) {
            page = next
            rebuildProjection(refreshQuery: false)
        }
    }
    public mutating func setPageSize(_ value: Int) {
        guard !infinite, value > 0, value != pageSize else { return }
        effects.append(.pageSizeChanged(value))
        if !options.controlled.contains(.pageSize) {
            pageSize = value
            rebuildProjection(refreshQuery: false)
        }
        setPage(0)
    }
    public mutating func setGroupBy(_ value: String) {
        guard !server, value.isEmpty || groupable.contains(value), value != groupBy else { return }
        groupBy = value
        rebuildProjection(refreshQuery: false)
    }
    public mutating func toggleGroup(_ value: String) {
        if !closedGroups.insert(value).inserted { closedGroups.remove(value) }
        rebuildProjection(refreshQuery: false)
    }
    public mutating func toggleRow(_ id: Key, on: Bool, shift: Bool = false) {
        let nav = projection.navigationKeys
        var ids = [id]
        if shift, let anchor = rangeAnchor, let a = nav.firstIndex(of: anchor), let b = nav.firstIndex(of: id) {
            ids = Array(nav[min(a, b)...max(a, b)])
        }
        setSelection(selection.setting(ids, on: on))
        rangeAnchor = id
    }
    public mutating func selectPage(_ on: Bool) {
        setSelection(selection.setting(projection.pageRows.map(\.key), on: on))
    }
    public mutating func selectGroup(_ value: String, on: Bool) {
        for d in projection.displayRows {
            if case .group(let g) = d, g.value == value {
                setSelection(selection.setting(g.rows.map(\.key), on: on))
                return
            }
        }
    }
    public mutating func selectAll() {
        setSelection(server ? .init(mode: .exclude) : .init(keys: Set(projection.rows.map(\.key))))
    }
    public mutating func clearSelection() { setSelection(.init()) }
    @discardableResult public mutating func setHidden(_ key: String, hidden: Bool) -> Bool {
        guard column(key) != nil else { return false }
        var next = hiddenColumns
        if hidden {
            guard !next.contains(key), visibleColumns.count > 1 else { return false }
            next.append(key)
        } else {
            guard next.contains(key) else { return false }
            next.removeAll { $0 == key }
        }
        effects.append(.hiddenColumnsChanged(next))
        if !options.controlled.contains(.hiddenColumns) {
            hiddenColumns = next
            rebuildColumns()
        }
        return true
    }
    public mutating func setPin(_ key: String, side: Pin?) {
        guard column(key) != nil else { return }
        var next = pinnedColumns
        next.left.removeAll { $0 == key }
        next.right.removeAll { $0 == key }
        if side == .left { next.left.append(key) }
        if side == .right { next.right.insert(key, at: 0) }
        guard next != pinnedColumns else { return }
        effects.append(.pinnedColumnsChanged(next))
        if !options.controlled.contains(.pinnedColumns) {
            pinnedColumns = next
            rebuildColumns()
        }
    }
    @discardableResult public mutating func moveColumn(_ key: String, step: Int, shown: Bool = true) -> Bool {
        let zone = pin(for: key)
        let list = (shown ? visibleColumns : arrangedColumns).filter { pin(for: $0.key) == zone }.map(\.key)
        guard let i = list.firstIndex(of: key) else { return false }
        let j = i + (step < 0 ? -1 : 1)
        guard list.indices.contains(j) else { return false }
        moveColumnTo(key, target: list[j], after: step > 0)
        return true
    }
    public mutating func moveColumn(_ key: String, before target: String) {
        guard pin(for: key) == pin(for: target) else { return }
        moveColumnTo(key, target: target, after: false)
    }
    public mutating func moveColumnTo(_ key: String, target: String, after: Bool) {
        guard key != target, column(key) != nil, column(target) != nil, pin(for: key) == pin(for: target) else {
            return
        }
        var order = columnOrder.filter { $0 != key }
        guard let at = order.firstIndex(of: target) else { return }
        order.insert(key, at: at + (after ? 1 : 0))
        effects.append(.columnOrderChanged(order))
        if !options.controlled.contains(.columnOrder) {
            columnOrder = order
            rebuildColumns()
        }
    }
    @discardableResult public mutating func resizeColumn(_ key: String, width: Double) -> Bool {
        guard column(key) != nil, width.isFinite else { return false }
        let next = max(60, width)
        guard widths[key] != next else { return false }
        widths[key] = next
        rebuildColumns()
        effects.append(.columnResized(key, next))
        return true
    }
    public mutating func resetColumns() {
        let order = columns.map(\.key)
        let hidden = columns.filter(\.hidden).map(\.key)
        let pins =
            options.pinnedColumns
            ?? (columns.contains { $0.pin != nil }
                ? Pinned(
                    left: columns.filter { $0.pin == .left }.map(\.key),
                    right: columns.filter { $0.pin == .right }.map(\.key))
                : Pinned(left: columns.first.map { [$0.key] } ?? []))
        effects.append(.columnOrderChanged(order))
        effects.append(.hiddenColumnsChanged(hidden))
        effects.append(.pinnedColumnsChanged(pins))
        if !options.controlled.contains(.columnOrder) { columnOrder = order }
        if !options.controlled.contains(.hiddenColumns) { hiddenColumns = hidden }
        if !options.controlled.contains(.pinnedColumns) { pinnedColumns = pins }
        rebuildColumns()
    }
    @discardableResult public mutating func setSearchDraft(_ value: String, at time: Double) -> Bool {
        guard accept(time) else { return false }
        guard value != searchDraft else { return true }
        searchDraft = value
        nextDeadline = value == searchQuery ? nil : time + 0.150
        return true
    }
    @discardableResult public mutating func clearSearch(at time: Double) -> Bool {
        guard accept(time) else { return false }
        searchDraft = ""
        nextDeadline = nil
        if !searchQuery.isEmpty {
            searchQuery = ""
            effects.append(.searchChanged(""))
            rebuildProjection()
            resetForQuery()
        }
        return true
    }
    public mutating func setSearchFlags(_ value: SearchFlags) {
        guard value != searchFlags else { return }
        searchFlags = value
        rebuildProjection()
    }
    @discardableResult public mutating func advance(to time: Double) -> Bool {
        guard accept(time) else { return false }
        guard let deadline = nextDeadline, time >= deadline else { return true }
        nextDeadline = nil
        if searchQuery != searchDraft {
            searchQuery = searchDraft
            effects.append(.searchChanged(searchQuery))
            rebuildProjection()
            resetForQuery()
        }
        return true
    }
    mutating func accept(_ time: Double) -> Bool {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return false }
        lastTime = time
        return true
    }
    public mutating func acknowledgeRows(_ value: [Row]) {
        let next = Self.uniqueRows(value)
        guard next != rows else { return }
        rows = next
        if !server { rowCount = rows.count }
        rebuildIndex()
        loadedAtLastLoadMore = nil
        rebuildProjection()
    }
    public mutating func acknowledgeFilter(_ value: FilterGroup) {
        guard value != filter else { return }
        filter = value
        rebuildProjection()
    }
    public mutating func acknowledgeSort(_ value: Sort?) {
        guard value != sort else { return }
        sort = value
        rebuildProjection()
    }
    public mutating func acknowledgeSelection(_ value: Selection) {
        guard value != selection else { return }
        selection = value
        selectionRevision &+= 1
        refreshPageSelection()
    }
    public mutating func acknowledgePage(_ value: Int) {
        let n = max(0, value)
        guard n != page else { return }
        page = n
        rebuildProjection(refreshQuery: false)
    }
    public mutating func acknowledgePageSize(_ value: Int) {
        guard !infinite, value > 0, value != pageSize else { return }
        pageSize = value
        rebuildProjection(refreshQuery: false)
    }
    public mutating func acknowledgeColumns(order: [String]? = nil, hidden: [String]? = nil, pinned: Pinned? = nil) {
        if let order { columnOrder = order }
        if let hidden { hiddenColumns = hidden }
        if let pinned { pinnedColumns = pinned }
        rebuildColumns()
    }
    public mutating func setServerStatus(loading: Bool, error: String?, total: Int, hasMore: Bool = true) {
        guard server else { return }
        self.loading = loading
        self.error = error
        rowCount = max(0, total)
        self.hasMore = hasMore
        rebuildProjection(refreshQuery: false)
    }
    public mutating func requestRetry() { if canRetry { effects.append(.retry) } }
    public mutating func requestLoadMore() {
        guard infinite, hasMore, !loading, loadedAtLastLoadMore != rows.count else { return }
        loadedAtLastLoadMore = rows.count
        effects.append(.loadMore)
    }
    public func rawEditText(row key: Key, column field: String) -> String? {
        row(key).map { ($0.values[field] ?? .null).rawText }
    }
    @discardableResult public mutating func commitEdit(row key: Key, column field: String, text: String) -> EditResult {
        guard let index = rowIndex[key], let c = column(field) else { return .missing }
        guard c.canEdit else { return .notEditable }
        let old = rows[index].values[field] ?? .null
        if old.rawText == text { return .accepted }
        let value: Value
        if let parse = parsers[field] {
            switch parse(text) {
            case .success(let parsed): value = parsed
            case .failure(let e): return .rejected(e.message.isEmpty ? "Not a valid \(c.label)" : e.message)
            }
        } else if c.kind == .number {
            guard let number = Self.numeric(text) else {
                return .rejected(
                    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "Enter a number for \(c.label)" : "\(c.label) needs a number")
            }
            value = .number(number)
        } else {
            value = .text(text)
        }
        if case .number(let n) = value, !n.isFinite { return .rejected("\(c.label) needs a number") }
        if value == old { return .accepted }
        var next = rows
        next[index].values[field] = value
        next[index].display.removeValue(forKey: field)
        if options.rowLabelField == field { next[index].label = value.rawText }
        commitRows(next)
        return .accepted
    }
    mutating func commitRows(_ next: [Row]) {
        effects.append(.rowsChanged(next))
        if !options.controlled.contains(.rows) {
            rows = next
            rowCount = rows.count
            rebuildIndex()
            rebuildProjection()
        }
    }
    public mutating func deleteSelected() {
        guard canDelete else { return }
        let removed = selectedLoaded
        if server {
            effects.append(.delete(selection, removed))
            return
        }
        guard !removed.isEmpty else { return }
        let before = rows
        let ids = Set(removed.map(\.key))
        undoGeneration &+= 1
        let generation = undoGeneration
        undoSnapshots[generation] = (before, removed)
        undoOrder.append(generation)
        if undoOrder.count > 50 {
            let expired = undoOrder.removeFirst()
            undoSnapshots.removeValue(forKey: expired)
        }
        commitRows(before.filter { !ids.contains($0.key) })
        clearSelection()
        effects.append(
            .toast(
                .init(
                    "Deleted \(removed.count) \(removed.count==1 ? "row":"rows")", undo: true,
                    undoGeneration: generation)))
    }
    public mutating func undoDelete() {
        guard let generation = undoOrder.last else { return }
        undoDelete(generation: generation)
    }
    public mutating func undoDelete(generation: UInt64) {
        guard let (before, removed) = undoSnapshots.removeValue(forKey: generation) else { return }
        undoOrder.removeAll { $0 == generation }
        let current = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
        let gone = Set(removed.map(\.key))
        let known = Set(before.map(\.key))
        var restored: [Row] = []
        for row in before {
            if gone.contains(row.key) {
                restored.append(row)
            } else if let latest = current[row.key] {
                restored.append(latest)
            }
        }
        restored.append(contentsOf: rows.filter { !known.contains($0.key) })
        commitRows(restored)
    }
    public mutating func requestExport() {
        let loaded = selectedLoaded
        if loaded.isEmpty {
            effects.append(
                .toast(
                    .init("Nothing to export", description: "None of the selected rows are loaded yet", warning: true)))
            return
        }
        exportGeneration &+= 1
        let cols = visibleColumns
        var lines = [cols.map { Self.csvCell($0.label, text: false) }.joined(separator: ",")]
        lines.append(
            contentsOf: loaded.map { r in
                cols.map { Self.csvCell(cellText(r, $0), text: $0.kind != .number) }.joined(separator: ",")
            })
        let slug = options.label.lowercased().replacingOccurrences(
            of: "[^a-z0-9]+", with: "-", options: .regularExpression
        ).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let request = ExportRequest(
            generation: exportGeneration, filename: (slug.isEmpty ? "rows" : slug) + ".csv",
            csv: "\u{feff}" + lines.joined(separator: "\r\n"), rows: loaded, selection: selection,
            unloadedCount: max(0, selectedCount - loaded.count), custom: options.customExport)
        pendingExport = request
        effects.append(.export(request))
    }
    @discardableResult public mutating func completeExport(generation: UInt64, succeeded: Bool) -> Bool {
        guard let request = pendingExport, request.generation == generation else { return false }
        pendingExport = nil
        effects.append(
            .toast(
                succeeded
                    ? .init(
                        "Exported \(request.rows.count) \(request.rows.count==1 ? "row":"rows")",
                        description: request.filename
                            + (request.unloadedCount > 0
                                ? " · only loaded rows: \(request.unloadedCount) selected \(request.unloadedCount==1 ? "row":"rows") not included"
                                : ""))
                    : .init("Couldn’t export", description: "The host refused to save the file", warning: true)))
        return true
    }
    @discardableResult public mutating func acknowledgeExport(generation: UInt64, success: Bool) -> Bool {
        completeExport(generation: generation, succeeded: success)
    }
    public mutating func cancelPendingExport() {
        pendingExport = nil
        exportGeneration &+= 1
    }
    public static func csvCell(_ raw: String, text: Bool) -> String {
        let risky = text && raw.first.map { "=+-@\t\r".contains($0) } == true
        let value = risky ? "'" + raw : raw
        return value.contains(",") || value.contains("\"") || value.contains("\r") || value.contains("\n")
            || value != value.trimmingCharacters(in: .whitespacesAndNewlines)
            ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
    }
}
