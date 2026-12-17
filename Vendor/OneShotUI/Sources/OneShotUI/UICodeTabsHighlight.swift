import Foundation

extension UICodeTabs {
    // The pinned codeWalk grammar, including the shell's whitespace-prefix
    // capture. NSRange/NSString preserve JavaScript's UTF16 token boundaries.
    private static let jsPattern =
        #"(//.*$)|(`(?:[^`\\]|\\.)*`|'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")|\b(const|let|var|function|return|if|else|for|while|import|from|export|default|await|async|new|class|extends|true|false|null|undefined|try|catch|throw|of|in|type|interface|as|satisfies|typeof|keyof)\b|\b(\d+(?:\.\d+)?)\b|([A-Za-z_$][\w$]*)(?=\s*\()"#
    private static let pyPattern =
        #"(#.*$)|(f?"(?:[^"\\]|\\.)*"|f?'(?:[^'\\]|\\.)*')|\b(def|class|return|import|from|as|if|elif|else|for|in|while|with|True|False|None|await|async|lambda|try|except|raise|print)\b|\b(\d+(?:\.\d+)?)\b|([A-Za-z_]\w*)(?=\s*\()|(@\w+)"#
    private static let shPattern =
        #"(#.*$)|("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')|(^|\s)(npm|pnpm|yarn|bun|npx|curl|git|cd|export|echo)\b|(\s-{1,2}[\w-]+)|(\$\w+|\$\{[^}]+\})"#
    private static let jsonPattern =
        #"("(?:[^"\\]|\\.)*")(?=\s*:)|("(?:[^"\\]|\\.)*")|\b(true|false|null)\b|(-?\d+(?:\.\d+)?)"#
    // JavaScript's non-Unicode \w/\b are ASCII. ICU uses Unicode by default;
    // retain the authored boundaries even beside accented or combining text.
    private static func expression(_ pattern: String) -> NSRegularExpression {
        let ascii = pattern.replacingOccurrences(of: #"[\w$]"#, with: "[A-Za-z0-9_$]")
            .replacingOccurrences(of: #"[\w-]"#, with: "[A-Za-z0-9_-]")
            .replacingOccurrences(of: #"\w"#, with: "[A-Za-z0-9_]")
            .replacingOccurrences(of: #"\d"#, with: "[0-9]")
            .replacingOccurrences(
                of: #"\s"#,
                with:
                    #"[\u0009\u000A\u000B\u000C\u000D\u0020\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]"#
            )
            .replacingOccurrences(
                of: #"\b"#, with: #"(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"#)
        return try! NSRegularExpression(pattern: ascii)
    }
    private static let jsExpression = expression(jsPattern)
    private static let pyExpression = expression(pyPattern)
    private static let shExpression = expression(shPattern)
    private static let jsonExpression = expression(jsonPattern)

    public static func highlight(_ line: String, language: Language = .ts) -> [StyledTextRun] {
        let source = line as NSString
        guard source.length <= 2000 else { return [.init(line, .text)] }
        let expression: NSRegularExpression
        switch language {
        case .ts, .js: expression = jsExpression
        case .py: expression = pyExpression
        case .sh: expression = shExpression
        case .json: expression = jsonExpression
        }
        var out: [StyledTextRun] = []
        var last = 0
        func append(_ range: NSRange, _ ink: Ink, italic: Bool = false) {
            guard range.length > 0, range.location != NSNotFound else { return }
            out.append(.init(source.substring(with: range), ink, style: italic ? .init(italic: true) : nil))
        }
        for match in expression.matches(in: line, range: NSRange(location: 0, length: source.length)) {
            let range = match.range
            if range.location > last { append(NSRange(location: last, length: range.location - last), .text) }
            let group = (1..<match.numberOfRanges).first { match.range(at: $0).location != NSNotFound } ?? 0
            if language == .sh, group == 3 {
                append(match.range(at: 3), .text)
                append(
                    NSRange(
                        location: range.location + match.range(at: 3).length,
                        length: range.length - match.range(at: 3).length), .danger)
            } else {
                let ink: Ink
                switch language {
                case .json:
                    ink = group == 1 ? .accent : (group == 2 ? .success : (group == 3 ? .danger : .syntaxNumber))
                case .sh: ink = group == 1 ? .muted : (group == 2 ? .success : (group == 5 ? .warning : .syntaxNumber))
                default:
                    ink =
                        group == 1
                        ? .muted
                        : (group == 2
                            ? .success
                            : (group == 3 ? .danger : (group == 4 ? .syntaxNumber : (group == 6 ? .warning : .accent))))
                }
                append(range, ink, italic: group == 1 && language != .json)
            }
            last = range.location + range.length
        }
        if last < source.length { append(NSRange(location: last, length: source.length - last), .text) }
        return out
    }
}
