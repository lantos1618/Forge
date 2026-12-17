import Foundation

/// Logical UTF-16 offsets are separate from display geometry (tabs, wrapping and clipping).
public struct UISelectableLine: Codable, Sendable {
    public var rect: Rect
    public var text: String
    public var start: Int
    public var size: Double
    public var mono: Bool
    public var offsets: [Int]?
    public var runs: [StyledTextRun]?
    public init(
        rect: Rect, text: String, start: Int, size: Double, mono: Bool, offsets: [Int]? = nil,
        runs: [StyledTextRun]? = nil
    ) {
        self.rect = rect
        self.text = text
        self.start = start
        self.size = size
        self.mono = mono
        self.offsets = offsets
        self.runs = runs
    }
    public func documentOffset(at displayed: Int) -> Int {
        let index = max(0, min(text.utf16.count, displayed))
        return start + (offsets?[index] ?? index)
    }
    public func displayOffset(at document: Int) -> Int {
        let offset = max(0, document - start)
        return offsets?.firstIndex(where: { $0 >= offset }) ?? min(text.utf16.count, offset)
    }
}
public struct UISelectableDocument: Codable, Sendable {
    public var id: String = ""
    public var preservesSelectionOnUpdate: Bool?
    public var text: String
    public var viewport: Rect
    public var lines: [UISelectableLine]
    public init(text: String, viewport: Rect, lines: [UISelectableLine]) {
        self.text = text
        self.viewport = viewport
        self.lines = lines
    }
}
public struct UITextSelection: Sendable {
    public var documentID: String
    public var text: String
    public var anchor: Int
    public var focus: Int
    public init(document: UISelectableDocument, offset: Int) {
        documentID = document.id
        text = document.text
        anchor = offset
        focus = offset
    }
    public var range: NSRange { NSRange(location: min(anchor, focus), length: abs(focus - anchor)) }
    public var selectedText: String {
        let value = text as NSString
        guard range.location + range.length <= value.length else { return "" }
        return value.substring(with: range)
    }
    /// Keep a selection when an edit occurs wholly before or after it, such as
    /// a streaming append or a response-status change above the selected text.
    /// Replaced selected content invalidates the selection instead of copying
    /// text the user did not select.
    @discardableResult public mutating func reconcile(with document: UISelectableDocument) -> Bool {
        guard document.id == documentID else { return false }
        if text == document.text { return true }
        guard document.preservesSelectionOnUpdate == true else { return false }
        let before = Array(text.utf16)
        let after = Array(document.text.utf16)
        guard range.location >= 0, NSMaxRange(range) <= before.count else { return false }
        var prefix = 0
        var suffix = 0
        while prefix < min(before.count, after.count), before[prefix] == after[prefix] { prefix += 1 }
        while suffix < min(before.count, after.count) - prefix,
            before[before.count - suffix - 1] == after[after.count - suffix - 1]
        { suffix += 1 }
        let oldEnd = before.count - suffix
        if NSMaxRange(range) <= prefix {
            text = document.text
            return true
        }
        guard range.location >= oldEnd else { return false }
        let delta = after.count - before.count
        anchor += delta
        focus += delta
        text = document.text
        return true
    }
}
