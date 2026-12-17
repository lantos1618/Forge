import Foundation

/// Tracks inserted/replaced words without restarting flashes on unchanged text.
/// UTF-16 ranges work with both Core Text and native text storage.
public struct UITextChangeFlash: Sendable {
    public static let duration = 0.1
    public private(set) var text = ""
    private struct Word: Sendable {
        let text: String
        let range: NSRange
        var began: Double?
    }
    private var words: [Word] = []
    public init() {}

    public mutating func update(_ text: String, at time: Double, reducedMotion: Bool = false) {
        guard time.isFinite else { return }
        if reducedMotion {
            for index in words.indices { words[index].began = nil }
        }
        guard self.text != text else { return }
        var next = text.split(whereSeparator: { $0.isWhitespace }).map { word in
            Word(text: String(word), range: NSRange(word.startIndex..<word.endIndex, in: text))
        }
        let difference = next.map(\.text).difference(from: words.map(\.text))
        var inserted = Set<Int>()
        var removed = Set<Int>()
        for change in difference {
            switch change {
            case .insert(let index, _, _): inserted.insert(index)
            case .remove(let index, _, _): removed.insert(index)
            }
        }
        var previous = 0
        for index in next.indices {
            if inserted.contains(index) {
                next[index].began = reducedMotion ? nil : time
            } else {
                while removed.contains(previous) { previous += 1 }
                next[index].began = words[previous].began
                previous += 1
            }
        }
        self.text = text
        words = next
    }

    public func highlights(at time: Double) -> [(range: NSRange, amount: Double)] {
        words.compactMap { word in
            guard let began = word.began else { return nil }
            let amount = min(1, max(0, 1 - (time - began) / Self.duration))
            return amount > 1e-9 ? (word.range, amount) : nil
        }
    }

    /// Supply resolved theme colors so intermediate colors follow the active accent.
    public func runs(in range: NSRange, at time: Double, base: Ink, accent: Ink)
        -> [StyledTextRun]
    {
        let source = text as NSString
        var runs: [StyledTextRun] = []
        var offset = range.location
        for highlight in highlights(at: time) {
            let intersection = NSIntersectionRange(range, highlight.range)
            guard intersection.length > 0 else { continue }
            if offset < intersection.location {
                runs.append(
                    .init(
                        source.substring(
                            with: NSRange(
                                location: offset, length: intersection.location - offset)), base))
            }
            runs.append(
                .init(
                    source.substring(with: intersection),
                    UIBinaryPalette.mix(base, accent, highlight.amount)))
            offset = NSMaxRange(intersection)
        }
        if offset < NSMaxRange(range) {
            runs.append(
                .init(
                    source.substring(
                        with: NSRange(
                            location: offset, length: NSMaxRange(range) - offset)), base))
        }
        return runs
    }
}
