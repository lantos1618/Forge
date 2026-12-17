import CoreText
import Foundation

extension UIModelComparison {
    public struct Column: Sendable, Equatable {
        public let index: Int, bounds, header, vote, metrics, answer: Rect
    }
    public struct Layout: Sendable, Equatable {
        public let bounds, prompt, run, promptLabel, promptText, answers: Rect
        public let columns: [Column], stacked: Bool
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical = 0.0, consumedHorizontal = 0.0
        public let remainderVertical, remainderHorizontal: Double
        public init(remainderVertical: Double, remainderHorizontal: Double) {
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
        public var handled: Bool { false }
    }
    /// Measures the invisible full answers, so changing streaming state never
    /// changes geometry. The source's md breakpoint is the viewport, not card.
    @discardableResult public mutating func measure(width: Double, viewportWidth: Double? = nil, coarse: Bool = false)
        -> Double
    {
        let media = viewportWidth ?? width
        guard width.isFinite, width >= 0, width <= 16384, media.isFinite, media >= 0 else {
            return headerHeight + 12 + bodyHeight
        }
        guard width != preparedWidth || media != preparedViewportWidth || coarse != preparedCoarse else {
            return headerHeight + 12 + bodyHeight
        }
        preparedWidth = width
        preparedViewportWidth = media
        preparedCoarse = coarse
        let stacked = media < 768
        let columns = stacked ? 1 : 3
        let columnWidth = width / Double(columns)
        let runHeight = coarse ? 32.0 : 30.0
        promptLines = Self.wrap(prompt, width: max(1, width - (media < 640 ? 80 : 178)), size: 13)
        let textHeight = Double(max(1, promptLines.count)) * 20
        headerHeight = max(runHeight, textHeight) + 20 + (media < 640 ? runHeight + 10 : 0)
        fullLines = models.map { Self.wrap($0.text, width: max(1, columnWidth - 24), size: 13) }
        columnHeights = fullLines.map { max(stacked ? 0 : 200, 78 + Double(max(1, $0.count)) * 21.125 + 24) }
        bodyHeight = 0
        for row in stride(from: 0, to: models.count, by: columns) {
            bodyHeight += columnHeights[row..<min(models.count, row + columns)].max() ?? 0
        }
        cacheRevision = UInt64.max
        refreshCaches()
        return headerHeight + 12 + bodyHeight
    }
    public mutating func prepare(
        id: String = "ai.comparison", in bounds: Rect, viewport: Rect, viewportWidth: Double? = nil, at time: Double,
        available: Bool = true, reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(bounds), Self.valid(viewport), bounds.width <= 16384,
            (viewportWidth ?? viewport.width).isFinite, (viewportWidth ?? viewport.width) >= 0
        else { return }
        prefix = id
        lastViewport = viewport
        let height = measure(width: bounds.width, viewportWidth: viewportWidth ?? viewport.width, coarse: coarse)
        let media = viewportWidth ?? viewport.width
        let stacked = media < 768
        let prompt = Rect(bounds.x, bounds.y, bounds.width, headerHeight)
        let runH = coarse ? 32.0 : 30.0
        let run = Rect(
            media < 640 ? bounds.x + 12 : bounds.x + max(12, bounds.width - 100),
            media < 640 ? prompt.y + prompt.height - runH - 10 : prompt.y + (prompt.height - runH) / 2,
            media < 640 ? max(0, bounds.width - 24) : min(88, max(0, bounds.width - 24)), runH)
        let promptText = Rect(
            bounds.x + 68, bounds.y + 10,
            max(0, (media < 640 ? bounds.x + bounds.width - 12 : run.x - 10) - (bounds.x + 68)),
            Double(max(1, promptLines.count)) * 20)
        let promptLabel = Rect(bounds.x + 12, promptText.y, 46, 20)
        let answers = Rect(bounds.x, bounds.y + headerHeight + 12, bounds.width, bodyHeight)
        var columns: [Column] = []
        var y = answers.y
        let n = stacked ? 1 : 3
        let w = bounds.width / Double(n)
        let voteSize = coarse ? 32.0 : 28.0
        for row in stride(from: 0, to: models.count, by: n) {
            let h = columnHeights[row..<min(models.count, row + n)].max() ?? 0
            for i in row..<min(models.count, row + n) {
                let r = Rect(bounds.x + Double(i - row) * w, y, w, h)
                let header = Rect(r.x + 12, r.y + 12, max(0, w - 24), 36)
                let vote = Rect(r.x + max(0, w - 12 - voteSize), r.y + 12, min(voteSize, w), voteSize)
                columns.append(
                    .init(
                        index: i, bounds: r, header: header, vote: vote,
                        metrics: Rect(r.x + 12, r.y + 52, max(0, w - 24), 26),
                        answer: Rect(r.x + 12, r.y + 90, max(0, w - 24), max(0, h - 102))))
            }
            y += h
        }
        layout = .init(
            bounds: Rect(bounds.x, bounds.y, bounds.width, height), prompt: prompt, run: run, promptLabel: promptLabel,
            promptText: promptText, answers: answers, columns: columns, stacked: stacked)
        let area = bounds.width * height
        let clip = Rect(bounds.x, bounds.y, bounds.width, height).clipped(to: viewport)
        let fraction = area > 0 ? clip.width * clip.height / area : 0
        visibleColumns = Set(
            columns.filter {
                available && $0.bounds.clipped(to: viewport).width > 0 && $0.bounds.clipped(to: viewport).height > 0
            }.map(\.index))
        advance(
            at: time, visible: available && clip.width > 0 && clip.height > 0, reducedMotion: reducedMotion,
            coarse: coarse, inView: available && fraction >= 0.3)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        if value == prefix + ".run" { return run(at: time) }
        if value.hasPrefix(prefix + ".vote."), let i = Int(value.dropFirst((prefix + ".vote.").count)),
            models.indices.contains(i)
        {
            return vote(for: i, at: time)
        }
        return false
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), visible, !isEditing, !isComposing, !modifiers.reservesNavigation, let focused,
            focused.hasPrefix(prefix + ".")
        else { return false }
        guard key == .enter || key == .space || key == .spaceName else { return false }
        return activate(focused, at: time)
    }
    /// Native hosts acknowledge focus after moving real keyboard focus.
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), visible,
            id == prefix + ".run"
                || (id.hasPrefix(prefix + ".vote.")
                    && Int(id.dropFirst((prefix + ".vote.").count)).map { models.indices.contains($0) } == true)
        else { return false }
        lastTime = time
        effects.append(.focus(id: id))
        return true
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double = 0, x: Double = 0, y: Double = 0, at time: Double
    ) -> ScrollResult {
        if accepts(time) { lastTime = time }
        return .init(remainderVertical: dy.isFinite ? dy : 0, remainderHorizontal: dx.isFinite ? dx : 0)
    }
}

