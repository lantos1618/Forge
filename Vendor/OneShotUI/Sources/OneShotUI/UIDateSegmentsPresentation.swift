import Foundation

/// Resolved numeric Gregorian presentation. Formatters are used once at creation,
/// never while drawing or editing. Values and serialized dates remain canonical.
public struct UIDateSegmentsPresentation: Sendable, Equatable, Codable {
    public enum Order: String, Sendable, Codable {
        case dayMonthYear, monthDayYear, yearMonthDay
        var segments: [UIDateSegments.Segment] {
            switch self {
            case .dayMonthYear: [.day, .month, .year]
            case .monthDayYear: [.month, .day, .year]
            case .yearMonthDay: [.year, .month, .day]
            }
        }
    }
    public enum Part: Sendable, Equatable, Codable {
        case segment(UIDateSegments.Segment)
        case literal(String)
    }
    public private(set) var dateParts: [Part], digits: [String], dayPeriods: [String]
    public var dateOrder: [UIDateSegments.Segment] {
        dateParts.compactMap {
            if case .segment(let segment) = $0 { return segment }
            return nil
        }
    }
    public static let source = Self()
    public init(
        order: Order = .dayMonthYear, separator: String = "/", digits: [String]? = nil, dayPeriods: [String]? = nil
    ) {
        let fields = order.segments
        dateParts = [
            .segment(fields[0]), .literal(separator), .segment(fields[1]), .literal(separator), .segment(fields[2]),
        ]
        self.digits = Self.validDigits(digits) ?? (0...9).map(String.init)
        self.dayPeriods = Self.validPeriods(dayPeriods) ?? ["am", "pm"]
    }
    public init(localeIdentifier: String) {
        let locale = Locale(identifier: localeIdentifier)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.setLocalizedDateFormatFromTemplate("yyyyMMdd")
        var parts: [Part] = []
        var literal = ""
        var quoted = false
        var index = 0
        let characters = Array(formatter.dateFormat ?? "dd/MM/yyyy")
        func flush() {
            if !literal.isEmpty {
                parts.append(.literal(literal))
                literal = ""
            }
        }
        while index < characters.count {
            let c = characters[index]
            if c == "'" {
                if index + 1 < characters.count, characters[index + 1] == "'" {
                    literal.append("'")
                    index += 2
                    continue
                }
                quoted.toggle()
                index += 1
                continue
            }
            let segment: UIDateSegments.Segment? =
                !quoted ? (c == "y" ? .year : (c == "M" || c == "L" ? .month : (c == "d" ? .day : nil))) : nil
            if let segment {
                flush()
                parts.append(.segment(segment))
                repeat { index += 1 } while index < characters.count && characters[index] == c
            } else {
                literal.append(c)
                index += 1
            }
        }
        flush()
        let order = parts.compactMap { part -> UIDateSegments.Segment? in
            if case .segment(let segment) = part { return segment }
            return nil
        }
        dateParts = Set(order) == Set([.day, .month, .year]) && order.count == 3 ? parts : Self.source.dateParts
        let numbers = NumberFormatter()
        numbers.locale = locale
        numbers.numberStyle = .decimal
        numbers.usesGroupingSeparator = false
        digits =
            Self.validDigits((0...9).map { numbers.string(from: NSNumber(value: $0)) ?? String($0) })
            ?? Self.source.digits
        dayPeriods =
            Self.validPeriods([formatter.amSymbol ?? "am", formatter.pmSymbol ?? "pm"]) ?? Self.source.dayPeriods
    }
    private static func periodKey(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.folding(
            options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")
        ).filter { c in
            c != "." && !c.isWhitespace && !c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format }
        }
    }
    private static func validPeriods(_ symbols: [String]?) -> [String]? {
        guard let symbols, symbols.count == 2,
            symbols.allSatisfy({ !$0.isEmpty && $0.count <= 64 && !$0.contains(where: { $0.isNumber || $0.isNewline }) }
            ),
            !periodKey(symbols[0]).isEmpty, !periodKey(symbols[1]).isEmpty,
            periodKey(symbols[0]) != periodKey(symbols[1])
        else { return nil }
        return symbols
    }
    /// Canonical symbols win over portable English aliases. A shared prefix
    /// returns both indices so an editor can retain it without changing value.
    func dayPeriodMatches(_ text: String, allowPrefix: Bool) -> [Int] {
        let key = Self.periodKey(text)
        guard !key.isEmpty else { return [] }
        let keys = dayPeriods.map(Self.periodKey)
        let exact = keys.indices.filter { keys[$0] == key }
        if !exact.isEmpty { return exact }
        let prefixes = allowPrefix ? keys.indices.filter { keys[$0].hasPrefix(key) } : []
        if !prefixes.isEmpty { return prefixes }
        if key == "am" || (allowPrefix && key == "a") { return [0] }
        if key == "pm" || (allowPrefix && key == "p") { return [1] }
        return []
    }
    /// Complete day-period tokens in a pasted date/time. Symbols contain no
    /// digits, so matching cannot consume numeric date/time segments.
    func pastedDayPeriods(in text: String) -> Set<Int> {
        func normalized(_ text: String) -> String {
            let folded = text.precomposedStringWithCanonicalMapping.folding(
                options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            return String(
                String.UnicodeScalarView(folded.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        }
        let text = normalized(text)
        var matches: [(range: NSRange, period: Int, canonical: Bool)] = []
        for (period, symbol, canonical) in [
            (0, dayPeriods[0], true), (1, dayPeriods[1], true), (0, "a. m.", false), (1, "p. m.", false),
        ] {
            let pieces = normalized(symbol).map { c in
                c == "." ? "\\.?" : c.isWhitespace ? "\\s*" : NSRegularExpression.escapedPattern(for: String(c))
            }.joined()
            let pattern = "(?<!\\p{L})" + pieces + "(?!\\p{L})"
            guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
                continue
            }
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                matches.append((match.range, period, canonical))
            }
        }
        // A displayed marker may contain a shorter marker or an English alias.
        // Resolve those overlaps before deciding whether a paste is ambiguous.
        matches.sort { a, b in
            if a.canonical != b.canonical { return a.canonical }
            if a.range.length != b.range.length { return a.range.length > b.range.length }
            return a.range.location < b.range.location
        }
        var accepted: [NSRange] = []
        var found = Set<Int>()
        for match in matches where !accepted.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
            accepted.append(match.range)
            found.insert(match.period)
        }
        return found
    }
    private static func validDigits(_ digits: [String]?) -> [String]? {
        guard let digits, digits.count == 10, Set(digits).count == 10 else { return nil }
        for (index, text) in digits.enumerated() {
            guard text.count == 1, let c = text.first, UIEditingText.digit(c) == Character(String(index)) else {
                return nil
            }
        }
        return digits
    }
    public func display(_ ascii: String) -> String {
        ascii.map { c in
            guard let n = c.asciiValue, (48...57).contains(n) else { return String(c) }
            return digits[Int(n - 48)]
        }.joined()
    }
    /// Preserve punctuation and direction marks while normalizing Unicode Nd.
    public static func normalized(_ text: String) -> String { String(text.map { UIEditingText.digit($0) ?? $0 }) }
    private enum CodingKeys: String, CodingKey { case dateParts, digits, dayPeriods }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let parts = try c.decode([Part].self, forKey: .dateParts)
        let glyphs = try c.decode([String].self, forKey: .digits)
        let order = parts.compactMap { part -> UIDateSegments.Segment? in
            if case .segment(let segment) = part { return segment }
            return nil
        }
        guard order.count == 3, Set(order) == Set([.day, .month, .year]), let glyphs = Self.validDigits(glyphs) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid numeric Gregorian presentation"))
        }
        let periods = try c.decodeIfPresent([String].self, forKey: .dayPeriods) ?? Self.source.dayPeriods
        guard let periods = Self.validPeriods(periods) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid day-period symbols"))
        }
        dateParts = parts
        digits = glyphs
        dayPeriods = periods
    }
}
