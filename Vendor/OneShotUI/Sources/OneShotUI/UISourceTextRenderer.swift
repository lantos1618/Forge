import Foundation

/// Small lexical highlighter, deliberately independent of parsers or a particular UI host.
public struct UISourceHighlighter: Sendable {
    private var blockComment = false
    private let enabled: Bool
    private let hashComments: Bool
    private static let keywords = Set(
        "FROM AS RUN COPY ADD WORKDIR CMD ENTRYPOINT ENV ARG EXPOSE USER VOLUME LABEL SHELL HEALTHCHECK ONBUILD STOPSIGNAL let var func return if else guard switch case default break continue for while in import public private internal static struct class enum actor protocol extension init throws throw try await async defer do catch true false nil null const function export type interface package main go map chan select range def lambda from as class elif except finally with pass yield None True False async await print echo then fi done esac function include services image ports volumes build command version"
            .split(separator: " ").map(String.init))

    public init(path: String?) {
        let file = path.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() } ?? ""
        let ext = path.map { URL(fileURLWithPath: $0).pathExtension.lowercased() } ?? ""
        let script = ["py", "rb", "sh", "bash", "zsh", "yaml", "yml", "toml", "dockerfile"]
        enabled =
            file == "dockerfile" || file == "makefile" || script.contains(ext)
            || ["swift", "go", "js", "jsx", "ts", "tsx", "json", "c", "h", "cpp", "cc", "hpp", "rs", "css"].contains(
                ext)
        hashComments = file == "dockerfile" || file == "makefile" || script.contains(ext)
    }

    public mutating func highlight(_ line: String) -> [StyledTextRun] {
        guard enabled else { return [StyledTextRun(line, .text)] }
        let text = Array(line)
        var runs: [StyledTextRun] = []
        var i = 0
        func append(_ start: Int, _ end: Int, _ ink: Ink) {
            guard end > start else { return }
            let value = String(text[start..<end])
            if runs.last?.ink == ink {
                runs[runs.count - 1].text += value
            } else {
                runs.append(StyledTextRun(value, ink))
            }
        }
        while i < text.count {
            let start = i
            if blockComment {
                while i < text.count {
                    if text[i] == "*", i + 1 < text.count, text[i + 1] == "/" {
                        i += 2
                        blockComment = false
                        break
                    }
                    i += 1
                }
                append(start, i, .muted)
                continue
            }
            if (hashComments && text[i] == "#") || (text[i] == "/" && i + 1 < text.count && text[i + 1] == "/") {
                append(i, text.count, .muted)
                break
            }
            if text[i] == "/", i + 1 < text.count, text[i + 1] == "*" {
                blockComment = true
                i += 2
                append(start, i, .muted)
                continue
            }
            if text[i] == "\"" || text[i] == "'" || text[i] == "`" {
                let quote = text[i]
                i += 1
                while i < text.count {
                    if text[i] == "\\" {
                        i = min(text.count, i + 2)
                        continue
                    }
                    if text[i] == quote {
                        i += 1
                        break
                    }
                    i += 1
                }
                append(start, i, .syntaxString)
                continue
            }
            if text[i].isNumber {
                i += 1
                while i < text.count && (text[i].isNumber || "._xXabcdefABCDEF".contains(text[i])) { i += 1 }
                append(start, i, .syntaxNumber)
                continue
            }
            if text[i].isLetter || text[i] == "_" || text[i] == "$" {
                i += 1
                while i < text.count && (text[i].isLetter || text[i].isNumber || text[i] == "_" || text[i] == "$") {
                    i += 1
                }
                append(start, i, Self.keywords.contains(String(text[start..<i])) ? .accent : .text)
                continue
            }
            i += 1
            append(start, i, .text)
        }
        return runs
    }
}

