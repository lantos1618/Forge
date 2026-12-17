import Foundation

public struct UICurrency: Sendable, Equatable {
    public let code, group, decimal: String
    public init(_ code: String, group: String, decimal: String) {
        self.code = code
        self.group = group
        self.decimal = decimal
    }
    public static let examples = [
        Self("CHF", group: "’", decimal: "."), Self("EUR", group: ".", decimal: ","),
        Self("GBP", group: ",", decimal: "."), Self("USD", group: ",", decimal: "."),
    ]
}

/// An exact decimal draft. Switching display conventions never converts the amount.
public struct UICurrencyInputState: Sendable {
    public private(set) var currency: UICurrency
    public private(set) var amount = ""
    public private(set) var message: String?
    private(set) var revision = 0
    public init(currency: UICurrency = UICurrency.examples[0]) { self.currency = currency }
    public mutating func choose(_ currency: UICurrency) {
        if self.currency != currency { revision += 1 }
        self.currency = currency
        message = nil
    }
    public var display: String {
        guard !amount.isEmpty else { return "" }
        let parts = amount.split(separator: ".", omittingEmptySubsequences: false)
        let integer = String(parts[0])
        let characters = Array(integer)
        var value = ""
        for (i, char) in characters.enumerated() {
            if i > 0, (characters.count - i) % 3 == 0 { value += currency.group }
            value.append(char)
        }
        if parts.count > 1 { value += currency.decimal + parts[1] }
        return value
    }
    public var placeholder: String { "0" + currency.decimal + "00" }
    public mutating func edit(_ raw: String, selection: NSRange, original: String, originalSelection: NSRange)
        -> UIFormattedEdit
    {
        let selection = UIEditingText.range(selection, in: raw)
        let old = display
        func reject() -> UIFormattedEdit {
            UIFormattedEdit(old, selection: UIEditingText.range(originalSelection, in: old), accepted: false)
        }
        guard raw.utf16.count <= 128 else {
            message = "Use up to 27 whole digits and 2 decimal places."
            return reject()
        }
        var normalized = ""
        for character in raw {
            if let digit = UIEditingText.digit(character) {
                normalized.append(digit)
            } else if character == "'" || character == "’" {
                normalized.append("’")
            } else if character == "." || character == "," {
                normalized.append(character)
            } else if !character.isWhitespace {
                message = "Enter a positive amount using digits and separators."
                return reject()
            }
        }
        if normalized.isEmpty {
            amount = ""
            message = nil
            return UIFormattedEdit("", selection: NSRange(location: 0, length: 0))
        }
        let punctuation = normalized.filter { $0 == "." || $0 == "," }
        let decimal: Character?
        if punctuation.contains("."), punctuation.contains(",") {
            decimal = punctuation.last
        } else if let only = punctuation.first {
            let pieces = normalized.split(separator: only, omittingEmptySubsequences: false)
            let grouped =
                pieces.count > 1 && (1...3).contains(pieces[0].count) && pieces.dropFirst().allSatisfy { $0.count == 3 }
            decimal = String(only) == currency.decimal || !grouped ? only : nil
        } else {
            decimal = nil
        }
        let parts: [Substring]
        if let decimal {
            parts = normalized.split(separator: decimal, omittingEmptySubsequences: false)
        } else {
            parts = [Substring(normalized)]
        }
        guard parts.count <= 2 else {
            message = "Use one decimal separator."
            return reject()
        }
        let whole = String(parts[0])
        let fraction = parts.count == 2 ? String(parts[1]) : nil
        let groups = whole.split(whereSeparator: { UIEditingText.digit($0) == nil })
        let containsGrouping = whole.contains { UIEditingText.digit($0) == nil }
        if containsGrouping {
            let separators = Set(whole.filter { UIEditingText.digit($0) == nil })
            guard separators.count == 1, !whole.hasSuffix(String(separators.first!)),
                !whole.hasPrefix(String(separators.first!)), (1...3).contains(groups.first?.count ?? 0),
                groups.dropFirst().allSatisfy({ $0.count == 3 }),
                whole.filter({ UIEditingText.digit($0) == nil }).count == groups.count - 1
            else {
                message = "Check the grouping separators."
                return reject()
            }
        }
        guard fraction?.allSatisfy({ UIEditingText.digit($0) != nil }) ?? true else {
            message = "Check the decimal separator."
            return reject()
        }
        var integer = UIEditingText.digits(whole)
        if integer.isEmpty { integer = "0" }
        guard integer.count <= 27, (fraction?.count ?? 0) <= 2 else {
            message = "Use up to 27 whole digits and 2 decimal places."
            return reject()
        }
        var next = integer + (fraction.map { "." + $0 } ?? "")
        let before = UIEditingText.digits(UIEditingText.prefix(raw, at: selection.location)).count
        var removedBefore = false
        // A native backspace/delete over a grouping mark removes the adjacent digit.
        if next == amount, raw.utf16.count < original.utf16.count, originalSelection.length == 0, !next.isEmpty {
            let backward = selection.location < originalSelection.location
            let index = backward ? before - 1 : before
            var digits = Array(next)
            let positions = digits.indices.filter { digits[$0] != "." }
            if positions.indices.contains(index) {
                digits.remove(at: positions[index])
                if backward { removedBefore = true }
            }
            next = String(digits)
            if next.hasPrefix(".") { next = "0" + next }
        }
        amount = next
        message = nil
        if selection.length == 0, selection.location == raw.utf16.count {
            return UIFormattedEdit(display, selection: NSRange(location: display.utf16.count, length: 0))
        }
        // Decimal marks are semantic caret positions; grouping marks are not.
        func tokens(_ text: String) -> Int { text.filter { UIEditingText.digit($0) != nil || $0 == decimal }.count }
        let tokenStart = max(0, tokens(UIEditingText.prefix(raw, at: selection.location)) - (removedBefore ? 1 : 0))
        let tokenEnd = tokenStart + tokens((raw as NSString).substring(with: selection))
        func after(_ count: Int) -> Int {
            var seen = 0
            var offset = 0
            if count == 0 { return 0 }
            for character in display {
                offset += String(character).utf16.count
                if UIEditingText.digit(character) != nil || String(character) == currency.decimal {
                    seen += 1
                    if seen == count { return offset }
                }
            }
            return offset
        }
        let start = after(tokenStart)
        let end = after(tokenEnd)
        return UIFormattedEdit(display, selection: NSRange(location: start, length: max(0, end - start)))
    }
}
