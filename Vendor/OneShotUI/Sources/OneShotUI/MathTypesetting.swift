import Foundation

#if canImport(CoreText)
    import CoreText

    /// Bounded, offline TeX math layout. Unknown syntax keeps its source visible.
    public struct MathTypesetting: Sendable {
        struct Glyph: Sendable {
            var text: String
            var x, y, size: Double
        }
        struct Rule: Sendable {
            var x, y, width: Double
            var height = 0.0
        }
        struct Box: Sendable {
            var width = 0.0, ascent = 0.0, descent = 0.0
            var glyphs: [Glyph] = [], rules: [Rule] = []
            mutating func place(_ child: Box, x: Double, y: Double = 0) {
                glyphs += child.glyphs.map { Glyph(text: $0.text, x: $0.x + x, y: $0.y + y, size: $0.size) }
                rules += child.rules.map { Rule(x: $0.x + x, y: $0.y + y, width: $0.width, height: $0.height) }
                width = max(width, x + child.width)
                ascent = max(ascent, child.ascent - y)
                descent = max(descent, child.descent + y)
            }
        }
        indirect enum Node {
            case text(String)
            case row([Node])
            case fraction(Node, Node)
            case binomial(Node, Node)
            case root(Node, Node?)
            case scripts(Node, Node?, Node?)
            case table([[Node]], String)
            case boxed(Node)
        }
        public let source: String
        public let supported: Bool
        let box: Box
        /// Typographic distances from the baseline; height also includes 6pt padding.
        public var ascent: Double { box.ascent }
        public var descent: Double { box.descent }
        public var width: Double { box.width }
        public var height: Double { box.ascent + box.descent + 6 }
        public init(_ source: String, size: Double = 18) {
            self.source = source
            var parser = Parser(source)
            let node = parser.row(depth: 0)
            supported = parser.valid && parser.index == parser.tokens.count
            box = Self.layout(supported ? node : .text(source), size: size.isFinite && size > 0 ? size : 18)
        }
        public func draw<D: ControlDrawing>(
            x: Double, y: Double, scale: Double = 1, ink: Ink = .text, into list: inout D
        ) {
            guard x.isFinite, y.isFinite, scale.isFinite, scale > 0 else { return }
            let baseline = y + box.ascent * scale + 3
            for glyph in box.glyphs {
                let size = glyph.size * scale
                var style = TextStyle()
                style.math = true
                let font = TextTypography.font(style: style, size: size)
                let top = baseline + glyph.y * scale - CTFontGetAscent(font) - 2
                list.commands.append(
                    .styledText(
                        Rect(x + glyph.x * scale, top, max(1, width * scale + 4), size * 1.65),
                        [StyledTextRun(glyph.text, ink, style: style)], size, false))
            }
            for rule in box.rules {
                list.commands.append(
                    .line(
                        x + rule.x * scale, baseline + rule.y * scale, x + (rule.x + rule.width) * scale,
                        baseline + (rule.y + rule.height) * scale, max(0.7, scale), ink))
            }
        }
        private static func layout(_ node: Node, size: Double) -> Box {
            switch node {
            case .boxed(let child):
                let body = layout(child, size: size)
                let padding = size * 0.3
                var box = Box(
                    width: body.width + 2 * padding, ascent: body.ascent + padding, descent: body.descent + padding)
                box.place(body, x: padding)
                box.rules += [
                    Rule(x: 0, y: -box.ascent, width: box.width), Rule(x: 0, y: box.descent, width: box.width),
                    Rule(x: 0, y: -box.ascent, width: 0, height: box.ascent + box.descent),
                    Rule(x: box.width, y: -box.ascent, width: 0, height: box.ascent + box.descent),
                ]
                return box
            case .text(let value):
                var style = TextStyle()
                style.math = true
                let font = TextTypography.font(style: style, size: size)
                let line = CTLineCreateWithAttributedString(
                    NSAttributedString(
                        string: value, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                return Box(
                    width: width, ascent: ascent, descent: max(descent, size * 0.1),
                    glyphs: [Glyph(text: value, x: 0, y: 0, size: size)])
            case .row(let children):
                var box = Box()
                for child in children { box.place(layout(child, size: size), x: box.width) }
                return box
            case .binomial(let numerator, let denominator):
                let body = layout(.table([[numerator], [denominator]], "matrix"), size: size * 0.9)
                let delimiterSize = max(size, body.ascent + body.descent)
                let left = layout(.text("("), size: delimiterSize)
                let right = layout(.text(")"), size: delimiterSize)
                var box = Box()
                box.place(left, x: 0, y: (left.ascent - left.descent) / 2)
                box.place(body, x: left.width + size * 0.1)
                box.place(right, x: box.width + size * 0.1, y: (right.ascent - right.descent) / 2)
                return box
            case .fraction(let numerator, let denominator):
                let a = layout(numerator, size: size * 0.86)
                let b = layout(denominator, size: size * 0.86)
                let width = max(a.width, b.width) + size * 0.5
                let axis = -size * 0.23
                let gap = size * 0.22
                var box = Box(width: width)
                box.place(a, x: (width - a.width) / 2, y: axis - gap - a.descent)
                box.place(b, x: (width - b.width) / 2, y: axis + gap + b.ascent)
                box.rules.append(Rule(x: 1, y: axis, width: width - 2))
                return box
            case .root(let child, let degree):
                let body = layout(child, size: size)
                let radical = layout(.text("√"), size: max(size, (body.ascent + body.descent) * 0.95))
                let prefix = degree == nil ? 0 : size * 0.35
                var box = Box()
                box.place(radical, x: prefix)
                box.place(body, x: prefix + radical.width + 2)
                box.rules.append(Rule(x: prefix + radical.width, y: -body.ascent - 2, width: body.width + 3))
                box.ascent = max(box.ascent, body.ascent + 4)
                if let degree { box.place(layout(degree, size: size * 0.5), x: 0, y: -size * 0.6) }
                return box
            case .scripts(let base, let superscript, let subscriptNode):
                var box = layout(base, size: size)
                var scriptX = box.width + 1
                if let superscript {
                    box.place(
                        layout(superscript, size: size * 0.68), x: scriptX, y: -max(size * 0.6, box.ascent * 0.67))
                }
                if let subscriptNode {
                    box.place(layout(subscriptNode, size: size * 0.68), x: scriptX, y: size * 0.32 + size * 0.2)
                }
                return box
            case .table(let rows, let environment):
                let cells = rows.map { $0.map { layout($0, size: size) } }
                let columns = cells.map(\.count).max() ?? 0
                var widths = Array(repeating: 0.0, count: columns)
                for row in cells { for (i, cell) in row.enumerated() { widths[i] = max(widths[i], cell.width) } }
                var result = Box()
                var top = 0.0
                for row in cells {
                    let ascent = row.map(\.ascent).max() ?? 0
                    let descent = row.map(\.descent).max() ?? 0
                    var x = 0.0
                    for (i, cell) in row.enumerated() {
                        let offset =
                            environment == "aligned"
                            ? (i.isMultiple(of: 2) ? widths[i] - cell.width : 0)
                            : (environment == "cases" ? 0 : (widths[i] - cell.width) / 2)
                        result.place(cell, x: x + offset, y: top + ascent)
                        x += widths[i] + size * 0.9
                    }
                    top += ascent + descent + size * 0.45
                }
                if !cells.isEmpty { top -= size * 0.45 }
                let shift = -top / 2
                result.glyphs = result.glyphs.map { Glyph(text: $0.text, x: $0.x, y: $0.y + shift, size: $0.size) }
                result.rules = result.rules.map { Rule(x: $0.x, y: $0.y + shift, width: $0.width, height: $0.height) }
                result.ascent = top / 2
                result.descent = top / 2
                if ["cases", "bmatrix", "pmatrix"].contains(environment) {
                    let leftText = environment == "cases" ? "{" : (environment == "bmatrix" ? "[" : "(")
                    let base = layout(.text(leftText), size: size)
                    let delimiterSize = size * max(size, top) / max(1, base.ascent + base.descent)
                    let left = layout(.text(leftText), size: delimiterSize)
                    var bracketed = Box()
                    bracketed.place(left, x: 0, y: (left.ascent - left.descent) / 2)
                    bracketed.place(result, x: left.width + size * 0.2)
                    if environment != "cases" {
                        let right = layout(.text(environment == "bmatrix" ? "]" : ")"), size: delimiterSize)
                        bracketed.place(right, x: bracketed.width + size * 0.2, y: (right.ascent - right.descent) / 2)
                    }
                    return bracketed
                }
                return result
            }
        }
        struct Parser {
            let tokens: [String]
            var index = 0, valid = true
            var preserveWhitespace = false
            init(_ source: String) {
                var result: [String] = []
                var cursor = source.startIndex
                while cursor < source.endIndex, result.count < 4096 {
                    let character = source[cursor]
                    cursor = source.index(after: cursor)
                    if character == "\\" {
                        let start = cursor
                        while cursor < source.endIndex, source[cursor].isASCII, source[cursor].isLetter {
                            cursor = source.index(after: cursor)
                        }
                        if cursor == start, cursor < source.endIndex { cursor = source.index(after: cursor) }
                        result.append("\\" + source[start..<cursor])
                    } else {
                        result.append(String(character))
                    }
                }
                tokens = result
                if cursor != source.endIndex { valid = false }
            }
            mutating func row(depth: Int, until: String? = nil) -> Node {
                guard depth < 32 else {
                    valid = false
                    index = tokens.count
                    return .text("")
                }
                var nodes: [Node] = []
                while index < tokens.count {
                    let token = tokens[index]
                    if token.allSatisfy(\.isWhitespace), !preserveWhitespace {
                        index += 1
                        continue
                    }
                    if token == until {
                        index += 1
                        return .row(nodes)
                    }
                    if token == "}" {
                        valid = false
                        index += 1
                        continue
                    }
                    if token == "^" || token == "_" {
                        index += 1
                        let script = atom(depth: depth + 1)
                        guard let base = nodes.popLast() else {
                            valid = false
                            continue
                        }
                        if case .scripts(let actual, let sup, let sub) = base {
                            if (token == "^" && sup != nil) || (token == "_" && sub != nil) { valid = false }
                            nodes.append(.scripts(actual, token == "^" ? script : sup, token == "_" ? script : sub))
                        } else {
                            nodes.append(.scripts(base, token == "^" ? script : nil, token == "_" ? script : nil))
                        }
                    } else {
                        nodes.append(atom(depth: depth + 1))
                    }
                }
                if until != nil { valid = false }
                return .row(nodes)
            }
            mutating func atom(depth: Int) -> Node {
                while index < tokens.count, tokens[index].allSatisfy(\.isWhitespace), !preserveWhitespace { index += 1 }
                guard depth < 32, index < tokens.count else {
                    valid = false
                    index = tokens.count
                    return .text("")
                }
                let token = tokens[index]
                index += 1
                if token == "{" { return row(depth: depth + 1, until: "}") }
                if ["\\binom", "\\dbinom", "\\tbinom"].contains(token) {
                    return .binomial(atom(depth: depth + 1), atom(depth: depth + 1))
                }
                if token == "\\boxed" { return .boxed(atom(depth: depth + 1)) }
                if token == "\\frac" || token == "\\dfrac" || token == "\\tfrac" {
                    return .fraction(atom(depth: depth + 1), atom(depth: depth + 1))
                }
                if token == "\\sqrt" {
                    var degree: Node?
                    if index < tokens.count, tokens[index] == "[" {
                        index += 1
                        degree = row(depth: depth + 1, until: "]")
                    }
                    return .root(atom(depth: depth + 1), degree)
                }
                if token == "\\text" {
                    var child = Parser(rawGroup())
                    child.preserveWhitespace = true
                    let node = child.row(depth: depth + 1)
                    valid = valid && child.valid
                    return node
                }
                if ["\\mathrm", "\\operatorname", "\\mathbf", "\\mathit", "\\mathbb", "\\mathcal"].contains(token) {
                    return atom(depth: depth + 1)
                }
                if token == "\\left" || token == "\\right" {
                    if index < tokens.count, tokens[index] == "." { index += 1 }
                    return .text("")
                }
                if ["\\displaystyle", "\\textstyle", "\\limits", "\\nolimits"].contains(token) { return .text("") }
                if token == "\\begin" {
                    let name = rawGroup()
                    guard
                        ["aligned", "align", "align*", "matrix", "pmatrix", "bmatrix", "cases", "gathered"].contains(
                            name)
                    else {
                        valid = false
                        return .text("")
                    }
                    var rows: [[Node]] = []
                    var cells: [Node] = []
                    var start = index
                    var braces = 0
                    var environments = 0
                    while index < tokens.count {
                        let t = tokens[index]
                        if t == "{" { braces += 1 }
                        if t == "}" { braces -= 1 }
                        if t == "\\begin" { environments += 1 }
                        if t == "\\end", environments > 0 {
                            environments -= 1
                            index += 1
                            continue
                        }
                        if braces == 0, environments == 0, t == "&" || t == "\\\\" || t == "\\end" {
                            var child = Parser(tokens[start..<index].joined())
                            cells.append(child.row(depth: depth + 1))
                            valid = valid && child.valid
                            if t == "\\\\" || t == "\\end" {
                                rows.append(cells)
                                cells = []
                            }
                            index += 1
                            if t == "\\end" {
                                if rawGroup() != name { valid = false }
                                return .table(rows, name == "align" || name == "align*" ? "aligned" : name)
                            }
                            start = index
                        } else {
                            index += 1
                        }
                    }
                    valid = false
                    return .text("")
                }
                if let symbol = Self.symbols[token] { return .text(symbol) }
                if token.hasPrefix("\\") { valid = false }
                if token == "&" || token == "}" { valid = false }
                return .text(token == "~" ? " " : token)
            }
            mutating func rawGroup() -> String {
                guard index < tokens.count, tokens[index] == "{" else {
                    valid = false
                    return ""
                }
                index += 1
                var value = ""
                var depth = 1
                while index < tokens.count {
                    let token = tokens[index]
                    index += 1
                    if token == "{" { depth += 1 }
                    if token == "}" {
                        depth -= 1
                        if depth == 0 { return value }
                    }
                    value += token
                }
                valid = false
                return value
            }
            static let symbols: [String: String] = [
                "\\alpha": "α", "\\beta": "β", "\\gamma": "γ", "\\delta": "δ", "\\epsilon": "ε", "\\varepsilon": "ε",
                "\\theta": "θ", "\\lambda": "λ", "\\mu": "μ", "\\pi": "π", "\\rho": "ρ", "\\sigma": "σ", "\\tau": "τ",
                "\\phi": "φ", "\\varphi": "φ", "\\omega": "ω", "\\eta": "η", "\\zeta": "ζ", "\\nu": "ν", "\\xi": "ξ",
                "\\chi": "χ", "\\psi": "ψ", "\\Gamma": "Γ", "\\Delta": "Δ", "\\Theta": "Θ", "\\Lambda": "Λ",
                "\\Sigma": "Σ", "\\Phi": "Φ", "\\Omega": "Ω",
                "\\vdots": "⋮", "\\ddots": "⋱",
                "\\sum": "∑", "\\prod": "∏", "\\int": "∫", "\\iint": "∬", "\\oint": "∮", "\\infty": "∞",
                "\\partial": "∂", "\\nabla": "∇", "\\times": " × ", "\\cdot": " · ", "\\pm": " ± ", "\\mp": " ∓ ",
                "\\div": " ÷ ", "\\le": " ≤ ", "\\leq": " ≤ ", "\\ge": " ≥ ", "\\geq": " ≥ ", "\\ne": " ≠ ",
                "\\neq": " ≠ ", "\\approx": " ≈ ", "\\equiv": " ≡ ", "\\to": " → ", "\\rightarrow": " → ",
                "\\leftarrow": " ← ", "\\Rightarrow": " ⇒ ", "\\implies": " ⇒ ", "\\in": " ∈ ", "\\notin": " ∉ ",
                "\\subset": " ⊂ ", "\\cup": " ∪ ", "\\cap": " ∩ ", "\\forall": "∀", "\\exists": "∃", "\\emptyset": "∅",
                "\\ldots": "…", "\\cdots": "⋯", "\\dots": "…", "\\vert": "|", "\\lvert": "|", "\\rvert": "|",
                "\\langle": "⟨", "\\rangle": "⟩", "\\{": "{", "\\}": "}", "\\%": "%", "\\$": "$", "\\_": "_",
                "\\,": " ", "\\;": " ", "\\!": "", "\\ ": " ", "\\quad": "  ", "\\qquad": "    ", "\\sin": "sin",
                "\\cos": "cos", "\\tan": "tan", "\\log": "log", "\\ln": "ln", "\\exp": "exp", "\\lim": "lim",
                "\\min": "min", "\\max": "max", "\\det": "det", "\\Pr": "Pr",
            ]
        }
    }

#endif
