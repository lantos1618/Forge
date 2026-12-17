import CoreText
import Foundation

/// SourcesPanel from OneShot UI 0.13.0, ai.tsx:974–1019, commit
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Citations and cards share a
/// highlight; activating a citation opens and nudges its card. No I/O occurs.
public struct UISourcesPanel: Sendable {
    public enum Part: Sendable, Equatable {
        case text(String)
        case citation(source: Int, occurrence: Int)
    }
    public private(set) var answer: String
    public private(set) var sources: [UICitationSource]
    public private(set) var parts: [Part]
    public private(set) var openIndices: Set<Int> = []
    public private(set) var highlightedIndex: Int?
    public private(set) var pinnedIndex: Int?
    public var activeIndex: Int? { highlightedIndex ?? pinnedIndex }
    private var expansions: [ControlSpring]
    private var nudgedIndex: Int?
    private var nudgedAt: Double?
    private var lastTime: Double?
    private var preparedWidth: Double?
    private var paragraphRuns: [ParagraphRun] = []
    private var paragraphHeight = 0.0
    private var measurements: [SourceMeasurement] = []

    private struct ParagraphRun: Sendable {
        let bounds: Rect
        let part: Part
    }
    private struct SourceMeasurement: Sendable {
        let title, domain, snippet: [String]
        let headerHeight, detailHeight: Double
    }

    public init(answer: String, sources: [UICitationSource]) {
        self.answer = answer
        self.sources = sources
        parts = Self.parse(answer, sourceCount: sources.count)
        expansions = sources.map { _ in ControlSpring(0, style: .init(response: 0.32, damping: 0.9)) }
    }

    /// Only existing, one-based ASCII `[n]` references become citation buttons.
    /// Unknown, zero, overflow and non-numeric brackets stay verbatim text.
    public static func parse(_ answer: String, sourceCount: Int) -> [Part] {
        let expression = try! NSRegularExpression(pattern: "\\[([0-9]+)\\]")
        let string = answer as NSString
        var result: [Part] = []
        var cursor = 0
        var occurrence = 0
        func appendText(_ text: String) {
            guard !text.isEmpty else { return }
            if case .text(let preceding) = result.last {
                result[result.count - 1] = .text(preceding + text)
            } else {
                result.append(.text(text))
            }
        }
        for match in expression.matches(in: answer, range: NSRange(location: 0, length: string.length)) {
            appendText(string.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            let digits = string.substring(with: match.range(at: 1))
            if let number = Int(digits), number > 0, number <= sourceCount {
                result.append(.citation(source: number - 1, occurrence: occurrence))
                occurrence += 1
            } else {
                appendText(string.substring(with: match.range))
            }
            cursor = NSMaxRange(match.range)
        }
        appendText(string.substring(from: cursor))
        return result
    }

    /// Props may change without resetting the reference's index-based selection.
    public mutating func synchronize(answer: String, sources: [UICitationSource]) {
        self.answer = answer
        self.sources = sources
        parts = Self.parse(answer, sourceCount: sources.count)
        if expansions.count < sources.count {
            expansions += (expansions.count..<sources.count).map { index in
                ControlSpring(openIndices.contains(index) ? 1 : 0, style: .init(response: 0.32, damping: 0.9))
            }
        } else if expansions.count > sources.count {
            expansions.removeLast(expansions.count - sources.count)
        }
        preparedWidth = nil
    }

    /// Call for pointer enter/leave and focus/blur on either linked surface.
    /// A transient highlight takes precedence over the last activated pair.
    public mutating func highlight(_ index: Int?) {
        highlightedIndex = index.flatMap { sources.indices.contains($0) ? $0 : nil }
    }

    public func sourceIndex(forCitation occurrence: Int) -> Int? {
        for part in parts {
            if case .citation(let index, let candidate) = part, candidate == occurrence { return index }
        }
        return nil
    }

    public func sourceIndex(for value: String, id: String = "sources.panel") -> Int? {
        if value.hasPrefix(id + ".citation."), let occurrence = Int(value.dropFirst((id + ".citation.").count)) {
            return sourceIndex(forCitation: occurrence)
        }
        if value.hasPrefix(id + ".card."), let index = Int(value.dropFirst((id + ".card.").count)),
            sources.indices.contains(index)
        {
            return index
        }
        return nil
    }

    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }

