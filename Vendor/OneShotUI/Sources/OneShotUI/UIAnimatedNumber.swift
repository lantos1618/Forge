import Foundation

#if canImport(CoreText)
    import CoreText
#endif

/// Native translation of oneshot-ui 0.13 AnimatedNumber: right-keyed digit
/// columns, 1em cells and a 600ms cubic-bezier(.22,1,.36,1) transition.
/// Hosts supply the formatted target and clock; this model performs no I/O.
public struct UIAnimatedNumber: Sendable {
    public enum Alignment: Sendable { case leading, center, trailing }
    public struct Digit: Sendable, Equatable {
        public let key: String, character: String
        public let position: Double
    }
    private struct Cell: Sendable {
        var key: String, character: String
        var target: Int?
        var position: Double, from: Double
        var duration: Double = 0.6, reverseStart: Double, reverseFactor: Double = 1
        var began: Double?
    }
    public private(set) var text: String
    public private(set) var width = 0.0
    public private(set) var height = 14.0
    private(set) var metricRevision = 0
    public var digits: [Digit] {
        cells.compactMap { c in c.target.map { _ in Digit(key: c.key, character: c.character, position: c.position) } }
    }
    public var isAnimating: Bool { cells.contains { $0.began != nil } }
    public var nextDeadline: Double? { cells.compactMap { c in c.began.map { $0 + c.duration } }.min() }
    private var cells: [Cell] = []
    private var lastTime: Double?
    private var visible = false, reducedMotion = false, mono = false
    private var style: TextStyle?
    private var advances: [String: Double] = [:]
    private var digitWidth = 0.0, textYOffset = 0.0
    private var prepared = false
    private var preparedText: String?

