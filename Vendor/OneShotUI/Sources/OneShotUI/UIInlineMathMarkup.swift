import Foundation

/// Extracts inline math while retaining each formula's original delimiters.
public enum UIInlineMathMarkup {
    public struct Formula: Sendable {
        public let source, raw: String
        public init(source: String, raw: String) {
            self.source = source
            self.raw = raw
        }
    }
    /// Protect code spans, escapes, and currency while extracting real math delimiters.
    private static func closingRange(_ delimiter: String, in source: String, from start: String.Index) -> Range<
        String.Index
    >? {
        var cursor = start
        while cursor < source.endIndex {
            if source[cursor...].hasPrefix(delimiter) {
                return cursor..<source.index(cursor, offsetBy: delimiter.count)
            }
            if source[cursor] == "\\" {
                cursor = source.index(after: cursor)
                if cursor < source.endIndex { cursor = source.index(after: cursor) }
            } else {
                cursor = source.index(after: cursor)
            }
        }
        return nil
    }
    public static func inline(_ source: String) -> (text: String, formulas: [Formula]) {
        var output = ""
        var formulas: [Formula] = []
        var i = source.startIndex
        var codeTicks = 0
        while i < source.endIndex {
            let c = source[i]
            let next = source.index(after: i)
            if c == "`" {
                var end = next
                while end < source.endIndex, source[end] == "`" { end = source.index(after: end) }
                let count = source.distance(from: i, to: end)
                codeTicks = codeTicks == count ? 0 : (codeTicks == 0 ? count : codeTicks)
                output += source[i..<end]
                i = end
                continue
            }
            if codeTicks == 0 {
                let slash = source[i...].hasPrefix("\\(")
                let dollar = c == "$" && !source[i...].hasPrefix("$$")
                if slash || dollar {
                    let open = slash ? "\\(" : "$"
                    let close = slash ? "\\)" : "$"
                    let start = source.index(i, offsetBy: open.count)
                    if start < source.endIndex, slash || !source[start].isWhitespace,
                        let end = closingRange(close, in: source, from: start), end.lowerBound > start,
                        slash || !source[source.index(before: end.lowerBound)].isWhitespace,
                        slash || end.upperBound == source.endIndex || !source[end.upperBound].isNumber
                    {
                        let raw = String(source[i..<end.upperBound])
                        let body = String(source[start..<end.lowerBound])
                        if !body.contains("\n") {
                            formulas.append(Formula(source: body, raw: raw))
                            output += "\u{fffc}"
                            i = end.upperBound
                            continue
                        }
                    }
                }
            }
            if c == "\\", next < source.endIndex {
                output += source[i...next]
                i = source.index(after: next)
            } else {
                output.append(c)
                i = next
            }
        }
        return (output, formulas)
    }
}
