import Foundation

/// Generation-safe local fake-provider lifecycle. advance(to:) resolves source
/// fixtures synchronously after injected deadlines; consumers can instead supply
/// complete(_:generation:at:). There are no timers, Tasks or network calls.
public struct UIDataGridServer: Sendable {
    public enum Mode: String, Codable, Sendable { case pages, infinite }
    public struct Query: Sendable, Equatable {
        public var sort: UIDataGrid.Sort?
        public var filter: UIDataGrid.FilterGroup
        public var q: String
        public var offset: Int
        public var limit: Int
        public init(sort: UIDataGrid.Sort?, filter: UIDataGrid.FilterGroup, q: String, offset: Int, limit: Int) {
            self.sort = sort
            self.filter = filter
            self.q = q
            self.offset = max(0, offset)
            self.limit = max(1, limit)
        }
    }
    public struct Request: Sendable, Equatable {
        public var generation: UInt64
        public var query: Query
        public var append: Bool
        public var fail: Bool
        public var startedAt: Double
        public var deadline: Double
    }
    public struct Response: Sendable, Equatable {
        public var rows: [UIDataGrid.Row]
        public var total: Int
        public init(rows: [UIDataGrid.Row], total: Int) {
            self.rows = rows
            self.total = max(0, total)
        }
    }
    public enum Failure: Error, Sendable, Equatable {
        case message(String)
        public var message: String {
            switch self {
            case .message(let s): return s
            }
        }
    }
    public enum Effect: Sendable {
        case request(Request)
        case cancel(UInt64)
        case grid(UIDataGrid.Effect)
    }
    public var grid: UIDataGrid
    public private(set) var mode: Mode = .pages
    public private(set) var fail = false
    public private(set) var trips = 0
    private(set) var lastTime: Double?
    public private(set) var activeRequest: Request?
    public var nextDeadline: Double? {
        let a = activeRequest?.deadline
        let b = grid.nextDeadline
        if let a, let b { return min(a, b) }
        return a ?? b
    }
    public var loading: Bool { grid.loading }
    public var error: String? { grid.error }
    let allRows: [UIDataGrid.Row]
    var generation: UInt64 = 0
    var pending: [Effect] = []
    var mounted = true
    var savedPageSize = 50
    public init(
        rows: [UIDataGrid.Row], columns: [UIDataGrid.Column], at time: Double = 0,
        searchClock: (@Sendable () -> Double)? = nil
    ) {
        allRows = UIDataGrid.uniqueRows(rows)
        var options = UIDataGrid.Options()
        options.server = true
        options.searchClock = searchClock
        options.controlled = [.rows, .sort, .filter, .selection, .page, .pageSize]
        options.sort = .init(key: "mrr", dir: -1)
        options.filter = .init(id: "srv")
        options.pageSize = 50
        options.maxHeight = 380
        options.pinnedColumns = .init(left: ["id"], right: ["status"])
        options.label = "Customers (server)"
        options.rowLabelField = "name"
        options.canRetry = true
        grid = .init(columns: columns, options: options)
        if time.isFinite {
            lastTime = time
            issue(offset: 0, limit: 50, append: false, at: time)
        }
    }
    public static func delay(for query: Query) -> Double {
        0.250 + ((Double(query.offset) / 50 + Double(query.q.utf16.count) * 7).truncatingRemainder(dividingBy: 9))
            * 0.050
    }
    mutating func accept(_ time: Double) -> Bool {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return false }
        lastTime = time
        return true
    }
    mutating func issue(offset: Int, limit: Int, append: Bool, at time: Double) {
        guard mounted else { return }
        if let request = activeRequest { pending.append(.cancel(request.generation)) }
        generation &+= 1
        let query = Query(sort: grid.sort, filter: grid.filter, q: grid.searchQuery, offset: offset, limit: limit)
        let request = Request(
            generation: generation, query: query, append: append, fail: fail, startedAt: time,
            deadline: time + Self.delay(for: query))
        activeRequest = request
        trips += 1
        grid.setServerStatus(loading: true, error: nil, total: grid.rowCount, hasMore: grid.hasMore)
        pending.append(.request(request))
    }
    mutating func replacement(at time: Double) {
        if mode == .pages {
            let multiplication = grid.page.multipliedReportingOverflow(by: grid.pageSize)
            issue(
                offset: multiplication.overflow ? Int.max : multiplication.partialValue, limit: grid.pageSize,
                append: false, at: time)
        } else {
            issue(offset: 0, limit: 100, append: false, at: time)
        }
    }
    public mutating func setFail(_ value: Bool) { fail = value }
    @discardableResult public mutating func setMode(_ value: Mode, at time: Double) -> Bool {
        guard accept(time), mounted else { return false }
        guard value != mode else { return true }
        mode = value
        grid.infinite = value == .infinite
        grid.options.infinite = grid.infinite
        grid.page = 0
        grid.pageSize = grid.infinite ? 0 : savedPageSize
        grid.loadedAtLastLoadMore = nil
        grid.rebuildProjection(refreshQuery: false)
        replacement(at: time)
        return true
    }
    @discardableResult public mutating func retry(at time: Double) -> Bool {
        guard accept(time), mounted else { return false }
        fail = false
        replacement(at: time)
        return true
    }
    @discardableResult public mutating func loadMore(at time: Double) -> Bool {
        guard accept(time), mounted, mode == .infinite, !grid.loading, grid.rows.count < grid.rowCount else {
            return false
        }
        issue(offset: grid.rows.count, limit: 100, append: true, at: time)
        return true
    }
    @discardableResult public mutating func consumeGridEffects(_ incoming: [UIDataGrid.Effect], at time: Double) -> Bool
    {
        guard accept(time), mounted else { return false }
        var replace = false
        var more = false
        var retry = false
        for effect in incoming {
            switch effect {
            case .sortChanged(let s):
                grid.acknowledgeSort(s)
                grid.acknowledgePage(0)
                replace = true
            case .filterChanged(let f):
                grid.acknowledgeFilter(f)
                grid.acknowledgePage(0)
                replace = true
            case .searchChanged:
                grid.acknowledgePage(0)
                replace = true
            case .pageChanged(let page):
                grid.acknowledgePage(page)
                replace = true
            case .pageSizeChanged(let size):
                savedPageSize = size
                grid.acknowledgePageSize(size)
                grid.acknowledgePage(0)
                replace = true
            case .selectionChanged(let s): grid.acknowledgeSelection(s)
            case .retry: retry = true
            case .loadMore: more = true
            case .rowsChanged: break  // source server has controlled rows without onRowsChange
            default: pending.append(.grid(effect))
            }
        }
        if retry {
            fail = false
            replace = true
        }
        if replace { replacement(at: time) } else if more { _ = loadMore(at: time) }
        return true
    }
    @discardableResult public mutating func advance(to time: Double) -> Bool {
        guard accept(time), mounted else { return false }
        _ = grid.advance(to: time)
        let incoming = grid.takeEffects()
        _ = consumeGridEffects(incoming, at: time)
        if let request = activeRequest, time >= request.deadline {
            let result: Result<Response, Failure> =
                request.fail
                ? .failure(.message("503 Service Unavailable: the customers API timed out."))
                : .success(Self.response(rows: allRows, columns: grid.columns, query: request.query))
            _ = complete(result, generation: request.generation, at: time)
        }
        return true
    }
    @discardableResult public mutating func complete(
        _ result: Result<Response, Failure>, generation: UInt64, at time: Double
    ) -> Bool {
        // Check request identity before accepting time: stale data cannot advance
        // the host-owned clock, clear loading or overwrite a newer response.
        guard mounted, let request = activeRequest, request.generation == generation, time.isFinite,
            lastTime.map({ time >= $0 }) ?? true
        else { return false }
        lastTime = time
        activeRequest = nil
        switch result {
        case .success(let response):
            let next =
                request.append ? UIDataGrid.uniqueRows(grid.rows + response.rows) : UIDataGrid.uniqueRows(response.rows)
            grid.acknowledgeRows(next)
            grid.setServerStatus(
                loading: false, error: nil, total: response.total, hasMore: next.count < response.total)
        case .failure(let error):
            grid.setServerStatus(loading: false, error: error.message, total: grid.rowCount, hasMore: grid.hasMore)
            grid.loadedAtLastLoadMore = nil
        }
        return true
    }
    /// Actual ownership removal, distinct from temporary offscreen availability.
    @discardableResult public mutating func cancel(at time: Double) -> Bool {
        guard accept(time) else { return false }
        if let request = activeRequest { pending.append(.cancel(request.generation)) }
        activeRequest = nil
        generation &+= 1
        grid.nextDeadline = nil
        grid.cancelPendingExport()
        mounted = false
        return true
    }
    public mutating func takeEffects() -> [Effect] {
        let result = pending
        pending.removeAll(keepingCapacity: true)
        return result
    }
    public static func response(rows: [UIDataGrid.Row], columns: [UIDataGrid.Column], query: Query) -> Response {
        let formatter = UIDataGrid(columns: columns)
        func serverText(_ row: UIDataGrid.Row, _ column: UIDataGrid.Column) -> String {
            if case .prefix = column.format { return (row.values[column.key] ?? .null).rawText }
            return formatter.cellText(row, column)
        }
        let q = query.q.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var matches = rows.filter { row in
            UIDataGridFilter.matches(query.filter, row: row, columns: columns, text: serverText)
                && (q.isEmpty || columns.contains { serverText(row, $0).lowercased().contains(q) })
        }
        if let sort = query.sort {
            matches = matches.enumerated().sorted { a, b in
                let c = UIDataGrid.compare(
                    a.element.values[sort.key] ?? .null, b.element.values[sort.key] ?? .null, localized: false)
                return c == 0 ? a.offset < b.offset : c * (sort.dir < 0 ? -1 : 1) < 0
            }.map(\.element)
        }
        let start = min(matches.count, query.offset)
        let room = matches.count - start
        let end = start + min(room, query.limit)
        return .init(rows: Array(matches[start..<end]), total: matches.count)
    }
}