    public init(_ text: String = "") {
        self.text = text
        cells = Self.parse(text)
        prepare(fontSize: 14)
    }
    public mutating func setText(_ text: String, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard self.text != text else { return }
        let previous = Dictionary(uniqueKeysWithValues: cells.filter { $0.target != nil }.map { ($0.key, $0) })
        var next = Self.parse(text)
        for i in next.indices {
            guard let target = next[i].target, let old = previous[next[i].key] else { continue }
            if old.target == target {
                next[i] = old
                continue
            }
            next[i].position = old.position
            next[i].from = old.position
            next[i].reverseStart = old.position
            // CSS Transitions §3.1 shortens interrupted reversals. Preserve the
            // previous logical start and shortening factor across reversals.
            // https://www.w3.org/TR/css-transitions/#reversing
            if let began = old.began, Double(target) == old.reverseStart {
                let p = UIFeedbackCurve.easeOut.value(min(1, max(0, (now - began) / old.duration)))
                next[i].reverseFactor = min(1, max(0, abs(p * old.reverseFactor + 1 - old.reverseFactor)))
                next[i].duration = 0.6 * next[i].reverseFactor
                next[i].reverseStart = Double(old.target ?? target)
            }
            if visible && !reducedMotion && abs(old.position - Double(target)) > 0.000001 {
                if next[i].duration > 0 { next[i].began = now } else { next[i].position = Double(target) }
            } else {
                next[i].position = Double(target)
            }
        }
        self.text = text
        cells = next
        prepare(fontSize: height, mono: mono, style: style)
    }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        for i in cells.indices {
            guard let target = cells[i].target, let began = cells[i].began else { continue }
            let p = (now - began) / cells[i].duration
            if !visible || reducedMotion || now >= began + cells[i].duration {
                cells[i].position = Double(target)
                cells[i].began = nil
            } else {
                cells[i].position =
                    cells[i].from + (Double(target) - cells[i].from) * UIFeedbackCurve.easeOut.value(max(0, p))
            }
        }
    }
    /// Shapes glyphs only when text or typography changes. Painting never
    /// measures text, formats a number or changes animation state.
    public mutating func prepare(fontSize: Double, mono: Bool = true, style: TextStyle? = nil) {
        guard fontSize.isFinite, fontSize > 0 else { return }
        if prepared, preparedText == text, height == fontSize, self.mono == mono, self.style == style { return }
        if !prepared || height != fontSize || self.mono != mono || self.style != style {
            height = fontSize
            self.mono = mono
            self.style = style
            advances.removeAll(keepingCapacity: true)
            #if canImport(CoreText)
                let font = TextTypography.font(style: style, size: fontSize, mono: mono)
                textYOffset = (fontSize - CTFontGetAscent(font) - CTFontGetDescent(font)) / 2 - 2
            #else
                textYOffset = 0
            #endif
            prepared = true
        }
        var measured = false
        for character in Set(cells.map(\.character) + Array(0...9).map(String.init)) where advances[character] == nil {
            #if canImport(CoreText)
                let line = CTLineCreateWithAttributedString(
                    TextTypography.attributed(
                        [StyledTextRun(character, .text, style: style)], size: fontSize, mono: mono))
                advances[character] = max(0, CTLineGetTypographicBounds(line, nil, nil, nil))
            #else
                advances[character] = fontSize * 0.6
            #endif
            measured = true
        }
        if measured { metricRevision += 1 }
        digitWidth = advances["0"] ?? 0
        width = cells.reduce(0) { $0 + ($1.target == nil ? (advances[$1.character] ?? 0) : digitWidth) }
        preparedText = text
    }
    public func draw<L: ControlDrawing>(
        in rect: Rect, ink: Ink = .text, alignment: Alignment = .leading, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty
        else { return }
        let offset: Double
        switch alignment {
        case .leading: offset = 0
        case .center: offset = (rect.width - width) / 2
        case .trailing: offset = rect.width - width
        }
        var x = rect.x + offset
        let y = rect.y + (rect.height - height) / 2
        for cell in cells {
            let cellWidth = cell.target == nil ? (advances[cell.character] ?? 0) : digitWidth
            if cell.target != nil {
                list.commands.append(.clip(Rect(x, y, cellWidth, height)))
                let first = max(0, min(9, Int(floor(cell.position))))
                let last = max(0, min(9, Int(ceil(cell.position))))
                for digit in first...last {
                    let glyph = String(digit)
                    let advance = advances[glyph] ?? digitWidth
                    list.commands.append(
                        .styledText(
                            Rect(
                                x + (cellWidth - advance) / 2,
                                y + textYOffset + (Double(digit) - cell.position) * height, advance + 2,
                                height * 1.65 + 4), [StyledTextRun(glyph, ink, style: style)], height, mono))
                }
                list.commands.append(.unclip)
            } else {
                list.commands.append(
                    .styledText(
                        Rect(x, y + textYOffset, cellWidth + 2, height * 1.65 + 4),
                        [StyledTextRun(cell.character, ink, style: style)], height, mono))
            }
            x += cellWidth
        }
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && (lastTime.map { now >= $0 } ?? true) }
    private static func parse(_ text: String) -> [Cell] {
        // JS [...str] operates on codepoints, not extended grapheme clusters.
        let chars = text.unicodeScalars.map(String.init)
        func digit(_ s: String) -> Int? { s.utf8.count == 1 && (48...57).contains(s.utf8.first ?? 0) ? Int(s) : nil }
        let numeric = chars.indices.map { i in
            digit(chars[i]) != nil
                || (separator(chars[i]) && i > 0 && i + 1 < chars.count && digit(chars[i - 1]) != nil
                    && digit(chars[i + 1]) != nil)
        }
        var groups: [(numeric: Bool, indices: [Int])] = []
        for i in chars.indices {
            if groups.last?.numeric == numeric[i] {
                groups[groups.count - 1].indices.append(i)
            } else {
                groups.append((numeric[i], [i]))
            }
        }
        var result: [Cell] = []
        for (k, run) in groups.enumerated() {
            for i in run.indices {
                let target = digit(chars[i])
                let position = Double(target ?? 0)
                let key = (run.numeric ? "n\(groups.count-k)." : "s.") + String(chars.count - i)
                result.append(
                    Cell(
                        key: key, character: chars[i], target: target, position: position, from: position,
                        reverseStart: position, began: nil))
            }
        }
        return result
    }
    private static func separator(_ s: String) -> Bool {
        guard let u = s.unicodeScalars.first?.value else { return false }
        return [
            0x2E, 0x2C, 0x27, 0x2019, 0xA0, 0x202F, 0x9, 0xB, 0xC, 0x20, 0xFEFF, 0xA, 0xD, 0x2028, 0x2029, 0x1680,
            0x205F, 0x3000,
        ].contains(u) || (0x2000...0x200A).contains(u)
    }
}
