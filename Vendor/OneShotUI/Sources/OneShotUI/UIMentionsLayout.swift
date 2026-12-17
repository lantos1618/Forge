import CoreText
import Foundation

/// CPU-only text/chip geometry. Native editing uses NSTextView's exact glyph
/// layout; this stable snapshot supports offscreen rendering and caret fallback.
public struct UIMentionsLayout: Sendable {
    public struct Fragment: Sendable, Equatable {
        public let text: String, kind: UIMentionSegment.Kind, range: NSRange, frame: Rect
        public var isToken: Bool { kind != .text }
    }
    public let fragments: [Fragment], height: Double, width: Double, lineHeight: Double
    public init(
        document: UIMentionsDocument, width: Double, fontSize: Double = 14, lineHeight: Double = 22.75,
        tokenPadding: Double = 12
    ) {
        var parts: [(String, UIMentionSegment.Kind, NSRange)] = []
        var offset = 0
        for token in document.tokens {
            if token.location > offset {
                parts.append(
                    (
                        (document.text as NSString).substring(
                            with: NSRange(location: offset, length: token.location - offset)), .text,
                        NSRange(location: offset, length: token.location - offset)
                    ))
            }
            parts.append((token.value, token.kind, NSRange(location: token.location, length: 1)))
            offset = token.location + 1
        }
        if offset < document.utf16Count {
            parts.append(
                (
                    (document.text as NSString).substring(from: offset), .text,
                    NSRange(location: offset, length: document.utf16Count - offset)
                ))
        }
        self = Self(parts: parts, width: width, fontSize: fontSize, lineHeight: lineHeight, tokenPadding: tokenPadding)
    }
    public init(
        segments: [UIMentionSegment], width: Double, fontSize: Double = 13, lineHeight: Double = 17,
        tokenPadding: Double = 8
    ) {
        var offset = 0
        let parts = segments.map { segment -> (String, UIMentionSegment.Kind, NSRange) in
            let length = segment.type == .text ? segment.value.utf16.count : 1
            defer { offset += length }
            return (segment.value, segment.type, NSRange(location: offset, length: length))
        }
        self = Self(parts: parts, width: width, fontSize: fontSize, lineHeight: lineHeight, tokenPadding: tokenPadding)
    }
    private init(
        parts: [(String, UIMentionSegment.Kind, NSRange)], width: Double, fontSize: Double, lineHeight: Double,
        tokenPadding: Double
    ) {
        let width = max(1, width.isFinite ? width : 1)
        let lineHeight = max(1, lineHeight)
        var fragments: [Fragment] = []
        var x = 0.0
        var y = 0.0
        for (text, kind, range) in parts {
            if kind != .text {
                let measured = Self.textWidth(text, size: fontSize, bold: true) + tokenPadding
                if x > 0, x + measured > width {
                    x = 0
                    y += lineHeight
                }
                fragments.append(
                    .init(text: text, kind: kind, range: range, frame: Rect(x, y, min(width, measured), lineHeight)))
                x += min(width, measured)
            } else {
                var offset = range.location
                for char in text {
                    let value = String(char)
                    let length = value.utf16.count
                    if value == "\n" || value == "\r\n" || value == "\r" {
                        fragments.append(
                            .init(
                                text: "", kind: .text, range: NSRange(location: offset, length: length),
                                frame: Rect(x, y, 0, lineHeight)))
                        x = 0
                        y += lineHeight
                        offset += length
                        continue
                    }
                    let measured = Self.textWidth(value == "\t" ? "    " : value, size: fontSize, bold: false)
                    if x > 0, x + measured > width {
                        x = 0
                        y += lineHeight
                    }
                    fragments.append(
                        .init(
                            text: value, kind: .text, range: NSRange(location: offset, length: length),
                            frame: Rect(x, y, min(width, measured), lineHeight)))
                    x += min(width, measured)
                    offset += length
                }
            }
        }
        self.fragments = fragments
        self.height = y + lineHeight
        self.width = width
        self.lineHeight = lineHeight
    }
    public func caret(at utf16Offset: Int) -> Rect {
        for fragment in fragments where utf16Offset <= fragment.range.location {
            return Rect(fragment.frame.x, fragment.frame.y, 1, lineHeight)
        }
        if let last = fragments.last {
            return last.text.isEmpty && last.range.length > 0
                ? Rect(0, last.frame.y + lineHeight, 1, lineHeight)
                : Rect(last.frame.x + last.frame.width, last.frame.y, 1, lineHeight)
        }
        return Rect(0, 0, 1, lineHeight)
    }
    private static func textWidth(_ text: String, size: Double, bold: Bool) -> Double {
        CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(
                TextTypography.attributed([.init(text, .text, style: .init(bold: bold))], size: size, mono: false)),
            nil, nil, nil)
    }
}