extension UIModelComparison {
    static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite) && r.width >= 0
            && r.height >= 0
    }
    static func wrap(_ text: String, width: Double, size: Double) -> [String] {
        guard width > 0 else { return [] }
        let attributed = TextTypography.attributed([StyledTextRun(text, .text)], size: size, mono: false)
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let source = text as NSString
        var rows: [String] = []
        var position = 0
        while position < source.length {
            let count = min(source.length - position, max(1, CTTypesetterSuggestLineBreak(typesetter, position, width)))
            rows.append(source.substring(with: NSRange(location: position, length: count)))
            position += count
        }
        return rows
    }
    static func textWidth(_ text: String, size: Double) -> Double {
        CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(TextTypography.attributed([.init(text, .text)], size: size, mono: false)),
            nil, nil, nil)
    }
    static func number(_ n: Double) -> String {
        n == n.rounded()
            ? String(format: "%.0f", n)
            : String(format: "%.3f", n).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\.$", with: "", options: .regularExpression)
    }
    mutating func refreshCaches() {
        guard preparedWidth >= 0, cacheRevision != revision else { return }
        cacheRevision = revision
        layerRevision &+= 1
        let columnWidth = preparedViewportWidth < 768 ? preparedWidth : preparedWidth / 3
        shownLines = streams.map { Self.wrap($0.text, width: max(1, columnWidth - 24), size: 13) }
        shownTailWidths = shownLines.map { Self.textWidth($0.last ?? "", size: 13) }
        columnCommands = models.indices.map { i in
            let m = models[i]
            let s = streams[i]
            let started = s.phase == .streaming || s.phase == .done
            var list = DrawingList<ControlAction>(width: columnWidth, height: columnHeights[i])
            list.commands.append(.rounded(Rect(12, 16, 10, 10), 2, m.color))
            list.commands.append(
                .styledText(
                    Rect(32, 12, max(0, columnWidth - 144), 19), [.init(m.name, .text, style: .init(bold: true))], 13,
                    false))
            list.text(m.tier, 32, 30, max(0, columnWidth - 144), size: 11, ink: .muted)
            list.commands.append(.rightText(Rect(max(12, columnWidth - 108), 12, 60, 28), s.status, 11, .muted, false))
            let latency = started ? Self.number(m.firstToken) + "s" : "–"
            let tps = s.phase == .done ? Self.number(m.tps) : "–"
            let cost = s.phase == .done ? m.cost : "–"
            // Preserve complete source prices at the768pt three-column
            // breakpoint. Values retain tabular cells while gaps compress.
            let compactMetrics = columnWidth < 250
            let costX = compactMetrics ? 163.0 : 177
            list.commands.append(
                .styledText(
                    Rect(12, 52, compactMetrics ? 28 : 32, 18), [.init(latency, .text, style: .init(bold: true))], 11,
                    true))
            list.text("first token", compactMetrics ? 44 : 46, 52, compactMetrics ? 49 : 54, size: 11, ink: .muted)
            list.commands.append(
                .styledText(
                    Rect(compactMetrics ? 101 : 108, 52, compactMetrics ? 24 : 28, 18),
                    [.init(tps, .text, style: .init(bold: true))], 11, true))
            list.text("tok/s", compactMetrics ? 129 : 138, 52, compactMetrics ? 26 : 28, size: 11, ink: .muted)
            list.commands.append(
                .styledText(
                    Rect(costX, 52, max(0, columnWidth - costX - 12), 18),
                    [.init(cost, .text, style: .init(bold: true))], 11, true))
            list.commands.append(.line(0, 78, columnWidth, 78, 1, .line))
            if s.phase == .idle {
                list.text("Press Run to stream them all.", 12, 90, max(0, columnWidth - 24), size: 12, ink: .muted)
            } else if s.phase == .streaming || s.phase == .done {
                for (j, line) in shownLines[i].enumerated() {
                    list.text(line, 12, 90 + Double(j) * 21.125, max(0, columnWidth - 24), size: 13)
                }
            }
            return list.commands
        }
    }
}
