import Foundation

public struct UIRichTextRange: Equatable, Sendable {
    public var location: Int, length: Int
    public init(_ location: Int = 0, _ length: Int = 0) {
        self.location = location
        self.length = length
    }
    public var nsRange: NSRange { NSRange(location: max(0, location), length: max(0, length)) }
    public func clamped(in text: String) -> Self {
        let count = text.utf16.count
        var start = min(count, max(0, location))
        var end = min(count, start + min(count - start, max(0, length)))
        while start > 0, Range(NSRange(location: start, length: 0), in: text) == nil { start -= 1 }
        while end < count, Range(NSRange(location: end, length: 0), in: text) == nil { end += 1 }
        return Self(start, end - start)
    }
}
public struct UIRichTextMarks: Equatable, Sendable, Codable {
    public var bold = false, italic = false, underline = false, strike = false, code = false
    public var href: String?
    public init(
        bold: Bool = false, italic: Bool = false, underline: Bool = false, strike: Bool = false, code: Bool = false,
        href: String? = nil
    ) {
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strike = strike
        self.code = code
        self.href = UIRichTextHTML.safeHref(href)
    }
}
public struct UIRichTextRun: Equatable, Sendable {
    public var text: String, marks: UIRichTextMarks
    public init(_ text: String, marks: UIRichTextMarks = .init()) {
        self.text = text
        self.marks = marks
    }
}
/// A container identity distinguishes adjacent lists and separate list items.
/// The ordered path can interleave quotes, lists and list items.
public struct UIRichTextContainer: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable { case blockquote, ul, ol, li }
    public var kind: Kind, id: String
    public init(_ kind: Kind, id: String = UUID().uuidString) {
        self.kind = kind
        self.id = id
    }
}
public struct UIRichTextBlock: Equatable, Sendable {
    public enum Kind: String, Sendable, Codable {
        case paragraph, h2, h3, unorderedListItem, orderedListItem, blockquote, pre
    }
    public var paragraphStyle: Kind, containers: [UIRichTextContainer], wrapsParagraph: Bool, runs: [UIRichTextRun]
    /// Legacy combined kind. Structural editing uses paragraphStyle and containers
    /// independently so, for example, a heading can also belong to a quoted list.
    public var kind: Kind {
        get {
            if paragraphStyle != .paragraph { return paragraphStyle }
            if let list = listKind { return list }
            return isQuoted ? .blockquote : .paragraph
        }
        set {
            switch newValue {
            case .unorderedListItem, .orderedListItem:
                let tag: UIRichTextContainer.Kind = newValue == .unorderedListItem ? .ul : .ol
                if let i = containers.lastIndex(where: { $0.kind == .ul || $0.kind == .ol }) {
                    containers[i].kind = tag
                } else {
                    containers += [.init(tag), .init(.li)]
                }
                wrapsParagraph = false
            case .blockquote: if !isQuoted { containers.insert(.init(.blockquote), at: 0) }
            default:
                paragraphStyle = newValue
                wrapsParagraph = true
            }
        }
    }
    public var listKind: Kind? {
        containers.last(where: { $0.kind == .ul || $0.kind == .ol }).map {
            $0.kind == .ul ? .unorderedListItem : .orderedListItem
        }
    }
    public var listDepth: Int { containers.filter { $0.kind == .ul || $0.kind == .ol }.count }
    public var isQuoted: Bool { containers.contains { $0.kind == .blockquote } }
    public init(_ kind: Kind = .paragraph, runs: [UIRichTextRun] = []) {
        paragraphStyle = .paragraph
        containers = []
        wrapsParagraph = true
        self.runs = runs
        self.kind = kind
        // Preserve the legacy block-array initializer's adjacent-list grouping.
        if kind == .unorderedListItem || kind == .orderedListItem {
            containers[0].id = "OneShotUI.legacy." + containers[0].kind.rawValue
        }
        if kind == .blockquote { wrapsParagraph = false }
    }
    public init(
        paragraphStyle: Kind, containers: [UIRichTextContainer], wrapsParagraph: Bool = true, runs: [UIRichTextRun] = []
    ) {
        self.paragraphStyle = [.h2, .h3, .pre].contains(paragraphStyle) ? paragraphStyle : .paragraph
        self.containers = containers
        self.wrapsParagraph = wrapsParagraph
        self.runs = runs
    }
    public var text: String { runs.map(\.text).joined() }
}
/// Portable attributed document. Selection offsets use UTF-16, the same unit
/// AppKit's NSTextStorage uses. Original sanitized HTML survives initialization;
/// mutations retain paragraph styles and quote/list/list-item ancestry.
public struct UIRichTextDocument: Equatable, Sendable {
    public private(set) var blocks: [UIRichTextBlock]
    private var originalHTML: String?
    private var explicitBlocks = false
    public init(html: String = "") {
        let nodes = UIRichTextHTML.parse(html)
        originalHTML = UIRichTextHTML.serialize(nodes)
        blocks = []
        func hasBlocks(_ nodes: [UIRichTextHTML.Node]) -> Bool {
            nodes.contains { node in
                if case .element(let tag, _, let children) = node {
                    return ["p", "h2", "h3", "ul", "ol", "li", "blockquote", "pre"].contains(tag) || hasBlocks(children)
                }
                return false
            }
        }
        explicitBlocks = hasBlocks(nodes)
        var pending: [UIRichTextRun] = []
        var path: [UIRichTextContainer] = []
        var style: UIRichTextBlock.Kind = .paragraph
        var wrapped = true
        func append(_ text: String, _ marks: UIRichTextMarks) {
            guard !text.isEmpty else { return }
            if pending.last?.marks == marks {
                pending[pending.count - 1].text += text
            } else {
                pending.append(.init(text, marks: marks))
            }
        }
        func flush(force: Bool = false) {
            if style != .pre {
                while !pending.isEmpty, pending[0].text.first == " " {
                    pending[0].text.removeFirst()
                    if pending[0].text.isEmpty { pending.removeFirst() }
                }
                while !pending.isEmpty, pending[pending.count - 1].text.last == " " {
                    pending[pending.count - 1].text.removeLast()
                    if pending[pending.count - 1].text.isEmpty { pending.removeLast() }
                }
            }
            if force || !pending.isEmpty {
                blocks.append(.init(paragraphStyle: style, containers: path, wrapsParagraph: wrapped, runs: pending))
                pending = []
            }
        }
        func walk(_ nodes: [UIRichTextHTML.Node], marks: UIRichTextMarks, inBlock: Bool = false) {
            for node in nodes {
                switch node {
                case .text(let text):
                    if !inBlock, pending.isEmpty, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        continue
                    }
                    var value =
                        style == .pre
                        ? text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                            .replacingOccurrences(of: "\n", with: "\u{2028}")
                        : text.replacingOccurrences(of: "[\\t\\n\\r\\f ]+", with: " ", options: .regularExpression)
                    if style != .pre, pending.last?.text.last == " ", value.first == " " { value.removeFirst() }
                    append(value, marks)
                case .element(let tag, let href, let children):
                    var next = marks
                    switch tag {
                    case "b", "strong": next.bold = true
                    case "i", "em": next.italic = true
                    case "u": next.underline = true
                    case "s": next.strike = true
                    case "code": next.code = true
                    case "a": next.href = href
                    default: break
                    }
                    if tag == "br" {
                        append("\u{2028}", marks)
                    } else if let container = UIRichTextContainer.Kind(rawValue: tag) {
                        flush()
                        let previousStyle = style
                        let previousWrapped = wrapped
                        let before = blocks.count
                        path.append(.init(container))
                        style = .paragraph
                        wrapped = false
                        walk(children, marks: next, inBlock: container == .li || container == .blockquote)
                        flush(force: blocks.count == before && (container == .li || container == .blockquote))
                        path.removeLast()
                        style = previousStyle
                        wrapped = previousWrapped
                    } else if ["p", "h2", "h3", "pre"].contains(tag) {
                        flush()
                        let previousStyle = style
                        let previousWrapped = wrapped
                        let before = blocks.count
                        style = UIRichTextBlock.Kind(rawValue: tag) ?? .paragraph
                        wrapped = true
                        walk(children, marks: next, inBlock: true)
                        flush(force: blocks.count == before)
                        style = previousStyle
                        wrapped = previousWrapped
                    } else {
                        walk(children, marks: next, inBlock: inBlock)
                    }
                }
            }
        }
        walk(nodes, marks: .init())
        flush()
        if blocks.isEmpty { blocks = [.init()] }
    }
    public init(blocks: [UIRichTextBlock]) {
        self.blocks = blocks.isEmpty ? [.init()] : blocks
        originalHTML = nil
        explicitBlocks = true
    }
    public var plainText: String { blocks.map(\.text).joined(separator: "\n") }
    public var wordCount: Int { plainText.split(whereSeparator: { $0.isWhitespace }).count }
    public var readMinutes: Int { max(1, Int((Double(wordCount) / 220).rounded())) }
    public var isEmpty: Bool {
        plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !blocks.contains {
                [.h2, .h3, .unorderedListItem, .orderedListItem, .blockquote, .pre].contains($0.kind)
            }
    }
    public var html: String {
        if let originalHTML { return originalHTML }
        func run(_ run: UIRichTextRun, pre: Bool) -> String {
            var value = UIRichTextHTML.escape(run.text).replacingOccurrences(of: "\u{2028}", with: pre ? "\n" : "<br>")
            for (enabled, tag) in [
                (run.marks.code, "code"), (run.marks.strike, "s"), (run.marks.underline, "u"), (run.marks.italic, "i"),
                (run.marks.bold, "b"),
            ] where enabled { value = "<\(tag)>\(value)</\(tag)>" }
            if let href = UIRichTextHTML.safeHref(run.marks.href) {
                value = "<a href=\"\(UIRichTextHTML.escape(href))\">\(value)</a>"
            }
            return value
        }
        var output = ""
        var open: [UIRichTextContainer] = []
        for block in blocks {
            let common = zip(open, block.containers).prefix(while: { $0.0 == $0.1 }).count
            for container in open.dropFirst(common).reversed() { output += "</\(container.kind.rawValue)>" }
            for container in block.containers.dropFirst(common) { output += "<\(container.kind.rawValue)>" }
            open = block.containers
            let content = block.runs.map { run($0, pre: block.paragraphStyle == .pre) }.joined()
            if block.wrapsParagraph || block.containers.isEmpty || block.paragraphStyle != .paragraph {
                let tag = block.paragraphStyle == .paragraph ? "p" : block.paragraphStyle.rawValue
                output += "<\(tag)>" + content + "</\(tag)>"
            } else {
                output += content
            }
        }
        for container in open.reversed() { output += "</\(container.kind.rawValue)>" }
        return output
    }
    public func blockRanges() -> [UIRichTextRange] {
        var at = 0
        return blocks.map { block in
            defer { at += block.text.utf16.count + 1 }
            return .init(at, block.text.utf16.count)
        }
    }
    public func marks(at offset: Int) -> UIRichTextMarks {
        let ranges = blockRanges()
        let offset = min(plainText.utf16.count, max(0, offset))
        for (i, range) in ranges.enumerated() where offset <= range.location + range.length {
            var at = range.location
            for run in blocks[i].runs {
                let end = at + run.text.utf16.count
                if offset < end || offset == end && end == range.location + range.length { return run.marks }
                at = end
            }
            return .init()
        }
        return .init()
    }
    public func marks(in proposed: UIRichTextRange) -> UIRichTextMarks {
        let range = proposed.clamped(in: plainText)
        guard range.length > 0 else { return marks(at: range.location) }
        var selected: [UIRichTextMarks] = []
        for (index, block) in blockRanges().enumerated() {
            let start = max(block.location, range.location)
            let end = min(block.location + block.length, range.location + range.length)
            if end > start {
                selected += Self.slice(blocks[index].runs, .init(start - block.location, end - start)).map(\.marks)
            }
        }
        guard !selected.isEmpty else { return marks(at: range.location) }
        var result = marks(at: range.location)
        result.bold = selected.allSatisfy(\.bold)
        result.italic = selected.allSatisfy(\.italic)
        result.underline = selected.allSatisfy(\.underline)
        result.strike = selected.allSatisfy(\.strike)
        return result
    }
    static func slice(_ runs: [UIRichTextRun], _ range: UIRichTextRange) -> [UIRichTextRun] {
        var output: [UIRichTextRun] = []
        var at = 0
        for run in runs {
            let end = at + run.text.utf16.count
            let start = max(at, range.location)
            let stop = min(end, range.location + range.length)
            if stop > start {
                let r = UIRichTextRange(start - at, stop - start).clamped(in: run.text)
                if let value = Range(r.nsRange, in: run.text) {
                    output.append(.init(String(run.text[value]), marks: run.marks))
                }
            }
            at = end
        }
        return output
    }
    public mutating func transformMarks(in proposed: UIRichTextRange, _ transform: (inout UIRichTextMarks) -> Void) {
        let range = proposed.clamped(in: plainText)
        guard range.length > 0 else { return }
        let ranges = blockRanges()
        for index in blocks.indices {
            let block = ranges[index]
            let start = max(block.location, range.location)
            let end = min(block.location + block.length, range.location + range.length)
            guard end > start else { continue }
            let local = UIRichTextRange(start - block.location, end - start)
            let runs = blocks[index].runs
            var middle = Self.slice(runs, local)
            for j in middle.indices {
                transform(&middle[j].marks)
                middle[j].marks.href = UIRichTextHTML.safeHref(middle[j].marks.href)
            }
            blocks[index].runs =
                Self.slice(runs, .init(0, local.location)) + middle
                + Self.slice(runs, .init(local.location + local.length, block.length - local.location - local.length))
        }
        originalHTML = nil
    }
    private func selectedBlockIndices(in proposed: UIRichTextRange) -> [Int] {
        let range = proposed.clamped(in: plainText)
        let ranges = blockRanges()
        return ranges.indices.filter { index in
            let block = ranges[index]
            return range.location <= block.location + block.length
                && (range.length == 0
                    ? range.location >= block.location : range.location + range.length > block.location)
        }
    }
    public mutating func transformBlocks(
        in proposed: UIRichTextRange, _ transform: (inout UIRichTextBlock.Kind) -> Void
    ) {
        transformStructure(in: proposed) { transform(&$0.kind) }
    }
    public mutating func transformStructure(in proposed: UIRichTextRange, _ transform: (inout UIRichTextBlock) -> Void)
    {
        for index in selectedBlockIndices(in: proposed) { transform(&blocks[index]) }
        originalHTML = nil
    }
    /// Block format changes preserve unrelated container and paragraph formats.
    /// Existing list-type changes and quote removal operate on the containing
    /// container, including its descendants; paragraph styles remain per block.
    public mutating func format(_ kind: UIRichTextBlock.Kind, in proposed: UIRichTextRange, toggleOff: Bool = false) {
        let selected = selectedBlockIndices(in: proposed)
        let quote = UIRichTextContainer(.blockquote)
        let list = UIRichTextContainer(kind == .orderedListItem ? .ol : .ul)
        var handled: Set<String> = []
        for (index, original) in selected.map({ ($0, blocks[$0]) }) {
            switch kind {
            case .blockquote:
                if toggleOff, let container = original.containers.last(where: { $0.kind == .blockquote }) {
                    if handled.insert(container.id).inserted {
                        for i in blocks.indices { blocks[i].containers.removeAll { $0 == container } }
                    }
                } else if !toggleOff, !original.isQuoted {
                    blocks[index].containers.insert(quote, at: 0)
                }
            case .unorderedListItem, .orderedListItem:
                if let container = original.containers.last(where: { $0.kind == .ul || $0.kind == .ol }) {
                    // A containing list changes consistently on every descendant;
                    // changing only its first paragraph would reopen duplicate items.
                    if handled.insert(container.id).inserted {
                        for i in blocks.indices {
                            if let at = blocks[i].containers.firstIndex(of: container) {
                                if toggleOff {
                                    blocks[i].containers.remove(at: at)
                                    if at < blocks[i].containers.count, blocks[i].containers[at].kind == .li {
                                        blocks[i].containers.remove(at: at)
                                    }
                                    blocks[i].wrapsParagraph = true
                                } else {
                                    blocks[i].containers[at].kind = list.kind
                                }
                            }
                        }
                    }
                } else if !toggleOff {
                    blocks[index].containers += [list, .init(.li)]
                    blocks[index].wrapsParagraph = blocks[index].paragraphStyle != .paragraph
                }
            default:
                blocks[index].paragraphStyle = toggleOff ? .paragraph : kind
                blocks[index].wrapsParagraph = true
            }
        }
        originalHTML = nil
    }
    public mutating func replace(
        _ proposed: UIRichTextRange, with fragment: UIRichTextDocument, preservingDestinationKind: Bool = false
    ) -> UIRichTextRange {
        let range = proposed.clamped(in: plainText)
        let ranges = blockRanges()
        let end = range.location + range.length
        let first = ranges.lastIndex(where: { $0.location <= range.location }) ?? 0
        let last = ranges.lastIndex(where: { $0.location <= end }) ?? 0
        let prefix = Self.slice(blocks[first].runs, .init(0, range.location - ranges[first].location))
        let suffix = Self.slice(
            blocks[last].runs, .init(end - ranges[last].location, ranges[last].location + ranges[last].length - end))
        var inserted = fragment.blocks
        if preservingDestinationKind || !fragment.explicitBlocks {
            for i in inserted.indices {
                inserted[i].paragraphStyle = blocks[first].paragraphStyle
                inserted[i].containers = blocks[first].containers
                inserted[i].wrapsParagraph = blocks[first].wrapsParagraph
            }
            // A split creates a sibling item at each new paragraph, while keeping
            // the enclosing list identities and all quote ancestry.
            for i in inserted.indices.dropFirst() {
                if let item = inserted[i].containers.lastIndex(where: { $0.kind == .li }) {
                    inserted[i].containers[item].id = UUID().uuidString
                }
            }
        }
        inserted[0].runs = prefix + inserted[0].runs
        inserted[inserted.count - 1].runs += suffix
        var caret = range.location + fragment.plainText.utf16.count
        if first == last, inserted.count > 1, !fragment.explicitBlocks,
            let item = blocks[first].containers.last(where: { $0.kind == .li })
        {
            var subtreeEnd = first + 1
            while subtreeEnd < blocks.count, blocks[subtreeEnd].containers.contains(item) { subtreeEnd += 1 }
            if subtreeEnd > first + 1 {
                if suffix.isEmpty {
                    let descendants = Array(blocks[(first + 1)..<subtreeEnd])
                    caret += descendants.reduce(0) { $0 + $1.text.utf16.count + 1 }
                    blocks.replaceSubrange(
                        first..<subtreeEnd, with: [inserted[0]] + descendants + Array(inserted.dropFirst()))
                    originalHTML = nil
                    return .init(caret)
                } else if let newItem = inserted.last?.containers.last(where: { $0.kind == .li }) {
                    for i in (first + 1)..<subtreeEnd {
                        if let at = blocks[i].containers.firstIndex(of: item) { blocks[i].containers[at] = newItem }
                    }
                }
            }
        }
        blocks.replaceSubrange(first...last, with: inserted)
        originalHTML = nil
        return .init(caret, 0)
    }
    public static func plain(_ text: String, marks: UIRichTextMarks = .init()) -> Self {
        var result = Self(blocks: text.components(separatedBy: "\n").map { .init(runs: [.init($0, marks: marks)]) })
        result.explicitBlocks = false
        return result
    }
}

