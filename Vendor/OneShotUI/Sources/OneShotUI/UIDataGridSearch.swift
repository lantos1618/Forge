import Foundation

/// Source rg-like command prefix and safety limits, with explicit native ICU
/// regex syntax. Match offsets/lengths count UTF-16 code units, as source JS.
public enum UIDataGridSearch {
    public static let maximumQueryUTF16 = 200
    public static let maximumCellUTF16 = 500
    public static let budgetSeconds = 0.120
    public struct Compiled: @unchecked Sendable {
        public let pattern: String?
        public let error: String
        public let ignoresCase: Bool
        let regex: NSRegularExpression?
        public func matches(in text: String) -> [UIDataGrid.Match] {
            guard let regex else { return [] }
            let limited = String(decoding: text.utf16.prefix(maximumCellUTF16), as: UTF16.self)
            return regex.matches(in: limited, range: NSRange(location: 0, length: limited.utf16.count)).map {
                .init(location: $0.range.location, length: $0.range.length)
            }
        }
    }
    public static func compile(_ raw: String, flags: UIDataGrid.SearchFlags = .init()) -> Compiled {
        func failed(_ message: String) -> Compiled {
            .init(pattern: nil, error: message, ignoresCase: false, regex: nil)
        }
        guard raw.utf16.count <= maximumQueryUTF16 else { return failed("Search is limited to 200 characters") }
        var q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var insensitive: Bool?
        var word = flags.w
        var literal = !flags.rx
        if let r = q.range(of: #"^rg\s+"#, options: .regularExpression) { q.removeSubrange(r) }
        while let r = q.range(of: #"^-(i|s|w|F)\s+"#, options: .regularExpression) {
            let token = String(q[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            switch token {
            case "-i": insensitive = true
            case "-s": insensitive = false
            case "-w": word = true
            case "-F": literal = true
            default: break
            }
            q.removeSubrange(r)
        }
        if q.count >= 2, let first = q.first, let last = q.last,
            (first == "\"" && last == "\"") || (first == "'" && last == "'")
        {
            q = String(q.dropFirst().dropLast())
        }
        guard !q.isEmpty else { return failed("") }
        let ignore = insensitive ?? (flags.cs ? false : q == q.lowercased())
        if !literal {
            let risk = riskyPattern(q)
            if !risk.isEmpty { return failed(risk) }
        }
        var source = literal ? NSRegularExpression.escapedPattern(for: q) : q
        // JS RegExp without /u uses ASCII word boundaries; ICU's \b is Unicode.
        if word { source = "(?<![A-Za-z0-9_])(?:" + source + ")(?![A-Za-z0-9_])" }
        do {
            let re = try NSRegularExpression(pattern: source, options: ignore ? [.caseInsensitive] : [])
            return .init(pattern: source, error: "", ignoresCase: ignore, regex: re)
        } catch { return failed(error.localizedDescription) }
    }
    public static func riskyPattern(_ source: String) -> String {
        func replace(_ text: String, _ pattern: String, _ replacement: String) -> String {
            guard let r = try? NSRegularExpression(pattern: pattern) else { return text }
            return r.stringByReplacingMatches(
                in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: replacement)
        }
        var flat = replace(source, #"\\[wWsSdD]"#, ".")
        flat = replace(flat, #"\\."#, "x")
        flat = replace(flat, #"\[[^\]]*\]"#, ".")
        let wild = try? NSRegularExpression(pattern: #"\.(?:[*+]|\{\d+,\})"#)
        if (wild?.numberOfMatches(in: flat, range: NSRange(location: 0, length: flat.utf16.count)) ?? 0) >= 3 {
            return "Three or more open-ended wildcards (like .*.*.*) can freeze the page: use at most two"
        }
        let group = try? NSRegularExpression(pattern: #"\(([^()]*)\)"#)
        let quant = try? NSRegularExpression(pattern: #"[*+]|\{\d+,\d*\}"#)
        while let group {
            let ns = flat as NSString
            let found = group.matches(in: flat, range: NSRange(location: 0, length: ns.length))
            if found.isEmpty { break }
            for match in found.reversed() {
                let inner = ns.substring(with: match.range(at: 1))
                let has =
                    (quant?.numberOfMatches(in: inner, range: NSRange(location: 0, length: inner.utf16.count)) ?? 0) > 0
                flat = (flat as NSString).replacingCharacters(in: match.range, with: has ? "x+" : "x")
            }
        }
        if flat.range(of: #"(?:[*+]|\{\d+,\d*\})(?:[*+]|\{\d+,\d*\})"#, options: .regularExpression) != nil {
            return
                "Nested quantifiers like (a+)+ can freeze the page: simplify the pattern, or turn off .* to search literally"
        }
        return ""
    }
}
