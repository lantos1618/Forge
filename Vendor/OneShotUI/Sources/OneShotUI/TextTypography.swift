import Foundation

#if canImport(CoreText)
    import CoreText

    public enum TextTypography {
        private struct FontKey: Hashable {
            let size: Double
            let family: Int
            let bold, italic: Bool
        }
        private final class Fonts: @unchecked Sendable {
            let lock = NSLock()
            var values: [FontKey: CTFont] = [:]
        }
        private static let fonts = Fonts()
        public static func font(style: TextStyle? = nil, size: Double, mono: Bool = false) -> CTFont {
            let key = FontKey(
                size: size, family: mono || style?.code == true ? 1 : (style?.math == true ? 2 : 0),
                bold: style?.bold == true, italic: style?.italic == true)
            if let font = fonts.lock.withLock({ fonts.values[key] }) { return font }
            let base: CTFont
            if mono || style?.code == true {
                base = CTFontCreateWithName("Menlo" as CFString, size, nil)
            } else if style?.math == true {
                base = CTFontCreateWithName("TimesNewRomanPSMT" as CFString, size, nil)
            } else {
                base =
                    CTFontCreateUIFontForLanguage(.system, size, nil)
                    ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
            }
            var traits: CTFontSymbolicTraits = []
            if style?.bold == true { traits.insert(.traitBold) }
            if style?.italic == true { traits.insert(.traitItalic) }
            let font =
                traits.isEmpty ? base : (CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) ?? base)
            fonts.lock.withLock {
                if fonts.values.count >= 256 { fonts.values.removeAll(keepingCapacity: true) }
                fonts.values[key] = font
            }
            return font
        }
        public static func attributed(_ runs: [StyledTextRun], size: Double, mono: Bool = false) -> NSAttributedString {
            let result = NSMutableAttributedString(string: "")
            for run in runs {
                result.append(
                    NSAttributedString(
                        string: run.text,
                        attributes: [
                            NSAttributedString.Key(kCTFontAttributeName as String): font(
                                style: run.style, size: size, mono: mono)
                        ]))
            }
            return result
        }
        public static func wrap(_ text: String, width: Double, size: Double) -> [String] {
            chunks(text, width: width, size: size, mono: false).map(\.text)
        }
        public static func chunks(_ text: String, width: Double, size: Double, mono: Bool, cancellable: Bool = false)
            -> [(text: String, start: Int)]
        {
            chunks(runs: [StyledTextRun(text, .text)], width: width, size: size, mono: mono, cancellable: cancellable)
        }
        public static func chunks(
            runs: [StyledTextRun], width: Double, size: Double, mono: Bool, cancellable: Bool = false
        ) -> [(text: String, start: Int)] {
            if cancellable && Task.isCancelled { return [] }
            let text = runs.map(\.text).joined()
            guard !text.isEmpty else { return [("", 0)] }
            let attributed = TextTypography.attributed(runs, size: size, mono: mono)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let source = text as NSString
            var result: [(String, Int)] = []
            var offset = 0
            while offset < source.length {
                if cancellable && Task.isCancelled { return result }
                let suggested =
                    mono
                    ? CTTypesetterSuggestClusterBreak(typesetter, offset, max(1, width))
                    : CTTypesetterSuggestLineBreak(typesetter, offset, max(1, width))
                let count = suggested > 0 ? suggested : source.rangeOfComposedCharacterSequence(at: offset).length
                var range = source.rangeOfComposedCharacterSequences(
                    for: NSRange(location: offset, length: min(count, source.length - offset)))
                while range.length > source.rangeOfComposedCharacterSequence(at: offset).length {
                    let line = CTLineCreateWithAttributedString(attributed.attributedSubstring(from: range))
                    if CTLineGetTypographicBounds(line, nil, nil, nil) <= max(1, width) { break }
                    range.length -=
                        source.rangeOfComposedCharacterSequence(at: range.location + range.length - 1).length
                }
                result.append((source.substring(with: range), offset))
                offset = range.location + range.length
            }
            return result
        }
    }
#endif