/// Foundation-only native-storage bridge. Metadata travels with characters and
/// paragraph separators through NSTextStorage edits and native undo. No view,
/// window, HTML importer, or AppKit text system is needed to round-trip it.
public enum UIRichTextAttributedDocument {
    public static let structureKey = NSAttributedString.Key("OneShotUI.RichText.structure")
    public static let marksKey = NSAttributedString.Key("OneShotUI.RichText.marks")
    private struct Structure: Codable {
        var paragraphStyle: UIRichTextBlock.Kind, containers: [UIRichTextContainer], wrapsParagraph: Bool
    }
    public static func attributes(for block: UIRichTextBlock, marks: UIRichTextMarks) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [:]
        let structure = Structure(
            paragraphStyle: block.paragraphStyle, containers: block.containers, wrapsParagraph: block.wrapsParagraph)
        if let data = try? JSONEncoder().encode(structure) { result[structureKey] = data }
        if let data = try? JSONEncoder().encode(marks) { result[marksKey] = data }
        return result
    }
    public static func block(from attributes: [NSAttributedString.Key: Any]) -> UIRichTextBlock? {
        guard let data = attributes[structureKey] as? Data,
            let value = try? JSONDecoder().decode(Structure.self, from: data)
        else { return nil }
        return .init(
            paragraphStyle: value.paragraphStyle, containers: value.containers, wrapsParagraph: value.wrapsParagraph)
    }
    public static func marks(from attributes: [NSAttributedString.Key: Any]) -> UIRichTextMarks? {
        guard let data = attributes[marksKey] as? Data,
            var marks = try? JSONDecoder().decode(UIRichTextMarks.self, from: data)
        else { return nil }
        marks.href = UIRichTextHTML.safeHref(marks.href)
        return marks
    }
    public static func attributed(_ document: UIRichTextDocument) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        for (index, block) in document.blocks.enumerated() {
            for run in block.runs {
                result.append(
                    NSAttributedString(string: run.text, attributes: attributes(for: block, marks: run.marks)))
            }
            if index < document.blocks.count - 1 {
                result.append(
                    NSAttributedString(
                        string: "\n", attributes: attributes(for: block, marks: block.runs.last?.marks ?? .init())))
            }
        }
        return result
    }
    /// `typingAttributes` supplies the structure of a final empty paragraph,
    /// which has no character on which NSAttributedString can store metadata.
    public static func document(from storage: NSAttributedString, typingAttributes: [NSAttributedString.Key: Any] = [:])
        -> UIRichTextDocument
    {
        var blocks: [UIRichTextBlock] = []
        var offset = 0
        let text = storage.string as NSString
        for line in storage.string.components(separatedBy: "\n") {
            let length = line.utf16.count
            let attrs = offset < storage.length ? storage.attributes(at: offset, effectiveRange: nil) : typingAttributes
            var value = block(from: attrs) ?? .init()
            if length > 0 {
                storage.enumerateAttributes(in: NSRange(location: offset, length: length)) { attrs, range, _ in
                    let marks = marks(from: attrs) ?? .init()
                    let run = UIRichTextRun(text.substring(with: range), marks: marks)
                    if value.runs.last?.marks == marks {
                        value.runs[value.runs.count - 1].text += run.text
                    } else {
                        value.runs.append(run)
                    }
                }
            }
            blocks.append(value)
            offset += length + 1
        }
        return .init(blocks: blocks)
    }
}
