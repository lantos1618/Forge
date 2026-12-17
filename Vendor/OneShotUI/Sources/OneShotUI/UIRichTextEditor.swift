import Foundation

/// RichTextEditor from OneShot UI v0.13.0 editor.tsx, lines 11–333.
/// The portable model is also the headless command oracle; AppKit provides the
/// production attributed-text editing surface, native selection, IME and undo.
public struct UIRichTextEditor: Sendable {
    public enum Command: String, CaseIterable, Sendable {
        case bold, italic, underline, strikeThrough, h2, h3, p, insertUnorderedList, insertOrderedList, blockquote,
            code, link
        public var label: String {
            switch self {
            case .bold: return "Bold"
            case .italic: return "Italic"
            case .underline: return "Underline"
            case .strikeThrough: return "Strikethrough"
            case .h2: return "H1 heading"
            case .h3: return "H2 heading"
            case .p: return "Paragraph"
            case .insertUnorderedList: return "Bulleted list"
            case .insertOrderedList: return "Numbered list"
            case .blockquote: return "Quote"
            case .code: return "Inline code"
            case .link: return "Link"
            }
        }
        public var glyph: String {
            switch self {
            case .bold: return "B"
            case .italic: return "I"
            case .underline: return "U"
            case .strikeThrough: return "S"
            case .h2: return "H1"
            case .h3: return "H2"
            case .p: return "¶"
            case .insertUnorderedList: return "☷"
            case .insertOrderedList: return "≡"
            case .blockquote: return "❞"
            case .code: return "‹›"
            case .link: return "↗"
            }
        }
        public var isBubble: Bool { [.bold, .italic, .underline, .link].contains(self) }
        public static func shortcut(_ key: String) -> Self? {
            ["b": .bold, "i": .italic, "u": .underline, "k": .link][key.lowercased()]
        }
    }
    public enum SaveState: String, Sendable {
        case idle, saving, saved, error
        public var text: String {
            switch self {
            case .idle: return ""
            case .saving: return UIStrings.Status.saving
            case .saved: return UIStrings.Status.saved
            case .error: return UIStrings.Status.saveFailed
            }
        }
    }
    public struct Delivery: Equatable, Sendable { public let html: String, revision: UInt64 }
    public struct Tool: Sendable { public let command: Command, rect: Rect }
    public struct Layout: Sendable {
        public let bounds, toolbar, body, footer: Rect
        public let tools: [Tool]
    }
    public private(set) var document: UIRichTextDocument
    public private(set) var selection = UIRichTextRange(), typingMarks = UIRichTextMarks()
    public private(set) var savedSelection = UIRichTextRange(), linkDraft: String?
    public private(set) var isComposing = false, focused = false, toolbarIndex = 0
    private(set) var revision: UInt64 = 0
    public private(set) var ownSaveState: SaveState = .idle
    public var saveState: SaveState?
    public var placeholder: String, accessibilityLabel: String
    public private(set) var nextDeadline: Double?
    private(set) var lastTime = 0.0
    private var pending: String?, deliveries: [Delivery] = []
    private struct Undo: Sendable {
        let document: UIRichTextDocument, selection: UIRichTextRange, marks: UIRichTextMarks
    }
    private var undo: [Undo] = [], redo: [Undo] = []
    public init(
        defaultValue: String = "", placeholder: String = "Start writing… type # for a heading, - for a list",
        accessibilityLabel: String = "Editor"
    ) {
        document = .init(html: defaultValue)
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
    }
    public var visibleSaveState: SaveState { saveState ?? ownSaveState }
    public var footerText: String {
        "\(document.wordCount) " + (document.wordCount == 1 ? "word" : "words") + " · \(document.readMinutes) min read"
    }
    public var bubbleVisible: Bool { (focused && selection.length > 0) || linkDraft != nil }
    public var active: Set<Command> {
        let marks = selection.length == 0 ? typingMarks : document.marks(in: selection)
        var result: Set<Command> = []
        for (enabled, command) in [
            (marks.bold, Command.bold), (marks.italic, .italic), (marks.underline, .underline),
            (marks.strike, .strikeThrough), (marks.code, .code), (marks.href != nil, .link),
        ] where enabled { result.insert(command) }
        let ranges = document.blockRanges()
        let index = ranges.lastIndex(where: { $0.location <= selection.location }) ?? 0
        let block = document.blocks[index]
        if block.isQuoted { result.insert(.blockquote) }
        if let list = block.listKind {
            result.insert(list == .unorderedListItem ? .insertUnorderedList : .insertOrderedList)
        }
        switch block.paragraphStyle {
        case .h2: result.insert(.h2)
        case .h3: result.insert(.h3)
        default: if !block.isQuoted, block.listKind == nil { result.insert(.p) }
        }
        return result
    }
    public mutating func select(_ value: UIRichTextRange, composing: Bool = false) {
        selection = value.clamped(in: document.plainText)
        savedSelection = selection
        isComposing = composing
        typingMarks = document.marks(at: selection.location)
    }
    public mutating func focus(_ value: Bool) {
        focused = value
        if !value, linkDraft == nil { savedSelection = selection }
    }
    public mutating func setLinkDraft(_ value: String) { if linkDraft != nil { linkDraft = value } }
    public mutating func acceptNativeLinkDraft(_ value: String?) { linkDraft = value }
    public mutating func cancelLink() {
        linkDraft = nil
        select(savedSelection)
    }
    private mutating func checkpoint() {
        undo.append(.init(document: document, selection: selection, marks: typingMarks))
        if undo.count > 100 { undo.removeFirst() }
        redo = []
    }
    private mutating func changed(at time: Double) {
        guard time.isFinite else { return }
        lastTime = max(lastTime, time)
        revision &+= 1
        ownSaveState = .idle
        pending = document.html
        nextDeadline = lastTime + 0.7
    }
    public mutating func advance(at time: Double) {
        guard time.isFinite else { return }
        lastTime = max(lastTime, time)
        if let deadline = nextDeadline, time >= deadline { flush() }
    }
    public mutating func flush() {
        if let pending { deliveries.append(.init(html: UIRichTextHTML.sanitize(pending), revision: revision)) }
        pending = nil
        nextDeadline = nil
    }
    public mutating func takeDeliveries() -> [Delivery] {
        let result = deliveries
        deliveries = []
        return result
    }
    public mutating func beginSaving(revision: UInt64) { if revision == self.revision { ownSaveState = .saving } }
    public mutating func completeSaving(revision: UInt64, succeeded: Bool) {
        if revision == self.revision { ownSaveState = succeeded ? .saved : .error }
    }
    public mutating func unmount() {
        flush()
        focused = false
        linkDraft = nil
    }
    /// Marked text remains native and is never serialized halfway through IME.
    public mutating func acceptNative(
        document: UIRichTextDocument, selection: UIRichTextRange, composing: Bool, typingMarks: UIRichTextMarks? = nil,
        at time: Double
    ) {
        isComposing = composing
        if !composing, self.document.blocks != document.blocks {
            self.document = document
            changed(at: time)
        }
        select(selection, composing: composing)
        if let typingMarks, !composing { self.typingMarks = typingMarks }
    }
    @discardableResult public mutating func perform(_ command: Command, at time: Double) -> Bool {
        guard !isComposing, time.isFinite else { return false }
        selection = savedSelection.clamped(in: document.plainText)
        if command == .link {
            if active.contains(.link) {
                checkpoint()
                if selection.length == 0 { select(linkRange()) }
                document.transformMarks(in: selection) { $0.href = nil }
                changed(at: time)
                select(selection)
            } else {
                linkDraft = ""
            }
            return true
        }
        let on = active.contains(command)
        if command == .code, selection.length == 0, !on { return true }
        checkpoint()
        let block: UIRichTextBlock.Kind?
        switch command {
        case .h2: block = .h2
        case .h3: block = .h3
        case .p: block = .paragraph
        case .insertUnorderedList: block = .unorderedListItem
        case .insertOrderedList: block = .orderedListItem
        case .blockquote: block = .blockquote
        default: block = nil
        }
        if let block {
            document.format(block, in: selection, toggleOff: on && command != .p)
        } else {
            func update(_ marks: inout UIRichTextMarks) {
                switch command {
                case .bold: marks.bold = !on
                case .italic: marks.italic = !on
                case .underline: marks.underline = !on
                case .strikeThrough: marks.strike = !on
                case .code: marks = .init(code: !on)
                default: break
                }
            }
            if selection.length == 0, command == .code { select(codeRange()) }
            if selection.length > 0 { document.transformMarks(in: selection, update) }
            update(&typingMarks)
            if command == .code, !on {
                selection = .init(selection.location + selection.length)
                savedSelection = selection
                typingMarks = .init()
            }
        }
        changed(at: time)
        savedSelection = selection
        return true
    }
    private func markedRange(_ predicate: (UIRichTextMarks) -> Bool) -> UIRichTextRange {
        var at = 0
        var start: Int?
        var spans: [UIRichTextRange] = []
        for block in document.blocks {
            for run in block.runs {
                if predicate(run.marks) {
                    if start == nil { start = at }
                } else if let first = start {
                    spans.append(.init(first, at - first))
                    start = nil
                }
                at += run.text.utf16.count
            }
            if let first = start {
                spans.append(.init(first, at - first))
                start = nil
            }
            at += 1
        }
        return spans.first {
            selection.location >= $0.location
                && (selection.location < $0.location + $0.length
                    || selection.location == $0.location + $0.length
                        && selection.location == document.plainText.utf16.count)
        } ?? selection
    }
    private func linkRange() -> UIRichTextRange {
        let href = document.marks(at: selection.location).href
        return markedRange { $0.href != nil && $0.href == href }
    }
    private func codeRange() -> UIRichTextRange { markedRange { $0.code } }
    @discardableResult public mutating func applyLink(_ value: String, at time: Double) -> Bool {
        guard !isComposing, time.isFinite else { return false }
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        linkDraft = nil
        selection = savedSelection
        guard !value.isEmpty else { return true }
        let href = UIRichTextHTML.richTextHref(value)
        checkpoint()
        if selection.length == 0 {
            var marks = typingMarks
            marks.href = href
            selection = document.replace(selection, with: .plain(value, marks: marks))
        } else {
            document.transformMarks(in: selection) { $0.href = href }
        }
        savedSelection = selection
        changed(at: time)
        return true
    }
    @discardableResult public mutating func insertText(_ text: String, at time: Double) -> Bool {
        guard !isComposing, time.isFinite else { return false }
        checkpoint()
        selection = document.replace(selection, with: .plain(text, marks: typingMarks))
        savedSelection = selection
        changed(at: time)
        return true
    }
    /// Native Return follows paragraph semantics rather than retaining a
    /// heading's typing font forever. Empty list/quote paragraphs exit the block.
    @discardableResult public mutating func insertParagraph(at time: Double) -> Bool {
        guard !isComposing, time.isFinite else { return false }
        let ranges = document.blockRanges()
        let index = ranges.lastIndex(where: { $0.location <= selection.location }) ?? 0
        let block = document.blocks[index]
        let range = ranges[index]
        checkpoint()
        let listed = block.listKind != nil
        if listed || block.isQuoted, block.text.isEmpty {
            document.transformStructure(in: selection) { value in
                if let i = value.containers.lastIndex(where: { $0.kind == .ul || $0.kind == .ol }) {
                    value.containers.removeSubrange(i...)
                    if let parent = value.containers.lastIndex(where: { $0.kind == .li }) {
                        value.containers[parent].id = UUID().uuidString
                    }
                } else if let i = value.containers.lastIndex(where: { $0.kind == .blockquote }) {
                    value.containers.remove(at: i)
                }
                value.paragraphStyle = .paragraph
                value.wrapsParagraph = value.listKind == nil
            }
            typingMarks = .init()
        } else if block.paragraphStyle == .pre {
            selection = document.replace(selection, with: .plain("\u{2028}", marks: typingMarks))
        } else {
            let atEnd = selection.location + selection.length >= range.location + range.length
            selection = document.replace(selection, with: .plain("\n", marks: typingMarks))
            if atEnd {
                document.transformStructure(in: selection) {
                    $0.paragraphStyle = .paragraph
                    $0.wrapsParagraph = block.wrapsParagraph || $0.containers.isEmpty
                }
            }
        }
        savedSelection = selection
        changed(at: time)
        return true
    }
    /// Paste/yank/quotation always inserts text; an external drop may use the
    /// sanitized HTML flavor. Files and attachments have no import path.
    @discardableResult public mutating func insertForeign(
        plainText: String?, html: String?, isDrop: Bool, at range: UIRichTextRange? = nil, time: Double
    ) -> Bool {
        guard !isComposing, time.isFinite else { return false }
        if let range { select(range) }
        if isDrop, let html {
            let clean = UIRichTextHTML.sanitize(html)
            if !clean.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                checkpoint()
                selection = document.replace(selection, with: .init(html: clean))
                savedSelection = selection
                changed(at: time)
                return true
            }
        }
        guard let plainText, !plainText.isEmpty else { return false }
        return insertText(plainText, at: time)
    }
    @discardableResult public mutating func markdownSpace(at time: Double) -> Bool {
        guard !isComposing, selection.length == 0 else { return false }
        let ranges = document.blockRanges()
        let i = ranges.lastIndex(where: { $0.location <= selection.location }) ?? 0
        let range = ranges[i]
        let prefix = UIRichTextDocument.slice(document.blocks[i].runs, .init(0, selection.location - range.location))
            .map(\.text).joined()
        guard
            let command: Command = [
                "#": .h2, "##": .h3, "-": .insertUnorderedList, "*": .insertUnorderedList, "1.": .insertOrderedList,
                ">": .blockquote,
            ][prefix]
        else { return false }
        checkpoint()
        selection = document.replace(.init(range.location, selection.location - range.location), with: .plain(""))
        savedSelection = selection
        let kind: UIRichTextBlock.Kind =
            command == .h2
            ? .h2
            : (command == .h3
                ? .h3
                : (command == .blockquote
                    ? .blockquote : (command == .insertOrderedList ? .orderedListItem : .unorderedListItem)))
        document.format(kind, in: selection)
        changed(at: time)
        return true
    }
    @discardableResult public mutating func undoEdit(at time: Double, redo isRedo: Bool = false) -> Bool {
        guard !isComposing else { return false }
        let current = Undo(document: document, selection: selection, marks: typingMarks)
        let target: Undo? = isRedo ? redo.popLast() : undo.popLast()
        guard let target else { return false }
        if isRedo { undo.append(current) } else { redo.append(current) }
        document = target.document
        selection = target.selection
        savedSelection = selection
        typingMarks = target.marks
        changed(at: time)
        return true
    }
    public mutating func moveToolbar(_ delta: Int, home: Bool = false, end: Bool = false) -> Command {
        toolbarIndex =
            home
            ? 0
            : (end
                ? Command.allCases.count - 1
                : (toolbarIndex + delta % Command.allCases.count + Command.allCases.count) % Command.allCases.count)
        return Command.allCases[toolbarIndex]
    }
    public func layout(in rect: Rect, coarse: Bool = false, bodyHeight: Double = 200) -> Layout {
        let unit = coarse ? 36.0 : 30.0
        let gap = coarse ? 4.0 : 2.0
        var x = rect.x + 6
        var y = rect.y + 6
        var tools: [Tool] = []
        for (index, command) in Command.allCases.enumerated() {
            if index == 4 || index == 7 { x += 10 }
            if x + unit > rect.x + rect.width - 6, x > rect.x + 6 {
                x = rect.x + 6
                y += unit + gap
            }
            tools.append(.init(command: command, rect: Rect(x, y, min(unit, max(0, rect.width - 12)), unit)))
            x += unit + gap
        }
        let toolbar = Rect(rect.x, rect.y, rect.width, y - rect.y + unit + 6)
        let body = Rect(rect.x, toolbar.y + toolbar.height, rect.width, max(200, bodyHeight))
        let footer = Rect(rect.x, body.y + body.height, rect.width, 33)
        return .init(
            bounds: Rect(rect.x, rect.y, rect.width, toolbar.height + body.height + footer.height), toolbar: toolbar,
            body: body, footer: footer, tools: tools)
    }
}