    /// Returns the source to bring into view using nearest scrolling. Repeated
    /// activation retriggers the nudge and keeps the card open.
    @discardableResult public mutating func activateCitation(
        _ occurrence: Int, at time: Double, reducedMotion: Bool = false
    ) -> Int? {
        guard accepts(time), let index = sourceIndex(forCitation: occurrence) else { return nil }
        advance(at: time, reducedMotion: reducedMotion)
        openIndices.insert(index)
        expansions[index].retarget(1, at: time, reducedMotion: reducedMotion || (sources[index].snippet ?? "").isEmpty)
        pinnedIndex = index
        nudgedIndex = index
        nudgedAt = reducedMotion ? nil : time
        return index
    }

    @discardableResult public mutating func toggleSource(_ index: Int, at time: Double, reducedMotion: Bool = false)
        -> Bool
    {
        guard sources.indices.contains(index), accepts(time) else { return false }
        advance(at: time, reducedMotion: reducedMotion)
        if openIndices.contains(index) { openIndices.remove(index) } else { openIndices.insert(index) }
        expansions[index].retarget(
            openIndices.contains(index) ? 1 : 0, at: time,
            reducedMotion: reducedMotion || (sources[index].snippet ?? "").isEmpty)
        pinnedIndex = index
        return true
    }

    public mutating func advance(at time: Double, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        for index in expansions.indices {
            if reducedMotion {
                expansions[index].retarget(openIndices.contains(index) ? 1 : 0, at: time, reducedMotion: true)
            } else {
                expansions[index].advance(to: time)
            }
        }
        if reducedMotion || nudgedAt.map({ time - $0 >= 0.5 }) == true { nudgedAt = nil }
    }

    public var isAnimating: Bool { expansions.contains(where: \.isAnimating) || nudgedAt != nil }

    public func nudgeOffset(for index: Int, at time: Double, reducedMotion: Bool = false) -> Double {
        guard !reducedMotion, time.isFinite, index == nudgedIndex, let began = nudgedAt, time >= began,
            time < began + 0.5
        else { return 0 }
        return -4 * sin(.pi * (time - began) / 0.5)
    }

    public mutating func prepare(width: Double) {
        guard width.isFinite, width > 0, width != preparedWidth else { return }
        preparedWidth = width
        let split = width >= 560
        let answerWidth = split ? width - 292 : width
        let cardWidth = split ? 280 : width
        prepareParagraph(width: max(1, answerWidth - 32))
        measurements = sources.map { source in
            let title = Self.lines(source.title, width: max(1, cardWidth - 76), size: 13, style: TextStyle(bold: true))
            let domain = Self.lines(source.domainLabel, width: max(1, cardWidth - 76), size: 11)
            let snippet =
                source.snippet.flatMap { $0.isEmpty ? nil : $0 }.map {
                    Self.lines($0, width: max(1, cardWidth - 24), size: 12)
                } ?? []
            return SourceMeasurement(
                title: title, domain: domain, snippet: snippet,
                headerHeight: 20 + max(32, Double(title.count) * 18 + Double(domain.count) * 15),
                detailHeight: snippet.isEmpty ? 0 : 6 + Double(snippet.count) * 18)
        }
    }

    private static func lines(_ text: String, width: Double, size: Double, style: TextStyle? = nil) -> [String] {
        TextTypography.chunks(runs: [StyledTextRun(text, .text, style: style)], width: width, size: size, mono: false)
            .map(\.text)
    }

