import Foundation

public struct UIFormattedEdit: Sendable {
    public let text: String
    public let selection: NSRange
    public let accepted: Bool
    public init(_ text: String, selection: NSRange, accepted: Bool = true) {
        self.text = text
        self.selection = selection
        self.accepted = accepted
    }
}

enum UIEditingText {
    static func digit(_ character: Character) -> Character? {
        guard character.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }),
            let value = character.wholeNumberValue, (0...9).contains(value)
        else { return nil }
        return Character(String(value))
    }
    static func digits(_ text: String) -> String { String(text.compactMap(digit)) }
    static func range(_ proposed: NSRange, in text: String) -> NSRange {
        let count = text.utf16.count
        let start = min(count, proposed.location == NSNotFound ? count : max(0, proposed.location))
        return NSRange(location: start, length: min(max(0, proposed.length), count - start))
    }
    static func prefix(_ text: String, at position: Int) -> String {
        (text as NSString).substring(to: min(text.utf16.count, max(0, position)))
    }
    static func afterDigits(_ count: Int, in text: String) -> Int {
        var offset = 0
        var seen = 0
        for character in text {
            if digit(character) != nil {
                if count == 0 { return offset }
                seen += 1
                if seen == count { return offset + String(character).utf16.count }
            }
            offset += String(character).utf16.count
        }
        return offset
    }
}
