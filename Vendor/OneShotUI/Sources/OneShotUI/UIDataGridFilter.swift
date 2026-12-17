import Foundation

extension UIDataGrid {
    public enum Join: String, Codable, Sendable {
        case and = "AND"
        case or = "OR"
    }
    public struct Condition: Codable, Equatable, Sendable {
        public var id: String
        public var field: String
        public var op: String
        public var value: String
        public init(id: String, field: String, op: String, value: String) {
            self.id = id
            self.field = field
            self.op = op
            self.value = value
        }
    }
    public struct FilterGroup: Codable, Equatable, Sendable {
        public var id: String
        public var join: Join
        public var children: [FilterNode]
        public init(id: String = "filter", join: Join = .and, children: [FilterNode] = []) {
            self.id = id
            self.join = join
            self.children = children
        }
    }
    public indirect enum FilterNode: Codable, Equatable, Sendable {
        case condition(Condition)
        case group(FilterGroup)
        public var id: String {
            switch self {
            case .condition(let c): return c.id
            case .group(let g): return g.id
            }
        }
        public var conditions: [Condition] {
            switch self {
            case .condition(let c): return [c]
            case .group(let g): return g.children.flatMap(\.conditions)
            }
        }
        public func contains(id: String) -> Bool {
            if self.id == id { return true }
            if case .group(let g) = self { return g.children.contains { $0.contains(id: id) } }
            return false
        }
    }
}

