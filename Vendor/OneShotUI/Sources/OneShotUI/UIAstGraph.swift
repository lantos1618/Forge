import Foundation

public struct UIAstNode: Sendable, Equatable {
    public let id, kind: String, label: String?, start, end: Int, children: [UIAstNode]
    public var range: NSRange { NSRange(location: start, length: max(0, end - start)) }
    /// Source offset units are UTF-16, matching JS.slice and native NSRange.
    public func node(at start: Int, end: Int? = nil) -> UIAstNode? {
        let end = end ?? start + 1
        guard start >= self.start, end <= self.end else { return nil }
        var current = self
        while let next = current.children.first(where: { $0.start <= start && end <= $0.end }) { current = next }
        return current
    }
}
public enum UIRowAst {
    public struct ParseError: Error, Sendable { public let message: String, offset: Int }
    public static func parse(_ source: String) throws -> UIAstNode { try Parser(source).parse() }
    private struct Token { let kind: String, value: String, start, end: Int }
    private final class Parser {
        let source: NSString, tokens: [Token]
        var index = 0, ids = 0
        static let ops = [
            "===", "!==", "=>", ">=", "<=", "&&", "||", "+", "-", "*", "/", ">", "<", "?", ":", "(", ")", ",", ".", "=",
            ";", "{", "}",
        ]
        static let prec = [
            "||": 1, "&&": 2, "===": 3, "!==": 3, "<": 4, ">": 4, "<=": 4, ">=": 4, "+": 5, "-": 5, "*": 6, "/": 6,
        ]
        init(_ text: String) throws {
            source = text as NSString
            var tokens: [Token] = []
            var i = 0
            func identStart(_ c: unichar) -> Bool {
                (65...90).contains(c) || (97...122).contains(c) || c == 95 || c == 36
            }
            func digit(_ c: unichar) -> Bool { (48...57).contains(c) }
            while i < source.length {
                let c = source.character(at: i)
                if let scalar = UnicodeScalar(UInt32(c)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    i += 1
                    continue
                }
                let start = i
                if identStart(c) {
                    i += 1
                    while i < source.length, identStart(source.character(at: i)) || digit(source.character(at: i)) {
                        i += 1
                    }
                    tokens.append(
                        Token(
                            kind: "id", value: source.substring(with: NSRange(location: start, length: i - start)),
                            start: start, end: i))
                    continue
                }
                if digit(c) {
                    i += 1
                    while i < source.length, digit(source.character(at: i)) { i += 1 }
                    if i + 1 < source.length, source.character(at: i) == 46, digit(source.character(at: i + 1)) {
                        i += 1
                        while i < source.length, digit(source.character(at: i)) { i += 1 }
                    }
                    tokens.append(
                        Token(
                            kind: "num", value: source.substring(with: NSRange(location: start, length: i - start)),
                            start: start, end: i))
                    continue
                }
                if c == 34 || c == 39 {
                    i += 1
                    while i < source.length, source.character(at: i) != c { i += 1 }
                    if i < source.length { i += 1 }
                    tokens.append(
                        Token(
                            kind: "str", value: source.substring(with: NSRange(location: start, length: i - start)),
                            start: start, end: i))
                    continue
                }
                let remaining = source.substring(from: i)
                guard let op = Self.ops.first(where: remaining.hasPrefix) else {
                    throw ParseError(message: "Unexpected character", offset: i)
                }
                i += op.utf16.count
                tokens.append(Token(kind: "op", value: op, start: start, end: i))
            }
            self.tokens = tokens
        }
        func node(_ kind: String, _ start: Int, _ end: Int, _ children: [UIAstNode] = [], _ label: String? = nil)
            -> UIAstNode
        {
            let id = "n\(ids)"
            ids += 1
            return .init(id: id, kind: kind, label: label, start: start, end: end, children: children)
        }
        func peek(_ value: String) -> Bool { index < tokens.count && tokens[index].value == value }
        func eat(_ value: String) throws -> Token {
            guard peek(value) else {
                throw ParseError(
                    message: "Expected \(value)", offset: index < tokens.count ? tokens[index].start : source.length)
            }
            defer { index += 1 }
            return tokens[index]
        }
        func ident(_ token: Token) -> UIAstNode { node("Identifier", token.start, token.end, [], token.value) }
        func primary() throws -> UIAstNode {
            guard index < tokens.count else { throw ParseError(message: "Unexpected end", offset: source.length) }
            let t = tokens[index]
            if t.kind == "num" || t.kind == "str" {
                index += 1
                return node(t.kind == "num" ? "NumericLiteral" : "StringLiteral", t.start, t.end, [], t.value)
            }
            if t.kind == "id" {
                index += 1
                if peek("=>") {
                    index += 1
                    let body = try expression()
                    return node("ArrowFunction", t.start, body.end, [ident(t), body])
                }
                return ident(t)
            }
            if t.value == "(" {
                var depth = 0
                var j = index
                while j < tokens.count {
                    if tokens[j].value == "(" {
                        depth += 1
                    } else if tokens[j].value == ")" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    j += 1
                }
                if j + 1 < tokens.count, tokens[j + 1].value == "=>" {
                    index += 1
                    var params: [UIAstNode] = []
                    while !peek(")") {
                        guard index < tokens.count else {
                            throw ParseError(message: "Expected parameter", offset: source.length)
                        }
                        params.append(ident(tokens[index]))
                        index += 1
                        if peek(",") { index += 1 }
                    }
                    index += 2
                    let body = try expression()
                    return node("ArrowFunction", t.start, body.end, params + [body])
                }
                index += 1
                let inner = try expression()
                _ = try eat(")")
                return inner
            }
            throw ParseError(message: "Unexpected \(t.value)", offset: t.start)
        }
        func postfix() throws -> UIAstNode {
            var result = try primary()
            while true {
                if peek(".") {
                    index += 1
                    guard index < tokens.count else {
                        throw ParseError(message: "Expected member", offset: source.length)
                    }
                    let p = tokens[index]
                    index += 1
                    result = node("MemberExpression", result.start, p.end, [result, ident(p)], "." + p.value)
                } else if peek("(") {
                    index += 1
                    var args: [UIAstNode] = []
                    while !peek(")") {
                        args.append(try expression())
                        if peek(",") { index += 1 }
                    }
                    let close = try eat(")")
                    result = node("CallExpression", result.start, close.end, [result] + args)
                } else {
                    return result
                }
            }
        }
        func binary(_ minimum: Int) throws -> UIAstNode {
            var left = try postfix()
            while index < tokens.count, let power = Self.prec[tokens[index].value], power >= minimum {
                let op = tokens[index]
                index += 1
                let right = try binary(power + 1)
                left = node("BinaryExpression", left.start, right.end, [left, right], op.value)
            }
            return left
        }
        func expression() throws -> UIAstNode {
            let test = try binary(1)
            guard peek("?") else { return test }
            index += 1
            let yes = try expression()
            _ = try eat(":")
            let no = try expression()
            return node("ConditionalExpression", test.start, no.end, [test, yes, no])
        }
        func statement() throws -> UIAstNode {
            guard index < tokens.count else { throw ParseError(message: "Unexpected end", offset: source.length) }
            let t = tokens[index]
            if t.value == "const" || t.value == "let" {
                index += 1
                guard index < tokens.count else { throw ParseError(message: "Expected name", offset: source.length) }
                let name = tokens[index]
                index += 1
                _ = try eat("=")
                let value = try expression()
                if peek(";") { index += 1 }
                return node(
                    "VariableDeclaration", t.start, value.end, [ident(name), value], t.value + " " + name.value)
            }
            if t.value == "if" {
                index += 1
                _ = try eat("(")
                let test = try expression()
                _ = try eat(")")
                let then = try statement()
                return node("IfStatement", t.start, then.end, [test, then])
            }
            if t.value == "return" {
                index += 1
                let arg = try expression()
                if peek(";") { index += 1 }
                return node("ReturnStatement", t.start, arg.end, [arg])
            }
            let expression = try expression()
            if peek(";") { index += 1 }
            return node("ExpressionStatement", expression.start, expression.end, [expression])
        }
        func parse() throws -> UIAstNode {
            var body: [UIAstNode] = []
            while index < tokens.count { body.append(try statement()) }
            return node("Program", 0, source.length, body)
        }
    }
}
public struct UIAstLaneNode: UILaneNode {
    public let ast: UIAstNode, depth: Int, parents: [String]
    public var id: String { ast.id }
    public var group: String? { ast.kind }
    public static func nodes(_ root: UIAstNode) -> [Self] {
        var out: [Self] = []
        func walk(_ node: UIAstNode, _ parent: String?, _ depth: Int) {
            out.append(.init(ast: node, depth: depth, parents: parent.map { [$0] } ?? []))
            for child in node.children { walk(child, node.id, depth + 1) }
        }
        walk(root, nil, 0)
        return out
    }
}
public struct UIAstGraph: Sendable {
    public struct Mark: Sendable { public let range: NSRange, ink: Ink, wavy: Bool, kind: String, label: String? }
    public enum Origin: Sendable { case row, code }
    public let source: String, root: UIAstNode
    public private(set) var graph: UILaneGraph<UIAstLaneNode>, selected: String?
    private(set) var hot: (id: String, origin: Origin)?
    public init(source: String) throws {
        self.source = source
        root = try UIRowAst.parse(source)
        graph = UILaneGraph(
            layout: UILaneLayout(UIAstLaneNode.nodes(root), options: .init(order: .input, direction: .up)),
            activation: .intent)
    }
    public var shownRow: Int? {
        if let hot { return graph.layout.index[hot.id] }
        if graph.focused { return graph.active }
        return selected.flatMap { graph.layout.index[$0] }
    }
    public var mark: Mark? {
        guard let index = shownRow, graph.layout.rows.indices.contains(index) else { return nil }
        let row = graph.layout.rows[index]
        let node = row.node.ast
        return .init(
            range: node.range,
            ink: graph.layout.palette[
                (row.color % graph.layout.palette.count + graph.layout.palette.count) % graph.layout.palette.count],
            wavy: hot != nil || graph.focused, kind: node.kind, label: node.label)
    }
    public mutating func hoverRow(_ id: String?) {
        if let id, let row = graph.layout.index[id] {
            hot = (id, .row)
            graph.hover(row)
        } else if hot?.origin == .row {
            hot = nil
            graph.hover(nil)
        }
    }
    public mutating func hoverCode(start: Int, end: Int) {
        if let node = root.node(at: start, end: end), let row = graph.layout.index[node.id] {
            hot = (node.id, .code)
            graph.hover(row)
            graph.revealRow(row)
        } else if hot?.origin == .code {
            hot = nil
            graph.hover(nil)
        }
    }
    public mutating func clickCode(start: Int, end: Int) {
        guard let node = root.node(at: start, end: end), let row = graph.layout.index[node.id] else { return }
        selected = node.id
        graph.synchronizeSelection([node.id])
        graph.synchronizeActive(row)
        graph.revealRow(row)
    }
    public mutating func editGraph(_ action: (inout UILaneGraph<UIAstLaneNode>) -> Void) -> [UILaneGraph<UIAstLaneNode>
        .Effect]
    {
        action(&graph)
        var output: [UILaneGraph<UIAstLaneNode>.Effect] = []
        for effect in graph.takeEffects() {
            if case .activated(let id, _) = effect {
                selected = id
                graph.synchronizeSelection([id])
            } else if case .selected(let id) = effect {
                selected = id
            } else {
                output.append(effect)
            }
        }
        return output
    }
}
