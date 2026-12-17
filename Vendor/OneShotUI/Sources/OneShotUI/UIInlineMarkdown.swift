import Foundation

#if canImport(CoreText)

    /// Inline Markdown styling and UTF-16 slicing shared by text renderers.
    public enum UIInlineMarkdown {
        public static func parse(_ source: String, ink: Ink = .text, bold: Bool = false) -> [StyledTextRun] {
            guard
                let parsed = try? AttributedString(
                    markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            else {
                return [StyledTextRun(source, ink, style: TextStyle(bold: bold))]
            }
            return parsed.runs.map { run in
                let intent = run.inlinePresentationIntent ?? []
                let link = run.link.flatMap { UILinkTarget.safeLink($0.absoluteString) }
                let style = TextStyle(
                    bold: bold || intent.contains(.stronglyEmphasized), italic: intent.contains(.emphasized),
                    code: intent.contains(.code), link: link)
                return StyledTextRun(String(parsed[run.range].characters), link == nil ? ink : .accent, style: style)
            }
        }
        public static func slice(_ runs: [StyledTextRun], range: NSRange) -> [StyledTextRun] {
            var offset = 0
            var result: [StyledTextRun] = []
            for run in runs {
                let source = run.text as NSString
                let intersection = NSIntersectionRange(range, NSRange(location: offset, length: source.length))
                if intersection.length > 0 {
                    var copy = run
                    copy.text = source.substring(
                        with: NSRange(location: intersection.location - offset, length: intersection.length))
                    result.append(copy)
                }
                offset += source.length
            }
            return result
        }
    }
#endif