/// One grammar/tree for Bricks, Text and Blocks. Invalid drafts can retain their
/// previous valid tree by applying only successful parse results.
public enum UIDataGridFilter {
    public struct ParseError: Error, Sendable, Equatable, CustomStringConvertible {
        public var message: String
        public init(_ message: String) { self.message = message }
        public var description: String { message }
    }
    public static func operators(for column: UIDataGrid.Column) -> [String] {
        column.kind == .number ? [">", "<", "=", "≥", "≤"] : ["is", "is not", "contains"]
    }
    public static func defaultCondition(field: String, columns: [UIDataGrid.Column], id: String) -> UIDataGrid.Condition
    {
        let c = columns.first { $0.key == field }
        return .init(
            id: id, field: field, op: c?.kind == .number ? ">" : c?.options != nil ? "is" : "contains",
            value: c?.options?.first ?? "")
    }
    public static func serialize(_ root: UIDataGrid.FilterGroup, columns: [UIDataGrid.Column]) -> String {
        serialize(.group(root), columns: columns, top: true)
    }
    private static func serialize(_ node: UIDataGrid.FilterNode, columns: [UIDataGrid.Column], top: Bool) -> String {
        switch node {
        case .condition(let c):
            let label = columns.first { $0.key == c.field }?.label ?? c.field
            let field = label.rangeOfCharacter(from: .whitespacesAndNewlines) == nil ? label.lowercased() : c.field
            let bare = c.value.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil
            let value =
                bare
                ? c.value
                : "\""
                    + c.value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                    + "\""
            return field + " " + c.op + " " + value
        case .group(let g):
            let text = g.children.map { serialize($0, columns: columns, top: false) }.joined(
                separator: " " + g.join.rawValue + " ")
            return top || g.children.count < 2 ? text : "(" + text + ")"
        }
    }
    public static func parse(_ query: String, columns: [UIDataGrid.Column], rootID: String = "filter") -> Result<
        UIDataGrid.FilterGroup, ParseError
    > {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .success(.init(id: rootID)) }
        guard query.utf16.count <= 65_536 else { return .failure(.init("Filter query is too long")) }
        do {
            var p = Parser(query, columns: columns, root: rootID)
            var tree = try p.group(depth: 0)
            if p.index < p.tokens.count { throw ParseError("Unexpected “)”") }
            tree.id = rootID
            return .success(tree)
        } catch let e as ParseError { return .failure(e) } catch { return .failure(.init(String(describing: error))) }
    }
    private struct Parser {
        var tokens: [String]
        var index = 0
        var sequence = 0
        let columns: [UIDataGrid.Column]
        let root: String
        init(_ query: String, columns: [UIDataGrid.Column], root: String) {
            self.columns = columns
            self.root = root
            let regex = try? NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*"|>=|<=|≥|≤|[<>=()]|[^\s"<>=()]+"#)
            let ns = query as NSString
            tokens =
                regex?.matches(in: query, range: NSRange(location: 0, length: ns.length)).map {
                    ns.substring(with: $0.range)
                } ?? []
        }
        mutating func nextID() -> String {
            sequence += 1
            return root + ".gf" + String(sequence)
        }
        func token(_ offset: Int = 0) -> String {
            let i = index + offset
            return tokens.indices.contains(i) ? tokens[i] : "…"
        }
        mutating func condition() throws -> UIDataGrid.FilterNode {
            let fieldToken = token().lowercased()
            guard
                let col = columns.last(where: {
                    $0.key.lowercased() == fieldToken || $0.label.lowercased() == fieldToken
                })
            else { throw ParseError("Unknown field “\(token())”") }
            var op = token(1)
            if op.lowercased() == "is" && token(2).lowercased() == "not" {
                op = "is not"
                index += 1
            }
            op = op == ">=" ? "≥" : op == "<=" ? "≤" : op.lowercased()
            let ops = operators(for: col)
            guard ops.contains(op) else {
                throw ParseError("“\(token(1))” isn’t an operator for \(col.label) (try \(ops.joined(separator:", ")))")
            }
            let raw = token(2)
            guard raw != "…" && raw != ")" else { throw ParseError("Missing value for \(col.label)") }
            var value = raw
            if raw.hasPrefix("\"") {
                value = String(raw.dropFirst().dropLast())
                let chars = Array(value)
                var out = ""
                var i = 0
                while i < chars.count {
                    if chars[i] == "\\" && i + 1 < chars.count { i += 1 }
                    out.append(chars[i])
                    i += 1
                }
                value = out
            }
            if col.kind == .number && UIDataGrid.numeric(value) == nil {
                throw ParseError("\(col.label) needs a number, not “\(value)”")
            }
            if let options = col.options {
                let match = options.first { $0.lowercased() == value.lowercased() }
                if match == nil && op != "contains" {
                    throw ParseError("\(col.label) is one of \(options.joined(separator:", "))")
                }
                value = match ?? value
            }
            index += 3
            return .condition(.init(id: nextID(), field: col.key, op: op, value: value))
        }
        mutating func term(depth: Int) throws -> UIDataGrid.FilterNode {
            if token() == "(" {
                index += 1
                let g = try group(depth: depth + 1)
                guard token() == ")" else { throw ParseError("Missing closing bracket") }
                index += 1
                return .group(g)
            }
            return try condition()
        }
        mutating func group(depth: Int) throws -> UIDataGrid.FilterGroup {
            guard depth < 64, sequence < 4096 else { throw ParseError("Filter nesting or condition limit exceeded") }
            let id = nextID()
            var children = [try term(depth: depth)]
            var join: UIDataGrid.Join?
            while index < tokens.count && token() != ")" {
                let t = token().uppercased()
                guard let j = UIDataGrid.Join(rawValue: t) else {
                    throw ParseError("Expected AND or OR, got “\(token())”")
                }
                if let join, join != j { throw ParseError("Mixing AND and OR at one level: wrap one side in brackets") }
                join = j
                index += 1
                guard index < tokens.count else { throw ParseError("Condition missing after \(t)") }
                guard children.count < 4096 else { throw ParseError("Filter condition limit exceeded") }
                children.append(try term(depth: depth))
            }
            return .init(id: id, join: join ?? .and, children: children)
        }
    }
    public static func flatten(_ root: UIDataGrid.FilterGroup) -> UIDataGrid.FilterGroup {
        .init(id: root.id, join: .and, children: root.children.flatMap(\.conditions).map { .condition($0) })
    }
    public static func remove(_ root: UIDataGrid.FilterGroup, id: String) -> UIDataGrid.FilterGroup {
        var result = root
        result.children = root.children.compactMap { node in
            if node.id == id { return nil }
            if case .group(let g) = node { return .group(remove(g, id: id)) }
            return node
        }
        return result
    }
    public static func updateCondition(
        _ root: UIDataGrid.FilterGroup, id: String, field: String? = nil, op: String? = nil, value: String? = nil,
        columns: [UIDataGrid.Column]
    ) -> UIDataGrid.FilterGroup {
        var result = root
        result.children = root.children.map { node in
            switch node {
            case .condition(var c):
                guard c.id == id else { return node }
                if let field { c = defaultCondition(field: field, columns: columns, id: id) }
                if let op { c.op = op }
                if let value { c.value = value }
                return .condition(c)
            case .group(let g):
                return .group(updateCondition(g, id: id, field: field, op: op, value: value, columns: columns))
            }
        }
        return result
    }
    public static func setJoin(_ root: UIDataGrid.FilterGroup, id: String, join: UIDataGrid.Join)
        -> UIDataGrid.FilterGroup
    {
        var g = root
        if g.id == id {
            g.join = join
        } else {
            g.children = g.children.map {
                if case .group(let child) = $0 { return .group(setJoin(child, id: id, join: join)) }
                return $0
            }
        }
        return g
    }
    public static func insert(_ root: UIDataGrid.FilterGroup, into: String, index: Int, node: UIDataGrid.FilterNode)
        -> UIDataGrid.FilterGroup
    {
        var g = root
        if g.id == into {
            g.children.insert(node, at: max(0, min(index, g.children.count)))
        } else {
            g.children = g.children.map {
                if case .group(let child) = $0 { return .group(insert(child, into: into, index: index, node: node)) }
                return $0
            }
        }
        return g
    }
    public static func move(root: UIDataGrid.FilterGroup, node id: String, into: String, index: Int) -> UIDataGrid
        .FilterGroup?
    {
        func find(_ nodes: [UIDataGrid.FilterNode], id: String) -> UIDataGrid.FilterNode? {
            for node in nodes {
                if node.id == id { return node }
                if case .group(let g) = node, let found = find(g.children, id: id) { return found }
            }
            return nil
        }
        guard id != root.id, let node = find(root.children, id: id), !node.contains(id: into),
            into == root.id
                || find(root.children, id: into).map({
                    if case .group = $0 { return true }
                    return false
                }) == true
        else { return nil }
        return insert(remove(root, id: id), into: into, index: index, node: node)
    }
    /// Incomplete numeric conditions are intentionally ignored, matching Bricks.
    public static func matches(
        _ root: UIDataGrid.FilterGroup, row: UIDataGrid.Row, columns: [UIDataGrid.Column],
        text: (UIDataGrid.Row, UIDataGrid.Column) -> String
    ) -> Bool {
        func test(_ node: UIDataGrid.FilterNode, depth: Int) -> Bool {
            guard depth < 64 else { return true }
            switch node {
            case .group(let g):
                return g.children.isEmpty
                    || (g.join == .and
                        ? g.children.allSatisfy { test($0, depth: depth + 1) }
                        : g.children.contains { test($0, depth: depth + 1) })
            case .condition(let c):
                guard !c.value.isEmpty, let col = columns.first(where: { $0.key == c.field }) else { return true }
                if col.kind == .number {
                    guard let y = UIDataGrid.numeric(c.value), [">", "<", "=", "≥", "≤"].contains(c.op) else {
                        return true
                    }
                    guard let x = row.values[c.field]?.finiteNumber else { return false }
                    switch c.op {
                    case ">": return x > y
                    case "<": return x < y
                    case "=": return x == y
                    case "≥": return x >= y
                    default: return x <= y
                    }
                }
                let a = text(row, col).lowercased()
                let b = c.value.lowercased()
                return c.op == "is" ? a == b : c.op == "is not" ? a != b : a.contains(b)
            }
        }
        return test(.group(root), depth: 0)
    }
}
