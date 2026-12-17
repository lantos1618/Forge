import Foundation

public struct UIPhoneCountry: Sendable, Equatable {
    public let id, name, flag, dial, mask: String
    public init(_ id: String, _ name: String, _ flag: String, _ dial: String, _ mask: String) {
        self.id = id
        self.name = name
        self.flag = flag
        self.dial = dial
        self.mask = mask
    }
    public var slots: Int { mask.filter { $0 == "X" }.count }
    public static let examples: [Self] = [
        .init("CH", "Switzerland", "🇨🇭", "+41", "XX XXX XX XX"),
        .init("GB", "United Kingdom", "🇬🇧", "+44", "XXXX XXXXXX"),
        .init("DE", "Germany", "🇩🇪", "+49", "XXX XXXXXXXX"), .init("US", "United States", "🇺🇸", "+1", "(XXX) XXX-XXXX"),
        .init("AU", "Australia", "🇦🇺", "+61", "XXX XXX XXX"), .init("FR", "France", "🇫🇷", "+33", "X XX XX XX XX"),
        .init("IT", "Italy", "🇮🇹", "+39", "XXX XXX XXXX"), .init("ES", "Spain", "🇪🇸", "+34", "XXX XXX XXX"),
        .init("NL", "Netherlands", "🇳🇱", "+31", "X XXXXXXXX"), .init("IE", "Ireland", "🇮🇪", "+353", "XX XXX XXXX"),
        .init("NZ", "New Zealand", "🇳🇿", "+64", "XX XXX XXXX"), .init("SG", "Singapore", "🇸🇬", "+65", "XXXX XXXX"),
        .init("JP", "Japan", "🇯🇵", "+81", "XX XXXX XXXX"),
    ]
}

/// Country masks format a draft; they do not validate telephone numbers.
public struct UIPhoneInputState: Sendable {
    public private(set) var country: UIPhoneCountry
    public private(set) var digits = ""
    public private(set) var prefixDraft: String?
    public private(set) var message: String?
    private(set) var revision = 0
    public init(country: UIPhoneCountry = UIPhoneCountry.examples[0], digits: String = "") {
        self.country = country
        self.digits = String(UIEditingText.digits(digits).prefix(64))
    }
    public var internationalValue: String { prefixDraft != nil || digits.isEmpty ? "" : country.dial + digits }
    public var placeholder: String { country.mask.replacingOccurrences(of: "X", with: "0") }
    public var formatted: (text: String, remainder: String) {
        if let prefixDraft { return (prefixDraft, "") }
        var result = ""
        var remaining = ""
        var index = digits.startIndex
        var finished = false
        for character in country.mask {
            if index == digits.endIndex { finished = true }
            if finished {
                remaining.append(character == "X" ? "0" : character)
                continue
            }
            if character == "X" {
                result.append(digits[index])
                index = digits.index(after: index)
            } else {
                result.append(character)
            }
        }
        if index < digits.endIndex { result += " " + digits[index...] }
        return (result, remaining)
    }
    public var display: String { formatted.text }
    public mutating func choose(_ country: UIPhoneCountry) {
        if self.country != country { revision += 1 }
        self.country = country
        prefixDraft = nil
        message = nil
    }
    public mutating func edit(_ raw: String, selection: NSRange, original: String, originalSelection: NSRange)
        -> UIFormattedEdit
    {
        let selection = UIEditingText.range(selection, in: raw)
        let old = display
        guard raw.utf16.count <= 256 else {
            message = "Use up to 64 digits."
            return UIFormattedEdit(old, selection: UIEditingText.range(originalSelection, in: old), accepted: false)
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = UIEditingText.digits(text)
        guard all.count <= 64 else {
            message = "Use up to 64 digits."
            return UIFormattedEdit(old, selection: UIEditingText.range(originalSelection, in: old), accepted: false)
        }
        var before = UIEditingText.digits(UIEditingText.prefix(raw, at: selection.location)).count
        var selected = UIEditingText.digits((raw as NSString).substring(with: selection)).count
        message = nil
        if text.hasPrefix("+") || text.hasPrefix("00") {
            let leading = text.hasPrefix("00") ? 2 : 0
            let dialDigits = String(all.dropFirst(leading))
            if let match = UIPhoneCountry.examples.filter({ dialDigits.hasPrefix(String($0.dial.dropFirst())) }).max(
                by: { $0.dial.count < $1.dial.count })
            {
                choose(match)
                digits = String(dialDigits.dropFirst(match.dial.count - 1))
                before = max(0, before - leading - (match.dial.count - 1))
            } else {
                prefixDraft = "+" + dialDigits
                return UIFormattedEdit(
                    display,
                    selection: NSRange(
                        location: min(display.utf16.count, max(1, selection.location - leading)), length: 0))
            }
        } else {
            prefixDraft = nil
            var next = all
            // Deleting only a grouping separator should still make progress.
            if next == digits, raw.utf16.count < original.utf16.count, originalSelection.length == 0, !next.isEmpty {
                let backward = selection.location < originalSelection.location
                let index = backward ? before - 1 : before
                if index >= 0, index < next.count {
                    next.remove(at: next.index(next.startIndex, offsetBy: index))
                    if backward { before = max(0, before - 1) }
                }
            }
            digits = next
        }
        if digits.count > country.slots { message = "Extra digits are kept. Check this number’s format." }
        before = min(digits.count, before)
        selected = min(selected, digits.count - before)
        let start = UIEditingText.afterDigits(before, in: display)
        let end = UIEditingText.afterDigits(before + selected, in: display)
        return UIFormattedEdit(display, selection: NSRange(location: start, length: max(0, end - start)))
    }
}