/// Prepared once per content revision, reused while scrolling or animating chrome.
public struct UISourceTextLayout: Sendable {
    public let text: String
    public let lines: [String]
    public let starts: [Int]
    private let padding: Double
    public var height: Double { Double(lines.count) * 20 + padding }
    public init(_ source: String, compact: Bool = false) {
        padding = compact ? 16 : 32
        text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var visibleLines = text.components(separatedBy: "\n")
        if compact, visibleLines.count > 1, visibleLines.last == "" { visibleLines.removeLast() }
        lines = visibleLines
        var offset = 0
        var positions: [Int] = []
        positions.reserveCapacity(lines.count)
        for line in lines {
            positions.append(offset)
            offset += line.utf16.count + 1
        }
        starts = positions
    }
}

public struct UISourceTextRenderer {
    public init() {}
    public func draw<D: UISelectableDrawing>(
        text: String, path: String?, in rect: Rect, scroll: Double = 0, lineNumbers: Bool = true, into list: inout D
    ) {
        draw(
            layout: UISourceTextLayout(text), path: path, in: rect, scroll: scroll, lineNumbers: lineNumbers,
            into: &list)
    }
    public func draw<D: UISelectableDrawing>(
        layout: UISourceTextLayout, path: String?, in rect: Rect, scroll: Double = 0, lineNumbers: Bool = true,
        into list: inout D
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let lines = layout.lines
        let lineHeight = 20.0
        let fontSize = 12.0
        let offset = min(max(0, scroll), max(0, layout.height - rect.height))
        // A clipped notebook viewport can show only the trailing padding.
        let first = min(lines.count, max(0, Int(offset / lineHeight)))
        let end = min(lines.count, first + Int(ceil(rect.height / lineHeight)) + 1)
        let gutter = lineNumbers ? max(44, Double(String(lines.count).count) * 8 + 24) : 4
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        if lineNumbers {
            list.commands.append(.line(rect.x + gutter, rect.y, rect.x + gutter, rect.y + rect.height, 1, .line))
        }
        var lexer = UISourceHighlighter(path: path)
        var selections: [UISelectableLine] = []
        // Syntax state needs prior lines; plain terminal output doesn't. Never build
        // selection geometry for those hidden lines, or for text outside the width.
        if path != nil, first > 0 { for line in lines.prefix(first) { _ = lexer.highlight(line) } }
        let columns = max(1, Int(max(0, rect.width - gutter - 24) / (fontSize * 0.55)) + 8)
        for index in first..<end {
            let expanded = Self.expandedSelectionLine(String(lines[index].prefix(columns)))
            let line = expanded.text
            let runs = lexer.highlight(line)
            let y = rect.y + 12 + Double(index) * lineHeight - offset
            if lineNumbers {
                list.commands.append(
                    .rightText(Rect(rect.x + 4, y, gutter - 14, lineHeight), String(index + 1), fontSize, .muted, true))
            }
            list.commands.append(
                .styledText(
                    Rect(rect.x + gutter + 12, y, max(0, rect.width - gutter - 24), lineHeight), runs, fontSize, true))
            selections.append(
                UISelectableLine(
                    rect: Rect(rect.x + gutter + 12, y, max(0, rect.width - gutter - 24), lineHeight), text: line,
                    start: layout.starts[index], size: fontSize, mono: true, offsets: expanded.offsets))
        }
        list.textDocuments.append(UISelectableDocument(text: layout.text, viewport: rect, lines: selections))
    }
    public static func expandedSelectionLine(_ text: String) -> (text: String, offsets: [Int]) {
        var result = ""
        var offsets = [0]
        var original = 0
        var column = 0
        for character in text {
            let length = String(character).utf16.count
            if character == "\t" {
                let spaces = 4 - column % 4
                result += String(repeating: " ", count: spaces)
                for index in 1...spaces { offsets.append(index == spaces ? original + length : original) }
                column += spaces
            } else {
                result.append(character)
                for index in 1...length { offsets.append(original + index) }
                column += 1
            }
            original += length
        }
        return (result, offsets)
    }
    public static func expandTabs(_ text: String, width: Int = 4) -> String {
        var result = ""
        var column = 0
        for character in text {
            if character == "\t" {
                let spaces = max(1, width) - column % max(1, width)
                result += String(repeating: " ", count: spaces)
                column += spaces
            } else {
                result.append(character)
                column += 1
            }
        }
        return result
    }
}
