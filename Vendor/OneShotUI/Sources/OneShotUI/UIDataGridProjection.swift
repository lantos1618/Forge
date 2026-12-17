import Foundation

extension UIDataGrid {
    mutating func rebuildIndex() {
        rowIndex = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.element.key, $0.offset) })
        columnIndex = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($0.element.key, $0.offset) })
    }
    mutating func rebuildColumns() {
        let known = Set(columns.map(\.key))
        var seen = Set<String>()
        columnOrder = columnOrder.filter { known.contains($0) && seen.insert($0).inserted }
        for c in columns where seen.insert(c.key).inserted { columnOrder.append(c.key) }
        let arranged = [0, 1, 2].flatMap { zone in
            columnOrder.compactMap { key -> Column? in
                let pin = pin(for: key)
                guard (pin == .left ? 0 : pin == .right ? 2 : 1) == zone, var c = column(key) else { return nil }
                c.pin = pin
                c.hidden = hiddenColumns.contains(key)
                c.width = widths[key] ?? c.width
                return c
            }
        }
        cachedArranged = arranged
        cachedVisible = arranged.filter { !$0.hidden }
    }
    mutating func rebuildProjection(refreshQuery: Bool = true) {
        projectionBuildCount &+= 1
        revision &+= 1
        var result = projection
        result.displayRows = []
        result.navigationKeys = []
        if refreshQuery {
            queryBuildCount &+= 1
            let grid = self
            let base =
                server
                ? rows
                : rows.filter { UIDataGridFilter.matches(filter, row: $0, columns: columns, text: grid.cellText) }
            let rg = UIDataGridSearch.compile(searchQuery, flags: searchFlags)
            result = Projection()
            result.searchError = rg.error
            result.rows = base
            var matched: [Row] = []
            if rg.pattern != nil {
                let start = options.searchClock?()
                var searched = 0
                for (index, row) in base.enumerated() {
                    if index > 0 && index % 8 == 0, let start, let now = options.searchClock?(), start.isFinite,
                        now.isFinite, now - start > UIDataGridSearch.budgetSeconds
                    {
                        result.truncatedAt = server ? 0 : index
                        break
                    }
                    var marks: [String: [Match]] = [:]
                    for col in columns {
                        let found = rg.matches(in: cellText(row, col))
                        if !found.isEmpty {
                            marks[col.key] = found
                            result.hits += found.count
                        }
                    }
                    if !marks.isEmpty {
                        result.marks[row.key] = marks
                        if !server { matched.append(row) }
                    }
                    searched += 1
                }
                result.searchedRows = searched
                if !server { result.rows = matched }
            } else {
                result.searchedRows = base.count
            }
            if !server, let sort {
                result.rows = result.rows.enumerated().sorted { a, b in
                    let order = Self.compare(
                        a.element.values[sort.key] ?? .null, b.element.values[sort.key] ?? .null, localized: true)
                    let ae = Self.empty(a.element.values[sort.key] ?? .null)
                    let be = Self.empty(b.element.values[sort.key] ?? .null)
                    if ae != be { return !ae }
                    return order == 0 ? a.offset < b.offset : order * (sort.dir < 0 ? -1 : 1) < 0
                }.map(\.element)
            }
        }
        result.total = server ? max(0, rowCount) : result.rows.count
        result.pageCount = paged ? max(1, result.total / pageSize + (result.total % pageSize == 0 ? 0 : 1)) : 1
        result.page = paged ? min(max(0, page), result.pageCount - 1) : 0
        if paged && !server {
            let start = min(result.rows.count, result.page * pageSize)
            result.pageRows = Array(result.rows[start..<(start + min(result.rows.count - start, pageSize))])
        } else {
            result.pageRows = result.rows
        }
        if !groupBy.isEmpty && !server, let groupColumn = column(groupBy) {
            var groups: [String: [Row]] = [:]
            var groupOrder: [String] = []
            for row in result.pageRows {
                let key = cellText(row, groupColumn)
                if groups[key] == nil { groupOrder.append(key) }
                groups[key, default: []].append(row)
            }
            let numeric = columns.filter { $0.kind == .number }
            let first = numeric.first
            let sums = Dictionary(
                uniqueKeysWithValues: groupOrder.map { key in
                    (
                        key,
                        groups[key, default: []].reduce(0.0) { sum, row in
                            sum + (first.flatMap { row.values[$0.key]?.finiteNumber } ?? (first == nil ? 1 : 0))
                        }
                    )
                })
            groupOrder = groupOrder.enumerated().sorted { a, b in
                let av = sums[a.element] ?? 0
                let bv = sums[b.element] ?? 0
                return av == bv ? a.offset < b.offset : av > bv
            }.map(\.element)
            for key in groupOrder {
                let rs = groups[key] ?? []
                var totals: [String: Double] = [:]
                for c in numeric {
                    let sum = rs.reduce(0.0) { $0 + ($1.values[c.key]?.finiteNumber ?? 0) }
                    totals[c.key] = sum.isFinite ? sum : 0
                }
                let closed = closedGroups.contains(key)
                result.displayRows.append(
                    .group(
                        .init(value: key, rows: rs, sums: totals, closed: closed, summary: options.groupSummary?(rs))))
                if !closed {
                    for row in rs {
                        result.displayRows.append(.row(row))
                        result.navigationKeys.append(row.key)
                    }
                }
            }
        } else {
            result.displayRows = result.pageRows.map { .row($0) }
            result.navigationKeys = result.pageRows.map(\.key)
        }
        projection = result
        refreshPageSelection()
    }
    mutating func refreshPageSelection() {
        var any = false
        var all = !projection.pageRows.isEmpty
        for row in projection.pageRows {
            if selection.contains(row.key) { any = true } else { all = false }
            if any && !all { break }
        }
        cachedPageSelection = all ? .all : any ? .some : .none
    }
    static func empty(_ v: Value) -> Bool {
        switch v {
        case .null: return true
        case .text(let s): return s.isEmpty
        case .number(let n): return !n.isFinite
        default: return false
        }
    }
    /// Client comparison is numeric/date aware and uses a fixed en-GB locale for
    /// text. The fake server deliberately uses raw, case-sensitive field order.
    static func sortNumber(_ value: Value) -> Double? {
        switch value {
        case .number(let n): return n.isFinite ? n : nil
        case .boolean(let b): return b ? 1 : 0
        case .date(let d):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            return calendar.date(from: DateComponents(year: d.year, month: d.month, day: d.day))?.timeIntervalSince1970
        default: return nil
        }
    }
    static func compare(_ a: Value, _ b: Value, localized: Bool) -> Int {
        if case .number(let x) = a, case .number(let y) = b, x.isFinite, y.isFinite {
            return x < y ? -1 : x > y ? 1 : 0
        }
        if case .date(let x) = a, case .date(let y) = b { return x < y ? -1 : x > y ? 1 : 0 }
        if let x = sortNumber(a), let y = sortNumber(b) { return x < y ? -1 : x > y ? 1 : 0 }
        let lhs = a.rawText
        let rhs = b.rawText
        if localized {
            let result = lhs.compare(rhs, options: [.numeric], range: nil, locale: Locale(identifier: "en_GB"))
            return result == .orderedAscending ? -1 : result == .orderedDescending ? 1 : 0
        }
        return lhs.utf16.lexicographicallyPrecedes(rhs.utf16)
            ? -1 : rhs.utf16.lexicographicallyPrecedes(lhs.utf16) ? 1 : 0
    }
}
