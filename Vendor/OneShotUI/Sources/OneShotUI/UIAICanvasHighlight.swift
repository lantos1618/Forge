import Foundation

/// Bounded, linear HTML/CSS lexer copied from the source grammar. Whole words
/// are consumed once; a failed CSS-property match is never retried per letter.
public enum UIAICanvasHighlight {
    private static let expression = try! NSRegularExpression(
        pattern:
            #"(/\*.*?(?:\*/|$))|(<\/?[a-zA-Z][\w-]*|\/?>)|("[^"]*")|(var\(--[\w-]+(?:,[^()]*)?\))|([a-z-]+)(\s*:\s)?|(\b\d+(?:\.\d+)?(?:px|%|em|s)?\b|\$\d+)"#
    )
    public static func runs(_ line: String) -> [StyledTextRun] {
        let source = line as NSString
        guard source.length <= 2000 else { return [.init(line, .text)] }
        var result: [StyledTextRun] = []
        var last = 0
        for match in expression.matches(in: line, range: NSRange(location: 0, length: source.length)) {
            let range = match.range
            if range.location > last {
                result.append(
                    .init(source.substring(with: NSRange(location: last, length: range.location - last)), .text))
            }
            last = range.location + range.length
            if match.range(at: 5).location != NSNotFound {
                let property = match.range(at: 6).location != NSNotFound
                result.append(.init(source.substring(with: match.range(at: 5)), property ? .danger : .text))
                if property { result.append(.init(source.substring(with: match.range(at: 6)), .text)) }
                continue
            }
            let group = [1, 2, 3, 4, 7].first { match.range(at: $0).location != NSNotFound } ?? 0
            let ink: Ink
            switch group {
            case 1: ink = .muted
            case 2: ink = .accent
            case 3: ink = .success
            case 4, 7: ink = .syntaxString
            default: ink = .text
            }
            result.append(.init(source.substring(with: range), ink, style: group == 1 ? .init(italic: true) : nil))
        }
        if last < source.length { result.append(.init(source.substring(from: last), .text)) }
        return result
    }
}
