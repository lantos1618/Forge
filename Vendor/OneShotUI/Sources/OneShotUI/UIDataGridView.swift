import Foundation

/// Presentation and native-host intent for the pinned DataGrid. The model
/// owns data/query semantics; this value owns scroll, editor and pointer state.
public struct UIDataGridView: Sendable {
    public enum Virtualization: Sendable {
        case automatic(Int)
        case always, never
    }
    public enum FilterMode: String, CaseIterable, Sendable, Hashable { case bricks, text, blocks }
    public enum Kind: String, Sendable, Hashable {
        case cell, rowCheckbox, pageCheckbox, header, resize, filterMode, filterField, filterOperator, filterValue,
            filterRemove, filterJoin, filterAdd, filterFlatten, filterBlocks, filterGrip, search, searchCase,
            searchWord, searchRegex, groupBy, groupToggle, groupCheckbox, groupsToggle, columns, columnShow,
            columnPinLeft, columnPinRight, columnEarlier, columnLater, columnsReset, pageSize, previousPage, nextPage,
            clearSelection, selectAll, export, delete, retry, jumpRows
    }
    public struct Control: Sendable, Hashable {
        public var kind: Kind, nodeID: String, row: UIDataGrid.Key?, column: String, value: String, choice: Bool
        public init(
            _ kind: Kind, nodeID: String = "", row: UIDataGrid.Key? = nil, column: String = "", value: String = "",
            choice: Bool = false
        ) {
            self.kind = kind
            self.nodeID = nodeID
            self.row = row
            self.column = column
            self.value = value
            self.choice = choice
        }
    }
    public struct Field: Sendable, Equatable {
        public enum Kind: String, Sendable { case search, filterQuery, filterValue, cell }
        public let id: String, rect: Rect, text, placeholder: String, error: String?, kind: Kind, selectAll: Bool,
            generation: UInt64
    }
    public struct FocusRequest: Sendable, Equatable { public let id: String, rect: Rect?, selectAll: Bool }
    public enum Effect: Sendable {
        case model(UIDataGrid.Effect)
        case focus(FocusRequest)
        case capture(Bool)
        case announce(String)
        case reveal(Rect)
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
        public init(
            consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
            remainderHorizontal: Double = 0
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public struct Editor: Sendable {
        public let row: UIDataGrid.Key, column: String
        public var text: String, error: String?
    }
    struct Button: Sendable {
        var control: Control, rect: Rect, title: String, selected = false, enabled = true,
            role: ControlRegion<ControlAction>.AccessibilityRole = .button, tint: Ink? = nil
    }
    struct Label: Sendable { var rect: Rect, text: String, ink: Ink = .muted, size: Double = 12, mono = false }
    struct CachedCell: Sendable {
        var text: String, matches: [UIDataGrid.Match], runs: [StyledTextRun], width: Double,
            markWidths: [(Double, Double)]
    }
    struct Cell: Sendable {
        var control: Control, rect, clip: Rect, text: String, runs: [StyledTextRun], numeric: Bool, badge: Ink?,
            selected: Bool, editing: Bool, active: Bool, flash: Double, textWidth: Double, highlightRects: [Rect]
    }
    struct PreparedRow: Sendable {
        var rect: Rect, displayIndex: Int, key: UIDataGrid.Key?, selected: Bool, cells: [Cell],
            group: UIDataGrid.GroupSummary?, summary: String = "", label: String = ""
    }
    struct Popup: Sendable {
        var anchor: Control, title: String, items: [Button], rect: Rect, offset: Double = 0
        var rowCount: Int { anchor.kind == .columns ? (max(0, items.count - 1) + 4) / 5 + 1 : items.count }
    }
    enum Pointer: Sendable {
        case click(Control, Double, Double, Bool, Int, UICompositeModifiers)
        case resize(String, Double, Double)
        case header(String, Double, Double, Bool)
        case block(String, Double, Double, Bool, Double, Bool)
    }
    public var model: UIDataGrid
    public let id: String
    public let rowHeightOverride: Double?, virtualization: Virtualization
    var cellMetricBuildCount: UInt64 = 0
    var cellMetrics: [String: CachedCell] = [:]
    var rowMotion = ControlMotion(), sortMotion = ControlMotion(), sortAngles: [String: Double] = [:],
        skeletons: [Rect] = [], shimmerProgress = 0.0
    var groupGeometryRevision: UInt64?, groupSelectionRevision: UInt64?, groupSelected: [String: Bool] = [:],
        groupSummaries: [String: String] = [:], prefixRowHeight = 0.0
    public internal(set) var filterMode: FilterMode = .bricks, editor: Editor?, height = 0.0
    var lastTime = 0.0, available = false, visible = false, reducedMotion = false
    var horizontalScroll = 0.0, verticalScroll = 0.0, layout: UIDataGridLayout.Snapshot?
    public internal(set) var fields: [Field] = []
    var metricRevision = 0, preparedRowCount = 0
    public internal(set) var cursor: (row: UIDataGrid.Key, column: String)?, focusedID: String?, pendingFocusID: String?
    var bounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    var prefix = UIDataGridLayout.RowIndex(heights: []), prefixRevision: UInt64?, prefixCoarse = false
    var surfaces: [Surface] = [], fieldGenerations: [String: UInt64] = [:], fieldSequence: UInt64 = 0,
        compositionDraft: [String: String] = [:]
    var preparedColumns: [UIDataGridLayout.Column] = [], buttons: [Button] = [], labels: [Label] = [],
        preparedRows: [PreparedRow] = [], fieldControls: [String: Control] = [:], controls: [String: Control] = [:]
    var filterDraft: String?, filterError: String?, popup: Popup?, pointer: Pointer?,
        activeCell: (row: UIDataGrid.Key, column: String)?,
        flashCell: (row: UIDataGrid.Key, column: String, at: Double)?
    var navigationMap: [UIDataGrid.Key: Int] = [:], headerDrop: (String, Bool)?, blockDragging = false,
        dragPoint: (Double, Double)?
    var ghost: Ghost?, landing: (from: Rect, to: Rect, at: Double)?, edgeDeadline: Double?
    var pending: [Effect] = [], localSequence = 0, coarse = false, chromeEnd = 0.0, gridRect = Rect(0, 0, 0, 0),
        pagerRect: Rect?, selectionRect: Rect?, filterGroupRects: [String: Rect] = [:], blockRects: [String: Rect] = [:]
    var measuredWidth = -1.0, measuredViewportWidth = -1.0, preparedRevision: UInt64?, measureKey = "",
        rowMap: [UIDataGrid.Key: Int] = [:], lastEndCount = -1
    public init(
        model: UIDataGrid, id: String = "data.grid", rowHeight: Double? = nil,
        virtualization: Virtualization = .automatic(100)
    ) {
        self.model = model
        self.id = id
        rowHeightOverride = rowHeight.flatMap { $0.isFinite && $0 >= 1 ? $0 : nil }
        self.virtualization = virtualization
    }
    var actualRowHeight: Double { rowHeightOverride ?? (coarse ? 44 : 38) }
    var virtualRows: Bool {
        if model.infinite { return true }
        switch virtualization {
        case .always: return true
        case .never: return false
        case .automatic(let threshold): return model.projection.displayRows.count > max(0, threshold)
        }
    }
    public var navigationToolbarIDs: [String] { toolbarIDs }
    public var firstCellID: String? {
        guard let row = model.projection.navigationKeys.first, let column = model.visibleColumns.first?.key else {
            return nil
        }
        return id(for: .init(.cell, row: row, column: column))
    }
    public var preparedCellCount: Int { preparedRows.reduce(0) { $0 + $1.cells.count } }
    public var isCapturing: Bool { pointer != nil }
    public var overlayPanels: [Rect] { popup.map { [$0.rect] } ?? [] }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (model.loading || landing != nil || rowMotion.isAnimating || sortMotion.isAnimating
                || flashCell.map { lastTime - $0.at < 0.8 } == true)
    }
    public var nextDeadline: Double? {
        var values = [model.nextDeadline, visible ? edgeDeadline : nil].compactMap { $0 }
        if visible, case .block(_, _, _, let armed, let began, let touch)? = pointer, !armed, touch {
            values.append(began + 0.35)
        }
        return values.min()
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    static func token(_ value: String) -> String {
        Data(value.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
            of: "/", with: "_"
        ).replacingOccurrences(of: "=", with: "")
    }
    public func id(for control: Control) -> String {
        if control.kind == .pageCheckbox { return id + ".selectPage" }
        let row =
            control.row.map { key in
                switch key {
                case .number(let value): return "n" + String(value)
                case .string(let value): return "s" + Self.token(value)
                }
            } ?? ""
        return id + "." + control.kind.rawValue + "." + Self.token(control.nodeID) + "." + row + "."
            + Self.token(control.column) + (control.choice ? ".choice" : "")
            + (!control.value.isEmpty ? ".value." + Self.token(control.value) : "")
    }
    public func control(for value: String) -> Control? { controls[value] ?? fieldControls[value] }
    public func field(_ value: String) -> Field? { fields.first { $0.id == value } }
    public mutating func takeEffects() -> [Effect] {
        collect()
        let result = pending
        pending.removeAll(keepingCapacity: true)
        return result
    }
    mutating func collect() {
        for effect in model.takeEffects() {
            if case .columnResized = effect, case .resize? = pointer { continue }
            pending.append(.model(effect))
        }
    }
    mutating func focus(_ control: Control, selectAll: Bool = false) {
        let value = id(for: control)
        pendingFocusID = value
        if var panel = popup, let item = panel.items.first(where: { $0.control == control }) {
            let top = panel.rect.y + 36
            let bottom = panel.rect.y + panel.rect.height - 4
            if item.rect.y < top {
                panel.offset = max(0, panel.offset + item.rect.y - top)
            } else if item.rect.y + item.rect.height > bottom {
                panel.offset += item.rect.y + item.rect.height - bottom
            }
            popup = panel
            placePopup()
        }
        let rect =
            fields.first { $0.id == value }?.rect ?? buttons.first { $0.control == control }?.rect ?? popup?.items.first
        { $0.control == control }?.rect ?? cellRect(control)
        pending.append(.focus(.init(id: value, rect: rect, selectAll: selectAll)))
        if let rect { pending.append(.reveal(rect)) }
    }
    public mutating func acknowledgeFocus(id value: String, at time: Double) -> Bool {
        guard accepts(time), available, controls[value] != nil || fieldControls[value] != nil else { return false }
        lastTime = time
        focusedID = value
        if pendingFocusID == value { pendingFocusID = nil }
        return true
    }
    func cellRect(_ control: Control) -> Rect? {
        guard let key = control.row, let index = rowMap[key] else { return nil }
        return layout?.cellRect(row: index, column: control.column)
    }
    mutating func rebuildPrefix() {
        guard prefixRevision != model.geometryRevision || prefixCoarse != coarse || prefixRowHeight != actualRowHeight
        else { return }
        var heights: [Double] = []
        var map: [UIDataGrid.Key: Int] = [:]
        for (i, row) in model.projection.displayRows.enumerated() {
            switch row {
            case .row(let value):
                heights.append(actualRowHeight)
                map[value.key] = i
            case .group: heights.append(36)
            }
        }
        prefix = .init(heights: heights)
        rowMap = map
        navigationMap = Dictionary(
            uniqueKeysWithValues: model.projection.navigationKeys.enumerated().map { ($0.element, $0.offset) })
        prefixRevision = model.geometryRevision
        prefixCoarse = coarse
        prefixRowHeight = actualRowHeight
        metricRevision += 1
    }
    @discardableResult public mutating func measure(width: Double, viewportWidth: Double, coarse: Bool = false)
        -> Double
    {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, viewportWidth >= 0 else { return 0 }
        self.coarse = coarse
        measuredWidth = width
        measuredViewportWidth = viewportWidth
        rebuildPrefix()
        var probe = self
        probe.buildChrome(in: Rect(0, 0, width, 0))
        chromeEnd = probe.chromeEnd
        let rh = actualRowHeight
        let count = model.projection.displayRows.count
        let empty =
            model.loading && count == 0
            ? Double(max(3, min(10, Int(min(11, max(0, floor(model.maxHeight / rh)))) - 1))) * rh
            : (count == 0 ? 100 : 0)
        let extra = model.infinite && model.loading && model.hasMore && count > 0 ? rh * 3 : 0
        let gridHeight = min(model.maxHeight, rh + (prefix.starts.last ?? 0) + empty + extra)
        height = chromeEnd + gridHeight + (model.paged ? (coarse ? 80 : 48) : 0) + selectionHeight(width: width)
        return height
    }
    public mutating func prepare(
        in rect: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard accepts(time), UIDataGridLayout.valid(rect), UIDataGridLayout.valid(viewport) else { return }
        lastTime = time
        self.bounds = rect
        self.viewport = viewport
        self.available = available
        visible = available && rect.clipped(to: viewport).width > 0 && rect.clipped(to: viewport).height > 0
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        _ = model.advance(to: time)
        collect()
        if !visible {
            cancelPointer(at: time)
            popup = nil
            flashCell = nil
            rowMotion.reset()
            sortMotion.reset()
            landing = nil
            ghost = nil
            edgeDeadline = nil
            preparedRows = []
            preparedRowCount = 0
            fields = []
            layout = nil
            return
        }
        if reducedMotion || flashCell.map({ time - $0.at >= 0.8 }) == true { flashCell = nil }
        if case .block(let node, let x, let y, false, let began, true)? = pointer, time >= began + 0.35 {
            pointer = .block(node, x, y, true, began, true)
            pending.append(.capture(true))
        }
        if let landing, reducedMotion || time - landing.at >= 0.2 {
            self.landing = nil
            ghost = nil
        }
        advanceEdge(at: time)
        _ = measure(width: rect.width, viewportWidth: viewport.width, coarse: coarse)
        buildChrome(in: rect)
        let rh = actualRowHeight
        let below = (model.paged ? (coarse ? 80.0 : 48) : 0) + selectionHeight(width: rect.width)
        gridRect = Rect(rect.x, rect.y + chromeEnd, rect.width, max(0, height - chromeEnd - below))
        preparedColumns = model.visibleColumns.map {
            .init(key: $0.key, width: model.widths[$0.key] ?? $0.width, pin: model.pin(for: $0.key))
        }
        let keep = cursor.flatMap { rowMap[$0.row] }
        layout = UIDataGridLayout.make(
            in: gridRect, columns: preparedColumns, rows: prefix, rowHeight: rh,
            tailHeight: model.infinite && model.loading && model.hasMore ? rh * 3 : 0, horizontal: horizontalScroll,
            vertical: verticalScroll, virtual: virtualRows, keep: keep)
        if let layout {
            horizontalScroll = layout.offsetX
            verticalScroll = layout.offsetY
        }
        buildRows()
        buildSkeletons()
        buildFooter()
        placePopup()
        preparedRevision = model.revision
        collect()
        if visible, model.infinite, model.hasMore, !model.loading, let end = layout?.visibleRows.upperBound,
            end >= model.projection.displayRows.count - 5, lastEndCount != model.projection.displayRows.count
        {
            lastEndCount = model.projection.displayRows.count
            model.requestLoadMore()
            collect()
        }
    }
    mutating func refresh() {
        prepare(
            in: bounds, viewport: viewport, at: lastTime, available: available, reducedMotion: reducedMotion,
            coarse: coarse)
    }
    public mutating func cancelPointer(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if let pointer {
            if case .resize(let column, _, let width) = pointer, let final = model.widths[column], final != width {
                pending.append(.model(.columnResized(column, final)))
            }
            self.pointer = nil
            ghost = nil
            landing = nil
            edgeDeadline = nil
            blockDragging = false
            dragPoint = nil
            pending.append(.capture(false))
        }
    }
    @discardableResult public mutating func scrollResult(
        by vertical: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> ScrollResult {
        let dy = vertical.isFinite ? vertical : 0
        let dx = horizontal.isFinite ? horizontal : 0
        guard accepts(time), visible, vertical.isFinite, horizontal.isFinite, x.isFinite, y.isFinite,
            viewport.contains(x, y)
        else { return .init(remainderVertical: dy, remainderHorizontal: dx) }
        lastTime = time
        if var p = popup, p.rect.contains(x, y) {
            let old = p.offset
            let maxOffset = max(0, Double(p.rowCount) * (coarse ? 36 : 28) - max(0, p.rect.height - 40))
            let transfer = UIScrollTransfer(delta: dy, offset: old, maximum: maxOffset)
            p.offset = transfer.offset
            popup = p
            refresh()
            return .init(
                consumedVertical: transfer.offset - old, remainderVertical: transfer.remainder, remainderHorizontal: dx)
        }
        guard let layout, layout.grid.contains(x, y) else {
            return .init(remainderVertical: dy, remainderHorizontal: dx)
        }
        let vx = UIScrollTransfer(delta: dx, offset: horizontalScroll, maximum: layout.maximumX)
        let vy = UIScrollTransfer(delta: dy, offset: verticalScroll, maximum: layout.maximumY)
        let cx = vx.offset - horizontalScroll
        let cy = vy.offset - verticalScroll
        horizontalScroll = vx.offset
        verticalScroll = vy.offset
        refresh()
        return .init(
            consumedVertical: cy, consumedHorizontal: cx, remainderVertical: vy.remainder,
            remainderHorizontal: vx.remainder)
    }
}