    private mutating func prepareParagraph(width: Double) {
        let attributed = NSMutableAttributedString()
        var markers: [(offset: Int, source: Int, occurrence: Int)] = []
        for part in parts {
            switch part {
            case .text(let text): attributed.append(TextTypography.attributed([StyledTextRun(text, .text)], size: 14))
            case .citation(let source, let occurrence):
                let metrics = UnsafeMutablePointer<CGFloat>.allocate(capacity: 1)
                metrics.initialize(to: CGFloat(Self.citationWidth(source) + 4))
                var callbacks = CTRunDelegateCallbacks(
                    version: kCTRunDelegateVersion1,
                    dealloc: { pointer in
                        let value = pointer.assumingMemoryBound(to: CGFloat.self)
                        value.deinitialize(count: 1)
                        value.deallocate()
                    },
                    getAscent: { _ in 17 }, getDescent: { _ in 0 },
                    getWidth: { pointer in pointer.assumingMemoryBound(to: CGFloat.self).pointee })
                guard let delegate = CTRunDelegateCreate(&callbacks, metrics) else {
                    metrics.deinitialize(count: 1)
                    metrics.deallocate()
                    continue
                }
                markers.append((attributed.length, source, occurrence))
                attributed.append(
                    NSAttributedString(
                        string: "\u{fffc}",
                        attributes: [
                            NSAttributedString.Key(kCTRunDelegateAttributeName as String): delegate,
                            NSAttributedString.Key(kCTFontAttributeName as String): TextTypography.font(size: 14),
                        ]))
            }
        }
        let string = attributed.string as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var runs: [ParagraphRun] = []
        var offset = 0
        var y = 0.0
        while offset < string.length {
            let suggested = CTTypesetterSuggestLineBreak(typesetter, offset, width)
            let count = suggested > 0 ? suggested : string.rangeOfComposedCharacterSequence(at: offset).length
            let end = min(string.length, offset + count)
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: end - offset))
            // A logical range's leading/trailing caret positions may decrease
            // or straddle bidi boundaries. Use the actual visual glyph runs,
            // including attachment advances, for both text and citation bounds.
            for glyphRun in CTLineGetGlyphRuns(line) as! [CTRun] {
                let range = CTRunGetStringRange(glyphRun)
                let count = CTRunGetGlyphCount(glyphRun)
                guard range.location >= 0, range.length > 0, count > 0 else { continue }
                var positions = [CGPoint](repeating: .zero, count: count)
                var advances = [CGSize](repeating: .zero, count: count)
                CTRunGetPositions(glyphRun, CFRange(location: 0, length: 0), &positions)
                CTRunGetAdvances(glyphRun, CFRange(location: 0, length: 0), &advances)
                var left = Double.infinity
                var right = -Double.infinity
                for index in 0..<count {
                    let start = Double(positions[index].x)
                    let finish = start + Double(advances[index].width)
                    left = min(left, start, finish)
                    right = max(right, start, finish)
                }
                if let marker = markers.first(where: { $0.offset == range.location && range.length == 1 }) {
                    runs.append(
                        .init(
                            bounds: Rect(left + 2, y + 3, Self.citationWidth(marker.source), 17),
                            part: .citation(source: marker.source, occurrence: marker.occurrence)))
                } else {
                    let text = string.substring(with: NSRange(location: range.location, length: range.length))
                    runs.append(.init(bounds: Rect(left, y, max(0, right - left) + 1, 24), part: .text(text)))
                }
            }
            offset = end
            y += 25.2
        }
        paragraphRuns = runs
        paragraphHeight = y
    }

    private static func citationWidth(_ source: Int) -> Double {
        max(17, UIBadge.width(String(source + 1), size: .small) - 4)
    }

    public struct CitationLayout: Sendable {
        public let source, occurrence: Int
        public let bounds: Rect
    }
    public struct CardLayout: Sendable {
        public let index: Int
        public let bounds, header, detail: Rect
        public let titleLines, domainLines, snippetLines: [String]
        public let detailProgress: Double
    }
    public struct Layout: Sendable {
        public let bounds, answer: Rect
        public let citations: [CitationLayout]
        public let cards: [CardLayout]
        public let isStacked: Bool
    }

    /// prepare(width:) caches typography before this inexpensive geometry pass.
    public func layout(in bounds: Rect, at time: Double = 0, reducedMotion: Bool = false, fullyExpanded: Bool = false)
        -> Layout
    {
        let split = bounds.width >= 560
        let answerWidth = split ? bounds.width - 292 : bounds.width
        let cardWidth = split ? 280 : bounds.width
        let answer = Rect(bounds.x, bounds.y, max(0, answerWidth), paragraphHeight + 24)
        var y = split ? bounds.y : answer.y + answer.height + 12
        let x = split ? bounds.x + answerWidth + 12 : bounds.x
        var cards: [CardLayout] = []
        for (index, measure) in measurements.enumerated() {
            let target = openIndices.contains(index) ? 1.0 : 0
            let fraction = fullyExpanded ? 1 : (reducedMotion ? target : min(1, max(0, expansions[index].value)))
            let offset = nudgeOffset(for: index, at: time, reducedMotion: reducedMotion)
            let frame = Rect(x + offset, y, max(0, cardWidth), measure.headerHeight + measure.detailHeight * fraction)
            cards.append(
                .init(
                    index: index, bounds: frame, header: Rect(frame.x, frame.y, frame.width, measure.headerHeight),
                    detail: Rect(
                        frame.x + 12, frame.y + measure.headerHeight, max(0, frame.width - 24),
                        measure.detailHeight * fraction),
                    titleLines: measure.title, domainLines: measure.domain, snippetLines: measure.snippet,
                    detailProgress: fraction))
            y += frame.height + 8
        }
        let bottom = cards.isEmpty ? answer.y + answer.height : max(answer.y + answer.height, y - 8)
        let citations = paragraphRuns.compactMap { run -> CitationLayout? in
            guard case .citation(let source, let occurrence) = run.part else { return nil }
            return .init(
                source: source, occurrence: occurrence,
                bounds: Rect(
                    answer.x + 16 + run.bounds.x, answer.y + 12 + run.bounds.y, run.bounds.width, run.bounds.height))
        }
        return .init(
            bounds: Rect(bounds.x, bounds.y, max(0, bounds.width), max(0, bottom - bounds.y)), answer: answer,
            citations: citations, cards: cards, isStacked: !split)
    }

    public func maximumHeight(width: Double) -> Double {
        layout(in: Rect(0, 0, width, 0), fullyExpanded: true).bounds.height
    }

    public func draw<L: ControlDrawing>(
        id: String = "sources.panel", in bounds: Rect, at time: Double = 0,
        focused: String? = nil, reducedMotion: Bool = false, into list: inout L
    ) {
        guard bounds.width > 0, [bounds.x, bounds.y, bounds.width].allSatisfy(\.isFinite) else { return }
        let geometry = layout(in: bounds, at: time, reducedMotion: reducedMotion)
        list.commands.append(.rounded(geometry.answer, 10, .panel))
        list.commands.append(.roundedStroke(geometry.answer.inset(0.5), 10, 1, .line))
        list.hits.append(
            ControlRegion(
                geometry.answer, .choose, id + ".answer", accessibility: .init(label: answer, role: .staticText)))
        for run in paragraphRuns {
            let rect = Rect(
                geometry.answer.x + 16 + run.bounds.x, geometry.answer.y + 12 + run.bounds.y, run.bounds.width,
                run.bounds.height)
            switch run.part {
            case .text(let text): list.commands.append(.text(rect, text, 14, .text, false))
            case .citation(let source, let occurrence):
                let value = id + ".citation.\(occurrence)"
                let hot = activeIndex == source
                list.commands.append(.rounded(rect, 3, hot ? .accent : .raised))
                list.commands.append(.centerText(rect, String(source + 1), 11, hot ? .onPrimary : .muted, false))
                UIControls.focus(rect, state: focused == value ? .focused : .normal, into: &list)
                list.hits.append(
                    ControlRegion(
                        rect, .choose, value,
                        accessibility: .init(label: "Source \(source+1): " + sources[source].title)))
            }
        }
        for card in geometry.cards {
            let source = sources[card.index]
            let hot = activeIndex == card.index
            let value = id + ".card.\(card.index)"
            if hot { list.commands.append(.roundedStroke(card.bounds.inset(-1.5), 8, 3, .accent.opacity(0.15))) }
            list.commands.append(.rounded(card.bounds, 8, .panel))
            list.commands.append(.roundedStroke(card.bounds.inset(0.5), 8, 1, hot ? .accent : .line))
            UIControls.focus(card.bounds, state: focused == value ? .focused : .normal, into: &list)
            let tile = Rect(card.bounds.x + 12, card.bounds.y + 10, 20, 20)
            list.commands.append(.rounded(tile, 3, source.color))
            list.commands.append(.rounded(tile, 3, Ink(0, 0, 0, 0.42)))
            list.commands.append(
                .centerText(tile, source.letter ?? String(source.title.prefix(1)), 11, Ink(1, 1, 1), false))
            var y = card.bounds.y + 10
            for line in card.titleLines {
                list.commands.append(
                    .styledText(
                        Rect(card.bounds.x + 40, y, max(0, card.bounds.width - 76), 20),
                        [StyledTextRun(line, .text, style: TextStyle(bold: true))], 13, false))
                y += 18
            }
            for line in card.domainLines {
                list.commands.append(
                    .text(Rect(card.bounds.x + 40, y, max(0, card.bounds.width - 76), 16), line, 11, .muted, false))
                y += 15
            }
            list.commands.append(
                .rightText(
                    Rect(card.bounds.x + card.bounds.width - 32, card.bounds.y + 10, 20, 20), String(card.index + 1),
                    11, .muted, true))
            if card.detail.height > 0 {
                list.commands.append(.clip(card.detail))
                for (line, text) in card.snippetLines.enumerated() {
                    list.commands.append(
                        .text(
                            Rect(card.detail.x, card.detail.y + 6 + Double(line) * 18, card.detail.width, 19), text, 12,
                            .muted, false))
                }
                list.commands.append(.unclip)
            }
            var hit = ControlRegion<L.Action>(
                card.bounds, .choose, value,
                accessibility: .init(
                    label: "Source \(card.index+1): " + source.title + ". " + source.domainLabel,
                    expanded: openIndices.contains(card.index)))
            if openIndices.contains(card.index) { hit.accessibility.help = source.snippet }
            list.hits.append(hit)
        }
    }
}
