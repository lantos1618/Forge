import Foundation

/// Reusable keyed data grid. The model owns data transforms; layout, focus,
/// native text composition, persistence and monotonic scheduling belong to hosts.
public struct UIDataGrid: Sendable {
    public enum Key: Codable, Hashable, Sendable, CustomStringConvertible {
        case string(String)
        case number(Int64)
        public var description: String {
            switch self {
            case .string(let v): return v
            case .number(let v): return String(v)
            }
        }
    }
    /// A civil date: no implicit device time zone or midnight-to-UTC conversion.
    public struct CivilDate: Codable, Hashable, Sendable, Comparable {
        public var year: Int
        public var month: Int
        public var day: Int
        public init(year: Int, month: Int, day: Int) {
            self.year = year
            self.month = month
            self.day = day
        }
        public static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
        public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
        public var displayText: String {
            let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sept", "Oct", "Nov", "Dec"]
            guard (1...12).contains(month) else { return description }
            return "\(day) \(names[month-1]) \(year)"
        }
    }
    public enum Value: Codable, Equatable, Sendable {
        case null
        case text(String)
        case number(Double)
        case boolean(Bool)
        case date(CivilDate)
        public var rawText: String {
            switch self {
            case .null: return ""
            case .text(let s): return s
            case .number(let n): return n.isFinite ? UIDataGrid.numberText(n) : ""
            case .boolean(let b): return b ? "true" : "false"
            case .date(let d): return d.description
            }
        }
        public var finiteNumber: Double? {
            switch self {
            case .number(let n): return n.isFinite ? n : nil
            case .text(let s): return UIDataGrid.numeric(s)
            case .boolean(let b): return b ? 1 : 0
            default: return nil
            }
        }
    }
    public struct Row: Codable, Equatable, Sendable {
        public var key: Key
        public var values: [String: Value]
        public var display: [String: String]
        public var label: String
        public init(key: Key, values: [String: Value], display: [String: String] = [:], label: String = "") {
            self.key = key
            self.values = values
            self.display = display
            self.label = label
        }
    }
    public enum Kind: String, Codable, Sendable { case text, number, date }
    public enum Presentation: String, Codable, Sendable { case plain, statusBadge }
    public enum Pin: String, Codable, Sendable { case left, right }
    public enum Format: Codable, Equatable, Sendable {
        case plain
        case currency(String)
        case prefix(String)
    }
    public struct Column: Codable, Equatable, Sendable {
        public var key: String
        public var label: String
        public var width: Double
        public var kind: Kind
        public var options: [String]?
        public var editable: Bool?
        public var presentation: Presentation
        public var pin: Pin?
        public var hidden: Bool
        public var format: Format
        public init(
            key: String, label: String, width: Double = 120, kind: Kind = .text, options: [String]? = nil,
            editable: Bool? = nil, presentation: Presentation = .plain, pin: Pin? = nil, hidden: Bool = false,
            format: Format = .plain
        ) {
            self.key = key
            self.label = label
            self.width = width.isFinite ? max(60, width) : 120
            self.kind = kind
            self.options = options
            self.editable = editable
            self.presentation = presentation
            self.pin = pin
            self.hidden = hidden
            self.format = format
        }
        public var canEdit: Bool { editable ?? (kind != .date && options == nil) }
    }
    public struct Sort: Codable, Equatable, Sendable {
        public var key: String
        public var dir: Int
        public init(key: String, dir: Int) {
            self.key = key
            self.dir = dir < 0 ? -1 : 1
        }
    }
    public struct Pinned: Codable, Equatable, Sendable {
        public var left: [String]
        public var right: [String]
        public init(left: [String] = [], right: [String] = []) {
            self.left = left
            self.right = right
        }
    }
    public struct Selection: Codable, Equatable, Sendable {
        public enum Mode: String, Codable, Sendable { case include, exclude }
        public var mode: Mode
        public var keys: Set<Key>
        public init(mode: Mode = .include, keys: Set<Key> = []) {
            self.mode = mode
            self.keys = keys
        }
        public func contains(_ key: Key) -> Bool { mode == .include ? keys.contains(key) : !keys.contains(key) }
        public func count(total: Int) -> Int { mode == .include ? keys.count : max(0, max(0, total) - keys.count) }
        public func setting(_ ids: [Key], on: Bool) -> Self {
            var next = self
            for id in ids { if (mode == .include) == on { next.keys.insert(id) } else { next.keys.remove(id) } }
            return next
        }
    }
    public enum PageSelection: String, Codable, Sendable { case none, some, all }
    public struct SearchFlags: Codable, Equatable, Sendable {
        public var cs: Bool
        public var w: Bool
        public var rx: Bool
        public init(cs: Bool = false, w: Bool = false, rx: Bool = true) {
            self.cs = cs
            self.w = w
            self.rx = rx
        }
    }
    public struct Match: Codable, Equatable, Sendable {
        public var location: Int
        public var length: Int
        public init(location: Int, length: Int) {
            self.location = location
            self.length = length
        }
    }
    public struct GroupSummary: Sendable, Equatable {
        public var value: String
        public var rows: [Row]
        public var sums: [String: Double]
        public var closed: Bool
        public var summary: String? = nil
    }
    public enum DisplayRow: Sendable, Equatable {
        case row(Row)
        case group(GroupSummary)
    }
    public struct Projection: Sendable {
        public var rows: [Row] = []
        public var pageRows: [Row] = []
        public var displayRows: [DisplayRow] = []
        public var navigationKeys: [Key] = []
        public var total = 0
        public var pageCount = 1
        public var page = 0
        public var hits = 0
        public var truncatedAt = 0
        public var searchedRows = 0
        public var searchError = ""
        public var marks: [Key: [String: [Match]]] = [:]
    }
    /// Controlled fields emit proposals and remain unchanged until acknowledge.
    public struct Controlled: OptionSet, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        public static let rows = Self(rawValue: 1 << 0), filter = Self(rawValue: 1 << 1), sort = Self(rawValue: 1 << 2),
            selection = Self(rawValue: 1 << 3), page = Self(rawValue: 1 << 4), pageSize = Self(rawValue: 1 << 5),
            columnOrder = Self(rawValue: 1 << 6), hiddenColumns = Self(rawValue: 1 << 7),
            pinnedColumns = Self(rawValue: 1 << 8)
    }
    public struct Options: Sendable {
        public var server = false
        public var controlled: Controlled = []
        public var filter = FilterGroup()
        public var sort: Sort?
        public var selection = Selection()
        public var page = 0
        public var pageSize = 0
        public var pageSizes = [25, 50, 100]
        public var columnOrder: [String]?
        public var hiddenColumns: [String]?
        public var pinnedColumns: Pinned?
        public var groupable: [String] = []
        public var maxHeight: Double = 420
        public var infinite = false
        public var hasMore = true
        public var canRetry = false
        public var canDelete = false
        public var customExport = false
        public var label = "Rows"
        public var rowLabelField: String?
        public var groupSummary: (@Sendable ([Row]) -> String)?
        /// Inject an elapsed-seconds clock to enforce the source 120ms search pass
        /// budget (checked every 8 rows). No autonomous clock lives in this model.
        public var searchClock: (@Sendable () -> Double)?
        public init() {}
    }
    public struct Toast: Sendable, Equatable {
        public var title: String
        public var description: String?
        public var warning: Bool
        public var undo: Bool
        public var undoGeneration: UInt64?
        public init(
            _ title: String, description: String? = nil, warning: Bool = false, undo: Bool = false,
            undoGeneration: UInt64? = nil
        ) {
            self.title = title
            self.description = description
            self.warning = warning
            self.undo = undo || undoGeneration != nil
            self.undoGeneration = undoGeneration
        }
    }
    public struct ExportRequest: Sendable, Equatable {
        public var generation: UInt64
        public var filename: String
        public var csv: String
        public var rows: [Row]
        public var selection: Selection
        public var unloadedCount: Int
        public var custom: Bool
    }
    public enum Effect: Sendable {
        case rowsChanged([Row])
        case filterChanged(FilterGroup)
        case sortChanged(Sort?)
        case selectionChanged(Selection)
        case pageChanged(Int)
        case pageSizeChanged(Int)
        case columnOrderChanged([String])
        case hiddenColumnsChanged([String])
        case pinnedColumnsChanged(Pinned)
        case columnResized(String, Double)
        case searchChanged(String)
        case export(ExportRequest)
        case delete(Selection, [Row])
        case retry, loadMore
        case toast(Toast)
    }
    public struct EditError: Error, Sendable, Equatable {
        public var message: String
        public init(_ message: String) { self.message = message }
    }
    public enum EditResult: Sendable, Equatable {
        case accepted
        case rejected(String)
        case missing, notEditable
    }
    public typealias Parser = @Sendable (String) -> Result<Value, EditError>

    public internal(set) var rows: [Row]
    public let columns: [Column]
    public let server: Bool
    public let groupable: [String]
    public let maxHeight: Double
    public internal(set) var infinite: Bool
    public let pageSizes: [Int]
    public let canRetry: Bool
    public let canDelete: Bool
    public internal(set) var filter: FilterGroup
    public internal(set) var sort: Sort?
    public internal(set) var selection: Selection
    public internal(set) var page: Int
    public internal(set) var pageSize: Int
    public internal(set) var groupBy = ""
    public internal(set) var closedGroups: Set<String> = []
    public internal(set) var widths: [String: Double]
    public internal(set) var columnOrder: [String]
    public internal(set) var hiddenColumns: [String]
    public internal(set) var pinnedColumns: Pinned
    public internal(set) var searchDraft = ""
    public internal(set) var searchQuery = ""
    public internal(set) var searchFlags = SearchFlags()
    var lastTime: Double?
    public internal(set) var nextDeadline: Double?
    public internal(set) var loading = false
    public internal(set) var error: String?
    public internal(set) var rowCount: Int
    public internal(set) var hasMore: Bool
    var queryBuildCount: UInt64 = 0
    var projectionBuildCount: UInt64 = 0
    var selectionRevision: UInt64 = 0
    var revision: UInt64 = 0
    public internal(set) var projection = Projection()
    var options: Options
    var parsers: [String: Parser]
    var rowIndex: [Key: Int] = [:]
    var columnIndex: [String: Int] = [:]
    var effects: [Effect] = []
    var rangeAnchor: Key?
    var exportGeneration: UInt64 = 0
    var pendingExport: ExportRequest?
    var undoSnapshots: [UInt64: ([Row], [Row])] = [:]
    var undoOrder: [UInt64] = []
    var undoGeneration: UInt64 = 0
    var loadedAtLastLoadMore: Int?
    var cachedPageSelection: PageSelection = .none
    var cachedArranged: [Column] = []
    var cachedVisible: [Column] = []
    public init(columns: [Column], rows: [Row] = [], options: Options = Options(), parsers: [String: Parser] = [:]) {
        var seen = Set<String>()
        self.columns = columns.filter { seen.insert($0.key).inserted }
        self.rows = Self.uniqueRows(rows)
        self.options = options
        self.parsers = parsers
        server = options.server
        groupable = options.groupable
        maxHeight = options.maxHeight.isFinite ? max(1, options.maxHeight) : 420
        infinite = options.infinite
        pageSizes = options.pageSizes.filter { $0 > 0 }
        canRetry = options.canRetry
        canDelete = !options.server || options.canDelete
        filter = options.filter
        sort = options.sort
        selection = options.selection
        page = max(0, options.page)
        pageSize = options.infinite ? 0 : max(0, options.pageSize)
        rowCount = self.rows.count
        hasMore = options.hasMore
        widths = Dictionary(uniqueKeysWithValues: self.columns.map { ($0.key, $0.width) })
        columnOrder = options.columnOrder ?? self.columns.map(\.key)
        hiddenColumns = options.hiddenColumns ?? self.columns.filter(\.hidden).map(\.key)
        pinnedColumns =
            options.pinnedColumns
            ?? (self.columns.contains { $0.pin != nil }
                ? Pinned(
                    left: self.columns.filter { $0.pin == .left }.map(\.key),
                    right: self.columns.filter { $0.pin == .right }.map(\.key))
                : Pinned(left: self.columns.first.map { [$0.key] } ?? []))
        rebuildIndex()
        rebuildColumns()
        rebuildProjection()
    }
    public var arrangedColumns: [Column] { cachedArranged }
    public var visibleColumns: [Column] { cachedVisible }
    public var paged: Bool { !infinite && pageSize > 0 }
    public var selectedLoaded: [Row] { rows.filter { selection.contains($0.key) } }
    public var selectedCount: Int { selection.count(total: projection.total) }
    public var pageSelection: PageSelection { cachedPageSelection }
    public var geometryRevision: UInt64 { revision }

    public func row(_ key: Key) -> Row? { rowIndex[key].map { rows[$0] } }
    public func column(_ key: String) -> Column? { columnIndex[key].map { columns[$0] } }
    public func pin(for key: String) -> Pin? {
        pinnedColumns.left.contains(key) ? .left : pinnedColumns.right.contains(key) ? .right : nil
    }
    public func isSelected(_ key: Key) -> Bool { selection.contains(key) }
    public func cellText(_ row: Row, _ column: Column) -> String {
        if let text = row.display[column.key] { return text }
        let value = row.values[column.key] ?? .null
        if case .date(let d) = value { return d.displayText }
        switch column.format {
        case .plain: return value.rawText
        case .prefix(let prefix): return prefix + value.rawText
        case .currency(let prefix):
            guard let n = value.finiteNumber else { return value.rawText }
            let rounded =
                abs(n) <= Double.greatestFiniteMagnitude / 1000
                ? (n * 1000).rounded(.toNearestOrAwayFromZero) / 1000 : n
            return prefix + Self.groupedNumber(rounded)
        }
    }
    public mutating func takeEffects() -> [Effect] {
        let result = effects
        effects.removeAll(keepingCapacity: true)
        return result
    }
    static func uniqueRows(_ rows: [Row]) -> [Row] {
        var keys = Set<Key>()
        return rows.filter { keys.insert($0.key).inserted }
    }
    static func numeric(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let n = Double(s), n.isFinite { return n }
        if s.hasPrefix("0x") || s.hasPrefix("0X"), let n = UInt64(s.dropFirst(2), radix: 16) { return Double(n) }
        if s.hasPrefix("0b") || s.hasPrefix("0B"), let n = UInt64(s.dropFirst(2), radix: 2) { return Double(n) }
        if s.hasPrefix("0o") || s.hasPrefix("0O"), let n = UInt64(s.dropFirst(2), radix: 8) { return Double(n) }
        return nil
    }
    static func numberText(_ n: Double) -> String {
        if n == 0 { return "0" }
        if n.rounded() == n && n >= Double(Int64.min) && n < Double(Int64.max) { return String(Int64(n)) }
        return String(n)
    }
    static func groupedNumber(_ n: Double) -> String {
        let raw = numberText(n)
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        let integer = String(parts[0])
        guard !integer.contains("e") else { return raw }
        let sign = integer.hasPrefix("-") ? "-" : ""
        let digits = Array(integer.dropFirst(sign.isEmpty ? 0 : 1))
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += "," }
            out.append(c)
        }
        return sign + out + (parts.count > 1 ? "." + parts[1] : "")
    }
}
